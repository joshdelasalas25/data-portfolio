# Medical billing reconciliation in SQL

Matches every insurance claim to the payments received and the contract rate, then flags what was denied, short-paid, paid twice or never paid, and how long each dollar has been outstanding.

![Where 6,000 claims landed](images/01_reconciliation_summary.png)

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | 6,150 claim rows and 5,819 payment lines, synthetic |
| **Output** | 7 reporting tables, ready for Power BI |
| **Runs in** | a few seconds, one command |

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
2. **Clean.** Reusable SQL functions parse dates, money and IDs. Payer names map to one ID through a lookup table. Exact duplicate rows are removed. Rows that can't be used go to a quarantine table with the reason and the original row.
3. **Reconcile.** Each claim is priced against the payer's contract rate, matched to its payments and given one status: paid as expected, denied, underpaid, overpaid, duplicate payment or unpaid.
4. **Check.** Eight data checks run on every build. If a blocking check fails, the run stops and Power BI keeps reading the last good tables.
5. **Publish.** Tables are built in a `build` schema and, once the checks pass, moved into `marts` in one transaction. Power BI reads `marts`: a star schema of facts and dimensions.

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
-- Style 23 = yyyy-mm-dd, 101 = mm/dd/yyyy, 106 = dd mon yyyy.
CREATE FUNCTION dbo.parse_date (@s nvarchar(4000))
RETURNS date WITH SCHEMABINDING AS
BEGIN
    RETURN COALESCE(
        TRY_CONVERT(date, dbo.clean_text(@s), 23),
        TRY_CONVERT(date, dbo.clean_text(@s), 101),
        TRY_CONVERT(date, REPLACE(dbo.clean_text(@s), '-', ' '), 106)
    );
END;
```

## How the reconciliation works

Payments are rolled up per claim first, then joined to the claim and its contract rate. The status logic checks for duplicates before comparing amounts, because a claim paid twice has an inflated total on purpose:

```sql
CASE
    WHEN j.remit_count = 0                                                  THEN 'Unpaid'
    WHEN j.positive_payments > 1                                            THEN 'Duplicate payment'
    WHEN j.paid_amount = 0 AND j.expected_payer_paid > cfg.variance_tolerance THEN 'Denied'
    WHEN j.paid_amount < j.expected_payer_paid - cfg.variance_tolerance     THEN 'Underpaid'
    WHEN j.paid_amount > j.expected_payer_paid + cfg.variance_tolerance     THEN 'Overpaid'
    ELSE 'Paid as expected'
END AS reconciliation_status
```

Full logic: [`sql/02_marts/02_fct_claim_reconciliation.sql`](sql/02_marts/02_fct_claim_reconciliation.sql)

## Data checks

![Data checks](images/05_data_checks.png)

The most important one is the tie-out: every dollar received has to land either on a claim or on the unmatched list, to the cent. If the gate finds a failed blocking check, `THROW` stops the script before anything is published:

```sql
DECLARE @failed nvarchar(2000) =
    (SELECT STRING_AGG(check_name, ', ') FROM ops.check_results WHERE severity = 'error' AND failing_rows > 0);

IF @failed IS NOT NULL
BEGIN
    DECLARE @msg nvarchar(2048) = CONCAT('Blocking data checks failed: ', @failed);
    THROW 50001, @msg, 1;
END;
```

Publishing then swaps the new tables into `marts` inside one transaction, so a report never sees half of one run and half of another.

## SQL skills shown

- CTEs and multi-step transformations
- Joins: left joins for matching, `NOT EXISTS` for the unmatched list, date-effective joins to the fee schedule
- Window functions: `COUNT(*) OVER (PARTITION BY ...)` to find reused IDs, `ROW_NUMBER()` to pick the first payment, `RANK()` for the scorecard, `LAG()` for month-over-month change, `PERCENTILE_CONT` for medians
- Conditional aggregation with `COUNT(CASE WHEN ...)`
- Reusable scalar functions for cleaning, `TRY_CAST` and `TRY_CONVERT` with date styles for safe typing
- `BULK INSERT` for loading CSV files, `FOR JSON` to keep each rejected row whole
- Parameterized runs from a config table
- Data quality checks with a blocking `THROW` gate, a run log and a quarantine table
- Transactional publish with `ALTER SCHEMA ... TRANSFER`
- Star schema output: `fct_claim_reconciliation`, `dim_payer`, `dim_provider`, `dim_date`

## Run it

Needs [Docker](https://docs.docker.com/get-docker/). SQL Server runs in a container; nothing else to install.

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh billing-reconciliation
```

The tables land in the `billing_reconciliation` database. Connect with SSMS, Azure Data Studio or Power BI at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)) and query:

```sql
SELECT * FROM marts.payer_scorecard ORDER BY denial_rank;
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
  04_publish/                move checked tables into marts in one transaction
run_all.sql                  runs everything in order
images/                      results from a real run of this repo
```

## Power BI

Connect Power BI to SQL Server (`localhost,1433`, database `billing_reconciliation`) and import the `marts` tables. Relationships: `fct_claim_reconciliation` to `dim_payer` (payer_id), `dim_provider` (provider_id) and `dim_date` (service_date to date). Mark `dim_date` as the date table.

## About the data

This project rebuilds reconciliation work I did in production for an insurance billing company that serves healthcare providers. That data can't be shared, so this version runs on synthetic data with the same structure and the same kinds of problems. Payer and clinic names are fictional, apart from Medicare and Medicaid. There is no patient information.
