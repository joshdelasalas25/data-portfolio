-- Quarter scorecard: activity, quality and what the client did with each agent's qualified leads.
-- ROLLUP adds a row per team and one for the whole floor. Flags compare each agent to the floor median.

-- What happened to every lead an agent marked Qualified.
CREATE OR REPLACE TABLE marts.agent_outcomes AS
SELECT
    f.agent_id,
    count(*)                                                   AS qualified_leads,
    count(*) FILTER (WHERE l.status = 'Won')                   AS won,
    count(*) FILTER (WHERE l.status = 'Lost')                  AS lost,
    count(*) FILTER (WHERE l.status = 'Rejected by Client')    AS rejected,
    count(*) FILTER (WHERE l.status = 'Qualified')             AS still_open,
    coalesce(sum(l.deal_value), 0)                             AS won_revenue
FROM marts.fct_calls  AS f
JOIN staging.leads    AS l USING (lead_id)
WHERE f.is_qualified
GROUP BY ALL;

CREATE OR REPLACE TABLE marts.agent_scorecard AS
WITH per_agent AS (
    SELECT
        a.team, a.agent_id, a.agent_name, a.hire_date,
        sum(d.logged_seconds)        AS logged_seconds,
        sum(d.dials)                 AS dials,
        sum(d.contacts)              AS contacts,
        sum(d.qualified)             AS qualified,
        sum(d.contact_talk_seconds)  AS contact_talk_seconds,
        sum(d.handle_seconds)        AS handle_seconds
    FROM staging.agents         AS a
    LEFT JOIN marts.agent_daily AS d USING (agent_id)
    GROUP BY ALL
),
qa AS (
    SELECT agent_id, count(*) AS qa_reviews, sum(score) AS qa_points FROM staging.qa_scores GROUP BY ALL
),
rolled AS (
    SELECT
        CASE WHEN grouping(p.team) = 1 THEN 'All agents' ELSE p.team END            AS team,
        CASE WHEN grouping(p.team) = 1 THEN 'floor total'
             WHEN grouping(p.agent_id) = 1 THEN 'team total' ELSE 'agent' END        AS row_type,
        p.agent_id,
        p.agent_name,
        CASE WHEN grouping(p.agent_id) = 0
             THEN date_diff('day', any_value(p.hire_date), (SELECT max(call_date) FROM marts.fct_calls)) END AS tenure_days,
        sum(p.dials)                                                                AS dials,
        round(sum(p.dials) / nullif(sum(p.logged_seconds) / 3600, 0), 1)            AS dials_per_hour,
        round(sum(p.contacts) / nullif(sum(p.dials), 0), 3)                         AS contact_rate,
        round(sum(p.contact_talk_seconds) / nullif(sum(p.contacts), 0))             AS avg_talk_seconds,
        round(sum(p.handle_seconds) / nullif(sum(p.logged_seconds), 0), 3)          AS occupancy,
        sum(p.qualified)                                                            AS qualified,
        round(sum(p.qualified) / nullif(sum(p.contacts), 0), 3)                     AS qualification_rate,
        sum(o.won)                                                                  AS won,
        round(sum(o.rejected) / nullif(sum(o.won + o.lost + o.rejected), 0), 3)     AS client_reject_rate,
        round(sum(o.won) / nullif(sum(o.won + o.lost + o.rejected), 0), 3)          AS close_rate,
        round(sum(o.won_revenue) / nullif(sum(p.logged_seconds) / 3600, 0), 2)      AS revenue_per_hour,
        round(sum(q.qa_points) / nullif(sum(q.qa_reviews), 0), 1)                   AS qa_score
    FROM per_agent               AS p
    LEFT JOIN marts.agent_outcomes AS o USING (agent_id)
    LEFT JOIN qa                 AS q USING (agent_id)
    GROUP BY ROLLUP (p.team, (p.agent_id, p.agent_name))
),
floor AS (
    SELECT
        median(dials_per_hour)      AS med_dph,
        median(qualification_rate)  AS med_qual,
        median(client_reject_rate)  AS med_reject
    FROM rolled WHERE row_type = 'agent'
)
SELECT
    r.*,
    CASE WHEN r.row_type = 'agent' THEN rank() OVER (PARTITION BY r.row_type ORDER BY r.dials DESC) END            AS rank_by_dials,
    CASE WHEN r.row_type = 'agent' THEN rank() OVER (PARTITION BY r.row_type ORDER BY r.revenue_per_hour DESC) END AS rank_by_revenue,
    CASE
        WHEN r.row_type <> 'agent'                                                    THEN NULL
        WHEN r.tenure_days < getvariable('new_hire_days')                            THEN 'New hire, ramping'
        WHEN r.qualification_rate > f.med_qual * getvariable('flag_ratio')
         AND r.client_reject_rate > f.med_reject * 2                                 THEN 'Qualifies leads the client rejects'
        WHEN r.dials_per_hour > f.med_dph * getvariable('flag_ratio')
         AND r.qualification_rate < f.med_qual / getvariable('flag_ratio')           THEN 'Dials fast, qualifies little'
    END                                                                              AS coaching_flag
FROM rolled AS r
CROSS JOIN floor AS f
ORDER BY r.team, r.row_type, r.revenue_per_hour DESC;
