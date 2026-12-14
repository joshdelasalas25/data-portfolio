# Call center agent KPIs in SQL

A SQL Server pipeline that joins the dialer's call log, the phone system's login sessions, the CRM and QA reviews into one agent scorecard and a cold call pipeline. It ranks agents on closed revenue per logged-in hour and shows where each agent's pipeline leaks.

I managed outbound lead qualification teams of 20+ agents and built the agent KPI reporting I used to run them. This version runs on synthetic data.

![Dials vs revenue per agent](images/01_dials_vs_revenue.png)

## The problem

An outbound team cold calls web form leads, referrals and purchased lists, qualifies them, and books qualified leads into meetings with a client's sales team. Each system holds one piece of an agent's performance:

- **Dialer:** every call, its disposition and its ring, talk and wrap time
- **Phone system:** when each agent logged in and out
- **CRM:** whether each meeting was held, and what the client did next (won, lost, or rejected as not qualified)
- **QA:** call review scores, typed in by hand

A dialer report counts dials and qualified leads. On it, an agent who dials fast or marks weak leads as qualified looks like a top performer, and nobody sees what the client did with those leads.

## The pipeline

1. **Clean.** Overlapping dialer exports deduplicated. US-format timestamps parsed. Agent IDs like `' a21'` normalized. Fourteen spellings of eight dispositions mapped to one label with contact and qualified flags. Missing logouts capped at shift end and flagged. QA scores typed as `85%` parsed.
2. **Model.** A call-level fact table with attempt number, speed to lead and pipeline stage, a meetings table, daily agent activity next to logged-in time, a weekly coaching view, a quarter scorecard with team and floor totals, and the pipeline per agent and per lead.
3. **Score.** Dials per hour, contact rate, talk time, occupancy, qualification rate, the client's reject and close rate on each agent's leads, closed revenue per logged-in hour and QA score. Agents far from the floor median get a coaching flag.
4. **Check.** Fifteen data checks, including two that confirm the dialer and the CRM agree on every qualified lead in both directions. A failed blocking check stops the run, and checked tables move into `marts` in one transaction.

## Findings

The [cold call pipeline dashboard](../../powerbi/call-center-agent-kpis) follows leads from dial to won deal and names each agent's weak step. These findings come from the agent scorecard and the dialing patterns.

| | Floor, Q3 |
|---|---:|
| Dials | 112,323 |
| Contact rate | 21.5% |
| Qualified leads | 4,490 (18.6% of contacts) |
| Won by the client | 1,249 |
| Median closed revenue per agent hour | $878 |

![Agent scorecard](images/02_agent_scorecard.png)

**The top dialer and the top qualifier rank near the bottom on value.**

| Agent | What a dial board shows | Closed revenue per hour rank |
|---|---|---:|
| Kevin Walsh | 13.2 dials an hour (median 9.1) | 20th of 22 |
| Tyler Grant | Qualifies 34.9% of contacts (median 19.2%) | 21st of 22 |
| Grace Kim | Average dial speed, 24.2% qualified | 1st, $1,293 an hour |

Kevin qualifies 7.7% of contacts and averages 72 seconds of talk on a contact (floor 152). The client rejects 42.5% of Tyler's leads as not qualified (median 7.9%), and 7.4% of his qualified leads close.

**Attempts 4 to 6 produce 23% of qualified leads** (1,011 of 4,490). A three-attempt cap would lose them.

![Contact by attempt](images/03_contact_by_attempt.png)

**Leads called within 5 minutes answer twice as often** on the first dial as leads called after a day (56% against 27%). Only 882 of 19,992 inbound leads (4%) got that first call within 5 minutes.

![Speed to lead](images/04_speed_to_lead.png)

**The floor dials most when contact is lowest.** 8:00 gets the most dials (17,935). 16:00 has the best contact rate (26%, against 19% at 11:00 and 12:00).

![Contact heatmap](images/05_contact_heatmap.png)

**A new hire's 4-week qualification rate went from 3.4% to 9.5%** over the first eight weeks, about half the floor median.

## Checking the numbers

![Data checks](images/08_data_checks.png)

The two warnings come from the data: 4 calls were placed just after the agent's session ended, and 29 sessions had no logout and were capped at shift end. Both are reported on every run without stopping it.

## The SQL

### Cleaning the dialer export

Raw calls, then staged:

![Raw calls](images/07c_raw_calls.png)

![Staged calls](images/07d_staged_calls.png)

A broken row (no start time, a negative duration) goes to `ops.rejects` with its reason. An unknown agent or an unmapped label stays in staging and fails a check, because a reference file needs a new row and the run should wait for it.

![Clean stats](images/07a_clean_stats.png)

![Rejects](images/07b_rejects.png)

### Attempt number and speed to lead

```sql
ROW_NUMBER() OVER (PARTITION BY c.lead_id ORDER BY c.call_ts, c.call_id) AS attempt_number,
DATEDIFF(minute, l.created_ts, MIN(c.call_ts) OVER (PARTITION BY c.lead_id)) AS minutes_to_first_dial,
```

### Weekly coaching view

Week-over-week change, a 4-week rolling rate, team rank and floor quartile on each row:

