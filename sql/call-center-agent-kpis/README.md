# Call center agent KPIs in SQL

Joins the dialer's call log, the phone system's login sessions, the CRM and QA reviews into one agent scorecard that measures what each agent's calls are worth, alongside how many calls they make.

![Dials vs revenue per agent](images/01_dials_vs_revenue.png)

| | |
|---|---|
| **Built with** | SQL (DuckDB) |
| **Data** | One quarter: 113,711 dialer rows, 2,770 login sessions, 33,308 CRM leads, 965 QA reviews, 22 agents (synthetic) |
| **Output** | Call-level fact table, daily and weekly agent KPIs, a quarter scorecard, 3 lead funnel tables, ready for Power BI |
| **Runs in** | under 1 second, one command |

## The problem

An outbound team calls web form leads, referrals and purchased lists, qualifies them, and hands qualified leads to a client's sales team. Each system holds one piece of an agent's performance:

- **Dialer:** every call, its disposition and its ring, talk and wrap time.
- **Phone system:** when each agent logged in and out.
- **CRM:** what the client did with each qualified lead (won, lost, or rejected as not qualified).
- **QA:** scores from call reviews, typed in by hand.

A report built from the dialer alone counts dials and qualified leads. On that report, an agent who dials fast or marks weak leads as qualified looks like a top performer, and nobody sees what the client did with those leads.

## What I built

A SQL pipeline that cleans the four exports and joins them at the call, day, week and quarter level.

1. **Clean.** Overlapping dialer exports deduplicated. US-format timestamps parsed. Agent IDs like `' a21'` normalized. Fourteen spellings of eight dispositions mapped to one label with contact and qualified flags. Missing logouts capped at shift end and flagged. QA scores typed as `85%` parsed.
2. **Model.** A call-level fact table with attempt number and speed to lead, daily agent activity next to logged-in time, a weekly coaching view and a quarter scorecard with team and floor totals.
3. **Score.** Dials per hour, contact rate, talk time, occupancy, qualification rate, the client's reject and close rate on each agent's leads, closed revenue per logged-in hour and QA score. Agents far from the floor median get a coaching flag.
4. **Check.** Eleven data checks, including two that prove the dialer and the CRM agree on every qualified lead in both directions. A failed blocking check stops the run before export.

## What it found

| | Floor, Q3 |
|---|---:|
| Dials | 112,323 |
| Contact rate | 21.5% |
| Qualified leads | 4,490 (18.6% of contacts) |
| Won by the client | 1,249 |
| Median closed revenue per agent hour | $878 |

- **The top dialer is 20th of 22 on value.** Kevin Walsh dials 13.2 times an hour against a median of 9.1, but qualifies 7.7% of contacts (median 19.2%) and averages 72 seconds of talk on a contact (floor 152).
- **The top qualifier is 21st of 22 on value.** Tyler Grant qualifies 34.9% of contacts, nearly twice the median, and the client rejects 42.5% of those leads as not qualified (median 7.9%). Only 7.4% of his qualified leads close. A dials-and-qualifieds leaderboard ranks him near the top.
- **Grace Kim leads on value** at $1,293 an hour: average dial speed, 24.2% qualification, 8.4% client rejects and a 92 QA score.
- **Attempts 4 to 6 produce 23% of qualified leads** (1,011 of 4,490). A three-attempt cap would lose them.
- **Leads called within 5 minutes answer twice as often** on the first dial as leads called after a day (56% vs 27%). Only 882 of 19,992 inbound leads (4%) got that first call within 5 minutes.
- **The floor dials most when contact is lowest.** 8:00 gets the most dials (17,935); 16:00 has the best contact rate (26%, against 19% at 11:00 and 12:00).
- **A new hire's 4-week qualification rate went from 3.4% to 9.5%** over the first eight weeks, still about half the floor median.

![Agent scorecard](images/02_agent_scorecard.png)

![Contact by attempt](images/03_contact_by_attempt.png)

![Speed to lead](images/04_speed_to_lead.png)

![Contact heatmap](images/05_contact_heatmap.png)

## How it works

**Cleaning the dialer export.** Every file lands as text. Staging types it, maps labels through a reference table and quarantines rows that can't be trusted:

![Raw calls](images/07c_raw_calls.png)

![Staged calls](images/07d_staged_calls.png)

