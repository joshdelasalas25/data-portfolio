"""Load -> standardize -> dedupe -> suppress -> analyze -> validate -> write."""

from __future__ import annotations  # modern type hints

import json  # run report
import logging  # step logging
import os  # atomic file replace
import time  # timing
import uuid  # run ids
from datetime import UTC, datetime  # timestamps
from pathlib import Path  # file targets

import pandas as pd  # frames

from lead_cleanup import dedupe, response  # matching and analysis
from lead_cleanup.cleaning import normalize_email, read_raw_csv  # suppression list parsing
from lead_cleanup.config import Settings  # typed settings
from lead_cleanup.sources import load_all  # every source in one schema
from lead_cleanup.validate import enforce, run_checks  # quality gate

log = logging.getLogger(__name__)  # module logger

PUBLISHED = ["master_contacts", "outreach_ready", "outreach_results", "response_rates"]  # Power BI and the sequencer
OUTREACH_COLS = ["person_id", "email", "script", "first_sent_on", "replied", "reply_type", "positive", "meeting", "won",
                 "seniority", "employees", "industry", "sources"]  # one row per contacted person


def _write_atomic(frame: pd.DataFrame, path: Path) -> None:
    # Write to a temp file, then rename. A crash mid-write never leaves a half-written send list.
    tmp = path.with_suffix(path.suffix + ".tmp")  # sibling temp file, same filesystem
    if path.suffix == ".parquet":  # typed output for BI tools
        frame.to_parquet(tmp, index=False)
    else:  # CSV for the sequencer and humans
        frame.to_csv(tmp, index=False)
    os.replace(tmp, path)  # atomic on the same filesystem


def _suppress(master: pd.DataFrame, suppression: pd.DataFrame) -> pd.DataFrame:
    reasons = suppression.drop_duplicates("email").set_index("email")["reason"]  # one reason per email
    master["suppression_reason"] = master["email"].map(reasons).astype("string")  # unsubscribed or bounced
    customer = master["lifecycle_stage"].str.lower().eq("customer").fillna(False)  # already buying; NA = not a customer
    master["suppression_reason"] = master["suppression_reason"].mask(
        customer & master["suppression_reason"].isna(), "existing customer")  # keep the earlier reason if any
    master["contactable"] = master["email"].notna() & master["suppression_reason"].isna()  # can go in a sequence
    return master  # same rows, two new columns


def build(settings: Settings) -> tuple[dict[str, pd.DataFrame], list[dict], dict]:
    """Everything except writing. The notebook and tests call this directly."""
    records, rejects, stats = load_all(settings)  # every source, standardized
    for s in stats:  # one line per source
        log.info("loaded %-12s in=%-5d dupes=%-4d rejected=%-3d out=%d", s["source"], s["rows_in"],
                 s["exact_duplicates"], s["rows_rejected"], s["rows_out"])
    records["person_id"] = dedupe.cluster(records)  # same person -> same id
    master = dedupe.golden_records(records)  # one row per person
    log.info("matched %d records to %d people", len(records), len(master))  # the headline merge

    suppression = read_raw_csv(settings.raw_dir / settings.suppression_file)  # do-not-contact list
    suppression["email"] = normalize_email(suppression["email"])  # same key as the master list
    master = _suppress(master, suppression)  # flag who must not be contacted
    ready_cols = ["person_id", "first_name", "last_name", "email", "phone", "company", "title", "seniority"]
    outreach_ready = master.loc[master["contactable"], ready_cols]  # the send list

    outreach = response.load_outreach(settings, master)  # campaign results joined to people
    tables = {  # everything the checks and outputs need
        "records": records,
        "merge_audit": dedupe.match_audit(records),
        "master_contacts": master,
        "outreach_ready": outreach_ready,
        "suppression": suppression,
        "outreach": outreach,
        "outreach_results": outreach[OUTREACH_COLS],
        "response_rates": response.rates(outreach),
    }
    return tables, stats, rejects  # nothing written yet


def run(settings: Settings) -> dict:
    run_id = datetime.now(UTC).strftime("%Y%m%dT%H%M%S") + "-" + uuid.uuid4().hex[:6]  # sortable id
    started = time.perf_counter()  # wall-clock timer
    settings.ensure_dirs()  # output folders
    tables, stats, rejects = build(settings)  # all in memory

    results = run_checks(tables, stats, settings.thresholds)  # every check runs
    for r in results:  # log each outcome
        level = logging.INFO if r.passed else logging.WARNING  # failures stand out in the log
        log.log(level, "check %-24s %-5s %s", r.name, r.severity, "pass" if r.passed else f"FAIL ({r.failing_rows})")
    master = tables["master_contacts"]  # alias for the summary
    report = {  # written even on failure, so the failure is inspectable
        "run_id": run_id,
        "finished_at": datetime.now(UTC).isoformat(),
        "sources": stats,
        "summary": {
            "records": len(tables["records"]),
            "people": len(master),
            "suppressed": int(master["suppression_reason"].notna().sum()),
            "no_email": int(master["email"].isna().sum()),
            "outreach_ready": len(tables["outreach_ready"]),
        },
        "checks": [r.as_dict() for r in results],
    }
    (settings.quarantine_dir / "run_report.json").write_text(json.dumps(report, indent=2))  # human-readable
    enforce(results)  # raises before any output file is touched

    for name in PUBLISHED:  # checks passed: publish
        _write_atomic(tables[name], settings.clean_dir / f"{name}.parquet")  # Power BI reads these
        _write_atomic(tables[name], settings.clean_dir / f"{name}.csv")  # the sequencer reads outreach_ready.csv
    _write_atomic(tables["merge_audit"], settings.quarantine_dir / "merge_audit.csv")  # why records merged
    all_rejects = pd.concat([r.to_frame() for r in rejects.values()], ignore_index=True)  # one quarantine file
    _write_atomic(all_rejects, settings.quarantine_dir / "rejects.csv")  # junk rows with reasons
    log.info("run %s finished in %.2fs", run_id, time.perf_counter() - started)  # summary
    return report  # tests use it
