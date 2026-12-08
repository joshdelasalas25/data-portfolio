# Medical billing data cleanup in Python

A pandas pipeline that turns messy billing exports into validated tables, plus a notebook that uses them to find where revenue is lost.

![Denials by reason](images/01_denials_by_reason.png)

| | |
|---|---|
| **Built with** | Python, pandas, matplotlib, pytest |
| **Data** | 6,150 claim rows and 5,819 payment lines, synthetic |
| **Output** | 5 clean tables (Parquet and CSV), a quarantine file per table, a run report |
| **Tests** | 11, including end-to-end runs against a planted answer key |

## The problem

A medical billing team gets a claims export from the practice system and payment files from six insurance payers. Before anyone can analyze them, the files have to be fixed:

- Dates arrive in three formats, so `03/04/2025` and `04-Mar-2025` sit in the same column.
- Amounts arrive as text, some with `$` and commas.
- One payer is spelled four different ways.
- Claim numbers typed by payers come back lowercase or padded with spaces.
- Some rows are exported twice, and some are broken (an impossible date, units written as `one`, a blank charge).

Cleaning this by hand in a spreadsheet takes hours every refresh and nobody can see what was changed.

## What I built

**A cleanup pipeline** (`src/billing_cleanup/`), run with one command:

1. Reads every file as text, so nothing is silently guessed or lost on load.
2. Cleans each column with small, tested functions: dates, money, IDs, payer names, emails, phones.
3. Maps payer spellings to one ID through a lookup file the billing team can edit.
4. Moves unusable rows to a quarantine file with the reason, so nothing disappears without a record.
5. Runs 9 validation checks. If a blocking check fails, no files are written and the last good output stays in place.
6. Writes typed Parquet for Power BI and CSV for everyone else, using atomic writes so a crash can't leave half a file.

**An analysis notebook** ([`notebooks/analysis.ipynb`](notebooks/analysis.ipynb)) that uses the clean tables to answer four questions about lost revenue.

## What the analysis found

- **About half of denials were preventable.** 419 claims were denied, worth $43,356. 220 of them ($22,701) were for missing information or late filing, which a check before submission would catch.
- **Denial rates double between payers.** Pioneer Care PPO (10.4%) and State Medicaid (10.0%) deny about twice as often as Medicare (4.8%).
- **State Medicaid takes about three times as long to pay as Medicare:** a median of 43 days versus 13.
- **290 claims were short-paid, $5,329 below contract in total.**
- **Collections ran 88% of what contracts say is owed** from January to November.

![Days to pay by payer](images/02_days_to_pay.png)

![Collected vs owed by month](images/03_collections_by_month.png)

## How the cleanup works

Before:

![Raw export](images/04a_raw_extract.png)

After:

![Clean claims](images/04b_clean_claims.png)

Of 6,150 raw claim rows, 120 were exact duplicates and 30 were quarantined, leaving 6,000 clean claims.

![Clean stats](images/05_clean_stats.png)

Every quarantined row keeps its reason and the value that broke it:

![Rejects](images/07_rejects.png)

The date parser tries each known format in a fixed order, so the same text always gives the same date and an impossible date comes back empty:

```python
def parse_dates(series: pd.Series, formats: list[str]) -> pd.Series:
    text = normalize_text(series)  # blanks become NA before parsing
    result = pd.Series(pd.NaT, index=series.index, dtype="datetime64[ns]")  # start all-missing
    for fmt in formats:  # order matters when formats overlap
        parsed = pd.to_datetime(text, format=fmt, errors="coerce")  # non-matches -> NaT
        result = result.fillna(parsed)  # only fill rows still missing
    return result  # NaT means "unparseable", caller decides whether to reject
```

Each table's rules read as a list, one rule per line, and each rule names its reason:

```python
df = rejects.take(df, df["payer_id"].isna(), "payer name not in payer_aliases.csv")
df = rejects.take(df, df["service_date"].isna(), "unparseable service_date")
df = rejects.take(df, df["units"].isna() | (df["units"] <= 0), "invalid units")
```

## Validation

![Validation checks](images/06_validation_checks.png)

The tests prove the gate works: one test corrupts 10% of the claim dates and checks that the run fails on the reject-rate rule and publishes nothing.

## Python skills shown

- pandas: typed parsing, vectorized cleaning, merges, groupby aggregation, period resampling
- A reusable cleaning library with unit tests for real edge cases
- Configuration in YAML with environment-variable overrides, so the same code runs locally, in CI or on a server
- Logging, exit codes and a JSON run report for scheduled runs
- pytest: unit tests plus end-to-end tests that compare results to a planted answer key
- matplotlib charts built for a reader, saved straight from the notebook
- Packaging with `pyproject.toml` and `uv`, linting with ruff, CI with GitHub Actions

## Run it

Needs Python 3.11+ and [uv](https://docs.astral.sh/uv/).

```bash
git clone <this repo>
cd billing-data-cleanup
uv sync --extra analysis
uv run billing-cleanup          # clean, validate, write data/clean/
uv run pytest                   # 11 tests
```

Open `notebooks/analysis.ipynb` to rerun the analysis. To make a fresh synthetic dataset: `uv run python scripts/generate_data.py data/raw --seed 7`.

To run on real extracts, copy `config/settings.yaml` to `config/settings.prod.yaml`, point the paths at the real files and run with `PIPELINE_CONFIG=config/settings.prod.yaml uv run billing-cleanup`.

## Project structure

```
data/raw/                 messy exports (synthetic, committed so you can see them)
reference/                payer spelling -> payer id lookup
config/settings.yaml      paths, date formats, thresholds
src/billing_cleanup/
  cleaning.py             reusable cleaning functions
  tables.py               one cleaner per table
  validate.py             checks that block a bad run
  pipeline.py             clean -> validate -> write
  cli.py                  command line entry point
notebooks/analysis.ipynb  revenue leakage analysis
tests/                    unit and end-to-end tests
images/                   charts and tables from a real run
```

## About the data

This project rebuilds data cleanup and reporting work I did in production for an insurance billing company that serves healthcare providers. That data can't be shared, so this version runs on synthetic data with the same structure and the same problems. Payer and clinic names are fictional, apart from Medicare and Medicaid. There is no patient information.

A companion project does the reconciliation side of this work in SQL: [billing-reconciliation](../../sql/billing-reconciliation).
