# Customer acquisition cost and unit economics in SQL

Joins Meta Ads spend, product signups, subscriptions, payments and AI generation cost into one model that answers the question leadership asks first: which ad sets bring in customers who are worth more than they cost?

Based on the acquisition and unit economics reporting I built for an AI video startup, rebuilt here on synthetic data.

![LTV vs CAC per Meta ad set](images/01_ltv_vs_cac.png)

## The problem

A subscription AI video app buys its users through Meta Ads and pays per generation to AI providers (WaveSpeed and fal.ai). The numbers that decide the budget live in four separate places:

- **Meta Ads Manager:** spend, impressions and clicks per campaign, ad set and placement.
- **Product analytics:** signups, first video created, checkout.
- **Billing:** subscriptions and monthly charges, including failed charges and retries.
- **AI provider logs:** every generation, by provider and model, with its cost.

Each tool reports its own version of success. Nobody can see what a customer costs to win, what they earn back after AI costs, or how long the payback takes.

## The pipeline

A SQL pipeline that joins all four sources at the user level and rolls them up by ad set.

1. **Clean.** Spend parsed from text. Free-text UTM tags (`fb`, `IG`, `instagram`, blank) mapped to one channel, campaign and ad set. Checkout events that fired twice (client and server tag) removed with a window function.
2. **Model.** One row per user (`fct_users`) with source, funnel steps, revenue, AI cost and gross profit. Monthly ad set performance, cohort retention, AI cost by provider and a company KPI table on top.
3. **Unit economics.** CAC, margin per month, churn, LTV, LTV:CAC and payback per ad set, with subtotals from `GROUPING SETS`.
4. **Check.** Nine data checks, including one that proves product analytics and billing agree on who bought. A failed blocking check stops the run, and checked tables move into the `marts` schema Power BI reads in one transaction.

## Findings

The [customer acquisition cost dashboard](../../powerbi/customer-acquisition-cost) breaks these numbers down by ad set and shows where the budget should move. This pipeline produces the numbers it starts from, by joining four systems that each count something different at the user level.

| | Meta Ads overall |
|---|---:|
| Ad spend | $170,121 |
| Customers won | 910 |
| Cost to acquire one customer (CAC) | $190 |
| Margin per customer per month, after AI cost and card fees | $21.61 |
| Lifetime value (LTV) | $310 |
| LTV:CAC | 1.63x |
| Months to pay back CAC | 8.8 |

**Product analytics and billing agree buyer for buyer.** Once double-fired checkout events are removed (the [checkout tracking audit](../../python/checkout-tracking-audit) shows where they came from), checkouts match billing's 1,551 subscriptions exactly, and a check enforces it on every run.

**AI cost is about $6 per paying customer per month**, roughly a fifth of what they pay. The cost to win a customer includes the AI cost of free users who never paid, because generating their trial videos is part of what it costs to win one.

![Unit economics table](images/02_unit_economics.png)

## Checking the numbers

![Data checks](images/06_data_checks.png)

The checks caught a real bug while I built this: AI cost rounded to the cent per user drifted by more than $1 across 14,824 users, and the tie-out check stopped the run until it was fixed.

## The SQL

**Double-fired events.** `LAG()` finds repeat checkout events from the same user inside a 60-second window and keeps the first. The [checkout tracking audit](../../python/checkout-tracking-audit) covers how they were found.

```sql
WITH with_prev AS (
    SELECT *, LAG(event_ts) OVER (PARTITION BY user_id, event_name ORDER BY event_ts, event_id) AS prev_ts
    FROM typed
)
SELECT w.event_id, w.user_id, w.event_name, w.event_ts
INTO staging.events
FROM with_prev AS w
CROSS JOIN ops.run_config AS cfg
WHERE w.prev_ts IS NULL
   OR DATEDIFF(second, w.prev_ts, w.event_ts) > cfg.dedupe_seconds;
```

**Unit economics with subtotals.** `GROUPING SETS` produces one row per ad set and a subtotal per channel in a single pass:

```sql
GROUP BY GROUPING SETS ((channel, campaign_name, adset_name), (channel))
```

**Cohort retention.** A cohort only counts toward month N once every member could have reached month N, so recent cohorts don't make the curve look worse than it is.

Full logic: [`sql/02_marts/`](sql/02_marts/)

## Tools

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | 1 year: 10,220 Meta Ads rows, 14,824 signups, 24,992 product events, 7,959 charges, 138,280 AI usage rows (synthetic) |
| **Output** | 7 reporting tables, ready for Power BI |
| **Runs in** | a few seconds, one command |

- Multi-source joins at the user level, then roll-ups by ad set, month and cohort
- Window functions: `LAG()` for event deduplication, `ROW_NUMBER()` to pick the cheapest provider per model
- `GROUPING SETS` and `GROUPING()` for subtotals
- Conditional aggregation with `COUNT(CASE WHEN ...)` and `SUM(CASE WHEN ...)`
- Cohort analysis with `GENERATE_SERIES`, `CROSS JOIN` and `DATEADD`
- Correlated subqueries for a monthly KPI table
- `DATETRUNC` and ISO timestamp parsing with `TRY_CONVERT`
- Parameterized runs from a config table, data checks with a blocking `THROW` gate, a run log, transactional publish
- Star-schema style output for Power BI

## Run it

Needs [Docker](https://docs.docker.com/get-docker/). SQL Server runs in a container; nothing else to install.

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh customer-acquisition-cost
```

The tables land in the `customer_acquisition_cost` database. Connect with SSMS, Azure Data Studio or Power BI at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)) and query:

```sql
SELECT * FROM marts.unit_economics ORDER BY ltv_to_cac DESC;
```

Run settings (reporting date, dedupe window, card fee) live in [`sql/00_config.sql`](sql/00_config.sql).

## Files

```
data/                     Meta Ads, users, events, subscriptions, payments, AI usage (synthetic)
sql/
  00_config.sql           run parameters and run log
  01_staging/             load as text, clean, map UTMs, dedupe events
  02_marts/               fct_users, ad set monthly, KPIs, retention, unit economics, AI cost
  03_checks/              data checks and the blocking gate
  04_publish/             move checked tables into marts in one transaction
run_all.sql               runs everything in order
images/                   results from a real run of this repo
```

## About the data

This project rebuilds the acquisition and unit economics reporting I built for an AI video startup, which gave leadership one view of acquisition cost, conversion and AI cost per user. That data can't be shared, so this version runs on synthetic data with the same structure. Campaign names, users and amounts are invented. Provider prices are illustrative and are not quotes from WaveSpeed or fal.ai.

## Same data in Power BI and Python

The [customer acquisition cost dashboard](../../powerbi/customer-acquisition-cost) is built on CSV exports of these tables and matches the unit economics to the cent. The [checkout tracking audit](../../python/checkout-tracking-audit) uses the same data in Python to find why Ads Manager, product analytics and billing count sales differently.

Connect Power BI to SQL Server (`localhost,1433`, database `customer_acquisition_cost`) and import the `marts` tables. `fct_users` is the main fact table; slice it by channel, campaign, ad set, signup month and plan. `kpi_monthly` feeds the overview page and `unit_economics` the budget page.
