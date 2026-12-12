"""End-to-end tests against the planted answer key, plus unit tests for the parts that are easy to get wrong."""

from __future__ import annotations  # modern type hints

from dataclasses import replace  # tweak settings per test

import numpy as np  # synthetic data
import pandas as pd  # frames
import pytest  # raises

from rcm_forecast import forecast  # forecast functions
from rcm_forecast.load import parse_dates, parse_money  # parsers
from rcm_forecast.pipeline import run  # the pipeline
from rcm_forecast.validate import ValidationError  # gate error


def test_load_matches_answer_key(report, key):
    load = report["load"]  # load counts
    assert load["rows_read"] == key["rows_read"]  # every row from every pull read
    assert load["rows_rejected"] == key["rows_rejected"]  # exactly the planted bad rows
    assert load["transactions"] == key["transactions"]  # each transaction kept once
    assert load["legacy_key_rows"] == key["legacy_key_rows"]  # the old key's overcount reproduced


def test_newest_copy_wins(settings):
    led = pd.read_parquet(settings.output_dir / "transactions.parquet")  # clean ledger
    assert not led.duplicated(["charge_sid", "activity_cnt"]).any()  # one row per transaction
    drop = pd.read_csv(settings.raw_dir / "drops" / "waterfall_2025-12-31.csv", dtype=str)  # last pull
    row = drop.iloc[0]  # any row from it
    kept = led[(led.charge_sid == int(row["Charge SID"])) & (led.activity_cnt == int(row["Chg Activity Cnt"]))]
    assert kept.balance1.iloc[0] == pytest.approx(float(row["Balance1"]))  # balance from the latest pull


def test_all_blocking_checks_pass(report):
    failed = [c["name"] for c in report["checks"] if c["severity"] == "error" and not c["passed"]]  # blockers
    assert failed == []  # clean run


def test_curve_forecast_beats_baseline(report):
    mape = pd.DataFrame(report["forecast"]["mape_by_horizon"])  # backtest accuracy
    assert (mape.curve_mape < mape.baseline_mape).all()  # better at every horizon
    assert mape.curve_mape.max() < 0.10  # within 10% of actual cash


def test_risk_model_ranks_denials(report):
    risk = report["risk"]  # held-out metrics
    assert risk["test_auc"] > 0.6  # better than chance on the next quarter
    assert risk["lift"] > 1.5  # the work list holds well over the average share of denials


def test_failed_gate_writes_nothing(settings, tmp_path):
    strict = replace(settings, output_dir=tmp_path, thresholds={**settings.thresholds, "max_reject_rate": 0.0})
    with pytest.raises(ValidationError):  # 25 rejects now exceed the limit
        run(strict)  # should stop at the gate
    assert sorted(p.name for p in tmp_path.iterdir()) == ["run_report.json"]  # only the report


def test_parse_money_keeps_sign():
    s = pd.Series(["$1,234.50", "(12.50)", "-230.00", None, "abc"])  # formats seen in exports
    out = parse_money(s)  # parsed
    assert out[:4].tolist() == [1234.5, -12.5, -230.0, 0.0]  # voids stay negative, blank is zero
    assert np.isnan(out[4])  # junk is flagged, never zero


def test_parse_dates_mixed_formats():
    s = pd.Series(["2025-03-04", "03/04/2025", "13/45/2025"])  # ISO, US, junk
    out = parse_dates(s, ["%Y-%m-%d", "%m/%d/%Y"])  # parsed
    assert out[0] == out[1] == pd.Timestamp("2025-03-04")  # both formats agree
    assert pd.isna(out[2])  # junk stays missing so it can be rejected


def test_curve_recovers_known_pattern():
    months = pd.date_range("2024-01-01", periods=24, freq="MS")  # two years
    charges = pd.Series(1000.0, index=months)  # flat charges
    true = [0.2, 0.4, 0.1]  # 20% same month, 40% next, 10% the month after
    tri = pd.DataFrame([{"cohort": m, "lag": k, "month": m + pd.DateOffset(months=k), "receipts": 1000 * r}
                        for m in months for k, r in enumerate(true)])  # perfect triangle
    tri = tri[tri.month <= months[-1]]  # nothing from the future
    cfg = {"curve_window_months": 12, "max_lag_months": 2}  # small curve
    assert forecast.fit_curve(tri, charges, months[-1], cfg) == pytest.approx(true)  # recovered exactly
