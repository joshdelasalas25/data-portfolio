-- Full rebuild: load raw files, clean, model unit economics, check, export.
-- Run from the project root:  duckdb warehouse.duckdb -c ".read run_all.sql"

.bail on

.print [1/5] config
.read sql/00_config.sql

.print [2/5] staging
.read sql/01_staging/00_macros.sql
.read sql/01_staging/01_load_raw.sql
.read sql/01_staging/02_marketing.sql
.read sql/01_staging/03_product.sql
.read sql/01_staging/04_billing.sql

.print [3/5] marts
.read sql/02_marts/01_fct_users.sql
.read sql/02_marts/02_adset_monthly.sql
.read sql/02_marts/03_cohort_retention.sql
.read sql/02_marts/04_unit_economics.sql
.read sql/02_marts/05_ai_cost.sql

.print [4/5] data checks
.read sql/03_checks/01_checks.sql
.read sql/03_checks/02_gate.sql

.print [5/5] export
.read sql/04_export/01_export.sql
