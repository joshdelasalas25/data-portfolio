# Call center agent KPIs in SQL

Joins the dialer's call log, the phone system's login sessions, the CRM and QA reviews into one agent scorecard and a cold call pipeline, from dial to pickup, conversation, interest, meeting and won deal. It measures what each agent's calls are worth, alongside how many calls they make, and where each agent's pipeline leaks.

![Dials vs revenue per agent](images/01_dials_vs_revenue.png)

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | One quarter: 113,711 dialer rows, 2,770 login sessions, 33,308 CRM leads with 4,490 booked meetings, 965 QA reviews, 22 agents (synthetic) |
| **Output** | Call-level fact table with pipeline stages, a meetings table, daily and weekly agent KPIs, a quarter scorecard, agent and lead pipelines, 3 lead funnel tables, ready for Power BI |
| **Runs in** | under a minute, one command |

## The problem

An outbound team cold calls web form leads, referrals and purchased lists, qualifies them, and books each qualified lead into a meeting with a client's sales team. Each system holds one piece of an agent's performance:

- **Dialer:** every call, its disposition and its ring, talk and wrap time.
- **Phone system:** when each agent logged in and out.
- **CRM:** whether each booked meeting was held or the lead didn't show, and what the client did next (won, lost, or rejected as not qualified).
- **QA:** scores from call reviews, typed in by hand.

A report built from the dialer alone counts dials and qualified leads. On that report, an agent who dials fast or marks weak leads as qualified looks like a top performer, and nobody sees what the client did with those leads. It also can't show where the pipeline leaks: whether people hang up, say no once they're talking, or agree to a meeting and never show up.

## What I built

A SQL pipeline that cleans the four exports and joins them at the call, day, week and quarter level.

1. **Clean.** Overlapping dialer exports deduplicated. US-format timestamps parsed. Agent IDs like `' a21'` normalized. Fourteen spellings of eight dispositions mapped to one label with contact and qualified flags. Missing logouts capped at shift end and flagged. QA scores typed as `85%` parsed.
2. **Model.** A call-level fact table with attempt number, speed to lead and pipeline stage, a table of booked meetings, daily agent activity next to logged-in time, a weekly coaching view, a quarter scorecard with team and floor totals, and the pipeline per agent and per lead.
3. **Score.** Dials per hour, contact rate, talk time, occupancy, qualification rate, the client's reject and close rate on each agent's leads, closed revenue per logged-in hour and QA score. Agents far from the floor median get a coaching flag. The pipeline scores each step as a share of the one before it (pickup, conversation, open, meeting set, showed up, won) and names the step where an agent falls furthest below the floor.
4. **Check.** Fifteen data checks, including two that prove the dialer and the CRM agree on every qualified lead in both directions, and one that proves every pipeline stage sits inside the one before it. A failed blocking check stops the run, and checked tables move into the `marts` schema Power BI reads in one transaction.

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

**The pipeline, dial to won deal:**

- **Of 33,306 leads dialed, 1,249 (3.8%) became a won deal.** 74% picked up, 55% had a real conversation, 20% were open to a callback or meeting, 13% booked a meeting and 11% held it.
- **The biggest loss on the floor is between conversation and interest.** Of 18,405 leads who talked with an agent past the first minute, 6,823 (37%) were open to going further. Every other calling step keeps two thirds or more; the 35% from held meeting to won deal is up to the client's sales team.
- **Kevin Walsh's pickups rarely become conversations.** 48% of his pickups last past a minute, against 76% for the floor. That fits his 72 seconds of talk per contact, and he books 1.7 meetings per 100 dials (floor 4.0).
- **Tyler Grant books the most meetings, and they fall apart afterwards.** He sets 7.8 meetings per 100 dials, first on the floor, but 35% of his meetings are no-shows (floor 20%) and 11% of the ones held end in a won deal (floor 38%).
- **Purchased lists are the weakest source at every step.** 55% of list leads pick up, against 85% of web form leads, and 1.4% end in a won deal, against 5.1% of web form leads and 6.2% of referrals.

![Lead pipeline](images/09_lead_pipeline.png)

![Agent pipeline](images/10_agent_pipeline.png)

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
ROW_NUMBER() OVER (PARTITION BY c.lead_id ORDER BY c.call_ts, c.call_id) AS attempt_number,
DATEDIFF(minute, l.created_ts, MIN(c.call_ts) OVER (PARTITION BY c.lead_id)) AS minutes_to_first_dial,
```

**The weekly coaching view** puts week-over-week change, a 4-week rolling rate, team rank and floor quartile on each row:

```sql
qualified_per_hour - LAG(qualified_per_hour) OVER (PARTITION BY agent_id ORDER BY week_start) AS qph_change_wow,
CAST(SUM(qualified) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW) AS float)
  / NULLIF(SUM(contacts) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW), 0),
