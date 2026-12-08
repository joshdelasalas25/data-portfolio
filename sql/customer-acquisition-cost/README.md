# Customer acquisition cost and unit economics in SQL

Joins Meta Ads spend, product signups, subscriptions, payments and AI generation cost into one model that answers the question leadership asks first: which ad sets bring in customers who are worth more than they cost?

![LTV vs CAC per Meta ad set](images/01_ltv_vs_cac.png)

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | 1 year: 10,220 Meta Ads rows, 14,824 signups, 24,992 product events, 7,959 charges, 138,280 AI usage rows (synthetic) |
| **Output** | 7 reporting tables, ready for Power BI |
| **Runs in** | a few seconds, one command |

## The problem

A subscription AI video app buys its users through Meta Ads and pays per generation to AI providers (WaveSpeed and fal.ai). The numbers that decide the budget live in four separate places:

- **Meta Ads Manager:** spend, impressions and clicks per campaign, ad set and placement.
- **Product analytics:** signups, first video created, checkout.
- **Billing:** subscriptions and monthly charges, including failed charges and retries.
- **AI provider logs:** every generation, by provider and model, with its cost.

Each tool reports its own version of success. Nobody can see what a customer costs to win, what they earn back after AI costs, or how long the payback takes.

## What I built

A SQL pipeline that joins all four sources at the user level and rolls them up by ad set.

1. **Clean.** Spend parsed from text. Free-text UTM tags (`fb`, `IG`, `instagram`, blank) mapped to one channel, campaign and ad set. Checkout events that fired twice (client and server tag) removed with a window function.
2. **Model.** One row per user (`fct_users`) with source, funnel steps, revenue, AI cost and gross profit. Monthly ad set performance, cohort retention, AI cost by provider and a company KPI table on top.
3. **Unit economics.** CAC, margin per month, churn, LTV, LTV:CAC and payback per ad set, with subtotals from `GROUPING SETS`.
4. **Check.** Nine data checks, including one that proves product analytics and billing agree on who bought. A failed blocking check stops the run, and checked tables move into the `marts` schema Power BI reads in one transaction.

## What it found

| | Meta Ads overall |
|---|---:|
| Ad spend | $170,121 |
| Customers won | 910 |
| Cost to acquire one customer (CAC) | $190 |
| Margin per customer per month, after AI cost and card fees | $21.61 |
| Lifetime value (LTV) | $310 |
| LTV:CAC | 1.63x |
| Months to pay back CAC | 8.8 |

- **Two ad sets lose money.** Lookalike 3% Signups (0.63x) and Broad 25-54 (0.97x) took $57,444, about a third of all spend, and returned less than they cost.
- **Retargeting pricing-page visitors returns 5x.** It wins customers for $94 each and pays back in 4 months.
- **AI cost is about $6 per paying customer per month**, roughly a fifth of what they pay.
- **Revenue passed ad spend in May** and was nearly double it by December.

![Unit economics table](images/02_unit_economics.png)

![Monthly KPIs](images/04_monthly_kpis.png)

Between 60% and 70% of each cohort is still paying six months after starting:

![Cohort retention](images/03_cohort_retention.png)

The same models run on both providers. Running all `wan-video` traffic on the cheaper one would have saved $1,837 this year:

![Provider comparison](images/05_provider_comparison.png)

## How it works

**Double-fired events.** The checkout event is tagged on both the browser and the server, so some purchases land twice a few seconds apart. `LAG()` finds repeats inside a 60-second window and keeps the first:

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

![Dedupe example](images/07_dedupe_example.png)

After that step, deduplicated checkouts match billing's subscription count exactly (1,551), and a check enforces it on every run.

**Unit economics with subtotals.** `GROUPING SETS` produces one row per ad set and a subtotal per channel in a single pass:

```sql
GROUP BY GROUPING SETS ((channel, campaign_name, adset_name), (channel))
```

CAC includes the AI cost of free users who never paid, because generating their trial videos is part of what it costs to win a customer.

**Cohort retention.** A cohort only counts toward month N once every member could have reached month N, so recent cohorts don't make the curve look worse than it is.

Full logic: [`sql/02_marts/`](sql/02_marts/)

## Data checks

![Data checks](images/06_data_checks.png)

The checks caught a real bug while I built this: AI cost rounded to the cent per user drifted by more than $1 across 14,824 users, and the tie-out check stopped the run until it was fixed.

## SQL skills shown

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

## Project structure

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

## Power BI

Connect Power BI to SQL Server (`localhost,1433`, database `customer_acquisition_cost`) and import the `marts` tables. `fct_users` is the main fact table; slice it by channel, campaign, ad set, signup month and plan. `kpi_monthly` feeds the overview page and `unit_economics` the budget page.

## About the data

This project rebuilds the acquisition and unit economics reporting I built for an AI video startup, which gave leadership one view of acquisition cost, conversion and AI cost per user. That data can't be shared, so this version runs on synthetic data with the same structure. Campaign names, users and amounts are invented. Provider prices are illustrative and are not quotes from WaveSpeed or fal.ai.
