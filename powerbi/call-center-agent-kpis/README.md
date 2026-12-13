# Cold call pipeline dashboard in Power BI

A three-page Power BI report that shows the manager of an outbound calling floor how far cold call leads get, from the first dial to a won deal, where they drop out, and which agents lose people at which step.

![Clicking through the three pages, then picking the North team](images/00_demo.gif)

| | |
|---|---|
| **Built with** | Power BI Desktop (PBIP project: TMDL semantic model, PBIR report), DAX, Power Query |
| **Data** | One quarter of outbound calling: 112,323 dials to 33,306 leads, 4,490 booked meetings, 1,385 agent days, 22 agents, synthetic |
| **Model** | 4 dimensions (3 built in Power Query, 1 typed in M), 3 fact tables, 74 measures (47 KPIs, 8 dynamic titles and headers, 19 color rules) |
| **Audience** | The floor manager and team leads, each week |
| **Based on** | the agent KPI and pipeline reporting I built and used to manage outbound lead qualification teams of 20+ agents, rebuilt here in Power BI on synthetic data |

**Terms used here.** *Dial*: one outbound call. *Pickup*: someone answered, even a wrong number. *Conversation*: the person stayed on the line past the first minute, or asked to hear more. *Open*: they asked for a callback or agreed to a meeting. *Denied*: a conversation that ended in a no. *Meeting set*: the agent booked a meeting with the client's sales team. *Show rate*: meetings that took place, out of those whose date has passed. *Win rate*: deals won, out of held meetings the client has ruled on. *Floor median*: the middle agent's rate at a step.

## The problem

The floor was measured on dials. The dialer counts calls, the phone system counts logged time, and the CRM records meetings and deals, so no single report followed a lead from the first ring to a signed deal. An agent could top the dial board while losing most of their pickups in the first minute, or book meetings that never happen.

The manager needs answers to three questions each week:

1. **Where in the pipeline do leads drop out, and which lead sources are worth calling?**
2. **Which agents book meetings that turn into deals?**
3. **Which agent is weak at which step, so coaching targets that step?**

## How I approached it

**Follow the lead, then the agent.** Page 1 counts leads: each one is counted once at the furthest stage it reached, so the funnel never double counts a lead who was called eight times. Pages 2 and 3 count calls per agent, because a dial is the unit an agent controls.

**Every step as a share of the one before.** A rate of meetings per dial mixes five skills together. Splitting it into pickup, conversation, open, meeting, show and win rates shows the step where each agent falls behind.

**Compare each agent with the floor median.** Each rate is compared with the floor median at that step. An agent is flagged when they are below the median divided by 1.3, the same rule the SQL project uses, and the table names the step where they fall furthest behind.

**Let the titles say the finding.** Each title is a DAX measure that writes the takeaway for the current filters. Pick a team or a lead source and the sentences, the coral highlights and the flagged agents are recalculated.

**Check every number against SQL.** A DAX query returns the same floor totals as `marts.agent_pipeline` (112,323 dials, 27,620 pickups, 20,928 conversations, 4,490 meetings set, 3,532 held, 860 no-shows, 1,249 won) and the same rates at every step. The lead funnel matches `marts.lead_pipeline` stage by stage, and the three flagged agents and their steps match the SQL `weak_step` column.

## Problem 1: Where do leads drop out, and which sources are worth calling?

![Pipeline page](images/01_pipeline.png)

**What the dashboard shows.** Of 33,306 leads dialed, 24,616 picked up and 18,405 had a conversation. Only 6,823 were open to hearing more: 37% of those who talked, the biggest drop on the floor (coral in the funnel). 4,490 booked a meeting, 3,532 meetings took place, and 1,249 became won deals, 3.8% of every lead dialed. Referral leads end in a won deal 6.2% of the time and web form leads 5.1%; purchased list leads 1.4%, because only 55% of them ever pick up. One in five booked meetings ended in a no-show: 860 of 4,392 that came due.

