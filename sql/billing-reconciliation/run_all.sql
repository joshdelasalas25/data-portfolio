-- Full rebuild: load raw extracts, clean, model, check, publish.
-- Run from the sql/ folder:  ./run.sh billing-reconciliation
-- Safe to rerun: every object is rebuilt from the files in data/. Power BI reads the marts schema,
-- which is only replaced after every blocking check passes.

:setvar db billing_reconciliation
:on error exit

SET NOCOUNT ON;
-- case- and accent-sensitive, like the source systems: 'SUMMIT' and 'Summit' are different raw values
IF DB_ID('$(db)') IS NULL CREATE DATABASE [$(db)] COLLATE Latin1_General_100_CS_AS_SC;
GO
USE [$(db)];
GO

PRINT '1/5 config';
GO
:r sql/00_config.sql

PRINT '2/5 staging: load and clean raw extracts';
GO
:r sql/01_staging/00_functions.sql
:r sql/01_staging/01_load_raw.sql
:r sql/01_staging/02_claims.sql
:r sql/01_staging/03_remittances.sql
:r sql/01_staging/04_reference.sql

PRINT '3/5 marts: reconciliation model';
GO
:r sql/02_marts/01_dimensions.sql
:r sql/02_marts/02_fct_claim_reconciliation.sql
:r sql/02_marts/03_ar_aging.sql
:r sql/02_marts/04_unmatched_remittances.sql
:r sql/02_marts/05_payer_scorecard.sql

PRINT '4/5 data checks';
GO
:r sql/03_checks/01_checks.sql
:r sql/03_checks/02_gate.sql

PRINT '5/5 publish for Power BI';
GO
:r sql/04_publish/01_publish.sql
