# Cash forecast and denial risk in Python

Merges a month of overlapping daily billing exports into one clean ledger, forecasts the next three months of cash collections, and ranks claims still waiting on the payer by denial risk, so the billing team can check the riskiest ones first.

Based on a daily export loader and revenue cycle reporting I built for an insurance billing company that serves healthcare providers, rebuilt here on synthetic data with a fix to the original's deduplication key.

![Forecast vs actual cash](images/01_forecast_backtest.png)

## The problem

A billing company pulls a transaction export from the billing system every day. Each pull repeats the last seven days of activity, because payments and adjustments get posted late. Loading the files means deciding which rows are new and which were already loaded.

The script the team used before matched rows on eight columns, one of which was `Balance1`, the charge's balance on the day of the pull. A charge that received a payment between two pulls came back with a new balance, looked like a new row, and was counted twice.

With the ledger loaded, the team needs two answers that look forward instead of back:

1. **How much cash will come in over the next three months?** Finance plans payroll and payments around it.
2. **Which claims waiting on the payer are likely to be denied?** A missing authorization or a stale insurance card found while the claim is still pending costs a phone call and a corrected claim. Found after the denial, it costs an appeal, and some are never recovered.

**Terms used here.** *Charge*: a billed service line, at the practice's list price. *Receipt*: cash received. *Denial*: the payer refuses to pay a claim, with a reason code. *Filing limit*: the number of days after service a payer accepts a claim. *MAPE*: mean absolute percentage error, the average miss as a share of actual cash. *AUC*: how well a score ranks denied claims above paid ones, where 0.5 is a coin flip and 1.0 is perfect. *Lift*: how many times more often the top-ranked group is denied than the average claim. *Odds ratio*: how much a factor multiplies the odds of a denial.

## The pipeline

1. **Incremental loader.** Reads the base file and every daily drop, types each column, quarantines rows that can't be typed, and keeps one row per transaction on the key that identifies it: `Charge SID` + `Chg Activity Cnt`. When a transaction appears in several pulls, the newest copy wins, so balances are current.
2. **Cash forecast.** Measures the payment curve from the ledger: the share of each month's charges collected in the same month, the next month and so on. The forecast applies that curve to charges already billed, plus a trailing average for months not billed yet. It is backtested against a simple baseline (the average of the last three months of cash).
3. **Denial risk.** A logistic regression on facts known when the claim is billed: payer, location, procedure type, new or established patient, time of year, days to post the charge and amount. It trains on older services and is measured on the next quarter, the way it would be used. Charges posted after the payer's filing limit skip the model: a rule flags them, because they are always denied.
4. **Validation gate.** Eight checks run before anything is written. The most important is a control total: for every charge, the billing system's own balance (`Balance1`) must equal charges minus receipts minus adjustments in the merged ledger. If a blocking check fails, the run stops, writes only its report, and leaves the last good output in place.

## Findings

**The old eight-column key counted $43,475 of charges twice in one month.** It caught most of the 30,331 overlapping rows, but let 36 through: charges whose balance changed between two pulls, so the second copy looked new. The two-column key keeps exactly one row per transaction, and the merged ledger ties to the system's balance on all 31,588 charges.

![Load stats](images/06_load_stats.png)

**The payment curve forecasts cash within 4.7% one month ahead, against 7.4% for the 3-month average.** The gain is clear one and three months ahead (5.2% against 7.0%) and small two months ahead (6.0% against 6.3%), over 9 backtest months. Most cash arrives the month after a charge is billed: 18.4% of billed charges, against 8.0% in the same month. Charges are list prices. About half of every charge is written off under payer contracts, and some is denied or still unpaid, which is why only 38% of charges come back as cash. A big billing month shows up as cash a month later, which the curve sees coming and the simple average misses.

![Payment curve](images/02_payment_curve.png)

![Forecast accuracy](images/03_forecast_accuracy.png)

Forecast for the next quarter: $550,918 in January 2026, $564,009 in February, $564,487 in March. Charges were steady in late 2025, so the two methods agree closely this time (the baseline says $556,307 a month). They part ways when billing volume shifts.

**The riskiest 10% of claims are denied 2.2 times as often as average** (19.4% against 8.9%) in a quarter the model never saw. AUC is 0.62: modest. It catches 22% of the denials in the top 10% of claims, so it sorts a work queue and leaves most denials to the usual follow-up. A biller checking the top 10% finds a denial in 1 of 5 claims instead of 1 of 11.

![Denial rate by risk decile](images/04_denial_risk_deciles.png)

The strongest drivers:
- **New patient visits** have 2.4x the odds of a denial, consistent with insurance being captured for the first time.
- **Meridian Advantage infusions** have 2.0x the odds, consistent with an authorization rule on infusion drugs.
- **January and February services** have 1.9x the odds, consistent with plans renewing and stale insurance on file.

![Denial drivers](images/05_denial_drivers.png)

**The work list for claims waiting on the payer has 124 charges worth $181,105, sorted by dollars at risk** (risk times amount, so a $37,200 drug line outranks a $40 lab test at the same risk). Ten of them ($44,045) were posted after the payer's filing limit. All 89 such charges in the history were denied, so these go to write-off review, and the late charge entry behind them goes back to the location that caused it. The other 114 ($137,060) are the top 10% by model score.

