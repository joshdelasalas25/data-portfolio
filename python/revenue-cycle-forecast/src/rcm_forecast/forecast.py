"""Monthly collections forecast from a payment-lag triangle, backtested against a simple baseline.

Every month's charges are paid over the following months: some in the same month, more the next,
a tail from patients and appeals after that. The lag triangle measures that pattern directly from the
ledger (share of each month's charges collected 0, 1, 2 ... months later). The forecast applies it to
charges already billed, plus a trailing average for months not billed yet.
"""

from __future__ import annotations  # modern type hints

import numpy as np  # dot products
import pandas as pd  # frames


def _month(s: pd.Series) -> pd.Series:
    return s.dt.to_period("M").dt.to_timestamp()  # first day of the month


def monthly_series(ledger: pd.DataFrame) -> pd.DataFrame:
    out = ledger.assign(month=_month(ledger.post_date)).groupby("month")[["charge_amount", "receipt_amount"]].sum()
    return out.rename(columns={"charge_amount": "charges", "receipt_amount": "receipts"})  # flows by post month


def lag_triangle(ledger: pd.DataFrame) -> pd.DataFrame:
    charge_month = (ledger[ledger.record_type == "Charge"].groupby("charge_sid").post_date.min()
                    .pipe(_month))  # cohort: the month each charge was posted
    pay = ledger[ledger.record_type == "Payment"].assign(
        cohort=lambda d: d.charge_sid.map(charge_month), month=lambda d: _month(d.post_date))  # cash with its cohort
    pay["lag"] = ((pay.month.dt.year - pay.cohort.dt.year) * 12 + pay.month.dt.month - pay.cohort.dt.month)  # months
    return pay.groupby(["cohort", "lag", "month"]).receipt_amount.sum().rename("receipts").reset_index()  # long


def fit_curve(tri: pd.DataFrame, charges: pd.Series, origin: pd.Timestamp, cfg: dict) -> np.ndarray:
    first = origin - pd.DateOffset(months=cfg["curve_window_months"])  # recent cohorts only: payer mix changes
    curve = []  # share collected at each lag
    for k in range(cfg["max_lag_months"] + 1):  # lag 0 .. max
        last_cohort = origin - pd.DateOffset(months=k)  # cohorts old enough to have reached lag k by the origin
        cohorts = charges.loc[first:last_cohort]  # their charges
        paid = tri[(tri.lag == k) & tri.cohort.between(first, last_cohort)].receipts.sum()  # their lag-k cash
        curve.append(paid / cohorts.sum() if cohorts.sum() else 0.0)  # share of charges collected at lag k
    return np.array(curve)  # the payment curve


def forecast_from(series: pd.DataFrame, tri: pd.DataFrame, origin: pd.Timestamp, cfg: dict) -> pd.DataFrame:
    curve = fit_curve(tri, series.charges, origin, cfg)  # only data known at the origin
    charges = series.charges.loc[:origin].copy()  # billed so far
    run_rate = charges.iloc[-3:].mean()  # months not billed yet: trailing 3-month average
    baseline = float(series.receipts.loc[:origin].iloc[-3:].mean())  # naive method: last 3 months of cash
    rows = []  # one row per future month
    for h in range(1, cfg["horizon_months"] + 1):  # 1, 2, 3 months ahead
        month = origin + pd.DateOffset(months=h)  # target month
        charges.loc[month] = run_rate  # assumed charges for the target month
        lagged = [charges.get(month - pd.DateOffset(months=k), 0.0) for k in range(len(curve))]  # cohorts paying in
        rows.append({"origin": origin, "month": month, "horizon": h,
                     "curve_forecast": float(np.dot(curve, lagged)), "baseline_forecast": baseline})
    return pd.DataFrame(rows)  # both methods side by side


def backtest(series: pd.DataFrame, tri: pd.DataFrame, cfg: dict) -> tuple[pd.DataFrame, pd.DataFrame]:
    last = series.index.max()  # final month with actuals
    origins = [last - pd.DateOffset(months=k) for k in range(cfg["backtest_origins"], 0, -1)]  # rolling origins
    runs = []  # forecasts from every origin, each using only what was known then
    for origin in origins:
        known = tri[tri.month <= origin]  # only cash already received at the origin
        runs.append(forecast_from(series, known, origin, cfg))  # forecast ahead from that point
    bt = pd.concat(runs, ignore_index=True)  # all backtest forecasts
    bt = bt[bt.month <= last].copy()  # keep months we can score
    bt["actual"] = bt.month.map(series.receipts)  # what really came in
    for m in ("curve", "baseline"):  # absolute percentage error per method
        bt[f"{m}_ape"] = (bt[f"{m}_forecast"] - bt.actual).abs() / bt.actual
    score = bt.groupby("horizon")[["curve_ape", "baseline_ape"]].mean().rename(
        columns={"curve_ape": "curve_mape", "baseline_ape": "baseline_mape"}).reset_index()  # MAPE by horizon
    return bt, score  # detail + summary


def final_forecast(series: pd.DataFrame, tri: pd.DataFrame, cfg: dict) -> tuple[pd.DataFrame, np.ndarray]:
    origin = series.index.max()  # last closed month
    return forecast_from(series, tri, origin, cfg), fit_curve(tri, series.charges, origin, cfg)  # forecast + curve
