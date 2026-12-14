# Collections dashboard in Power BI

A two-page Power BI report for a billing manager. It shows which claims in the follow-up queue need work now, which billers turn their work into cash, and which collectors get patient balances paid.

I built the original dashboards in Tableau for an insurance billing company that serves healthcare providers. This version is rebuilt in Power BI on synthetic data.

![Clicking through both pages, then picking one practice](images/00_demo.gif)

## The problem

A billing company follows up on unpaid claims and patient balances for three physician practices. Its old dashboards ranked billers by notes logged and collectors by activities logged. A status note on a claim already in process at the payer counted the same as an appeal that recovered $4,000.

The manager asks three questions each week:

1. Which billers turn their work into cash?
2. What in the queue needs work now, and who should do it?
3. Which collectors get patient balances paid?

**Terms used here.** *Claim queue*: claims a payer hasn't paid, has denied, or the clearinghouse rejected. *Follow-up reason*: why a claim is in the queue, such as denied for authorization. *Rebill*: correcting and resending a claim. *Appeal*: asking the payer to reverse a denial or underpayment. *Note*: a logged status check. *Snooze date*: the day a claim comes back onto a biller's list. *Guarantor*: the person responsible for a patient's balance. *Cash recovered*: insurance payments credited to the last rebill or appeal on that claim in the 60 days before the payment.

## The dashboard

The Insurance page covers claims and billers. The Patients page covers patient balances and collectors.

Each biller row shows actions a day next to cash a day. The bottom of the Insurance page lists two kinds of stuck claims, sorted by balance, with the last person who worked each one:

- claims whose follow-up reason needs a rebill or appeal but that only got notes
- claims more than a week past their snooze date, which no biller's list shows

Chart titles are DAX measures that rewrite themselves for the current filters, for example "Brianna Holt is the busiest biller (34 actions a day) but ranks last of 6 on cash recovered."

## Findings

### Which billers turn their work into cash?

![Biller scorecard](images/02_billers.jpg)

| Biller, July to December 2025 | Actions a day | Notes | Cash recovered |
|---|---:|---:|---|
| Brianna Holt | 34 | 97% | $198 a day, last of 6 |
| Marcus Webb | 13.7 | 28% | $412,691, 56% of the team's $740,708 |

The old dashboard ranked Brianna first. Her notes keep claims on the books, and Marcus's rebills and appeals get them paid.

### What in the queue needs work now?

![Claims to work now](images/03_work_queue.jpg)

$662,105 sits in the queue across 1,032 claims. $222K was billed more than 60 days ago and another $179K is in the 46 to 60 day bucket. Denials are the largest group: $301K in 368 claims.

| Stuck claims | Claims | Balance |
|---|---:|---:|
| Need a rebill or appeal, only had notes | 186 | $127K |
| More than a week past the snooze date | 68 | $48K |

Brianna Holt was the last to work 67 of the 186. Clicking a biller in the scorecard filters the list to their claims, so the weekly meeting can hand them out by name.

### Which collectors get patient balances paid?

![Patient collections page](images/04_patient_collections.jpg)

![Contact speed and collector scorecard](images/05_contact_speed.jpg)

For accounts in the queue at least 92 days, balances where a collector reached the guarantor within 14 days were 74% collected. After 60 days, 13%. Accounts never reached collected nothing.

| Collector | Days to reach the guarantor | Collected |
|---|---:|---:|
| Rosa Jimenez | 12 | 64.4% |
| Dev Patel | 76 | 13.5% |

Dev logs twice as many activities per account (6.8 against 3.4), mostly statements. 62% of what patients still owe has been in the queue more than 90 days, so I'd move Dev's accounts toward early calls before more of them age past 90.

## Checking the numbers

The report reads the tables the SQL project publishes, including its biller and collector scorecards. Every value in the two scorecard tables and the six queue cards matches the SQL output.

## Design choices

- One page per team, since billers and collectors work different queues.
- In the aging charts, amber marks the bucket about to cross a follow-up line and coral marks balances past it.
- In the tables, coral flags the lowest cash a day, a notes share over 80%, a collection rate under 25% and claims billed more than 60 days ago.
- Data bars use slate for volume and teal for results, so the busiest biller's long slate bar sits next to a short teal one.
- Aging and contact buckets sort by an order column added in Power Query.

## Limitations

- Crediting a payment to the last rebill or appeal within 60 days is a simple rule. A payment that follows two people's work goes entirely to the last one.
- Cash a day favors billers assigned to high-dollar payers. A fair comparison would also split by queue assignment.
- Some payers need a status call before they release a claim. The data can't tell those calls from routine checks.
- The patient cards and collector table cover accounts at least 92 days in the queue, so each had time to pay. The aging chart covers every account.
- The color thresholds (80% notes, 25% collected) are fixed in the model. In production I'd keep them in a table the manager can edit.

## The DAX and data model

### Data model

![Star schema: Claims and Claim Activity share Payer, Follow-up Reason, Service Center and Staff; Claim Activity joins Date; Collection Accounts joins Staff and Practice; Collection Activity joins Collection Accounts](images/data_model.svg)