```sql
qualified_per_hour - LAG(qualified_per_hour) OVER (PARTITION BY agent_id ORDER BY week_start) AS qph_change_wow,
CAST(SUM(qualified) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW) AS float)
  / NULLIF(SUM(contacts) OVER (PARTITION BY agent_id ORDER BY week_start ROWS BETWEEN 3 PRECEDING AND CURRENT ROW), 0),
RANK()   OVER (PARTITION BY team, week_start ORDER BY qualified_per_hour DESC)           AS team_rank,
NTILE(4) OVER (PARTITION BY week_start ORDER BY qualified_per_hour DESC, agent_id)       AS floor_quartile
```

![Weekly view](images/06_agent_weekly_new_hire.png)

### Pipeline stages

A pickup becomes a conversation after 60 seconds of talk (`conversation_seconds` in the run config), so a quick no counts as a pickup and a real no counts as a denial:

```sql
CASE
    WHEN c.is_qualified = 1                                              THEN '5. Meeting set'
    WHEN c.is_open = 1                                                   THEN '4. Open'
    WHEN c.is_contact = 1 AND c.talk_seconds >= cfg.conversation_seconds THEN '3. Denied'
    WHEN c.is_pickup = 1                                                 THEN '2. Picked up, no conversation'
    ELSE                                                                      '1. No pickup'
END AS call_stage
```

Each agent's step rates are unpivoted with `CROSS APPLY (VALUES ...)`, compared with the floor median, and the furthest below is kept:

```sql
CROSS APPLY (VALUES
    ('Pickup',       r.pickup_rate       / NULLIF(f.med_pickup, 0)),
    ('Conversation', r.conversation_rate / NULLIF(f.med_conversation, 0)),
    ...
    ('Win',          r.win_rate          / NULLIF(f.med_win, 0))
) AS s(step, vs_floor)
WHERE s.vs_floor < 1 / cfg.flag_ratio
```

### Scorecard

`ROLLUP` adds team and floor totals in one pass. Every rate is computed from summed counts so totals stay correct:

```sql
GROUP BY ROLLUP (p.team, (p.agent_id, p.agent_name))
...
WHEN r.qualification_rate > f.med_qual * cfg.flag_ratio
 AND r.client_reject_rate > f.med_reject * 2                THEN 'Qualifies leads the client rejects'
WHEN r.dials_per_hour > f.med_dph * cfg.flag_ratio
 AND r.qualification_rate < f.med_qual / cfg.flag_ratio     THEN 'Dials fast, qualifies little'
```

Full logic: [`sql/02_marts/`](sql/02_marts/)

## Tools

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | One quarter: 113,711 dialer rows, 2,770 login sessions, 33,308 CRM leads with 4,490 booked meetings, 965 QA reviews, 22 agents, synthetic |
| **Output** | Call-level fact table with pipeline stages, a meetings table, daily and weekly agent KPIs, a quarter scorecard, agent and lead pipelines, 3 lead funnel tables |
| **Runs in** | under a minute |

- Joins across four systems at the call level, rolled up by day, week and quarter
- Window functions: `ROW_NUMBER()`, `LAG()`, `RANK()`, `NTILE()`, rolling frames with `ROWS BETWEEN`, `MIN() OVER`, `PERCENTILE_CONT` for medians
- `ROLLUP` and `GROUPING()` for team and floor totals
- `CROSS APPLY (VALUES ...)` to unpivot step rates
- `FULL OUTER JOIN` so logins without calls and calls without logins both show up
- Conditional aggregation, `DATETRUNC(iso_week, ...)` for Monday weeks
- Scalar cleaning functions, a reference-table mapping, a quarantine table with reasons
- Run settings in a config table, data checks with a blocking `THROW`, a run log, transactional publish

## Run it

Needs [Docker](https://docs.docker.com/get-docker/).

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh call-center-agent-kpis
```

The tables land in the `call_center_agent_kpis` database. Connect at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)):

```sql
SELECT * FROM marts.agent_scorecard ORDER BY team, row_type, revenue_per_hour DESC;
```

Run settings (shift end, reject limit, new-hire window, flag threshold, conversation seconds) are in [`sql/00_config.sql`](sql/00_config.sql).

## Files

```
call-center-agent-kpis/
├── data/                 # dialer calls, sessions, agents, CRM leads, QA scores, disposition map
├── run_all.sql           # runs every step in order
└── sql/
    ├── 00_config.sql     # run settings and run log
    ├── 01_staging/       # load as text, dedupe, type, map labels, quarantine bad rows
    ├── 02_marts/         # fct_calls, agent daily and weekly, scorecard, lead funnel, pipeline
    ├── 03_checks/        # data checks and the blocking gate
    └── 04_publish/       # move checked tables into marts in one transaction
```

## About the data

Agent names, leads and amounts are invented. The tables follow the real sources and carry the same problems.

## Same data in Power BI

The [cold call pipeline dashboard](../../powerbi/call-center-agent-kpis) reads CSV exports of these tables and is checked against them. `fct_calls` is the main fact table, joined to `dim_agents`, and `fct_meetings`, `agent_pipeline` and `lead_pipeline` feed the pipeline pages.
