# Cold call pipeline dashboard in Power BI

A three-page Power BI report for the manager of an outbound calling floor. It follows cold call leads from the first dial to a won deal, shows where they drop out, and names the step where each agent falls behind.

I managed outbound lead qualification teams of 20+ agents and built the agent KPI and pipeline reporting I used to run them. This version is rebuilt in Power BI on synthetic data.

![Clicking through the three pages, then picking the North team](images/00_demo.gif)

## The problem

The floor was measured on dials. The dialer counts calls, the phone system counts logged time, and the CRM records meetings and deals, so no report followed a lead from the first ring to a signed deal. An agent could top the dial board while losing most pickups in the first minute, or book meetings that never happened.

The manager asks three questions each week:

1. Where do leads drop out, and which lead sources are worth calling?
2. Which agents book meetings that turn into deals?
3. Which agent is weak at which step?

**Terms used here.** *Pickup*: someone answered, even a wrong number. *Conversation*: the person stayed on the line past the first minute, or asked to hear more. *Open*: they asked for a callback or agreed to a meeting. *Meeting set*: the agent booked a meeting with the client's sales team. *Show rate*: meetings that took place, out of those whose date has passed. *Win rate*: deals won, out of held meetings the client has ruled on. *Floor median*: the middle agent's rate at a step.

## The dashboard

Page 1 counts leads, each one once at the furthest stage it reached, so a lead called eight times still counts once. Pages 2 and 3 count calls per agent.

Each agent's rate at each step (pickup, conversation, open, meeting, show, win) is compared with the floor median for that step. An agent is flagged below the median divided by 1.3, the same rule the SQL project uses, and the table names the step where they fall furthest behind.

Titles, coral highlights and flags are DAX measures, so they recalculate when a team or lead source is picked.

## Findings

### Where do leads drop out, and which sources are worth calling?

![Pipeline page](images/01_pipeline.png)

| Stage | Leads |
|---|---:|
| Dialed | 33,306 |
| Picked up | 24,616 |
| Had a conversation | 18,405 |
| Open to more | 6,823 |
| Booked a meeting | 4,490 |
| Meeting held | 3,532 |
| Won | 1,249 |

The biggest drop is the pitch: only 37% of leads who talked were open to more. That's the step to work on with scripts and objection handling.

| Lead source | Leads that end in a won deal |
|---|---:|
| Referral | 6.2% |
| Web form | 5.1% |
| Purchased list | 1.4% |

Only 55% of purchased list leads ever pick up. The list supplies 40% of the leads and returns a quarter of the deals per lead that referrals do. Moving dials from it to web form leads would raise won deals without new hires.

One in five meetings that came due was a no-show (860 of 4,392). The rate climbs in the last weeks of the quarter because only meetings booked soonest have come due yet.

### Which agents book meetings that turn into deals?

![Coaching page](images/02_coaching.png)

Tyler Grant books 7.8 meetings per 100 dials, twice the floor's 4.0. He wins 11% of his held meetings against 38% for the floor, and 35% of his meetings are no-shows. The other agents sit between 3.0 and 5.3 meetings per 100 dials and 32% to 48% won.

Tyler is booking people who aren't ready to buy, and the client's sales team pays for those hours. I'd score meetings on what happens after them and coach Tyler on qualifying before he books.

### Which agent is weak at which step?

![Agent pipeline table](images/03_agent_pipeline.png)

| Agent | Weak step | Agent | Floor |
|---|---|---:|---:|
| Kevin Walsh | Pickup to conversation | 48% | 78% median |
| Sam Okafor | Open to meeting | 31% | 58% |
| Tyler Grant | Meeting to win | 11% | 38% |

Kevin dials the most (7,392, 13.2 an hour against 9.3), and his calls end in the first minute, so the dials buy few conversations. His coaching is the opening line. Sam gets people interested and doesn't ask for the meeting, which call reviews can fix. Every other agent is within the flag line at every step.

## Checking the numbers

A DAX query returns the same floor totals as the SQL `agent_pipeline` table (112,323 dials, 27,620 pickups, 20,928 conversations, 4,490 meetings set, 3,532 held, 860 no-shows, 1,249 won) and the same rate at every step. The lead funnel matches `lead_pipeline` stage by stage, and the three flagged agents and their steps match the SQL `weak_step` column.

## Design choices

- Black and gold, since calling floors put dashboards on wall screens and a dark canvas reads from across the room. Coral marks a leak: the biggest funnel drop, the no-show line, flagged agents and cells.
- A chart for each question: a funnel for drop-off, a heatmap for how far each source gets, a combo chart for meetings against no-shows, a scatter for booking against winning, and ranked bars for the conversation gap.
- Labels use the floor's words: "picked up", "open to more", "showed up".
- Picking a team keeps the median at the whole floor, so a team lead sees their agents against everyone.

## Limitations