## Checking the numbers

![Validation checks](images/07_validation_checks.png)

The tests run the whole pipeline on the sample data and compare it to an answer key written by the data generator: the exact number of rows read, rejected and kept, and the number of rows the old key would have kept. Unit tests cover the parts that break silently: money parsing keeps the minus sign on voids, mixed date formats parse to the same day, the payment curve recovers a known pattern exactly, and a failed gate writes nothing.

```bash
uv run pytest -q
```

## Limitations

- The backtest covers 9 months; a longer history would give a firmer accuracy estimate.
- The forecast assumes the next months bill at the trailing 3-month average. A known change (a new provider, a closed location) should be entered by hand.
- The risk model sees only what the billing export holds. Eligibility responses and authorization records would likely raise its accuracy.
- The data is synthetic, and its patterns were planted, so the model's results show the method working. They are not a measured result from real claims.

## The Python

The load keeps the newest copy of each transaction and measures what the old key would have done:

```python
typed = typed.sort_values("pulled")  # oldest pull first
ledger = typed.drop_duplicates(subset=["charge_sid", "activity_cnt"], keep="last")  # newest copy wins
legacy_rows = len(typed.drop_duplicates(subset=legacy_cols))  # what the old key would have kept
```

The payment curve is measured from cohorts old enough to have reached each lag by the forecast date, so a backtest never sees cash from its own future:

```python
for k in range(cfg["max_lag_months"] + 1):  # lag 0 .. max
    last_cohort = origin - pd.DateOffset(months=k)  # cohorts old enough to have reached lag k by the origin
    cohorts = charges.loc[first:last_cohort]  # their charges
    paid = tri[(tri.lag == k) & tri.cohort.between(first, last_cohort)].receipts.sum()  # their lag-k cash
    curve.append(paid / cohorts.sum() if cohorts.sum() else 0.0)  # share of charges collected at lag k
```

The risk model splits by date, so it is tested on claims from after its training data:

```python
train = scored[scored.service_date <= cfg["train_end"]]  # past
test = scored[(scored.service_date > cfg["train_end"]) & (scored.service_date <= cfg["test_end"])]  # next qtr
model = build_model().fit(train[FEATURES], train.denied)  # fit on the past only
```

Full code: [`load.py`](src/rcm_forecast/load.py), [`forecast.py`](src/rcm_forecast/forecast.py), [`risk.py`](src/rcm_forecast/risk.py). The analysis step by step, with outputs: [`notebooks/analysis.ipynb`](notebooks/analysis.ipynb)

## Tools

| | |
|---|---|
| **Built with** | Python: pandas, NumPy, scikit-learn, pytest |
| **Data** | a base export plus 31 daily drops, 139,459 rows, synthetic medical billing ledger for three practices, 2024 to 2025 |
| **Output** | clean ledger (Parquet), 3-month cash forecast, denial work list, run report (CSV and JSON) |
| **Runs in** | a few seconds, one command |

- pandas: typed parsing of messy text, multi-file incremental loads, dedupe on a business key, cohort triangles, control totals
- Forecasting: a payment-lag (cohort) model, rolling-origin backtests, MAPE against a baseline
- scikit-learn: `Pipeline` with `ColumnTransformer`, one-hot encoding, logistic regression, AUC, lift by decile, odds ratios
- Leakage control: time-based train and test split, backtests that only see past data
- Production habits: YAML config with environment-variable overrides, a CLI with exit codes, atomic file writes, a JSON run report, a validation gate, quarantine for bad rows
- Testing with pytest against a planted answer key; linting with ruff; CI on GitHub Actions

## Run it

Needs [uv](https://docs.astral.sh/uv/).

```bash
git clone <this repo>
cd data-portfolio/python/revenue-cycle-forecast
uv sync
uv run rcm-forecast
```

Outputs land in `data/output/`. Settings (dates, forecast window, work list size, thresholds) live in [`config/settings.yaml`](config/settings.yaml). To run on real exports, point `PIPELINE_RAW_DIR` at a folder with the same files.

## Files

```
revenue-cycle-forecast/
├── config/settings.yaml        # dates, keys, model settings, thresholds
├── data/raw/                   # base export, drops/ (one file per day), masters, denials
├── src/rcm_forecast/
│   ├── load.py                 # incremental load, typing, quarantine
│   ├── forecast.py             # payment curve, backtest, forecast
│   ├── risk.py                 # denial risk model, drivers, work list
│   ├── validate.py             # checks and the gate
│   ├── pipeline.py             # load -> forecast -> score -> validate -> write
│   └── cli.py                  # `rcm-forecast`
├── notebooks/analysis.ipynb    # the analysis step by step, executed
├── tests/                      # pytest, answer key
└── images/                     # charts from a real run
```

## About the data

The data is synthetic, generated to match the structure of a real billing system export: the column names, the one-row-per-charge-activity grain, the daily pull pattern and the CARC denial codes are the ones used in production revenue cycle work. Practices, providers, payers, patients and every amount are invented. The denial patterns and the payment timing were planted so the models have something real to find.

## Same data in SQL and Power BI

The [revenue cycle SQL project](../../sql/revenue-cycle) builds monthly reporting from the same ledger, and the [revenue cycle executive dashboard](../../powerbi/revenue-cycle) shows it in Power BI.
