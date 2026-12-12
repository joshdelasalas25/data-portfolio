-- A/R snapshot: open balance per charge at every month-end, split insurance vs patient and aged
-- from the date of service. Rebuilt from the ledger, so A/R history exists even for months the
-- system's report was never saved. The latest month must tie out to the system's month-end report.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.fct_ar_snapshot;

WITH month_ends AS (
    SELECT DISTINCT month_end FROM build.dim_date CROSS JOIN ops.run_config AS cfg
    WHERE month_end BETWEEN cfg.snapshot_start AND cfg.as_of_date
),
as_of_month AS (
    SELECT
        m.month_end,
        t.charge_sid,
        SUM(t.charge_amount)                                                            AS net_charge,
        SUM(CASE WHEN t.resp_party = 'Insurance' THEN t.receipt_amount + t.adjustment_amount ELSE 0 END) AS ins_cleared,
        SUM(CASE WHEN t.resp_party = 'Guarantor' THEN t.receipt_amount + t.adjustment_amount ELSE 0 END) AS guar_cleared,
        SUM(COALESCE(t.pat_resp_amount, 0))                                             AS patient_resp
    FROM month_ends AS m
    JOIN build.fct_transactions AS t ON t.post_date <= m.month_end
    GROUP BY m.month_end, t.charge_sid
),
split AS (
    SELECT
        a.month_end, a.charge_sid,
        CASE WHEN py.financial_class = 'Self-pay' THEN a.net_charge ELSE a.patient_resp END AS patient_assigned,
        a.net_charge, a.ins_cleared, a.guar_cleared
    FROM as_of_month AS a
    JOIN build.fct_charges AS c ON c.charge_sid = a.charge_sid
    JOIN build.dim_payer AS py ON py.plan_code = c.plan_code
)
SELECT
    s.month_end,
    s.charge_sid,
    c.practice_code, c.svc_cntr_code, c.provider_id, c.plan_code, c.procedure_code, c.service_date,
    DATEDIFF(day, c.service_date, s.month_end)                                    AS age_days,
    b.aging_bucket,
    b.aging_bucket_order,
    s.net_charge - s.patient_assigned - s.ins_cleared                             AS ins_balance,
    s.patient_assigned - s.guar_cleared                                           AS patient_balance,
    s.net_charge - s.ins_cleared - s.guar_cleared                                 AS total_balance
INTO build.fct_ar_snapshot
FROM split AS s
JOIN build.fct_charges AS c ON c.charge_sid = s.charge_sid
CROSS APPLY (SELECT DATEDIFF(day, c.service_date, s.month_end) AS d) AS a
CROSS APPLY (SELECT
        CASE WHEN a.d <= 30 THEN '0-30' WHEN a.d <= 60 THEN '31-60' WHEN a.d <= 90 THEN '61-90'
             WHEN a.d <= 120 THEN '91-120' ELSE 'Over 120' END AS aging_bucket,
        CASE WHEN a.d <= 30 THEN 1 WHEN a.d <= 60 THEN 2 WHEN a.d <= 90 THEN 3
             WHEN a.d <= 120 THEN 4 ELSE 5 END AS aging_bucket_order) AS b
WHERE ABS(s.net_charge - s.patient_assigned - s.ins_cleared) >= 0.005   -- keep only charges with something open
   OR ABS(s.patient_assigned - s.guar_cleared) >= 0.005;

CREATE CLUSTERED INDEX ix_ar_snap ON build.fct_ar_snapshot (month_end, charge_sid);
GO
