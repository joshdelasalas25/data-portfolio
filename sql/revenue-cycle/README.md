# Revenue cycle reporting in SQL

Turns a medical billing system's raw transaction export into the reporting tables behind a revenue cycle dashboard: charges, cash, A/R aging, denials and contract underpayments for three physician practices. Every number ties back to the billing system's own month-end report before anything is published.

Based on revenue cycle reporting I built for an insurance billing company that serves healthcare providers, rebuilt here on synthetic data with the same export layout.

![Revenue cycle scorecard](images/01_practice_scorecard.png)

## The problem

A billing company runs the revenue cycle for three practices: an orthopedic group, an internal medicine group and a rheumatology group with an infusion suite. Everything comes out of the billing system as flat exports:

- A transaction ledger (the "waterfall"): one row per charge, payment or adjustment, keyed by `Charge SID` and `Chg Activity Cnt`.
- A denial export with the payer's reason code on each denied line.
- The system's month-end A/R report, split by insurance and patient and by age.

The exports have the usual problems. Dates come in two formats. Adjustments arrive as text like `$1,234.56`. Procedure codes have modifiers glued on (`99213` + `25` = `9921325`). Plan codes are sometimes lowercase with spaces. Some rows are exported twice, some have no `Charge SID`, and voided charges come through as negative amounts that a careless parser turns positive.

Practice managers need the same answers every month: how fast charges get entered, how much cash came in, how old the A/R is, why claims get denied, and whether payers pay what the contract says.

**Terms used here.** *Charge*: a billed service line, at the practice's list price. *A/R* (accounts receivable): money billed and not yet collected, owed by insurers or patients. *Days in A/R*: open A/R divided by average daily charges; lower means faster cash. *Contractual adjustment*: the part of a charge a payer's contract says it won't pay. *Net collection rate*: cash collected divided by what was collectible (charges minus contractual adjustments). *Denial*: a payer refuses a claim and gives a reason code (CARC, such as CO-197 for missing authorization). *Filing limit*: the days after service a payer accepts a claim; after it, the charge is lost. *Waterfall*: the billing system's ledger export, one row per charge, payment or adjustment.

## The pipeline

A SQL pipeline that loads the exports, cleans them, models them into a star schema and checks its own work before publishing.

1. **Load.** `BULK INSERT` lands every file as text, with the source's own column names, so a bad value can't crash the load.
2. **Clean.** Reusable SQL functions parse dates, money and codes. Exact duplicates are removed. Unusable rows go to `ops.rejects` with the reason and the original row.
3. **Model.** Six fact and dimension builds:
   - `fct_transactions`: the ledger, typed, with adjustment categories from the GL table and charge lag buckets.
   - `fct_charges`: one row per charge with payments, adjustments by type, balance split insurance vs patient, contract allowed amount, expected payment and the variance.
   - `fct_ar_snapshot`: open balance per charge at every month-end for 13 months, aged from the date of service.
   - `fct_denials`: each denial with its outcome (paid on appeal, written off, still open) and days left before the payer's filing limit.
   - `kpi_monthly`: one row per practice per month with days in A/R, net collection rate, denial rate and A/R over 90 days.
   - Dimensions for date, payer, provider, location, procedure and adjustment type.
4. **Check.** Eleven data checks run on every build. If a blocking check fails, `THROW` stops the run and Power BI keeps reading the last good tables.
5. **Publish.** Tables build in a `build` schema and move into `marts` in one transaction.

## Findings

The [revenue cycle executive dashboard](../../powerbi/revenue-cycle) reports the monthly picture from these tables: collection rates, A/R aging and which practice needs help first. The findings here come from the data work behind it and from detail a monthly dashboard leaves out.

**The rebuilt A/R ties to the billing system within $1.** For every practice, responsible party and age bucket, the A/R rebuilt from the ledger matches the system's own month-end report. Getting there meant removing 1,640 duplicate rows, holding back 220 unusable ones, and fixing a parser that had turned 304 voided charges into new charges. The tie-out check caught that bug on the first run.

**Two locations enter charges three times slower than the rest.** Riverbend North Clinic averages 17.5 days from service to charge entry and Cedar Valley Infusion Suite 14.1 days. Every other location averages under 7. Half of Riverbend North's charges take more than 10 days. Every late day pushes the cash out a day and eats into the payer's filing window.

