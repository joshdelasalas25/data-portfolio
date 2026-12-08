"""Load -> dedupe -> reconcile -> validate -> write. Files are only written after every blocking check passes."""

from __future__ import annotations  # modern type hints

import json  # run report
import logging  # step logging
import os  # atomic file replace
import time  # timing
import uuid  # run ids
from datetime import UTC, datetime  # timestamps
from pathlib import Path  # file targets

import pandas as pd  # frames

from checkout_audit import audit  # reconciliation logic
from checkout_audit.config import Settings  # typed settings
from checkout_audit.sources import LOADERS  # source registry
from checkout_audit.validate import enforce, run_checks  # quality gate

log = logging.getLogger(__name__)  # module logger

PUBLISHED = ["adset_reconciliation", "monthly_reconciliation", "count_bridge", "purchase_ledger"]  # for Power BI


def _write_atomic(frame: pd.DataFrame, path: Path) -> None:
    # Write to a temp file, then rename. A crash mid-write never leaves Power BI reading half a file.
    tmp = path.with_suffix(path.suffix + ".tmp")  # sibling temp file, same filesystem
    if path.suffix == ".parquet":  # typed output for BI tools
        frame.to_parquet(tmp, index=False)
    else:  # CSV for spreadsheets and humans
        frame.to_csv(tmp, index=False)
    os.replace(tmp, path)  # atomic on the same filesystem


def build(settings: Settings) -> tuple[dict[str, pd.DataFrame], list[dict], dict]:
    """Everything except writing: the tables, per-source stats and reject logs. The notebook calls this directly."""
    tables: dict[str, pd.DataFrame] = {}  # every frame the checks and outputs need
    stats: list[dict] = []  # per-source counts
    rejects: dict = {}  # per-source reject logs
    for name, loader in LOADERS.items():  # registry order
        loaded = loader(settings)  # source-specific parsing
        tables[name], rejects[name] = loaded.frame, loaded.rejects  # keep both
        stats.append({"source": name, "rows_in": loaded.rows_in, "rows_rejected": len(loaded.rejects),
                      "rows_out": len(loaded.frame)})  # what happened to this source
        log.info("loaded %-14s in=%-6d rejected=%-4d out=%d", name, loaded.rows_in, len(loaded.rejects),
                 len(loaded.frame))  # one line per source

    kept, removed = audit.dedupe_checkouts(tables["events"], settings.dedupe_seconds)  # double fires out
    log.info("checkouts: %d kept, %d double-fired removed", len(kept), len(removed))  # dedupe result
    ledger = audit.purchase_ledger(tables["users"], kept, tables["subscriptions"], settings.click_window_days)
    tables["duplicate_checkouts"] = removed  # audit trail of what dedupe dropped
    tables["purchase_ledger"] = ledger  # one row per buyer
    tables["adset_reconciliation"] = audit.adset_reconciliation(  # the headline table
        tables["ads"], tables["events"], kept, ledger, tables["users"])
    tables["monthly_reconciliation"] = audit.monthly_reconciliation(tables["ads"], tables["events"], kept, ledger)
    tables["count_bridge"] = audit.count_bridge(tables["ads"], tables["events"], removed, ledger)  # the walk
    return tables, stats, rejects  # nothing written yet


def run(settings: Settings) -> dict:
    run_id = datetime.now(UTC).strftime("%Y%m%dT%H%M%S") + "-" + uuid.uuid4().hex[:6]  # sortable id
    started = time.perf_counter()  # wall-clock timer
    settings.ensure_dirs()  # output folders
    tables, stats, rejects = build(settings)  # all in memory

    results = run_checks(tables, stats, settings.thresholds)  # every check runs
    for r in results:  # log each outcome
        level = logging.INFO if r.passed else logging.WARNING  # failures stand out in the log
        log.log(level, "check %-22s %-5s %s", r.name, r.severity, "pass" if r.passed else f"FAIL ({r.failing_rows})")
    report = {  # written even on failure, so the failure is inspectable
        "run_id": run_id,
        "finished_at": datetime.now(UTC).isoformat(),
        "sources": stats,
        "checks": [r.as_dict() for r in results],
        "count_bridge": tables["count_bridge"].to_dict(orient="records"),
    }
    (settings.quarantine_dir / "run_report.json").write_text(json.dumps(report, indent=2))  # human-readable
    enforce(results)  # raises before any output file is touched

    for name in PUBLISHED:  # checks passed: publish
        _write_atomic(tables[name], settings.output_dir / f"{name}.parquet")  # Power BI reads these
        _write_atomic(tables[name], settings.output_dir / f"{name}.csv")  # everyone else reads these
    _write_atomic(tables["duplicate_checkouts"], settings.quarantine_dir / "duplicate_checkouts.csv")  # dedupe trail
    for name, rlog in rejects.items():  # one reject file per source
        _write_atomic(rlog.to_frame(), settings.quarantine_dir / f"{name}_rejects.csv")  # parse failures
    log.info("run %s finished in %.2fs", run_id, time.perf_counter() - started)  # summary
    return report  # tests use it
