-- Files for Power BI (Parquet) and anyone else (CSV). Overwritten on every successful run.

COPY marts.fct_claim_reconciliation TO 'output/fct_claim_reconciliation.parquet' (FORMAT parquet);
COPY marts.dim_payer                TO 'output/dim_payer.parquet'                (FORMAT parquet);
COPY marts.dim_provider             TO 'output/dim_provider.parquet'             (FORMAT parquet);
COPY marts.dim_date                 TO 'output/dim_date.parquet'                 (FORMAT parquet);
COPY marts.ar_aging                 TO 'output/ar_aging.parquet'                 (FORMAT parquet);
COPY marts.payer_monthly            TO 'output/payer_monthly.parquet'            (FORMAT parquet);
COPY marts.payer_scorecard          TO 'output/payer_scorecard.csv'              (HEADER);
COPY marts.unmatched_remittances    TO 'output/unmatched_remittances.csv'        (HEADER);
COPY ops.rejects                    TO 'output/rejects.csv'                      (HEADER);
COPY ops.check_results              TO 'output/check_results.csv'                (HEADER);

UPDATE ops.run_log
SET finished_at = current_timestamp, status = 'success'
WHERE run_id = (SELECT max(run_id) FROM ops.run_log);
