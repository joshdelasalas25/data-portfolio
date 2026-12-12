"""Load -> forecast -> score -> validate -> write. Files are only written after every blocking check passes."""

from __future__ import annotations  # modern type hints

import json  # run report
import logging  # step logging
import os  # atomic replace
from datetime import UTC, datetime  # timestamps
from pathlib import Path  # targets

import pandas as pd  # frames

from rcm_forecast import forecast, risk  # analysis steps
from rcm_forecast.config import Settings  # typed settings
from rcm_forecast.load import load, read_reference  # incremental load
from rcm_forecast.validate import enforce, run_checks  # quality gate

log = logging.getLogger(__name__)  # module logger


def _write(frame: pd.DataFrame, path: Path) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")  # write beside the target
    if path.suffix == ".parquet":  # typed output
        frame.to_parquet(tmp, index=False)
    else:  # CSV for spreadsheets
        frame.to_csv(tmp, index=False)
    os.replace(tmp, path)  # atomic swap: readers never see half a file


def run(settings: Settings) -> dict:
    started = datetime.now(UTC)  # run timestamp
    loaded = load(settings)  # merge every pull
    ref = read_reference(settings)  # masters + denials
    log.info("load: %s", loaded.stats)  # counts in the log

    series = forecast.monthly_series(loaded.ledger)  # monthly charges and receipts
    tri = forecast.lag_triangle(loaded.ledger)  # cash by charge month and months since
    backtest, score = forecast.backtest(series, tri, settings.forecast)  # how good would it have been
    ahead, curve = forecast.final_forecast(series, tri, settings.forecast)  # next 3 months
    log.info("forecast MAPE by horizon:\n%s", score.round(4).to_string(index=False))  # accuracy in the log

    table = risk.charge_table(loaded.ledger, ref)  # one row per insured charge
    result = risk.evaluate(table, settings.risk)  # train on the past, test on the next quarter
    log.info("risk model: %s", {k: round(v, 3) for k, v in result["metrics"].items()})  # metrics in the log

    checks = run_checks(loaded.ledger, loaded.stats, ref["charge_denials"], score, result["metrics"],
                        settings.as_of_date, settings.thresholds)  # every check runs
    report = {  # written even on failure, so a failed run can be inspected
        "run_at": started.isoformat(timespec="seconds"),
        "load": loaded.stats,
        "forecast": {"mape_by_horizon": score.to_dict("records"),
                     "payment_curve": [round(float(c), 4) for c in curve]},
        "risk": result["metrics"],
        "checks": [c.__dict__ for c in checks],
    }
    settings.output_dir.mkdir(parents=True, exist_ok=True)  # output folder
    (settings.output_dir / "run_report.json").write_text(json.dumps(report, indent=2, default=str))  # always
    enforce(checks)  # raises on a blocking failure, before any table is written

    settings.quarantine_dir.mkdir(parents=True, exist_ok=True)  # rejects folder
    out = settings.output_dir  # short name
    _write(loaded.ledger, out / "transactions.parquet")  # clean ledger
    _write(series.reset_index(), out / "monthly_series.csv")  # history the forecast uses
    _write(tri, out / "payment_lag_triangle.csv")  # cash by charge month and lag
    _write(backtest, out / "forecast_backtest.csv")  # every backtest forecast vs actual
    _write(ahead, out / "forecast_next_3_months.csv")  # the forecast
    _write(risk.drivers(result["model"]), out / "denial_risk_drivers.csv")  # what raises risk
    _write(result["test"][["charge_sid", "carrier_code", "svc_cntr_class", "procedure_class", "net_charge",
                            "denied", "risk"]], out / "denial_risk_test_scores.csv")  # held-out scores
    _write(risk.work_list(result["model"], table, settings.risk), out / "denial_risk_work_list.csv")  # act on these
    _write(loaded.rejects, settings.quarantine_dir / "rejected_rows.csv")  # nothing silently dropped
    log.info("wrote outputs to %s", out)  # done
    return report  # for tests and notebooks
