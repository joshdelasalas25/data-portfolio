-- Full rebuild: load raw extracts, clean, model, check, export.
-- Run from the project root:  duckdb warehouse.duckdb -c ".read run_all.sql"
-- Safe to rerun: every object is rebuilt from the files in data/.

.bail on

.print [1/5] config
.read sql/00_config.sql

.print [2/5] staging: load and clean raw extracts
.read sql/01_staging/00_macros.sql
.read sql/01_staging/01_load_raw.sql
.read sql/01_staging/02_claims.sql
.read sql/01_staging/03_remittances.sql
.read sql/01_staging/04_reference.sql

.print [3/5] marts: reconciliation model
.read sql/02_marts/01_dimensions.sql
.read sql/02_marts/02_fct_claim_reconciliation.sql
.read sql/02_marts/03_ar_aging.sql
.read sql/02_marts/04_unmatched_remittances.sql
.read sql/02_marts/05_payer_scorecard.sql

.print [4/5] data checks
.read sql/03_checks/01_checks.sql
.read sql/03_checks/02_gate.sql

.print [5/5] export for Power BI
.read sql/04_export/01_export.sql
