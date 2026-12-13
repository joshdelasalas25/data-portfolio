-- Full rebuild: load raw exports, clean, model agent KPIs, check, publish.
-- Run from the sql/ folder:  ./run.sh call-center-agent-kpis
-- Power BI reads the marts schema, which is only replaced after every blocking check passes.

:setvar db call_center_agent_kpis
:on error exit

SET NOCOUNT ON;
IF DB_ID('$(db)') IS NULL CREATE DATABASE [$(db)] COLLATE Latin1_General_100_CS_AS_SC;
GO
USE [$(db)];
GO

PRINT '1/5 config';
GO
:r sql/00_config.sql

PRINT '2/5 staging';
GO
:r sql/01_staging/00_functions.sql
:r sql/01_staging/01_load_raw.sql
:r sql/01_staging/02_calls.sql
:r sql/01_staging/03_sessions.sql
:r sql/01_staging/04_crm_and_qa.sql

PRINT '3/5 marts';
GO
:r sql/02_marts/01_fct_calls.sql
:r sql/02_marts/02_agent_daily.sql
:r sql/02_marts/03_agent_weekly.sql
:r sql/02_marts/04_agent_scorecard.sql
:r sql/02_marts/05_lead_funnel.sql
:r sql/02_marts/06_pipeline.sql

PRINT '4/5 data checks';
GO
:r sql/03_checks/01_checks.sql
:r sql/03_checks/02_gate.sql

PRINT '5/5 publish for Power BI';
GO
:r sql/04_publish/01_publish.sql