RANK()   OVER (PARTITION BY team, week_start ORDER BY qualified_per_hour DESC)           AS team_rank,
NTILE(4) OVER (PARTITION BY week_start ORDER BY qualified_per_hour DESC, agent_id)       AS floor_quartile
```

![Weekly view](images/06_agent_weekly_new_hire.png)

**Pipeline stages** come from the disposition and talk time. A pickup becomes a conversation once it passes `conversation_seconds` in the run config (60), so a quick no counts as a pickup and a real no counts as a denial:

```sql
CASE
    WHEN c.is_qualified = 1                                              THEN '5. Meeting set'
    WHEN c.is_open = 1                                                   THEN '4. Open'
    WHEN c.is_contact = 1 AND c.talk_seconds >= cfg.conversation_seconds THEN '3. Denied'
    WHEN c.is_pickup = 1                                                 THEN '2. Picked up, no conversation'
    ELSE                                                                      '1. No pickup'
END AS call_stage
```

**The agent pipeline** unpivots each agent's step rates with `CROSS APPLY (VALUES ...)`, compares each to the floor median, and keeps the furthest below:

```sql
CROSS APPLY (VALUES
    ('Pickup',       r.pickup_rate       / NULLIF(f.med_pickup, 0)),
    ('Conversation', r.conversation_rate / NULLIF(f.med_conversation, 0)),
    ...
    ('Win',          r.win_rate          / NULLIF(f.med_win, 0))
) AS s(step, vs_floor)
WHERE s.vs_floor < 1 / cfg.flag_ratio
```

**The scorecard** uses `ROLLUP` for team and floor totals in one pass, computes every rate from summed counts so totals stay correct, and compares each agent to the floor median for the coaching flag:

```sql
GROUP BY ROLLUP (p.team, (p.agent_id, p.agent_name))
...
WHEN r.qualification_rate > f.med_qual * cfg.flag_ratio
 AND r.client_reject_rate > f.med_reject * 2                THEN 'Qualifies leads the client rejects'
WHEN r.dials_per_hour > f.med_dph * cfg.flag_ratio
 AND r.qualification_rate < f.med_qual / cfg.flag_ratio     THEN 'Dials fast, qualifies little'
```

Full logic: [`sql/02_marts/`](sql/02_marts/)

## Data checks

![Data checks](images/08_data_checks.png)

The two `warn` rows are real findings from the data: 4 calls were placed just after the agent's session ended, and 29 sessions had no logout and were capped at shift end. Both are reported on every run without blocking it.

## SQL skills shown

- Joining four systems at the call level, then rolling up by day, week and quarter
- Window functions: `ROW_NUMBER()`, `LAG()`, `RANK()`, `NTILE()`, rolling frames with `ROWS BETWEEN`, running totals, `MIN() OVER` for per-lead values, `PERCENTILE_CONT` for medians
- `ROLLUP` and `GROUPING()` for team and floor totals
- Unpivoting with `CROSS APPLY (VALUES ...)` for the pipeline stages and each agent's weakest step
- `FULL OUTER JOIN` so logins without calls and calls without logins both show up
- Conditional aggregation with `COUNT(CASE WHEN ...)`, `DATETRUNC(iso_week, ...)` for Monday weeks
- Scalar cleaning functions, a reference-table mapping, a quarantine table with reasons
- Parameterized runs from a config table, data checks with a blocking `THROW` gate, a run log, transactional publish
- Output shaped for Power BI

## Run it

Needs [Docker](https://docs.docker.com/get-docker/). SQL Server runs in a container; nothing else to install.

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh call-center-agent-kpis
```

The tables land in the `call_center_agent_kpis` database. Connect with SSMS, Azure Data Studio or Power BI at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)) and query:

```sql
SELECT * FROM marts.agent_scorecard ORDER BY team, row_type, revenue_per_hour DESC;
```

Run settings (shift end, reject limit, new-hire window, flag threshold, seconds before a pickup counts as a conversation) live in [`sql/00_config.sql`](sql/00_config.sql).

## Project structure

```
data/                     dialer calls, sessions, agents, CRM leads, QA scores, disposition map (synthetic)
sql/
  00_config.sql           run parameters and run log
  01_staging/             load as text, dedupe, type, map labels, quarantine bad rows
  02_marts/               fct_calls, agent daily and weekly, scorecard, lead funnel, pipeline
  03_checks/              data checks and the blocking gate
  04_publish/             move checked tables into marts in one transaction
run_all.sql               runs everything in order
images/                   results from a real run of this repo
```

## Power BI

Connect Power BI to SQL Server (`localhost,1433`, database `call_center_agent_kpis`) and import the `marts` tables. `fct_calls` is the main fact table, joined to `dim_agents`. `agent_weekly` feeds the coaching page, `agent_scorecard` the manager page, and the three funnel tables the dialing strategy page. `fct_meetings` (one row per booked meeting), `agent_pipeline` and `lead_pipeline` feed a pipeline page from dial to won deal.

The [cold call pipeline dashboard](../../powerbi/call-center-agent-kpis) is that report, built on CSV exports of these tables and checked against them.

## About the data

This project rebuilds the agent KPI reporting I built and used to manage outbound lead qualification teams of 20+ agents. That data can't be shared, so this version runs on synthetic data with the same structure and the same problems. Agent names, leads and amounts are invented.