The claim queue is a snapshot at the export date, so `Claims` has no date relationship. The page's period filter (July to December 2025, the same period as the SQL scorecard) applies only to biller actions.

Cash a day divides by days the person actually worked:

```dax
Active Days =
COUNTROWS ( SUMMARIZE ( 'Claim Activity', 'Claim Activity'[user_key], 'Claim Activity'[act_date] ) )

Cash per Day = DIVIDE ( [Cash After Fixes], [Active Days] )
```

### Titles written by DAX

Each of the ten title measures lists the candidates, picks one with `TOPN`, compares it with the rest, and writes the sentence with `FORMAT`. The biller title:

```dax
Title Billers =
VAR Billers = FILTER ( ADDCOLUMNS ( VALUES ( Staff[Name] ),
        "@apd", [Actions per Day], "@cpd", [Cash per Day] ), NOT ISBLANK ( [@apd] ) )
VAR Busiest = TOPN ( 1, Billers, [@apd], DESC )
VAR BusiestCash = MAXX ( Busiest, [@cpd] )
VAR CashRank = COUNTROWS ( FILTER ( Billers, [@cpd] >= BusiestCash ) )
VAR N = COUNTROWS ( Billers )
VAR RankText = SWITCH ( CashRank, N, "last", 1, "first", "number " & CashRank )
RETURN MAXX ( Busiest, Staff[Name] ) & " is the busiest biller ("
    & FORMAT ( MAXX ( Busiest, [@apd] ), "0" ) & " actions a day)"
    & IF ( CashRank > N / 2, " but ranks ", " and ranks " ) & RankText
    & " of " & N & " on cash recovered"
```

The follow-up reason title names the group with the most money waiting:

```dax
Title Reasons =
VAR TopGroup = TOPN ( 1, VALUES ( 'Follow-up Reason'[Reason Group] ), [Open Balance], DESC )
VAR GroupName = MAXX ( TopGroup, 'Follow-up Reason'[Reason Group] )
VAR Plural = SWITCH ( GroupName, "Denial", "Denials", "Rejection", "Rejections", "Underpayment", "Underpayments",
    "Pending", "Claims pending at the payer", "No response", "Claims with no payer response", GroupName )
RETURN Plural & " hold the most: $" & FORMAT ( CALCULATE ( [Open Balance], TopGroup ) / 1000, "#,0" ) & "K in "
    & FORMAT ( CALCULATE ( [Open Claims], TopGroup ), "#,0" ) & " claims"
```

The work list's action column is a calculated column on `Claims`:

```dax
Work Flag =
SWITCH ( TRUE (),
    [Notes Only] = 1, "Needs rebill or appeal",
    [Snooze Overdue] = 1, "Overdue follow-up" )
```

## Tools

| | |
|---|---|
| **Built with** | Power BI Desktop (PBIP project: TMDL semantic model, PBIR report), DAX, Power Query |
| **Data** | 5,845 queued claims, 14,719 biller actions, 2,377 patient accounts and 10,562 collector activities for three practices, May to December 2025, synthetic |
| **Model** | Star schema: 4 fact tables, 6 dimensions, 53 measures (31 KPIs, 10 dynamic titles and headers, 12 color rules) |
| **Audience** | The billing manager and team leads, once a week |

- Activity counts replaced with measures tied to cash
- Star schema with four fact tables, one shared staff dimension, and a snapshot fact kept out of the date filter
- DAX: `SUMMARIZE` for person-day denominators, `TOPN` and `ADDCOLUMNS` for ranking, `KEEPFILTERS`, dynamic titles, conditional formatting from measures
- Power Query: typed CSV loads behind one folder parameter, a practice dimension built from the service center list, sort-order columns
- A work list that cross-filters from the scorecard
- Model and report saved as text (TMDL and PBIR), so changes show up in git diffs

## Open it

Open [`ClaimFollowUp.pbix`](ClaimFollowUp.pbix) in [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop).

To work from the text files instead, open `ClaimFollowUp.pbip`, set the `DataFolder` parameter to this folder's `data/` path, and refresh.

## Files

```
claim-follow-up/
├── ClaimFollowUp.pbix              # report with data
├── ClaimFollowUp.pbip              # project file
├── ClaimFollowUp.SemanticModel/    # tables, relationships and measures (TMDL)
├── ClaimFollowUp.Report/           # two pages, visuals and theme (PBIR)
├── data/                           # CSV exports of the SQL project's tables
└── images/
```

## About the data

Practices, payers, staff, guarantors and amounts are invented. The field names, aging buckets and follow-up reason structure follow the real Claim Control Worksheet, Claim User Productivity, Guarantor Collections and Guarantor Productivity exports. The payments files are my addition. The patterns above were planted.

## Same data in SQL

The [claim follow-up SQL project](../../sql/claim-follow-up) cleans the work-queue exports and credits each payment to the rebill or appeal behind it. This report reads its tables.
