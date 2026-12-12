-- Full rebuild: load the claim follow-up and patient collections exports, clean, model, check, publish.
-- Run from the sql/ folder:  ./run.sh claim-follow-up
-- Safe to rerun: every object is rebuilt from the files in data/. Power BI reads the marts schema,
-- which is only replaced after every blocking check passes.

:setvar db claim_follow_up
:on error exit

SET NOCOUNT ON;
-- case-sensitive like the source system
IF DB_ID('$(db)') IS NULL CREATE DATABASE [$(db)] COLLATE Latin1_General_100_CS_AS_SC;
GO
USE [$(db)];
GO

PRINT '1/5 config';
GO
:r sql/00_config.sql

PRINT '2/5 staging: load and clean raw exports';
GO
:r sql/01_staging/00_functions.sql
:r sql/01_staging/01_load_raw.sql
:r sql/01_staging/02_reference.sql
:r sql/01_staging/03_claims.sql
:r sql/01_staging/04_claim_activity.sql
:r sql/01_staging/05_claim_payments.sql
:r sql/01_staging/06_guarantor.sql

PRINT '3/5 marts: work queue, productivity and collections model';
GO
:r sql/02_marts/01_dimensions.sql
:r sql/02_marts/02_fct_claim_activity.sql
:r sql/02_marts/03_fct_claims.sql
:r sql/02_marts/04_biller_scorecard.sql
:r sql/02_marts/05_fct_guarantor.sql
:r sql/02_marts/06_collector_scorecard.sql

PRINT '4/5 data checks';
GO
:r sql/03_checks/01_checks.sql
:r sql/03_checks/02_gate.sql

PRINT '5/5 publish for Power BI';
GO
:r sql/04_publish/01_publish.sql
