# Cash forecast and denial risk in Python

A pandas and scikit-learn pipeline that merges a month of overlapping daily billing exports into one ledger, forecasts the next three months of cash, and ranks claims still waiting on the payer by denial risk.

I built a daily export loader and revenue cycle reporting for an insurance billing company that serves healthcare providers. This version runs on synthetic data and fixes the original's deduplication key.

![Forecast vs actual cash](images/01_forecast_backtest.png)

## The problem

A billing company pulls a transaction export every day. Each pull repeats the last seven days of activity, because payments and adjustments get posted late, so every load has to decide which rows are new.

The old loader matched rows on eight columns, including `Balance1`, the charge's balance on the day of the pull. A charge that got paid between two pulls came back with a new balance, looked like a new row, and was counted twice.

Once the ledger is loaded, the team needs two forward-looking answers:

1. How much cash will come in over the next three months? Finance plans payroll around it.
2. Which claims waiting on the payer are likely to be denied? Fixing a missing authorization while the claim is pending costs a phone call. After a denial it costs an appeal, and some are never recovered.

**Terms used here.** *Receipt*: cash received. *Filing limit*: the number of days after service a payer accepts a claim. *MAPE*: mean absolute percentage error, the average miss as a share of actual cash. *AUC*: how well a score ranks denied claims above paid ones (0.5 is a coin flip, 1.0 is perfect). *Lift*: how many times more often the top-ranked group is denied than the average claim. *Odds ratio*: how much a factor multiplies the odds of a denial.

## The pipeline

1. **Loader.** Reads the base file and every daily drop, types each column, quarantines rows that can't be typed, and keeps one row per transaction on `Charge SID` + `Chg Activity Cnt`. When a transaction appears in several pulls, the newest copy wins.
2. **Cash forecast.** Measures the payment curve: the share of each month's charges collected in the same month, the next month and so on. The forecast applies that curve to charges already billed, plus a trailing average for months not billed yet. It's backtested against the average of the last three months of cash.
3. **Denial risk.** A logistic regression on what's known when the claim is billed: payer, location, procedure type, new or established patient, time of year, days to post the charge, and amount. It trains on older services and is tested on the next quarter. Charges posted after the payer's filing limit skip the model, since they are always denied.
4. **Validation gate.** Eight checks before anything is written. For every charge, the billing system's own balance must equal charges minus receipts minus adjustments in the merged ledger. A failed blocking check stops the run, writes only its report, and leaves the last good output in place.

## Findings

**The old key counted $43,475 of charges twice in one month.** It caught most of the 30,331 overlapping rows but let 36 through: charges whose balance changed between pulls. The two-column key keeps one row per transaction, and the merged ledger ties to the system's balance on all 31,588 charges.

![Load stats](images/06_load_stats.png)

**The payment curve forecasts cash within 4.7% one month ahead.**

| Months ahead | Payment curve | 3-month average |
|---|---:|---:|
| 1 | 4.7% | 7.4% |
| 2 | 6.0% | 6.3% |
| 3 | 5.2% | 7.0% |

Average error over 9 backtest months. Most cash arrives the month after a charge is billed: 18.4% of billed charges, against 8.0% in the same month. Only 38% of charges ever come back as cash, since charges are list prices and about half is written off under payer contracts. A big billing month shows up as cash a month later, which the curve expects and the average misses.

![Payment curve](images/02_payment_curve.png)

![Forecast accuracy](images/03_forecast_accuracy.png)

Next quarter: $550,918 in January 2026, $564,009 in February, $564,487 in March. Charges were steady in late 2025, so the baseline agrees closely ($556,307 a month). The two methods split when billing volume shifts.

**The riskiest 10% of claims are denied 2.2 times as often as average** (19.4% against 8.9%) in a quarter the model never saw. AUC is 0.62, which is modest. The top 10% holds 22% of the denials, so a biller checking it finds a denial in 1 of 5 claims instead of 1 of 11.

![Denial rate by risk decile](images/04_denial_risk_deciles.png)

| Driver | Odds of a denial | Likely cause |
|---|---:|---|
| New patient visit | 2.4x | Insurance captured for the first time |
| Meridian Advantage infusion | 2.0x | An authorization rule on infusion drugs |
| January or February service | 1.9x | Plans renew and the insurance on file is stale |

![Denial drivers](images/05_denial_drivers.png)

**The work list has 124 pending charges worth $181,105**, sorted by risk times amount, so a $37,200 drug line outranks a $40 lab test at the same risk. Ten of them ($44,045) were posted after the payer's filing limit. All 89 such charges in the history were denied, so these go to write-off review and back to the location that entered them late. The other 114 ($137,060) are the top 10% by model score.