**How I read it.** The floor reaches people and keeps them talking. It loses them at the pitch, when a conversation turns into a no. That step is the one to work on with scripts and objection handling. The purchased list takes 40% of the leads and returns a quarter of the deals per lead that referrals do, so moving dials from it to web form leads raises won deals without new hires. The no-show rate climbs in the last weeks of the quarter because only the meetings booked soonest have come due yet; those weeks will settle as the rest take place.

## Problem 2: Which agents book meetings that turn into deals?

![Coaching page](images/02_coaching.png)

**What the dashboard shows.** Tyler Grant books 7.8 meetings per 100 dials, the most on the floor and twice the floor's 4.0. He wins 11% of his held meetings against 38% for the floor, and 35% of his meetings are no-shows. The other 19 agents sit in one cluster between 3.0 and 5.3 meetings per 100 dials and 32% to 48% won. Kevin Walsh and Sam Okafor book the fewest meetings.

**How I read it.** Tyler's numbers look best on a meetings board and worst on deals: he books meetings with people who are not ready to buy, and many of them don't turn up. The client's sales team pays for every one of those hours. Meetings should be scored on what happens after them, and Tyler's coaching should be about qualifying before booking.

## Problem 3: Which agent is weak at which step?

![Agent pipeline table](images/03_agent_pipeline.png)

**What the dashboard shows.** Three agents fall well behind the floor at one step. Kevin Walsh dials the most (7,392, 13.2 an hour against 9.3), but only 48% of his pickups become a conversation, against a median of 78%. Sam Okafor turns 31% of open leads into a meeting against 58% for the floor. Tyler Grant's step is the win. Every other agent is within the flag line at every step.

**How I read it.** Kevin is fast and short: his calls end in the first minute, so his high dial count buys him few conversations. His coaching should be about getting past the opening line. Sam gets people interested and doesn't ask for the meeting, which is a closing skill to coach with call reviews. Each of the three needs a different fix, which a single dial or meeting count would have hidden.

## Data model

```mermaid
erDiagram
    dim_agents ||--o{ fct_calls : "agent"
    dim_agents ||--o{ fct_meetings : "agent"
    dim_agents ||--o{ agent_daily : "agent"
    dim_date ||--o{ fct_calls : "call date"
    dim_date ||--o{ fct_meetings : "booking date"
    dim_date ||--o{ agent_daily : "work date"
    dim_source ||--o{ fct_calls : "lead source"
    dim_source ||--o{ fct_meetings : "lead source"
```

`fct_calls` has one row per dial with its pipeline flags and stage. `fct_meetings` has one row per booked meeting with its status and the lead's outcome in the CRM. `agent_daily` has one row per agent and day with logged time, for dials an hour. `dim_date` and `dim_source` are built in Power Query from the fact files. `pipeline_stage` is a seven-row table typed in M that gives the funnel its stages in order; it has no relationships, and a `SWITCH` measure returns the right count for each stage.

Leads are counted once at each stage they reached, whatever the number of calls:

```dax
Leads in Conversation = CALCULATE ( [Leads Dialed], fct_calls[is_conversation] = TRUE () )

Leads at Stage =
SWITCH ( SELECTEDVALUE ( pipeline_stage[stage_order] ),
    1, [Leads Dialed], 2, [Leads Picked Up], 3, [Leads in Conversation], 4, [Leads Open],
    5, [Leads Meeting Set], 6, [Leads Meeting Held], 7, [Leads Won] )
```

The weakest step compares each of an agent's six rates with the floor median and keeps the furthest below the flag line:

```dax
Weak Step =
VAR Steps = UNION (
    ROW ( "Step", "Pickup", "R", DIVIDE ( [Pickup Rate], [Median Pickup Rate] ) ),
    ROW ( "Step", "Conversation", "R", DIVIDE ( [Conversation Rate], [Median Conversation Rate] ) ),
    ...
    ROW ( "Step", "Win", "R", DIVIDE ( [Win Rate], [Median Win Rate] ) ) )
VAR Weakest = TOPN ( 1, FILTER ( Steps, [R] < 1 / 1.3 ), [R], ASC )
RETURN IF ( HASONEVALUE ( dim_agents[agent_id] ), MAXX ( Weakest, [Step] ) )
```