A broken row (no start time, a negative duration) goes to `ops.rejects` with its reason. An unknown agent or an unmapped label stays in staging and fails a check instead, because it means a reference file needs a new row, and the run should stop until someone adds it.

![Clean stats](images/07a_clean_stats.png)

![Rejects](images/07b_rejects.png)

**Attempt number and speed to lead** come from window functions over each lead's calls:

```sql
row_number() OVER (PARTITION BY c.lead_id ORDER BY c.call_ts, c.call_id) AS attempt_number,
date_diff('minute', l.created_ts, min(c.call_ts) OVER (PARTITION BY c.lead_id)) AS minutes_to_first_dial,
```

**The weekly coaching view** puts week-over-week change, a 4-week rolling rate, team rank and floor quartile on each row:

```sql
qualified_per_hour - lag(qualified_per_hour) OVER (PARTITION BY agent_id ORDER BY week_start) AS qph_change_wow,
sum(qualified) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW)
  / nullif(sum(contacts) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW), 0),
rank()   OVER (PARTITION BY team, week_start ORDER BY qualified_per_hour DESC) AS team_rank,
ntile(4) OVER (PARTITION BY week_start ORDER BY qualified_per_hour DESC)       AS floor_quartile
```

![Weekly view](images/06_agent_weekly_new_hire.png)

**The scorecard** uses `ROLLUP` for team and floor totals in one pass, computes every rate from summed counts so totals stay correct, and compares each agent to the floor median for the coaching flag:

```sql
GROUP BY ROLLUP (p.team, (p.agent_id, p.agent_name))
...
WHEN r.qualification_rate > f.med_qual * getvariable('flag_ratio')
 AND r.client_reject_rate > f.med_reject * 2                       THEN 'Qualifies leads the client rejects'
WHEN r.dials_per_hour > f.med_dph * getvariable('flag_ratio')
 AND r.qualification_rate < f.med_qual / getvariable('flag_ratio') THEN 'Dials fast, qualifies little'
```

Full logic: [`sql/02_marts/`](sql/02_marts/)

## Data checks

![Data checks](images/08_data_checks.png)

The two `warn` rows are real findings from the data: 4 calls were placed just after the agent's session ended, and 29 sessions had no logout and were capped at shift end. Both are reported on every run without blocking it.

## SQL skills shown

- Joining four systems at the call level, then rolling up by day, week and quarter
- Window functions: `ROW_NUMBER()`, `LAG()`, `RANK()`, `NTILE()`, rolling frames with `ROWS BETWEEN`, running totals, `min() OVER` for per-lead values
- `ROLLUP` and `grouping()` for team and floor totals
- `FULL OUTER JOIN` so logins without calls and calls without logins both show up
- Conditional aggregation with `FILTER (WHERE ...)`, `bool_or()`, `median()`
- Cleaning macros, a reference-table mapping, a quarantine table with reasons
- Parameterized runs, data checks with a blocking gate, a run log
- Output shaped for Power BI

## Run it

Needs the [DuckDB CLI](https://duckdb.org/docs/installation/) (`brew install duckdb` on Mac).

```bash
git clone <this repo>
cd call-center-agent-kpis
duckdb warehouse.duckdb -c ".read run_all.sql"
duckdb warehouse.duckdb -c "SELECT * FROM marts.agent_scorecard"
```

Run settings (shift end, reject limit, new-hire window, flag threshold) live in [`sql/00_config.sql`](sql/00_config.sql).

## Project structure

```
data/                     dialer calls, sessions, agents, CRM leads, QA scores, disposition map (synthetic)
sql/
  00_config.sql           run parameters and run log
  01_staging/             load as text, dedupe, type, map labels, quarantine bad rows
  02_marts/               fct_calls, agent daily and weekly, scorecard, lead funnel
  03_checks/              data checks and the blocking gate
  04_export/              Parquet and CSV for Power BI
run_all.sql               runs everything in order
images/                   results from a real run of this repo
```

## Power BI

Point Power BI at `output/`. `fct_calls` is the main fact table, joined to `dim_agents`. `agent_weekly` feeds the coaching page, `agent_scorecard` the manager page, and the three funnel tables the dialing strategy page.

## About the data

This project rebuilds the agent KPI reporting I built and used to manage outbound lead qualification teams of 20+ agents. That data can't be shared, so this version runs on synthetic data with the same structure and the same problems. Agent names, leads and amounts are invented.
