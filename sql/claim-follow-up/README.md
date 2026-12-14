# Claim follow-up and collections in SQL

A SQL Server pipeline that turns a billing team's work-queue and activity exports into one model: what is stuck in the queue, who worked it, and which work brought in cash. The old dashboards counted notes per person. This model ties each rebill, appeal and call to the payment that followed.

I built the original claim control, biller productivity and patient collections dashboards for an insurance billing company that serves healthcare providers. This version runs on synthetic data with the same export fields.

![Claim follow-up scorecard](images/01_follow_up_scorecard.png)

## The problem

A billing company follows up on unpaid insurance claims and patient balances for three physician practices. The work lives in four exports:

- **Claim Control Worksheet:** every claim in the follow-up queue, with its reason code, payer, dates, billed amount, balance and snooze date
- **Claim User Productivity:** every note, rebill and appeal a biller logged
- **Guarantor Collections:** patient balances in the collections queue, with the assigned collector
- **Guarantor Productivity:** every statement, call and payment plan a collector logged

The team was ranked on notes per biller and calls per collector. A status note on a claim already in process at the payer looked the same on the leaderboard as an appeal that recovered $4,000, and nobody could see which claims had been touched many times and never fixed.

The exports had rows exported twice, the same biller under three spellings (`Brianna Holt`, `BRIANNA HOLT`, ` brianna holt `), two timestamp formats, `Denied?` written as Y, Yes or TRUE, reason codes in lowercase with stray spaces, and money as text like `$1,234.50`.

**Terms used here.** *Claim Control*: the follow-up work queue. *FURC*: the follow-up reason code on each queued claim. *Rebill*: correcting and resending a claim. *Appeal*: asking the payer to reverse a denial or underpayment. *Note*: a logged status check. *Snooze date*: the day a claim comes back onto a biller's list. *Guarantor*: the person responsible for a patient's balance.

## The pipeline

I added one source the original dashboards didn't use: the payments posted to each claim and each patient account.

1. **Load.** `BULK INSERT` lands every file as text with the source's column names.
2. **Clean.** SQL functions parse dates, timestamps, money and codes. Each person's spellings resolve to one key, displayed under the spelling they use most. Duplicates are removed, and unusable rows go to `ops.rejects` with the reason.
3. **Link work to cash.** Each insurance payment is credited to the last rebill or appeal on that claim in the 60 days before it. Notes get no credit.
4. **Model.**
   - `fct_claims`: one row per queued claim, with age, touches, notes, fixes, the last biller, and flags for overdue snoozes and notes-only claims
   - `fct_claim_activity`: one row per biller action, with the cash it earned
   - `biller_scorecard` and `biller_weekly`: volume next to cash, with a team row from `GROUPING SETS`
   - `fct_guarantor_accounts`, `fct_guarantor_activity` and `collector_scorecard`: how soon each guarantor was reached and what was collected
   - dimensions for staff, payer, follow-up reason, service center and date
5. **Check and publish.** Twelve data checks. A failed blocking check stops the run with `THROW`, and Power BI keeps reading the last good tables.

## Findings

The [collections dashboard](../../powerbi/claim-follow-up) ranks billers and collectors and lists the claims to work each week. Those rankings depend on what this pipeline adds, since the exports log work and payments separately.

**Linking work to cash reverses the leaderboard.** From July to December, $740,707 of payments are credited to specific rebills and appeals. By actions, Brianna Holt is the top biller with 4,492. By the cash after her fixes, she is last of six.

**Most of the busiest biller's work couldn't change the outcome.** 97% of her actions were status notes, and 62% were on claims already in process at the payer.

**Notes hide claims from the team.** Each note pushed a claim's snooze date out a week, which keeps it off the shared list. That's how 186 open claims ($127,394) that need a rebill or appeal have only ever had notes. Another 68 claims ($47,778) are more than a week past their snooze date and on nobody's list.

![Actions vs cash](images/02_actions_vs_cash.png)

![Notes only](images/04_notes_only.png)

## Checking the numbers

![Data checks](images/07_data_checks.png)