## Design choices

- **Dark navy and gold.** Calling floors put dashboards on wall screens, and a dark canvas reads well from across the room. Gold carries the pipeline and coral marks a leak: the biggest drop in the funnel, the no-show line, flagged agents and flagged cells. Nothing else is colored.
- **A chart for each question.** A funnel for where leads drop, a heatmap for how far each source gets (deeper gold for more of the dialed leads still in), a combo chart for meeting volume against the no-show rate, a scatter for booking against winning, and ranked bars for the conversation gap. The detail table is the last page, for the manager who wants every number.
- **Written for the person reading it.** Labels use the words agents use on the floor ("picked up", "open to more", "showed up"), and each title leads with the number that matters.
- **The median is the floor's, whatever is filtered.** Picking a team keeps the comparison against the whole floor, so a team lead sees their agents against the whole floor.
- **No scrolling anywhere.** All 22 agents fit in the table and the bar chart at 1280 by 720.

## Limitations

- Pickups include wrong numbers and gatekeepers, as the dialer records them. A purchased list with many wrong numbers looks better on pickups than it is.
- The quarter ends with 98 meetings still scheduled and leads still being decided, so the last weeks' show and win rates are based on fewer meetings.
- Dials an hour is blank when a lead source is picked, because logged time is not split by source.
- The flag ratio (1.3) is fixed in the model. A real deployment would keep it in a table the managers can edit, as the SQL project does with `ops.run_config`.

## Skills shown

- Translating a calling floor into a pipeline: stages defined from dialer dispositions, talk time and CRM outcomes
- Modeling: three dimensions derived in Power Query, a disconnected stage table typed in M, facts at the call, meeting and agent-day grains
- DAX: lead counts by stage with `DISTINCTCOUNT`, medians across agents with `MEDIANX`, a weakest-step rule built from `UNION` and `TOPN`, dynamic titles, measure-driven colors
- Report design: a custom dark theme, a chart type chosen for each question, consistent color meaning, nothing cropped or scrolling
- Validation of every total, rate and flagged agent against an independent SQL calculation
- Power BI project files (TMDL and PBIR) generated by a script, so every change shows up as a readable diff

## Open it

Needs [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop) (free, Windows).

**Quickest:** download [`CallCenterPipeline.pbix`](CallCenterPipeline.pbix) and open it. The data is saved inside the file, so every page works right away.

**From the project files**, to read or change the model and report as text:

1. Clone the repo and open `powerbi/call-center-agent-kpis/CallCenterPipeline.pbip`.
2. Go to **Transform data → Edit parameters** and set `DataFolder` to the full path of `powerbi/call-center-agent-kpis/data` on your machine.
3. Click **Refresh**.

The project files are written by [`_tools/build_callcenter.ps1`](../../_tools/build_callcenter.ps1) from the CSV exports of the [SQL project](../../sql/call-center-agent-kpis)'s `marts` tables (`_tools/export_marts.ps1 call-center-agent-kpis`).

## Structure

```
call-center-agent-kpis/
├── CallCenterPipeline.pbix              # the report with its data saved inside: open this first
├── CallCenterPipeline.pbip              # the project file, for editing as text
├── CallCenterPipeline.SemanticModel/    # tables, relationships and measures as TMDL text
├── CallCenterPipeline.Report/           # the three pages, visuals and theme as PBIR JSON
├── data/                                # CSV exports of the SQL project's published tables
└── images/                              # screenshots used in this README
```

`agent_pipeline.csv`, `lead_pipeline.csv` and `agent_scorecard.csv` are not loaded into the model. They are the SQL results the report is checked against.

## About the data

The data is synthetic. It follows the structure of the real sources: dialer call logs with dispositions and talk time, phone system login sessions, CRM leads with meeting dates and outcomes, and QA reviews. Agent names, leads and amounts are invented, and the patterns described above were planted so the analysis has something real to find.
