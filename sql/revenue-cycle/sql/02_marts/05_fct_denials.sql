-- Denial fact: one row per denied charge line, with what happened next. Open denials are aged
-- from the date of service and flagged when the payer's filing limit is close.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_denials;

SELECT
    d.charge_sid,
    d.claim_number,
    d.denial_date,
    d.reason_code,
    d.reason_desc,
    d.denial_group,
    c.practice_code, c.svc_cntr_code, c.provider_id, c.plan_code, c.procedure_code, c.service_date,
    c.net_charge                                                       AS denied_amount,
    DATEDIFF(day, c.service_date, d.denial_date)                       AS days_service_to_denial,
    o.outcome,
    o.resolved_date,
    -- open denials only: how old, which review bucket, how long until the filing limit
    CASE WHEN o.outcome = 'Open' THEN DATEDIFF(day, c.service_date, cfg.as_of_date) END AS open_age_days,
    CASE WHEN o.outcome <> 'Open' THEN NULL
         WHEN DATEDIFF(day, c.service_date, cfg.as_of_date) < 60  THEN 'Under 60'
         WHEN DATEDIFF(day, c.service_date, cfg.as_of_date) <= 75 THEN '60-75'
         WHEN DATEDIFF(day, c.service_date, cfg.as_of_date) <= 90 THEN '76-90'
         WHEN DATEDIFF(day, c.service_date, cfg.as_of_date) <= 120 THEN '91-120'
         ELSE 'Over 120' END                                           AS open_age_range,
    CASE WHEN o.outcome = 'Open'
         THEN py.timely_filing_days - DATEDIFF(day, c.service_date, cfg.as_of_date) END AS days_left_to_refile,
    -- open and still fixable, but the refile window closes within filing_risk_days: work these first
    CAST(CASE WHEN o.outcome = 'Open'
              AND py.timely_filing_days - DATEDIFF(day, c.service_date, cfg.as_of_date) BETWEEN 0 AND cfg.filing_risk_days - 1
              THEN 1 ELSE 0 END AS bit)                                AS at_filing_risk,
    -- open, and the payer's filing limit has already passed: likely lost unless appealed
    CAST(CASE WHEN o.outcome = 'Open'
              AND py.timely_filing_days - DATEDIFF(day, c.service_date, cfg.as_of_date) < 0
              THEN 1 ELSE 0 END AS bit)                                AS past_filing_limit
INTO build.fct_denials
FROM staging.denials AS d
JOIN build.fct_charges AS c ON c.charge_sid = d.charge_sid
JOIN build.dim_payer AS py ON py.plan_code = c.plan_code
CROSS JOIN ops.run_config AS cfg
CROSS APPLY (
    -- paid after the denial = overturned on appeal or corrected claim; written off = lost
    SELECT TOP 1 x.outcome, x.resolved_date FROM (
        SELECT 'Overturned' AS outcome, MIN(t.post_date) AS resolved_date, 1 AS pri
        FROM build.fct_transactions AS t
        WHERE t.charge_sid = d.charge_sid AND t.record_type = 'Payment' AND t.resp_party = 'Insurance'
          AND t.post_date >= d.denial_date
        HAVING COUNT(*) > 0
        UNION ALL
        SELECT 'Written off', MIN(t.post_date), 2
        FROM build.fct_transactions AS t
        WHERE t.charge_sid = d.charge_sid AND t.adjustment_category = 'Denial write-off'
        HAVING COUNT(*) > 0
        UNION ALL
        SELECT 'Open', NULL, 3
    ) AS x ORDER BY x.pri
) AS o;
GO
