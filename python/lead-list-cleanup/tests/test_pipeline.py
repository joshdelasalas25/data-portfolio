"""End-to-end: run on generated lists and compare to the planted answer key."""

from __future__ import annotations  # modern type hints

import shutil  # copy inputs to change them

import pandas as pd  # frames
import pytest  # raises

from lead_cleanup.pipeline import build, run  # system under test
from lead_cleanup.validate import ValidationError  # gate failure


def test_run_passes_and_writes_outputs(workspace):
    settings, _ = workspace  # temp folders
    report = run(settings)  # full pipeline
    assert all(c["passed"] for c in report["checks"] if c["severity"] == "error")  # gate passes on clean data
    for name in ("master_contacts", "outreach_ready", "response_rates"):  # published tables
        assert (settings.clean_dir / f"{name}.parquet").exists()  # Power BI file
    assert (settings.quarantine_dir / "merge_audit.csv").exists()  # reviewer's file


def test_merge_recovers_every_real_person(workspace):
    settings, key = workspace  # temp folders + truth
    tables, stats, _ = build(settings)  # no writes needed
    assert len(tables["master_contacts"]) == key["unique_people"]  # no under- or over-merge
    assert len(tables["outreach_ready"]) == key["reachable"]  # suppression and missing emails handled
    vendor = next(s for s in stats if s["source"] == "vendor_list")  # the messy list
    assert vendor["exact_duplicates"] == key["vendor_exact_dupes"] + 1  # +1: two blank junk rows are identical
    assert vendor["rows_rejected"] == key["junk_rows"] - 1  # every distinct junk row quarantined


def test_response_totals_match(workspace):
    settings, key = workspace  # temp folders + truth
    rates = build(settings)[0]["response_rates"]  # long table
    scripts = rates[rates["dimension"] == "script"]  # one row per script
    assert scripts["positive"].sum() == key["positive"]  # every positive reply counted once
    assert scripts["won"].sum() == key["won"]  # every won deal counted once


def test_contacting_a_suppressed_person_blocks_publish(workspace, tmp_path):
    settings, _ = workspace  # temp folders
    broken = tmp_path / "broken_raw"  # copy we can change
    shutil.copytree(settings.raw_dir, broken)  # leave the shared dataset alone
    outreach = pd.read_csv(broken / "outreach_log.csv", dtype="string")  # campaign results
    sup = pd.read_csv(broken / "suppression.csv", dtype="string")  # do-not-contact list
    emailed = outreach["contact_email"].iloc[0]  # someone the campaign reached
    late = pd.DataFrame({"email": [emailed], "reason": ["unsubscribed"], "added_on": ["2025-05-01"]})  # then opts out
    pd.concat([sup, late]).to_csv(broken / "suppression.csv", index=False)  # someone we emailed later unsubscribed
    settings = settings.__class__(**{**settings.__dict__, "raw_dir": broken})  # point at the changed copy
    with pytest.raises(ValidationError, match="outreach_not_suppressed"):  # the gate names the check
        run(settings)
    assert not (settings.clean_dir / "outreach_ready.csv").exists()  # nothing published
