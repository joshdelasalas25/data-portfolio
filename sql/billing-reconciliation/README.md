# Medical billing reconciliation in SQL

Matches every insurance claim to the payments received and the contract rate, then flags what was denied, short-paid, paid twice or never paid, and how long each dollar has been outstanding.

![Where 6,000 claims landed](images/01_reconciliation_summary.png)

| | |
|---|---|
| **Built with** | SQL (DuckDB) |
| **Data** | 6,150 claim rows and 5,819 payment lines, synthetic |
| **Output** | 7 reporting tables, ready for Power BI |
| **Runs in** | under 1 second, one command |

## The problem

A billing team sends claims to six insurance payers and gets payment files back. The claims export and the payment files come from different systems and don't line up cleanly:

- Dates arrive in three formats (`2025-03-04`, `03/04/2025`, `04-Mar-2025`).
- Amounts arrive as text, some with `$` and commas.
- The same payer is spelled several ways (`PIONEER CARE P.P.O.`, `Pioneer Care`).
- Payers type claim numbers by hand, so some come back lowercase or padded with spaces.
- Some rows are exported twice. Some are broken.

The team needs to know which claims were paid correctly, which were not, and how much money is still owed.

## What I built

A SQL pipeline that loads the raw files, cleans them, reconciles them and checks its own work before publishing anything.

1. **Load.** Every file lands as text, so a bad value can't crash the load.
2. **Clean.** Reusable SQL functions (macros) parse dates, money and IDs. Payer names map to one ID through a lookup table. Exact duplicate rows are removed. Rows that can't be used go to a quarantine table with the reason and the original row.
3. **Reconcile.** Each claim is priced against the payer's contract rate, matched to its payments and given one status: paid as expected, denied, underpaid, overpaid, duplicate payment or unpaid.
4. **Check.** Eight data checks run on every build. If a blocking check fails, the run stops and the last good output stays in place.
5. **Export.** Star-schema tables (facts and dimensions) go out as Parquet for Power BI.

## What it found

| Finding | Claims | Amount |
|---|---:|---:|
| Denied by the payer | 419 | $43,356 still owed |
| Unpaid | 276 | $29,376 still owed |
| Underpaid against the contract | 290 | $5,329 still owed |
| Paid twice | 63 | $7,236 to refund |
| Overpaid | 61 | $873 to refund |
| Payments that match no claim | 24 payments | $1,740 to match by hand |

$78,061 is still owed in total, and 72% of it is more than 120 days old.

![Money still owed by payer and age](images/03_ar_aging.png)

Pioneer Care PPO and State Medicaid deny about 1 in 10 claims, roughly double Medicare's rate.

![Payer scorecard](images/02_payer_scorecard.png)

## How the cleaning works

Before, as exported:

![Raw claims export](images/04a_raw_extract.png)

After staging:

![Staged claims](images/04b_staged_claims.png)

Of 6,150 raw claim rows, 120 were exact duplicates and 30 were quarantined, leaving 6,000 clean claims. Every quarantined row keeps its reason and its original values:

![Quarantined rows](images/06b_rejects.png)

The date parser tries each known format in a fixed order, so `03/04/2025` always means March 4 and an impossible date like `2025-13-45` is caught:

```sql
CREATE OR REPLACE MACRO parse_date(s) AS
    coalesce(
        try_strptime(clean_text(s), '%Y-%m-%d'),
        try_strptime(clean_text(s), '%m/%d/%Y'),
        try_strptime(clean_text(s), '%d-%b-%Y')
    )::DATE;
```

## How the reconciliation works

Payments are rolled up per claim first, then joined to the claim and its contract rate. The status logic checks for duplicates before comparing amounts, because a claim paid twice has an inflated total on purpose:

```sql
CASE
    WHEN remit_count = 0                                                       THEN 'Unpaid'
    WHEN positive_payments > 1                                                 THEN 'Duplicate payment'
    WHEN paid_amount = 0 AND expected_payer_paid > getvariable('variance_tolerance') THEN 'Denied'
    WHEN paid_amount < expected_payer_paid - getvariable('variance_tolerance') THEN 'Underpaid'
    WHEN paid_amount > expected_payer_paid + getvariable('variance_tolerance') THEN 'Overpaid'
    ELSE 'Paid as expected'
END AS reconciliation_status
```

Full logic: [`sql/02_marts/02_fct_claim_reconciliation.sql`](sql/02_marts/02_fct_claim_reconciliation.sql)

## Data checks

![Data checks](images/05_data_checks.png)

The most important one is the tie-out: every dollar received has to land either on a claim or on the unmatched list, to the cent. If the gate finds a failed blocking check, `error()` stops the script before export:

```sql
SELECT CASE
    WHEN count(*) > 0 THEN error('Blocking data checks failed: ' || string_agg(check_name, ', '))
    ELSE 'all blocking checks passed'
END
FROM ops.check_results
WHERE severity = 'error' AND failing_rows > 0;
```

## SQL skills shown

- CTEs and multi-step transformations
- Joins: left joins for matching, `NOT EXISTS` for the unmatched list, date-effective joins to the fee schedule
- Window functions: `count(*) OVER (PARTITION BY ...)` to find reused IDs, `RANK()` for the scorecard, `LAG()` for month-over-month change
- Conditional aggregation with `FILTER (WHERE ...)` and `CASE`
- Reusable macros for cleaning, `try_cast` and `try_strptime` for safe typing
- Parameterized runs with `SET VARIABLE` / `getvariable()`
- Data quality checks with a blocking gate, a run log and a quarantine table
- Star schema output: `fct_claim_reconciliation`, `dim_payer`, `dim_provider`, `dim_date`

## Run it

Needs the [DuckDB CLI](https://duckdb.org/docs/installation/) (`brew install duckdb` on Mac).

```bash
git clone <this repo>
cd billing-reconciliation
duckdb warehouse.duckdb -c ".read run_all.sql"
```

Results land in `output/`. To explore the tables:

```bash
duckdb warehouse.duckdb -c "SELECT * FROM marts.payer_scorecard ORDER BY denial_rank"
```

Run settings (reporting date, tolerance, reject threshold) live in [`sql/00_config.sql`](sql/00_config.sql).

## Project structure

```
data/                        raw extracts (synthetic)
sql/
  00_config.sql              run parameters and run log
  01_staging/                load as text, clean, quarantine
  02_marts/                  dimensions, claim fact, aging, unmatched list, scorecard
  03_checks/                 data checks and the blocking gate
  04_export/                 Parquet and CSV for Power BI
run_all.sql                  runs everything in order
images/                      results from a real run of this repo
```

## Power BI

Point Power BI at `output/`. Relationships: `fct_claim_reconciliation` to `dim_payer` (payer_id), `dim_provider` (provider_id) and `dim_date` (service_date to date). Mark `dim_date` as the date table.

## About the data

This project rebuilds reconciliation work I did in production for an insurance billing company that serves healthcare providers. That data can't be shared, so this version runs on synthetic data with the same structure and the same kinds of problems. Payer and clinic names are fictional, apart from Medicare and Medicaid. There is no patient information.
