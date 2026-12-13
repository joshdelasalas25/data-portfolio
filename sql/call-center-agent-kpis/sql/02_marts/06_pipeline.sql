-- The cold call pipeline, stage by stage:
--   dial -> pickup -> conversation -> open -> meeting set -> meeting held -> won
-- fct_meetings has one row per meeting an agent booked. agent_pipeline counts every stage per agent,
-- with team and floor totals, and names the step where each agent falls furthest below the floor.
-- lead_pipeline follows each lead to the furthest stage it reached, by lead source.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_meetings, build.agent_pipeline, build.lead_pipeline;

-- One row per meeting booked: who set it, when it was due, whether the lead showed up, what the client did.
SELECT
    f.call_id,
    f.agent_id,
    f.lead_id,
    f.source,
    f.call_date                                         AS set_date,
    CAST(l.meeting_ts AS date)                          AS meeting_date,
    l.meeting_status,                                   -- Held, No Show, Scheduled
    l.status                                            AS lead_status,
    CASE WHEN l.status = 'Won' THEN l.deal_value END    AS won_revenue
INTO build.fct_meetings
FROM build.fct_calls AS f
JOIN staging.leads   AS l ON l.lead_id = f.lead_id
WHERE f.is_qualified = 1;

WITH calls AS (
    SELECT
        agent_id,
        COUNT(*)                                             AS dials,
        COUNT(CASE WHEN is_pickup = 1 THEN 1 END)            AS pickups,
        COUNT(CASE WHEN is_conversation = 1 THEN 1 END)      AS conversations,
        COUNT(CASE WHEN call_stage = '3. Denied' THEN 1 END) AS denied,
        COUNT(CASE WHEN is_open = 1 THEN 1 END)              AS open_to_talk,
        COUNT(CASE WHEN is_qualified = 1 THEN 1 END)         AS meetings_set
    FROM build.fct_calls
    GROUP BY agent_id
),
meetings AS (
    SELECT
        agent_id,
        COUNT(CASE WHEN meeting_status = 'Held' THEN 1 END)                              AS meetings_held,
        COUNT(CASE WHEN meeting_status = 'No Show' THEN 1 END)                           AS no_shows,
        -- held meetings the client has ruled on; the rest are still waiting for a decision
        COUNT(CASE WHEN meeting_status = 'Held' AND lead_status <> 'Qualified' THEN 1 END) AS meetings_decided,
        COUNT(CASE WHEN lead_status = 'Won' THEN 1 END)                                  AS won,
        COALESCE(SUM(won_revenue), 0)                                                    AS won_revenue
    FROM build.fct_meetings
    GROUP BY agent_id
),
rolled AS (
    SELECT
        CASE WHEN GROUPING(a.team) = 1 THEN 'All agents' ELSE a.team END             AS team,
        CASE WHEN GROUPING(a.team) = 1 THEN 'floor total'
             WHEN GROUPING(a.agent_id) = 1 THEN 'team total' ELSE 'agent' END         AS row_type,
        a.agent_id,
        a.agent_name,
        SUM(c.dials)            AS dials,
        SUM(c.pickups)          AS pickups,
        SUM(c.conversations)    AS conversations,
        SUM(c.denied)           AS denied,
        SUM(c.open_to_talk)     AS open_to_talk,
        SUM(c.meetings_set)     AS meetings_set,
        SUM(m.meetings_held)    AS meetings_held,
        SUM(m.no_shows)         AS no_shows,
        SUM(m.meetings_decided) AS meetings_decided,
        SUM(m.won)              AS won,
        SUM(m.won_revenue)      AS won_revenue
    FROM staging.agents   AS a
    LEFT JOIN calls       AS c ON c.agent_id = a.agent_id
    LEFT JOIN meetings    AS m ON m.agent_id = a.agent_id
    GROUP BY ROLLUP (a.team, (a.agent_id, a.agent_name))
),
rates AS (
    -- each step as a share of the step before it; CAST to float so integer division can't truncate
    SELECT
        *,
        ROUND(CAST(pickups AS float)       / NULLIF(dials, 0), 3)                     AS pickup_rate,
        ROUND(CAST(conversations AS float) / NULLIF(pickups, 0), 3)                   AS conversation_rate,
        ROUND(CAST(open_to_talk AS float)  / NULLIF(conversations, 0), 3)             AS open_rate,
        ROUND(CAST(meetings_set AS float)  / NULLIF(open_to_talk, 0), 3)              AS meeting_rate,
        ROUND(CAST(meetings_held AS float) / NULLIF(meetings_held + no_shows, 0), 3)  AS show_rate,
        ROUND(CAST(won AS float)           / NULLIF(meetings_decided, 0), 3)          AS win_rate,
        ROUND(CAST(meetings_set AS float)  / NULLIF(dials, 0) * 100, 2)               AS meetings_per_100_dials
    FROM rolled
),
floor_medians AS (
    SELECT DISTINCT
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pickup_rate)       OVER () AS med_pickup,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY conversation_rate) OVER () AS med_conversation,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY open_rate)         OVER () AS med_open,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY meeting_rate)      OVER () AS med_meeting,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY show_rate)         OVER () AS med_show,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY win_rate)          OVER () AS med_win
    FROM rates WHERE row_type = 'agent'
),
weakest AS (
    -- the step where the agent is furthest below the floor median, as a share of that median.
    -- Named only when it is below median / flag_ratio, the same bar the scorecard's coaching flags use.
    SELECT r.agent_id, s.step, s.vs_floor,
           ROW_NUMBER() OVER (PARTITION BY r.agent_id ORDER BY s.vs_floor) AS rn
    FROM rates AS r
    CROSS JOIN floor_medians AS f
    CROSS JOIN ops.run_config AS cfg
    CROSS APPLY (VALUES
        ('Pickup',       r.pickup_rate       / NULLIF(f.med_pickup, 0)),
        ('Conversation', r.conversation_rate / NULLIF(f.med_conversation, 0)),
        ('Open',         r.open_rate         / NULLIF(f.med_open, 0)),
        ('Meeting set',  r.meeting_rate      / NULLIF(f.med_meeting, 0)),
        ('Show',         r.show_rate         / NULLIF(f.med_show, 0)),
        ('Win',          r.win_rate          / NULLIF(f.med_win, 0))
    ) AS s(step, vs_floor)
    WHERE r.row_type = 'agent'
      AND s.vs_floor < 1 / cfg.flag_ratio
)
SELECT
    r.*,
    w.step                    AS weak_step,
    ROUND(w.vs_floor, 2)      AS weak_step_vs_floor   -- 0.60 = 40% below the floor median
