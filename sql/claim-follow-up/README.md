# Claim follow-up and collections in SQL

Turns a billing team's work-queue and activity exports into one model that shows what is stuck in the queue, which billers and collectors work it, and which of that work turns into cash. The old dashboards counted notes per person. This one ties each rebill, appeal and call to the payment that followed.

Based on the claim control, biller productivity and patient collections dashboards I built for an insurance billing company that serves healthcare providers, rebuilt here on synthetic data with the same export fields.

![Claim follow-up scorecard](images/01_follow_up_scorecard.png)

## The problem

A billing company follows up on unpaid insurance claims and patient balances for three physician practices. The work lives in four exports:

- **Claim Control Worksheet:** every claim in the follow-up queue, with its reason code, payer, dates, billed amount, current balance and snooze date.
- **Claim User Productivity:** every note, rebill and appeal a biller logged, with a timestamp.
- **Guarantor Collections:** patient balances in the collections queue, with the assigned collector and the date each one came in.
- **Guarantor Productivity:** every statement, call and payment plan a collector logged, with the result.

The team was ranked by activity counts: notes per biller, calls per collector. Activity is easy to count and easy to inflate. A status note on a claim that is already in process at the payer looks the same on a leaderboard as an appeal that recovers $4,000. Nobody could see which work brought in cash, or which claims had been touched many times and never fixed.

The exports also had the usual mess: rows exported twice, the same biller under three spellings (`Brianna Holt`, `BRIANNA HOLT`, ` brianna holt `), two timestamp formats, `Denied?` written as Y, Yes or TRUE, reason codes in lowercase with stray spaces, and money as text like `$1,234.50`.

**Terms used here.** *Claim Control*: the follow-up work queue. A claim lands in it when a payer hasn't paid, has denied it, or the clearinghouse rejected it. *FURC*: the follow-up reason code on each queued claim, such as no record of claim or denied for authorization. *Rebill*: correcting and resending a claim. *Appeal*: asking the payer to reverse a denial or an underpayment. *Note*: a logged status check; it records work but changes nothing at the payer. *Snooze date*: the day a claim should come back onto a biller's list. *Guarantor*: the person responsible for a patient's balance. *Filing limit*: the days a payer accepts a claim; after it, the money is lost.

## The pipeline

A SQL pipeline that loads the exports, cleans them, links work to cash and checks its own totals before publishing. I added one source the dashboards didn't use: the payments posted to each claim and each patient account, so work can be tied to what came in.

