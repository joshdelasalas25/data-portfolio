# Revenue cycle reporting in SQL

A SQL Server pipeline that turns a medical billing system's raw exports into reporting tables for three physician practices: charges, cash, A/R aging, denials and contract underpayments. Nothing publishes until the rebuilt A/R ties to the billing system's own month-end report.

I built this kind of reporting for an insurance billing company that serves healthcare providers. This version runs on synthetic data with the same export layout.

![Revenue cycle scorecard](images/01_practice_scorecard.png)

## The problem

A billing company runs billing and collections for three practices: orthopedics, internal medicine, and rheumatology with an infusion suite. The billing system gives three flat exports:

- a transaction ledger (the "waterfall"), one row per charge, payment or adjustment, keyed by `Charge SID` and `Chg Activity Cnt`
- a denial export with the payer's reason code on each denied line
- the month-end A/R report, split by insurance and patient and by age

Dates come in two formats. Adjustments arrive as text like `$1,234.56`. Procedure codes have modifiers attached (`99213` + `25` = `9921325`). Plan codes are sometimes lowercase with spaces. Some rows are exported twice, some have no `Charge SID`, and voided charges come through as negative amounts.

Practice managers ask the same things every month: how fast charges get entered, how much cash came in, how old the A/R is, why claims get denied, and whether payers pay the contract rate.

**Terms used here.** *Charge*: a billed service line at the practice's list price. *A/R* (accounts receivable): money billed and not yet collected. *Days in A/R*: open A/R divided by average daily charges. *Contractual adjustment*: the part of a charge a payer's contract won't pay. *Net collection rate*: cash collected divided by charges minus contractual adjustments. *Denial*: a payer refuses a claim and gives a reason code (CARC, such as CO-197 for missing authorization). *Filing limit*: the number of days after service a payer accepts a claim.

## The pipeline

1. **Load.** `BULK INSERT` lands every file as text with the source's column names.
2. **Clean.** SQL functions parse dates, money and codes. Exact duplicates are removed. Unusable rows go to `ops.rejects` with the reason and the original row.
3. **Model.**
   - `fct_transactions`: the ledger, with adjustment categories and charge lag buckets
   - `fct_charges`: one row per charge with payments, adjustments, insurance and patient balance, contract allowed amount and the variance
   - `fct_ar_snapshot`: open balance per charge at every month-end for 13 months
   - `fct_denials`: each denial with its outcome (paid on appeal, written off, still open) and days left before the filing limit
   - `kpi_monthly`: one row per practice per month
   - dimensions for date, payer, provider, location, procedure and adjustment type
4. **Check.** Eleven data checks. A failed blocking check stops the run with `THROW`, and Power BI keeps reading the last good tables.
5. **Publish.** Tables build in a `build` schema and move into `marts` in one transaction.

## Findings

The [revenue cycle dashboard](../../powerbi/revenue-cycle) covers collection rates, A/R aging and which practice needs help first. These findings come from the data work and from detail a monthly dashboard doesn't show.

**The rebuilt A/R ties to the billing system within $1** for every practice, responsible party and age bucket. Getting there meant removing 1,640 duplicate rows, holding back 220 unusable ones, and fixing a parser that had turned 304 voided charges into new charges. The tie-out check caught that bug on the first run.

**Two locations enter charges three times slower than the rest.**

![Charge lag by location](images/02_charge_lag.png)

| Location | Average days from service to charge entry |
|---|---:|
| Riverbend North Clinic | 17.5 |
| Cedar Valley Infusion Suite | 14.1 |
| Every other location | under 7 |

Half of Riverbend North's charges take more than 10 days. Each late day delays the cash and uses up the payer's filing window.

**$2.76M was denied over two years, and $741K of it was written off.**

![Denials by reason](images/04_denials.png)

Eligibility and authorization denials are the two largest groups, $1.64M together. Timely filing denials are few, but 94% of those dollars were lost, since a missed filing limit can't be appealed. 470 open denials worth $515K are already past their filing limit, and 52 more worth $73K will be within 30 days.

**One payer underpays drugs.** Keystone Mutual paid 125 drug lines a total of $62,031 below the contract rate. Each line is compared with the fee schedule, so each one can be appealed.

![Underpayments](images/05_underpayments.png)

