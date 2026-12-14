# Customer acquisition cost and unit economics in SQL

A SQL Server pipeline that joins Meta Ads spend, product signups, subscriptions, payments and AI generation cost at the user level, then works out what a customer costs to win and how long it takes to earn that back, per ad set.

I built this kind of acquisition and unit economics reporting for an AI video startup. This version runs on synthetic data with the same structure.

![LTV vs CAC per Meta ad set](images/01_ltv_vs_cac.png)

## The problem

A subscription AI video app buys its users through Meta Ads and pays per generation to two AI providers (WaveSpeed and fal.ai). The numbers that decide the budget live in four places:

- **Meta Ads Manager:** spend, impressions and clicks per campaign, ad set and placement
- **Product analytics:** signups, first video created, checkout
- **Billing:** subscriptions and monthly charges, including failed charges and retries
- **AI provider logs:** every generation, by provider and model, with its cost

Each tool reports its own version of success. None of them shows what a customer costs to win, what they earn back after AI costs, or how long payback takes.

## The pipeline

1. **Clean.** Spend parsed from text. Free-text UTM tags (`fb`, `IG`, `instagram`, blank) mapped to one channel, campaign and ad set. Checkout events that fired twice (browser and server tag) removed.
2. **Model.** One row per user (`fct_users`) with source, funnel steps, revenue, AI cost and gross profit. Monthly ad set performance, cohort retention, AI cost by provider and a company KPI table on top.
3. **Unit economics.** CAC, margin per month, churn, LTV, LTV:CAC and payback per ad set, with channel subtotals.
4. **Check.** Nine data checks, including one that product analytics and billing agree on who bought. A failed blocking check stops the run, and checked tables move into `marts` in one transaction.

## Findings

The [customer acquisition cost dashboard](../../powerbi/customer-acquisition-cost) breaks these numbers down by ad set and shows where the budget should move. This pipeline produces the numbers it starts from.

| | Meta Ads, 2025 |
|---|---:|
| Ad spend | $170,121 |
| Customers won | 910 |
| Cost to acquire one customer (CAC) | $190 |
| Margin per customer per month, after AI cost and card fees | $21.61 |
| Lifetime value (LTV) | $310 |
| LTV:CAC | 1.63x |
| Months to pay back CAC | 8.8 |

![Unit economics table](images/02_unit_economics.png)

**Product analytics and billing agree buyer for buyer.** With double-fired checkout events removed, checkouts match billing's 1,551 subscriptions exactly, and a check enforces it on every run. The [checkout tracking audit](../../python/checkout-tracking-audit) shows where the double fires came from.

**AI cost is about $6 per paying customer per month**, roughly a fifth of what they pay. CAC includes the AI cost of free users who never paid, since their trial videos are part of what it costs to win a customer.

## Checking the numbers

![Data checks](images/06_data_checks.png)

The checks caught a bug while I built this: rounding AI cost to the cent per user drifted by more than $1 across 14,824 users, and the tie-out stopped the run until I fixed it.

## The SQL

**Double-fired checkouts.** `LAG()` finds a repeat checkout event from the same user within 60 seconds and keeps the first:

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

**Subtotals.** `GROUPING SETS` returns one row per ad set and one per channel in a single pass:

```sql
GROUP BY GROUPING SETS ((channel, campaign_name, adset_name), (channel))
```

**Cohort retention.** A cohort counts toward month N only once every member could have reached month N, so recent cohorts don't drag the curve down.

Full logic: [`sql/02_marts/`](sql/02_marts/)

## Tools

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | One year: 10,220 Meta Ads rows, 14,824 signups, 24,992 product events, 7,959 charges, 138,280 AI usage rows, synthetic |
| **Output** | 7 reporting tables for Power BI |
| **Runs in** | a few seconds |

- Joins across four systems at the user level, then roll-ups by ad set, month and cohort
- Window functions: `LAG()` for event deduplication, `ROW_NUMBER()` to pick the cheapest provider per model
- `GROUPING SETS` and `GROUPING()` for subtotals
- Conditional aggregation with `COUNT(CASE WHEN ...)` and `SUM(CASE WHEN ...)`
- Cohort analysis with `GENERATE_SERIES`, `CROSS JOIN` and `DATEADD`
- `DATETRUNC` and ISO timestamp parsing with `TRY_CONVERT`
- Run settings in a config table, data checks with a blocking `THROW`, a run log, transactional publish

## Run it

Needs [Docker](https://docs.docker.com/get-docker/).

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh customer-acquisition-cost
```

The tables land in the `customer_acquisition_cost` database. Connect at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)):

```sql
SELECT * FROM marts.unit_economics ORDER BY ltv_to_cac DESC;
```

Run settings (reporting date, dedupe window, card fee) are in [`sql/00_config.sql`](sql/00_config.sql).

## Files

```
customer-acquisition-cost/
├── data/                 # Meta Ads, users, events, subscriptions, payments, AI usage
├── run_all.sql           # runs every step in order
└── sql/
    ├── 00_config.sql     # run settings and run log
    ├── 01_staging/       # load as text, clean, map UTMs, dedupe events
    ├── 02_marts/         # fct_users, ad set monthly, KPIs, retention, unit economics, AI cost
    ├── 03_checks/        # data checks and the blocking gate
    └── 04_publish/       # build -> marts in one transaction
```

## About the data

Campaign names, users and amounts are invented. Provider prices are illustrative and are not quotes from WaveSpeed or fal.ai.

## Same data in Power BI and Python

The [customer acquisition cost dashboard](../../powerbi/customer-acquisition-cost) reads these tables and matches the unit economics to the cent. The [checkout tracking audit](../../python/checkout-tracking-audit) uses the same data in Python to find why Ads Manager, product analytics and billing count sales differently.