1. **Load.** `BULK INSERT` lands every file as text with the source's own column names.
2. **Clean.** Reusable functions parse dates, timestamps, money and codes. Each person's spellings resolve to one key, and the display name is the spelling they most often appear under. Duplicates are removed; unusable rows go to `ops.rejects` with the reason and the original row.
3. **Link work to cash.** Each insurance payment is credited to the last rebill or appeal on that claim in the 60 days before it. Notes never get credit, because a note doesn't change anything at the payer.
4. **Model.**
   - `fct_claims`: one row per queued claim with status, age by date of service and by bill date (the worksheet's own aging columns), touches, notes, fixes, the last biller, and flags for claims whose snooze date passed and claims that need a fix but only got notes.
   - `fct_claim_activity`: one row per biller action, with the claim's age when it was worked and the cash it earned.
   - `biller_scorecard` and `biller_weekly`: volume next to cash, with a team row from `GROUPING SETS`.
   - `fct_guarantor_accounts`, `fct_guarantor_activity` and `collector_scorecard`: how soon each guarantor was reached and what was collected.
   - Dimensions for staff, payer, follow-up reason, service center and date.
5. **Check and publish.** Twelve data checks. If a blocking check fails, `THROW` stops the run and Power BI keeps reading the last good tables.

## Findings

The [collections dashboard](../../powerbi/claim-follow-up) ranks billers and collectors and lists the claims to work this week. Those rankings depend on what this pipeline adds: the exports log work and payments separately, and nothing in them says which work brought in the cash.

**Linking work to cash reverses the leaderboard.** I added the payments posted to each claim and credited each insurance payment to the last rebill or appeal on that claim in the 60 days before it. From July to December that credits $740,707 of payments to specific fixes. Ranked by actions, Brianna Holt is the top biller with 4,492. Ranked by the cash after her fixes, she is last of six.

**Most of the busiest biller's work could not change the outcome.** 97% of Brianna Holt's actions were status notes, and 62% were on claims already in process at the payer.

**Notes hide claims from the team.** Each note pushed a claim's snooze date out a week, which keeps it off the shared follow-up list. That is how 186 open claims ($127,394) that need a rebill or appeal have only ever had notes. Another 68 claims ($47,778) are more than a week past their snooze date and on nobody's list.

![Actions vs cash](images/02_actions_vs_cash.png)

![Notes only](images/04_notes_only.png)

## Checking the numbers

![Data checks](images/07_data_checks.png)

The control totals: every claim's exported balance must equal billed minus the payments and adjustments in the payments file, and every patient balance must equal the original balance minus patient payments. A second check proves no payment is credited twice. The three warnings are the team's review lists: snoozed claims nobody picked up, claims that only got notes, and claims never billed.

## Limitations

- Crediting the last rebill or appeal within 60 days is a rule, chosen to be simple and explainable. A payment can follow two people's work, and this gives it all to the last one.
- Cash per working day favors billers assigned to high-dollar payers or services. A fair comparison would also split by queue assignment.
- Status notes on claims pending at the payer are not wasted by definition; some payers need a call before they release a claim. The data here can't tell those calls apart from routine checks.
- The collection rates compare accounts that entered the queue at least 92 days before the export, so recent accounts are left out.

## The SQL

### Crediting each payment to one fix

The credit rule, from [`sql/02_marts/02_fct_claim_activity.sql`](sql/02_marts/02_fct_claim_activity.sql):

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

- 590 activity rows, 117 claim rows, 79 payment rows and 317 collector activity rows were exported twice and removed.
- 18 spellings of user names resolve to 6 billers.
- 40 activity rows were held back: 22 with a timestamp that isn't a date (`13/45/2025`) and 18 logged against claim numbers that aren't in the queue.
- 14 claims in the queue have no bill date. They are kept, aged as "Not billed" and listed in a warning, because a claim that was never billed can't be followed up with the payer.

## Tools

| | |
|---|---|
| **Built with** | SQL (T-SQL on Microsoft SQL Server 2022) |
| **Data** | 5,845 queued claims, 14,719 biller actions, 5,271 claim payments, 2,377 patient accounts and 10,562 collector activities, synthetic, May to December 2025 |
| **Output** | 13 tables for Power BI: 4 facts, 5 dimensions, 4 summaries and scorecards |
| **Runs in** | under 10 seconds, one command |

- Star schema design with facts at stated grains: claim, action, account, activity
- `OUTER APPLY ... TOP (1)` to credit each payment to one action
- Window functions: `ROW_NUMBER()` for the last biller and each person's most common spelling, `COUNT(*) OVER (PARTITION BY ...)` for conflicting duplicates, `RANK()` for the two leaderboards
- `GROUPING SETS` for person and team rows in one query
- Reusable scalar functions for cleaning, `TRY_CONVERT` with explicit styles for two timestamp formats
- `BULK INSERT` for CSV files, `FOR JSON` to keep each rejected row whole
- Parameterized runs from a config table (as-of date, credit window, snooze grace, tolerances)
- Data quality checks with a blocking `THROW` gate and a quarantine table
- Transactional publish with `ALTER SCHEMA ... TRANSFER`

## Run it

Needs [Docker](https://docs.docker.com/get-docker/). SQL Server runs in a container; nothing else to install.

```bash
git clone <this repo>
cd data-portfolio/sql
docker compose up -d --wait            # SQL Server 2022, Developer edition
./run.sh claim-follow-up
```

The tables land in the `claim_follow_up` database. Connect with SSMS, Azure Data Studio or Power BI at `localhost,1433` (user `sa`, password in [`docker-compose.yml`](../docker-compose.yml)) and query:

```sql
SELECT * FROM marts.biller_scorecard ORDER BY collected_per_day DESC;
```

Run settings (as-of date, scorecard period, credit window, snooze grace, tolerances) live in [`sql/00_config.sql`](sql/00_config.sql). To run on real exports, replace the files in `data/` with files that have the same columns.

## Files

```
claim-follow-up/
├── data/                       # the exports, as the practice management system writes them
├── run_all.sql                 # runs every step in order
└── sql/
    ├── 00_config.sql           # run settings
    ├── 01_staging/             # functions, raw load, typed staging, rejects
    ├── 02_marts/               # dimensions, facts, biller and collector scorecards
    ├── 03_checks/              # data checks and the THROW gate
    └── 04_publish/             # build -> marts in one transaction
```

## About the data

The data is synthetic, generated to match the fields of the real exports: the Claim Control Worksheet, Claim User Productivity, Guarantor Collections and Guarantor Productivity column names, the aging buckets and the follow-up reason structure are the ones used in production. The payments files are my addition. Practices, payers, staff, guarantors and every amount are invented. The patterns in the findings were planted so the pipeline has something real to find.

## Same data in Power BI

The [collections dashboard](../../powerbi/claim-follow-up) is built on CSV exports of these tables, and every value in its two scorecards and six queue cards matches them.
