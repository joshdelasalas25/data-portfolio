-- Full rebuild: load raw exports, clean, model agent KPIs, check, export.
-- Run from the project root:  duckdb warehouse.duckdb -c ".read run_all.sql"

.bail on

.print [1/5] config
.read sql/00_config.sql

.print [2/5] staging
.read sql/01_staging/00_macros.sql
.read sql/01_staging/01_load_raw.sql
.read sql/01_staging/02_calls.sql
.read sql/01_staging/03_sessions.sql
.read sql/01_staging/04_crm_and_qa.sql

.print [3/5] marts
.read sql/02_marts/01_fct_calls.sql
.read sql/02_marts/02_agent_daily.sql
.read sql/02_marts/03_agent_weekly.sql
.read sql/02_marts/04_agent_scorecard.sql
.read sql/02_marts/05_lead_funnel.sql

.print [4/5] data checks
.read sql/03_checks/01_checks.sql
.read sql/03_checks/02_gate.sql

.print [5/5] export
.read sql/04_export/01_export.sql
