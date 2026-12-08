-- Quarter scorecard: activity, quality and what the client did with each agent's qualified leads.
-- ROLLUP adds a row per team and one for the whole floor. Flags compare each agent to the floor median.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.agent_outcomes, build.agent_scorecard;

-- What happened to every lead an agent marked Qualified.
SELECT
    f.agent_id,
    COUNT(*)                                                      AS qualified_leads,
    COUNT(CASE WHEN l.status = 'Won' THEN 1 END)                  AS won,
    COUNT(CASE WHEN l.status = 'Lost' THEN 1 END)                 AS lost,
    COUNT(CASE WHEN l.status = 'Rejected by Client' THEN 1 END)   AS rejected,
    COUNT(CASE WHEN l.status = 'Qualified' THEN 1 END)            AS still_open,
    COALESCE(SUM(l.deal_value), 0)                                AS won_revenue
INTO build.agent_outcomes
FROM build.fct_calls  AS f
JOIN staging.leads    AS l ON l.lead_id = f.lead_id
WHERE f.is_qualified = 1
GROUP BY f.agent_id;

WITH per_agent AS (
    SELECT
        a.team, a.agent_id, a.agent_name, a.hire_date,
        SUM(d.logged_seconds)        AS logged_seconds,
        SUM(d.dials)                 AS dials,
        SUM(d.contacts)              AS contacts,
        SUM(d.qualified)             AS qualified,
        SUM(d.contact_talk_seconds)  AS contact_talk_seconds,
        SUM(d.handle_seconds)        AS handle_seconds
    FROM staging.agents         AS a
    LEFT JOIN build.agent_daily AS d ON d.agent_id = a.agent_id
    GROUP BY a.team, a.agent_id, a.agent_name, a.hire_date
),
qa AS (
    SELECT agent_id, COUNT(*) AS qa_reviews, SUM(score) AS qa_points FROM staging.qa_scores GROUP BY agent_id
),
last_day AS (
    SELECT MAX(call_date) AS last_call_date FROM build.fct_calls
),
rolled AS (
    SELECT
        CASE WHEN GROUPING(p.team) = 1 THEN 'All agents' ELSE p.team END            AS team,
        CASE WHEN GROUPING(p.team) = 1 THEN 'floor total'
             WHEN GROUPING(p.agent_id) = 1 THEN 'team total' ELSE 'agent' END        AS row_type,
        p.agent_id,
        p.agent_name,
        CASE WHEN GROUPING(p.agent_id) = 0
             THEN DATEDIFF(day, MAX(p.hire_date), MAX(ld.last_call_date)) END        AS tenure_days,
        SUM(p.dials)                                                                AS dials,
        -- CAST to float: integer / integer would truncate to 0
        ROUND(CAST(SUM(p.dials) AS float) / NULLIF(SUM(p.logged_seconds) / 3600.0, 0), 1)       AS dials_per_hour,
        ROUND(CAST(SUM(p.contacts) AS float) / NULLIF(SUM(p.dials), 0), 3)                      AS contact_rate,
        ROUND(CAST(SUM(p.contact_talk_seconds) AS float) / NULLIF(SUM(p.contacts), 0), 0)       AS avg_talk_seconds,
        ROUND(CAST(SUM(p.handle_seconds) AS float) / NULLIF(SUM(p.logged_seconds), 0), 3)       AS occupancy,
        SUM(p.qualified)                                                                        AS qualified,
        ROUND(CAST(SUM(p.qualified) AS float) / NULLIF(SUM(p.contacts), 0), 3)                  AS qualification_rate,
        SUM(o.won)                                                                              AS won,
        ROUND(CAST(SUM(o.rejected) AS float) / NULLIF(SUM(o.won + o.lost + o.rejected), 0), 3)  AS client_reject_rate,
        ROUND(CAST(SUM(o.won) AS float) / NULLIF(SUM(o.won + o.lost + o.rejected), 0), 3)       AS close_rate,
        ROUND(CAST(SUM(o.won_revenue) AS float) / NULLIF(SUM(p.logged_seconds) / 3600.0, 0), 2) AS revenue_per_hour,
        ROUND(CAST(SUM(q.qa_points) AS float) / NULLIF(SUM(q.qa_reviews), 0), 1)                AS qa_score
    FROM per_agent                 AS p
    CROSS JOIN last_day            AS ld
    LEFT JOIN build.agent_outcomes AS o ON o.agent_id = p.agent_id
    LEFT JOIN qa                   AS q ON q.agent_id = p.agent_id
    GROUP BY ROLLUP (p.team, (p.agent_id, p.agent_name))
),
floor_medians AS (
    -- PERCENTILE_CONT is a window function in SQL Server: same value on every agent row, so take one
    SELECT DISTINCT
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY dials_per_hour)     OVER () AS med_dph,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY qualification_rate) OVER () AS med_qual,
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY client_reject_rate) OVER () AS med_reject
    FROM rolled WHERE row_type = 'agent'
)
SELECT
    r.*,
    CASE WHEN r.row_type = 'agent' THEN RANK() OVER (PARTITION BY r.row_type ORDER BY r.dials DESC) END            AS rank_by_dials,
    CASE WHEN r.row_type = 'agent' THEN RANK() OVER (PARTITION BY r.row_type ORDER BY r.revenue_per_hour DESC) END AS rank_by_revenue,
    CASE
        WHEN r.row_type <> 'agent'                                              THEN NULL
        WHEN r.tenure_days < cfg.new_hire_days                                  THEN 'New hire, ramping'
        WHEN r.qualification_rate > f.med_qual * cfg.flag_ratio
         AND r.client_reject_rate > f.med_reject * 2                            THEN 'Qualifies leads the client rejects'
        WHEN r.dials_per_hour > f.med_dph * cfg.flag_ratio
         AND r.qualification_rate < f.med_qual / cfg.flag_ratio                 THEN 'Dials fast, qualifies little'
    END                                                                         AS coaching_flag
INTO build.agent_scorecard
FROM rolled AS r
CROSS JOIN floor_medians AS f
CROSS JOIN ops.run_config AS cfg;
GO