![Charge lag by location](images/02_charge_lag.png)

**$2.76M was denied over two years, and $741K of it was written off.** Eligibility and authorization denials are the two largest groups at $1.64M together. Timely filing denials are small in count but 94% of those dollars were lost, because once the filing limit passes there is nothing to appeal. Another 470 open denials worth $515K are already past their payer's filing limit, and 52 more worth $73K will be within 30 days.

![Denials by reason](images/04_denials.png)

**One payer underpays drugs.** Keystone Mutual paid 125 drug lines a total of $62,031 below the contract rate. The variance comes from comparing each payment to the fee schedule, so the finding is specific enough to appeal line by line.

![Underpayments](images/05_underpayments.png)

**Harbor Health Insurance is the slowest payer**, at 54 days on average from charge entry to first payment against 18 for Medicare.

### What fixing it is worth

- **Charge lag:** bringing Riverbend North and the infusion suite to the 4.7-day average of the other locations would bill about $200K of charges 9 to 12 days sooner, roughly $74K of cash pulled forward once, and fewer timely filing write-offs after that.
- **Denials:** $737K of denied charges are still open. At the 37 cents of cash the practices collect per dollar of charges, working them is worth about $270K, most of it in eligibility and authorization denials that a corrected claim fixes.
- **Underpayments:** the $62,031 Keystone Mutual short-paid on drug lines is recoverable line by line with the contract rate attached.

## Checking the numbers

![Data checks](images/06_data_checks.png)

The most important check is the tie-out: the A/R rebuilt from the ledger has to match the billing system's month-end report for every practice, responsible party and age bucket, within $1. If it doesn't, the dashboard would disagree with the system the billing team trusts, so the run stops:

```sql
DECLARE @failed nvarchar(2000) =
    (SELECT STRING_AGG(check_name, ', ') FROM ops.check_results WHERE severity = 'error' AND failing_rows > 0);

IF @failed IS NOT NULL
BEGIN
    DECLARE @msg nvarchar(2048) = CONCAT('Blocking data checks failed: ', @failed);
    THROW 50001, @msg, 1;
END;
```

The two warnings are work lists: credit balances to refund, and open denials close to the filing limit.

## Limitations

- A/R is aged from the date of service, as the billing team reported it. Aging from the bill date would show younger balances.
- Net collection rate is period-matched: cash collected in a month against that month's charges. Over a single month it swings with payment timing, so the scorecard uses the full year.
- The month-end A/R report the pipeline ties to comes from the same synthetic generator as the ledger. On real data, the tie-out is the check that matters most.
- The fee schedule is effective-dated, but here each plan has one rate per code for the whole two years. Real contracts change every year and carry carve-outs.

## The SQL

### Cleaning the exports

Before, as exported:

![Raw export](images/07a_raw_export.png)

After staging:

![Staged transactions](images/07b_staged.png)

Of 110,963 raw ledger rows, 1,640 were exact duplicates and 220 were held back, leaving 109,103 clean transactions:

![What staging did](images/08_clean_stats.png)

![Rows held back](images/09_rejects.png)

The money parser keeps the sign on voids and reversals. An earlier version stripped the `-` with the other symbols, which turned every voided charge (304 in this data) into a new charge. The A/R tie-out check caught it on the first run:

```sql
-- '$1,234.50' -> 1234.50, '(12.50)' and '-12.50' -> -12.50 (voids and reversals), junk -> NULL
CREATE FUNCTION dbo.parse_money (@s nvarchar(4000))
RETURNS decimal(12, 2) WITH SCHEMABINDING AS
BEGIN
    RETURN CASE WHEN dbo.clean_text(@s) LIKE '(%)' OR dbo.clean_text(@s) LIKE '-%' THEN -1 ELSE 1 END
         * TRY_CAST(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(dbo.clean_text(@s),
               '$', ''), ',', ''), '(', ''), ')', ''), '-', '') AS decimal(12, 2));
END;
```

### Rebuilding A/R history

The billing system only keeps today's A/R. To show aging trends, the pipeline rebuilds the open balance of every charge at every month-end from the ledger: each month-end joins to every transaction posted on or before it.

