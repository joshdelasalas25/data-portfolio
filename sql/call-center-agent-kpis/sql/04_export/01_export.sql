-- Files for Power BI (Parquet) and anyone else (CSV). Overwritten on every successful run.

COPY marts.fct_calls          TO 'output/fct_calls.parquet'        (FORMAT parquet);
COPY marts.agent_daily        TO 'output/agent_daily.parquet'      (FORMAT parquet);
COPY marts.agent_weekly       TO 'output/agent_weekly.parquet'     (FORMAT parquet);
COPY staging.agents           TO 'output/dim_agents.parquet'       (FORMAT parquet);
COPY marts.agent_scorecard    TO 'output/agent_scorecard.csv'      (HEADER);
COPY marts.contact_by_attempt TO 'output/contact_by_attempt.csv'   (HEADER);
COPY marts.speed_to_lead      TO 'output/speed_to_lead.csv'        (HEADER);
COPY marts.contact_heatmap    TO 'output/contact_heatmap.csv'      (HEADER);
COPY ops.check_results        TO 'output/check_results.csv'        (HEADER);

UPDATE ops.run_log SET finished_at = current_timestamp, status = 'success'
WHERE run_id = (SELECT max(run_id) FROM ops.run_log);