## Checking the numbers

![Validation checks](images/07_validation_checks.png)

The tests run the whole pipeline on the sample data and compare it to an answer key written by the data generator: rows read, rejected and kept, and the rows the old key would have kept. Unit tests cover the parts that break silently: money parsing keeps the minus sign on voids, mixed date formats parse to the same day, the payment curve recovers a known pattern exactly, and a failed gate writes nothing.

```bash
uv run pytest -q
```

## Limitations

- The backtest covers 9 months. A longer history would give a firmer accuracy estimate.
- The forecast assumes the coming months bill at the trailing 3-month average. A known change, like a new provider or a closed location, has to be entered by hand.
- The risk model sees only what the billing export holds. Eligibility responses and authorization records would likely improve it.
- The patterns were planted in synthetic data, so these results show the method working. They aren't a measured result from real claims.

## The Python

The loader keeps the newest copy of each transaction and measures what the old key would have done:

```python
typed = typed.sort_values("pulled")  # oldest pull first
ledger = typed.drop_duplicates(subset=["charge_sid", "activity_cnt"], keep="last")  # newest copy wins
legacy_rows = len(typed.drop_duplicates(subset=legacy_cols))  # what the old key would have kept
```

The payment curve only uses cohorts old enough to have reached each lag by the forecast date, so a backtest never sees its own future:

```python
for k in range(cfg["max_lag_months"] + 1):  # lag 0 .. max
    last_cohort = origin - pd.DateOffset(months=k)  # cohorts old enough to have reached lag k by the origin
    cohorts = charges.loc[first:last_cohort]  # their charges
    paid = tri[(tri.lag == k) & tri.cohort.between(first, last_cohort)].receipts.sum()  # their lag-k cash
    curve.append(paid / cohorts.sum() if cohorts.sum() else 0.0)  # share of charges collected at lag k
```

The risk model splits by date, so it's tested on claims after its training data:

```python
train = scored[scored.service_date <= cfg["train_end"]]  # past
test = scored[(scored.service_date > cfg["train_end"]) & (scored.service_date <= cfg["test_end"])]  # next qtr
model = build_model().fit(train[FEATURES], train.denied)  # fit on the past only
```

Full code: [`load.py`](src/rcm_forecast/load.py), [`forecast.py`](src/rcm_forecast/forecast.py), [`risk.py`](src/rcm_forecast/risk.py). The analysis step by step: [`notebooks/analysis.ipynb`](notebooks/analysis.ipynb)

## Tools

| | |
|---|---|
| **Built with** | Python: pandas, NumPy, scikit-learn, pytest |
| **Data** | A base export plus 31 daily drops, 139,459 rows, medical billing ledger for three practices, 2024 to 2025, synthetic |
| **Output** | Clean ledger (Parquet), 3-month cash forecast, denial work list, run report (CSV and JSON) |
| **Runs in** | a few seconds |

- pandas: typed parsing of messy text, multi-file incremental loads, dedupe on a business key, cohort triangles, control totals
- Forecasting: a payment-lag model, rolling-origin backtests, MAPE against a baseline
- scikit-learn: `Pipeline` with `ColumnTransformer`, one-hot encoding, logistic regression, AUC, lift by decile, odds ratios
- Time-based train and test split to avoid leakage
- YAML config with environment-variable overrides, a CLI with exit codes, atomic file writes, a JSON run report, a validation gate, quarantine for bad rows
- pytest against a planted answer key, ruff, CI on GitHub Actions

## Run it

Needs [uv](https://docs.astral.sh/uv/).

```bash
git clone <this repo>
cd data-portfolio/python/revenue-cycle-forecast
uv sync
uv run rcm-forecast
```

Outputs land in `data/output/`. Settings (dates, forecast window, work list size, thresholds) are in [`config/settings.yaml`](config/settings.yaml). To run on real exports, point `PIPELINE_RAW_DIR` at a folder with the same files.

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
├── notebooks/analysis.ipynb
├── tests/                      # pytest, answer key
└── images/
```

## About the data

Practices, providers, payers, patients and amounts are invented. The column names, the one-row-per-charge-activity grain, the daily pull pattern and the CARC denial codes follow a real billing system export. The denial patterns and payment timing were planted.

## Same data in SQL and Power BI

The [revenue cycle SQL project](../../sql/revenue-cycle) builds monthly reporting from the same ledger, and the [revenue cycle dashboard](../../powerbi/revenue-cycle) shows it in Power BI.