INTO build.agent_pipeline
FROM rates AS r
LEFT JOIN weakest AS w ON w.agent_id = r.agent_id AND w.rn = 1 AND r.row_type = 'agent';

-- Lead level: the furthest stage each lead reached, by source and for all sources.
WITH per_lead AS (
    SELECT
        lead_id,
        source,
        MAX(CAST(is_pickup AS int))       AS picked_up,
        MAX(CAST(is_conversation AS int)) AS conversation,
        MAX(CAST(is_open AS int))         AS open_to_talk,
        MAX(CAST(is_qualified AS int))    AS meeting_set
    FROM build.fct_calls
    GROUP BY lead_id, source
),
counts AS (
    SELECT
        CASE WHEN GROUPING(p.source) = 1 THEN 'All sources' ELSE p.source END AS source,
        COUNT(*)                                                    AS dialed,
        SUM(p.picked_up)                                            AS picked_up,
        SUM(p.conversation)                                         AS conversation,
        SUM(p.open_to_talk)                                         AS open_to_talk,
        SUM(p.meeting_set)                                          AS meeting_set,
        SUM(CASE WHEN l.meeting_status = 'Held' THEN 1 ELSE 0 END)  AS meeting_held,
        SUM(CASE WHEN l.status = 'Won' THEN 1 ELSE 0 END)           AS won
    FROM per_lead AS p
    JOIN staging.leads AS l ON l.lead_id = p.lead_id
    GROUP BY ROLLUP (p.source)
)
SELECT
    c.source,
    s.stage_order,
    s.stage,
    s.leads,
    ROUND(CAST(s.leads AS float) / NULLIF(LAG(s.leads) OVER (PARTITION BY c.source ORDER BY s.stage_order), 0), 3) AS share_of_previous,
    ROUND(CAST(s.leads AS float) / c.dialed, 4)                                                                     AS share_of_dialed
INTO build.lead_pipeline
FROM counts AS c
CROSS APPLY (VALUES
    (1, 'Dialed',       c.dialed),
    (2, 'Picked up',    c.picked_up),
    (3, 'Conversation', c.conversation),
    (4, 'Open',         c.open_to_talk),
    (5, 'Meeting set',  c.meeting_set),
    (6, 'Meeting held', c.meeting_held),
    (7, 'Won',          c.won)
) AS s(stage_order, stage, leads);
GO
