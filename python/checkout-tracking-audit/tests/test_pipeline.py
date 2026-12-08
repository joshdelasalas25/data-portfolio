"""End-to-end: run the audit on generated data and compare every headline number to the planted answer key."""

from __future__ import annotations  # modern type hints

import json  # run report
import shutil  # copy inputs to break them

import pandas as pd  # frames
import pytest  # raises

from checkout_audit.pipeline import build, run  # system under test
from checkout_audit.validate import ValidationError  # gate failure


def test_run_passes_and_writes_outputs(workspace):
    settings, _ = workspace  # temp folders
    report = run(settings)  # full pipeline
    blocking = [c for c in report["checks"] if c["severity"] == "error"]  # gate checks
    assert all(c["passed"] for c in blocking)  # clean data passes the gate
    for name in ("adset_reconciliation", "monthly_reconciliation", "count_bridge", "purchase_ledger"):
        assert (settings.output_dir / f"{name}.parquet").exists()  # Power BI file
        assert (settings.output_dir / f"{name}.csv").exists()  # human file
    assert json.loads((settings.quarantine_dir / "run_report.json").read_text())["run_id"] == report["run_id"]


def test_numbers_match_answer_key(workspace):
    settings, key = workspace  # temp folders + truth
    tables, _, _ = build(settings)  # no writes needed
    assert len(tables["duplicate_checkouts"]) == key["double_fired_checkouts"]  # every planted double fire found
    paid = tables["purchase_ledger"]["subscription_id"].notna()  # billing-confirmed rows
    assert paid.sum() == key["paid_customers"]  # one ledger row per real buyer
    adsets = tables["adset_reconciliation"]  # headline table
    assert adsets["meta_purchases"].sum() == key["meta_reported_purchases"]  # Ads Manager total intact
    assert adsets["billing_customers"].sum() == key["true_meta_customers"]  # Meta buyers, after UTM cleanup
    assert round(adsets["spend"].sum(), 2) == key["spend_total"]  # "$1,234.56" spend rows parsed
    expected = {k: v for k, v in key["paid_by_adset"].items() if k != "Organic"}  # truth per ad set
    assert dict(zip(adsets["adset_name"], adsets["billing_customers"], strict=True)) == expected  # exact match


def test_naive_join_loses_buyers(workspace):
    settings, _ = workspace  # temp folders
    adsets = build(settings)[0]["adset_reconciliation"]  # headline table
    assert (adsets["naive_dashboard_customers"] < adsets["billing_customers"]).any()  # case drift costs sales


def test_missing_subscription_blocks_publish(workspace, tmp_path):
    settings, _ = workspace  # temp folders
    broken = tmp_path / "broken_raw"  # copy of the inputs we can damage
    shutil.copytree(settings.raw_dir, broken)  # leave the shared dataset alone
    subs = pd.read_csv(broken / "subscriptions.csv", dtype="string")  # billing export
    subs.iloc[1:].to_csv(broken / "subscriptions.csv", index=False)  # one sale vanishes from billing
    settings = settings.__class__(**{**settings.__dict__, "raw_dir": broken})  # point at the damaged copy
    with pytest.raises(ValidationError, match="no_analytics_orphans"):  # the gate names the check
        run(settings)
    assert not (settings.output_dir / "adset_reconciliation.csv").exists()  # nothing half-published