Every claim's exported balance must equal billed minus the payments and adjustments in the payments file, and every patient balance must equal the original balance minus patient payments. Another check confirms no payment is credited twice. The three warnings are the team's review lists: snoozed claims nobody picked up, claims that only got notes, and claims never billed.

## Limitations

- Crediting the last rebill or appeal within 60 days is a simple rule. A payment that follows two people's work goes entirely to the last one.
- Cash per working day favors billers assigned to high-dollar payers. A fair comparison would also split by queue assignment.
- Some payers need a status call before they release a claim. The data can't tell those calls from routine checks.
- The collector scorecard covers accounts that entered the queue at least 92 days before the export, so recent accounts are left out.

## The SQL

### Crediting each payment to one fix

From [`sql/02_marts/02_fct_claim_activity.sql`](sql/02_marts/02_fct_claim_activity.sql):

```sql
OUTER APPLY (
    SELECT TOP (1) a.act_at, a.user_key
    FROM staging.claim_activity AS a
    WHERE a.claim_no = p.claim_no
      AND a.activity_type IN ('Rebill', 'Appeal')
      AND CAST(a.act_at AS date) < p.post_date
      AND DATEDIFF(day, a.act_at, p.post_date) <= cfg.credit_window_days
    ORDER BY a.act_at DESC
) AS fix
```

### Cleaning the exports

![What staging did](images/08_clean_stats.png)

- 590 activity rows, 117 claim rows, 79 payment rows and 317 collector activity rows were duplicates and removed.
- 18 spellings of user names resolve to 6 billers.
- 40 activity rows were held back: 22 with an impossible timestamp (`13/45/2025`) and 18 logged against claim numbers that aren't in the queue.
- 14 claims in the queue have no bill date. They're kept, aged as "Not billed" and listed in a warning.

## Tools

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | 5,845 queued claims, 14,719 biller actions, 5,271 claim payments, 2,377 patient accounts and 10,562 collector activities, May to December 2025, synthetic |
| **Output** | 13 tables for Power BI: 4 facts, 5 dimensions, 4 summaries and scorecards |
| **Runs in** | under 10 seconds |

- `OUTER APPLY ... TOP (1)` to credit each payment to one action
- Window functions: `ROW_NUMBER()` for the last biller and each person's most common spelling, `COUNT(*) OVER (PARTITION BY ...)` for conflicting duplicates, `RANK()` for leaderboards
- `GROUPING SETS` for person and team rows in one query
- Scalar functions for cleaning, `TRY_CONVERT` with explicit styles for two timestamp formats
- `BULK INSERT` for CSV files, `FOR JSON` to keep each rejected row whole
- Run settings in a config table (as-of date, credit window, snooze grace, tolerances)
- Data checks with a blocking `THROW`, and a transactional publish with `ALTER SCHEMA ... TRANSFER`

## Run it

Needs [Docker](https://docs.docker.com/get-docker/).

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh claim-follow-up
```

The tables land in the `claim_follow_up` database. Connect at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)):

```sql
SELECT * FROM marts.biller_scorecard ORDER BY collected_per_day DESC;
```

Run settings are in [`sql/00_config.sql`](sql/00_config.sql). To run on real exports, replace the files in `data/` with files that have the same columns.

## Files

```
claim-follow-up/
├── data/                       # the exports
├── run_all.sql                 # runs every step in order
└── sql/
    ├── 00_config.sql           # run settings
    ├── 01_staging/             # functions, raw load, typed staging, rejects
    ├── 02_marts/               # dimensions, facts, biller and collector scorecards
    ├── 03_checks/              # data checks and the THROW gate
    └── 04_publish/             # build -> marts in one transaction
```

## About the data

Practices, payers, staff, guarantors and amounts are invented. The column names, aging buckets and follow-up reason structure follow the real Claim Control Worksheet, Claim User Productivity, Guarantor Collections and Guarantor Productivity exports. The payments files are my addition. The patterns above were planted.

## Same data in Power BI

The [collections dashboard](../../powerbi/claim-follow-up) reads these tables, and every value in its two scorecards and six queue cards matches them.