```sql
WITH month_ends AS (
    SELECT DISTINCT month_end FROM build.dim_date CROSS JOIN ops.run_config AS cfg
    WHERE month_end BETWEEN cfg.snapshot_start AND cfg.as_of_date
),
as_of_month AS (
    SELECT m.month_end, t.charge_sid,
           SUM(t.charge_amount) AS net_charge,
           SUM(CASE WHEN t.resp_party = 'Insurance' THEN t.receipt_amount + t.adjustment_amount ELSE 0 END) AS ins_cleared,
           SUM(CASE WHEN t.resp_party = 'Guarantor' THEN t.receipt_amount + t.adjustment_amount ELSE 0 END) AS guar_cleared
    FROM month_ends AS m
    JOIN build.fct_transactions AS t ON t.post_date <= m.month_end
    GROUP BY m.month_end, t.charge_sid
)
```

Days in A/R uses a window over the trailing three months of charges per practice:

```sql
a.ending_ar / NULLIF(SUM(f.charges) OVER (PARTITION BY m.practice_code ORDER BY m.month_start
                     ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
             / DATEDIFF(day, DATEADD(month, -3, m.month_end), m.month_end), 0) AS days_in_ar
```

Full logic: [`sql/02_marts/04_fct_ar_snapshot.sql`](sql/02_marts/04_fct_ar_snapshot.sql), [`sql/02_marts/06_kpi_monthly.sql`](sql/02_marts/06_kpi_monthly.sql)

## Tools

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | 110,963 ledger rows, 2,866 denial lines and a month-end A/R report, synthetic, two years (2024 to 2025) |
| **Output** | 11 star-schema tables, ready for Power BI |
| **Runs in** | about a minute, one command |

- Star schema design: 5 fact tables and 6 dimensions at stated grains
- CTEs and multi-step transformations
- Window functions: `SUM() OVER (... ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)` for trailing averages, `ROW_NUMBER()` and `COUNT(*) OVER (PARTITION BY ...)` for reused IDs, `PERCENTILE_CONT` for median charge lag
- `CROSS APPLY` for derived columns and to unpivot the A/R report, `FULL JOIN` for the tie-out, `NOT EXISTS` for orphan rows
- `GENERATE_SERIES` for the date dimension
- Reusable scalar functions for cleaning, `TRY_CAST` and `TRY_CONVERT` for safe typing
- `BULK INSERT` for loading CSV files, `FOR JSON` to keep each rejected row whole
- Parameterized runs from a config table (reporting date, tolerances, KPI targets)
- Data quality checks with a blocking `THROW` gate and a quarantine table
- Transactional publish with `ALTER SCHEMA ... TRANSFER`

## Run it

Needs [Docker](https://docs.docker.com/get-docker/). SQL Server runs in a container; nothing else to install.

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh revenue-cycle
```

The tables land in the `revenue_cycle` database. Connect with SSMS, Azure Data Studio or Power BI at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)) and query:

```sql
SELECT * FROM marts.kpi_monthly WHERE month_end = '2025-12-31';
```

Run settings (reporting date, tolerances, the 6% A/R target, the filing-risk window) live in [`sql/00_config.sql`](sql/00_config.sql). To run on a real export, replace the files in `data/` with files that have the same columns.

## Files

```
revenue-cycle/
├── data/                       # the exports, as the billing system writes them
├── run_all.sql                 # runs every step in order
└── sql/
    ├── 00_config.sql           # run settings and KPI targets
    ├── 01_staging/             # functions, raw load, typed staging, rejects
    ├── 02_marts/               # dimensions, 5 fact tables, monthly KPIs
    ├── 03_checks/              # data checks and the THROW gate
    └── 04_publish/             # build -> marts in one transaction
```

## About the data

The data is synthetic, generated to match the structure of a real billing system export: the column names, the ledger grain (one row per charge activity), the A/R report layout and the CARC denial codes are the ones used in production revenue cycle reporting. Practices, providers, payers, patients and every amount are invented. The patterns in the findings were planted so the pipeline has something real to find.

## Same data in Power BI and Python

The [revenue cycle executive dashboard](../../powerbi/revenue-cycle) is built on CSV exports of these tables, and every measure matches them for all 72 practice months. The [cash forecast and denial risk project](../../python/revenue-cycle-forecast) loads the same ledger in Python to forecast cash and rank claims by denial risk.
