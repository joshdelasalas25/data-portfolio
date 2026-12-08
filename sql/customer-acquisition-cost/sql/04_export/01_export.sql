-- Files for Power BI (Parquet) and anyone else (CSV). Overwritten on every successful run.

COPY marts.fct_users           TO 'output/fct_users.parquet'           (FORMAT parquet);
COPY marts.adset_monthly       TO 'output/adset_monthly.parquet'       (FORMAT parquet);
COPY marts.kpi_monthly         TO 'output/kpi_monthly.parquet'         (FORMAT parquet);
COPY marts.cohort_retention    TO 'output/cohort_retention.parquet'    (FORMAT parquet);
COPY marts.ai_cost_monthly     TO 'output/ai_cost_monthly.parquet'     (FORMAT parquet);
COPY marts.unit_economics      TO 'output/unit_economics.csv'          (HEADER);
COPY marts.provider_comparison TO 'output/provider_comparison.csv'     (HEADER);
COPY ops.check_results         TO 'output/check_results.csv'           (HEADER);

UPDATE ops.run_log SET finished_at = current_timestamp, status = 'success'
WHERE run_id = (SELECT max(run_id) FROM ops.run_log);
