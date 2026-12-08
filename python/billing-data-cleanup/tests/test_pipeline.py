"""End-to-end: the pipeline removes exactly the planted problems, and a bad file blocks publishing."""

import json  # run report

import pandas as pd  # outputs
import pytest  # raises

from billing_cleanup.pipeline import run  # pipeline under test
from billing_cleanup.validate import ValidationError  # expected failure type


def test_clean_run_matches_planted_problems(workspace):
    settings, key = workspace  # temp folders + answer key
    report = run(settings)  # full run
    claims = next(t for t in report["tables"] if t["table_name"] == "claims")  # claim stats
    assert claims["duplicates_removed"] == key["raw_duplicate_rows"]  # every re-exported row caught
    assert claims["rows_rejected"] == key["raw_bad_rows"]  # every broken row quarantined
    assert claims["rows_out"] == key["claims_generated"]  # every good claim kept
    assert all(c["passed"] for c in report["checks"] if c["severity"] == "error")  # gate passed


def test_outputs_are_typed(workspace):
    settings, _ = workspace  # temp folders
    run(settings)  # full run
    claims = pd.read_parquet(settings.clean_dir / "claims.parquet")  # what Power BI reads
    assert pd.api.types.is_datetime64_any_dtype(claims["service_date"])  # real dates
    assert pd.api.types.is_float_dtype(claims["billed_amount"])  # real numbers
    assert claims["claim_id"].str.match(r"^CLM-\d{6}$").all()  # canonical ids


def test_unmatched_payments_are_kept_not_rejected(workspace):
    settings, key = workspace  # temp folders + answer key
    run(settings)  # full run
    remits = pd.read_parquet(settings.clean_dir / "remittances.parquet")  # clean payments
    assert set(key["orphan_remits"]) <= set(remits["remit_id"])  # orphans survive cleaning for follow-up


def test_broken_export_blocks_publishing(workspace):
    settings, _ = workspace  # temp folders
    path = settings.raw_dir / "claims_export.csv"  # corrupt the claims file
    raw = pd.read_csv(path, dtype=str)  # as text
    raw.loc[raw.sample(frac=0.10, random_state=1).index, "service_date"] = "not a date"  # 10% broken
    raw.to_csv(path, index=False)  # write it back
    with pytest.raises(ValidationError, match="reject_rate"):  # gate must fire on reject rate
        run(settings)
    assert not (settings.clean_dir / "claims.parquet").exists()  # nothing published
    report = json.loads((settings.quarantine_dir / "run_report.json").read_text())  # failure is still reported
    assert not next(c for c in report["checks"] if c["name"] == "reject_rate")["passed"]  # and explains why