**Harbor Health Insurance pays slowest:** 54 days on average from charge entry to first payment, against 18 for Medicare.

### What fixing it is worth

| Fix | Value |
|---|---|
| Bring Riverbend North and the infusion suite to the 4.7-day average of the other locations | About $200K of charges billed 9 to 12 days sooner, roughly $74K of cash pulled forward once, and fewer timely filing write-offs |
| Work the $737K of open denials | About $270K, at the 37 cents of cash the practices collect per dollar of charges |
| Appeal Keystone Mutual's drug underpayments | $62,031, line by line with the contract rate attached |

## Checking the numbers

![Data checks](images/06_data_checks.png)

The check that matters most is the tie-out: the A/R rebuilt from the ledger has to match the billing system's month-end report for every practice, responsible party and age bucket, within $1. If it doesn't, the run stops:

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
- Net collection rate compares a month's cash with that month's charges, so a single month swings with payment timing. The scorecard uses the full year.
- Here the month-end A/R report comes from the same synthetic generator as the ledger. On real data, the tie-out is the check that matters most.
- Each plan has one contract rate per code for the two years. Real contracts change every year and carry carve-outs.

## The SQL

### Cleaning the exports

Raw export:

![Raw export](images/07a_raw_export.png)

After staging:

![Staged transactions](images/07b_staged.png)

Of 110,963 raw ledger rows, 1,640 were exact duplicates and 220 were held back, leaving 109,103 transactions:

![What staging did](images/08_clean_stats.png)

![Rows held back](images/09_rejects.png)

The money parser keeps the sign on voids and reversals. My first version stripped the `-` with the other symbols, which turned every voided charge into a new one:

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

The billing system only keeps today's A/R. To show aging over time, the pipeline rebuilds every charge's open balance at every month-end by joining each month-end to every transaction posted on or before it:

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
| **Data** | 110,963 ledger rows, 2,866 denial lines and a month-end A/R report, two years (2024 to 2025), synthetic |
| **Output** | 11 star-schema tables for Power BI |
| **Runs in** | about a minute |

- Star schema: 5 fact tables and 6 dimensions
- CTEs and multi-step transformations
- Window functions: `SUM() OVER (... ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)`, `ROW_NUMBER()`, `COUNT(*) OVER (PARTITION BY ...)`, `PERCENTILE_CONT`
- `CROSS APPLY` to unpivot the A/R report, `FULL JOIN` for the tie-out, `NOT EXISTS` for orphan rows
- `GENERATE_SERIES` for the date dimension
- Scalar functions for cleaning, `TRY_CAST` and `TRY_CONVERT`
- `BULK INSERT` for CSV files, `FOR JSON` to keep each rejected row whole
- Run settings and KPI targets in a config table
- Data checks with a blocking `THROW`, and a transactional publish with `ALTER SCHEMA ... TRANSFER`

## Run it

Needs [Docker](https://docs.docker.com/get-docker/).

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh revenue-cycle
```

The tables land in the `revenue_cycle` database. Connect at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)):

```sql
SELECT * FROM marts.kpi_monthly WHERE month_end = '2025-12-31';
```

Run settings (reporting date, tolerances, the 6% A/R target, the filing-risk window) are in [`sql/00_config.sql`](sql/00_config.sql). To run on a real export, replace the files in `data/` with files that have the same columns.

## Files

```
revenue-cycle/
├── data/                       # the exports
├── run_all.sql                 # runs every step in order
└── sql/
    ├── 00_config.sql           # run settings and KPI targets
    ├── 01_staging/             # functions, raw load, typed staging, rejects
    ├── 02_marts/               # dimensions, 5 fact tables, monthly KPIs
    ├── 03_checks/              # data checks and the THROW gate
    └── 04_publish/             # build -> marts in one transaction
```

## About the data

Practices, providers, payers, patients and amounts are invented. The column names, the ledger grain (one row per charge activity), the A/R report layout and the CARC denial codes follow a real billing system export. The patterns above were planted.

## Same data in Power BI and Python

The [revenue cycle dashboard](../../powerbi/revenue-cycle) reads these tables, and every measure matches them for all 72 practice months. The [cash forecast and denial risk project](../../python/revenue-cycle-forecast) uses the same ledger in Python to forecast cash and rank claims by denial risk.
