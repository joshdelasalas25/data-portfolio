"""Clean -> validate -> write. Files are only written after every blocking check passes."""

from __future__ import annotations  # modern type hints

import json  # run report
import logging  # step logging
import os  # atomic file replace
import time  # timing
import uuid  # run ids
from datetime import UTC, datetime  # timestamps
from pathlib import Path  # file targets

import pandas as pd  # frames

from billing_cleanup.cleaning import RejectLog  # reject collector
from billing_cleanup.config import Settings  # typed settings
from billing_cleanup.tables import CLEANERS  # table registry
from billing_cleanup.validate import enforce, run_checks  # quality gate

log = logging.getLogger(__name__)  # module logger


def _write_atomic(frame: pd.DataFrame, path: Path) -> None:
    # Write to a temp file, then rename. A crash mid-write never leaves Power BI reading half a file.
    tmp = path.with_suffix(path.suffix + ".tmp")  # sibling temp file, same filesystem
    if path.suffix == ".parquet":  # typed output for BI tools
        frame.to_parquet(tmp, index=False)
    else:  # CSV for spreadsheets and humans
        frame.to_csv(tmp, index=False)
    os.replace(tmp, path)  # atomic on the same filesystem


def run(settings: Settings) -> dict:
    run_id = datetime.now(UTC).strftime("%Y%m%dT%H%M%S") + "-" + uuid.uuid4().hex[:6]  # sortable id
    started = time.perf_counter()  # wall-clock timer
    settings.ensure_dirs()  # output folders

    tables: dict[str, pd.DataFrame] = {}  # clean frames, held in memory until checks pass
    reject_logs: dict[str, RejectLog] = {}  # per-table rejects
    stats: list[dict] = []  # per-table counts
    for name, cleaner in CLEANERS.items():  # registry order
        rejects = RejectLog()  # fresh log per table
        out = cleaner(settings, rejects)  # table-specific rules
        tables[name], reject_logs[name] = out.frame, rejects  # keep both
        stats.append(  # what happened to this table
            {
                "table_name": name,
                "rows_in": out.rows_in,
                "duplicates_removed": out.duplicates_removed,
                "rows_rejected": len(rejects),
                "rows_out": len(out.frame),
            }
        )
        log.info("cleaned %-14s in=%-6d dupes=%-4d rejected=%-4d out=%d",  # one line per table
                 name, out.rows_in, out.duplicates_removed, len(rejects), len(out.frame))

    results = run_checks(tables, stats, settings.thresholds)  # every check runs
    for r in results:  # log each outcome
        log.log(logging.INFO if r.passed else logging.WARNING, "check %-20s %s", r.name, "pass" if r.passed else "FAIL")
    report = {  # written even on failure, so the failure is inspectable
        "run_id": run_id,
        "finished_at": datetime.now(UTC).isoformat(),
        "tables": stats,
        "checks": [r.as_dict() for r in results],
    }
    report_path = settings.quarantine_dir / "run_report.json"  # lives next to the rejects
    report_path.write_text(json.dumps(report, indent=2))  # human-readable
    enforce(results)  # raises before any clean file is touched

    for name, frame in tables.items():  # checks passed: publish
        _write_atomic(frame, settings.clean_dir / f"{name}.parquet")  # Power BI reads these
        _write_atomic(frame, settings.clean_dir / f"{name}.csv")  # everyone else reads these
        _write_atomic(reject_logs[name].to_frame(), settings.quarantine_dir / f"{name}_rejects.csv")  # audit trail
    log.info("run %s finished in %.2fs", run_id, time.perf_counter() - started)  # summary
    return report  # tests and the notebook use it