- Pickups include wrong numbers and gatekeepers, as the dialer records them. A list with many wrong numbers looks better on pickups than it is.
- The quarter ends with 98 meetings still scheduled, so the last weeks' show and win rates rest on fewer meetings.
- Dials an hour is blank when a lead source is picked, because logged time isn't split by source.
- The flag ratio (1.3) is fixed in the model. In production I'd keep it in a table the managers can edit, as the SQL project does.

## The DAX and data model

### Data model

![Star schema: Calls and Meetings join Lead Source, Agents and Date; Agent Daily joins Agents and Date; Pipeline Stage has no relationships](images/data_model.svg)

`Date` and `Lead Source` are built in Power Query from the fact files. `Pipeline Stage` is a seven-row table typed in M that gives the funnel its order. It has no relationships, and a `SWITCH` measure returns the count for each stage:

```dax
Leads in Conversation = CALCULATE ( [Leads Dialed], Calls[is_conversation] = TRUE () )

Leads at Stage =
SWITCH ( SELECTEDVALUE ( 'Pipeline Stage'[stage_order] ),
    1, [Leads Dialed], 2, [Leads Picked Up], 3, [Leads in Conversation], 4, [Leads Open],
    5, [Leads Meeting Set], 6, [Leads Meeting Held], 7, [Leads Won] )
```

### Benchmarking against the floor

Every agent rate is read against the floor median for the same step:

```dax
Median Conversation Rate = MEDIANX ( ALL ( Agents ), [Conversation Rate] )
```

`ALL ( Agents )` removes only the agent filter, so team, lead source and date filters still apply. A median keeps one extreme agent from pulling the benchmark.

The weak step divides each of an agent's six rates by its median and keeps the one furthest below the flag line:

```dax
Weak Step =
VAR Steps = UNION (
    ROW ( "Step", "Pickup", "R", DIVIDE ( [Pickup Rate], [Median Pickup Rate] ) ),
    ROW ( "Step", "Conversation", "R", DIVIDE ( [Conversation Rate], [Median Conversation Rate] ) ),
    ...
    ROW ( "Step", "Win", "R", DIVIDE ( [Win Rate], [Median Win Rate] ) ) )
VAR Weakest = TOPN ( 1, FILTER ( Steps, [R] < 1 / 1.3 ), [R], ASC )
RETURN IF ( HASONEVALUE ( Agents[agent_id] ), MAXX ( Weakest, [Step] ) )
```

Colors use the same median and flag line, so the table, the colors and the titles always point at the same agents:

```dax
Color Conversation Bar =
IF ( DIVIDE ( [Conversation Rate], [Median Conversation Rate] ) < 1 / 1.3, "#EF6F5E", "#D9A93E" )
```

## Tools

| | |
|---|---|
| **Built with** | Power BI Desktop (PBIP project: TMDL semantic model, PBIR report), DAX, Power Query |
| **Data** | One quarter of outbound calling: 112,323 dials to 33,306 leads, 4,490 booked meetings, 1,385 agent days, 22 agents, synthetic |
| **Model** | 4 dimensions (3 built in Power Query, 1 typed in M), 3 fact tables, 74 measures (47 KPIs, 8 dynamic titles and headers, 19 color rules) |
| **Audience** | The floor manager and team leads, each week |

- Pipeline stages defined from dialer dispositions, talk time and CRM outcomes
- Facts at the call, meeting and agent-day grains, plus a disconnected stage table
- DAX: `DISTINCTCOUNT` for leads by stage, `MEDIANX` across agents, a weakest-step rule built from `UNION` and `TOPN`, dynamic titles, colors from measures
- A custom dark theme with one chart type chosen per question
- Model and report generated by a script as text (TMDL and PBIR), so changes show up in git diffs

## Open it

Open [`CallCenterPipeline.pbix`](CallCenterPipeline.pbix) in [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop).

To work from the text files instead, open `CallCenterPipeline.pbip`, set the `DataFolder` parameter to this folder's `data/` path, and refresh.

## Files

```
call-center-agent-kpis/
├── CallCenterPipeline.pbix              # report with data
├── CallCenterPipeline.pbip              # project file
├── CallCenterPipeline.SemanticModel/    # tables, relationships and measures (TMDL)
├── CallCenterPipeline.Report/           # three pages, visuals and theme (PBIR)
├── data/                                # CSV exports of the SQL project's tables
└── images/
```

`agent_pipeline.csv`, `lead_pipeline.csv` and `agent_scorecard.csv` aren't loaded into the model. They're the SQL results the report is checked against.

## About the data

Agent names, leads and amounts are invented. The tables follow the real sources: dialer call logs with dispositions and talk time, phone system login sessions, CRM leads with meeting dates and outcomes, and QA reviews. The patterns above were planted.

## Same data in SQL

The [call center agent KPIs SQL project](../../sql/call-center-agent-kpis) joins the dialer, phone system, CRM and QA exports and checks them before publishing. This report reads its tables.
