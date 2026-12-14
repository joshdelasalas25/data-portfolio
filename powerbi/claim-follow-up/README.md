# Collections dashboard in Power BI

A two-page Power BI report that shows a billing team's manager which claims in the follow-up queue need work now, which billers turn their work into cash, and which collectors get patient balances paid.

Based on the claim control and staff productivity dashboards I built in Tableau for an insurance billing company that serves healthcare providers, rebuilt here in Power BI on synthetic data.

![Clicking through both pages, then picking one practice](images/00_demo.gif)

## The problem

A billing company follows up on unpaid claims and patient balances for three physician practices. Its old dashboards ranked billers by notes logged and collectors by activities logged. Those counts are easy to inflate: a status note on a claim already in process at the payer counts the same as an appeal that recovers $4,000.

The manager needs answers to three questions each week:

1. **Which billers turn their work into cash?**
2. **What in the queue needs work now, and who should do it?**
3. **Which collectors get patient balances paid, and why?**

**Terms used here.** *Claim queue*: claims a payer hasn't paid, has denied, or the clearinghouse rejected. *Follow-up reason*: why a claim is in the queue, such as denied for authorization or no record at the payer. *Rebill*: correcting and resending a claim. *Appeal*: asking the payer to reverse a denial or underpayment. *Note*: a logged status check; it records work and changes nothing at the payer. *Snooze date*: the day a claim should come back onto a biller's list; a claim more than a week past it is *overdue for follow-up*. *Guarantor*: the person responsible for a patient's balance, called the patient on the dashboard. *Cash recovered*: insurance payments credited to the last rebill or appeal on that claim in the 60 days before the payment.

## The dashboard

**Put volume and cash side by side.** Each biller row shows actions a day next to cash a day. A leaderboard of either one alone misleads; together they show who is busy and who is effective.

**Turn the queue into a work list.** The SQL pipeline flags two kinds of stuck claims: claims whose reason code needs a rebill or appeal but that only ever got notes, and claims whose snooze date passed more than a week ago, which no biller's list shows any more. The bottom of the Insurance page lists them by balance with the last person who touched each one, so the manager can hand them out in the weekly meeting.

**Give each team its own page.** The Insurance page covers claims and billers. The Patients page covers patient balances and collectors. Buttons at the top switch pages, and the filters sit at the top right.

**Let the titles say the finding.** Each chart title is a DAX measure that writes the takeaway in plain words for the current filters, for example "Brianna Holt is the busiest biller (34 actions a day) but ranks last of 6 on cash recovered." Pick a practice or payer and the sentence is rewritten for it.

## Findings

### Which billers turn their work into cash?

![Biller scorecard](images/02_billers.jpg)

**What the dashboard shows.** From July to December 2025, Brianna Holt logged 34 actions a working day, more than twice anyone else. 97% of them were notes. Cash after her rebills and appeals came to $198 a day, last of six. Marcus Webb logged 13.7 actions a day, 28% of them notes, and the payments after his fixes came to $412,691: 56% of the team's $740,708.

**How I read it.** Ranked by actions, as the old dashboard did, Brianna is the top biller. Ranked by cash, she is last and Marcus is first by a factor of three. The gap comes from what kind of work each person logs: notes keep a claim on the books, rebills and appeals get it paid.

### What in the queue needs work now?

![Claims to work now](images/03_work_queue.jpg)

**What the dashboard shows.** $662,105 sits in the queue across 1,032 claims. $222K of it was billed more than 60 days ago, and another $179K is in the 46 to 60 day bucket, about to cross that line. Denials are the largest group: $301K in 368 claims. 186 open claims ($127K) need a rebill or appeal and have only had notes, and 68 ($48K) are more than a week past their snooze date.

**How I read it.** The work list is the first thing to act on: it is sorted by balance and names who last worked each claim. Click a biller in the scorecard and the list narrows to the claims that person last touched: Brianna Holt was the last to work 67 of the 186 notes-only claims. That turns the weekly review into specific assignments.

### Which collectors get patient balances paid?

![Patient collections page](images/04_patient_collections.jpg)

![Contact speed and collector scorecard](images/05_contact_speed.jpg)

**What the dashboard shows.** For accounts in the collections queue at least 92 days, balances where a collector reached the guarantor within 14 days were 74% collected. After 60 days, 13%. Accounts never reached collected nothing. Rosa Jimenez reaches guarantors in 12 days on average and collects 64.4% of what she is assigned. Dev Patel logs twice as many activities per account (6.8 against 3.4), mostly statements, reaches guarantors after 76 days and collects 13.5%.

**How I read it.** Speed of first live contact decides most of the outcome, and statements don't substitute for a call. 62% of what patients still owe has been in the queue more than 90 days, so the fastest gain is moving Dev's accounts toward early calls before more of them age past 90.

## Checking the numbers

The report reads the tables the [SQL project](../../sql/claim-follow-up) publishes, including its biller and collector scorecards. Every value in the two scorecard tables and the six queue cards matches the SQL output.

## Design choices

- **Written for the person reading it.** Titles and labels use the words a billing director would use in a meeting ("cash recovered", "overdue for follow-up", "needs rebill or appeal") instead of system field names, and each title leads with the number that matters.
- **Two pages, one per team.** Billers and collectors work different queues and answer to different numbers, so each gets its own cards, scorecard and work view.
- **Color has a meaning.** On a dark canvas, teal is the default. In the aging charts, amber marks the bucket about to cross a follow-up line and coral marks balances past it. In the tables, a coral tag marks the lowest cash a day and a notes share over 80%, and coral text marks a collection rate under 25% and claims billed more than 60 days ago. On the work list, the action needed is tagged coral for a rebill or appeal and amber for an overdue follow-up.
- **Tables built to be scanned.** Data bars sit behind the columns the story turns on: slate for volume (actions a day, days to first contact) and teal for results (cash recovered, collection rate, balance). So the busiest biller's long slate bar sits next to a short teal one. Numbers are right-aligned under right-aligned headers, rows are split by hairlines without striping, and the total row sits under a darker rule.
- **Bucket order is set in Power Query.** Aging and contact buckets sort by an order column added at load, so charts read left to right from youngest to oldest.
- **No scrolling on the scorecards.** Both scorecard tables show every person and the team total at 1280 by 720.

## Limitations

- Crediting a payment to the last rebill or appeal within 60 days is a rule chosen to be simple and explainable. A payment that follows two people's work goes entirely to the last one.
- Cash a day favors billers assigned to high-dollar payers or services. A fair comparison would also split by queue assignment.
- Status notes on claims pending at the payer are sometimes necessary; the data can't tell those calls apart from routine checks.
- The patient cards and collector table cover accounts at least 92 days in the queue, so each had time to pay. The patient aging chart covers every account.
- The color thresholds (80% notes, 25% collection rate) are fixed in the model. A real deployment would keep them in a table the manager can edit.

## The DAX and data model

### Data model

```mermaid
erDiagram
    Date ||--o{ ClaimActivity["Claim Activity"] : "action date"
    Staff ||--o{ ClaimActivity : "biller"
    Staff ||--o{ Claims : "last worked by"
    Staff ||--o{ CollectionAccounts["Collection Accounts"] : "collector"
    Payer ||--o{ Claims : ""
    Payer ||--o{ ClaimActivity : ""
    FollowUpReason["Follow-up Reason"] ||--o{ Claims : "follow-up reason"
    FollowUpReason ||--o{ ClaimActivity : ""
    ServiceCenter["Service Center"] ||--o{ Claims : ""
    ServiceCenter ||--o{ ClaimActivity : ""
    Practice ||--o{ ServiceCenter : ""
    Practice ||--o{ CollectionAccounts : ""
    CollectionAccounts ||--o{ CollectionActivity["Collection Activity"] : "account"
```

Each fact table keeps one grain: one row per queued claim, per biller action, per patient account and per collector activity. The claim queue is a snapshot at the export date, so `Claims` has no date relationship; the page's period filter (July to December 2025, the same period as the SQL scorecard) applies only to biller actions.

Tables and columns carry the names a report user would say, such as `Claims` and `Payer`. The CSV exports keep their warehouse names, and the model maps each column to its source. Keys, sort columns and raw amounts that have a measure are hidden, so the field list offers the measure.

Cash a day divides by person-days worked, so a biller who works fewer days isn't penalized:

```dax
Active Days =
COUNTROWS ( SUMMARIZE ( 'Claim Activity', 'Claim Activity'[user_key], 'Claim Activity'[act_date] ) )

Cash per Day = DIVIDE ( [Cash After Fixes], [Active Days] )
```

The biller title finds the busiest biller in the current filters and ranks them on cash:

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

### Titles that write the finding

Each report in this portfolio shows one technique in depth. This one shows chart titles written by DAX. Each of the ten title and header measures does the comparison a reader would otherwise make by eye, writes the answer as a sentence, and rewrites it for whatever practice, payer or reason is filtered. A manager who reads only the titles still gets the week's story.

Every title follows the same four steps, as in `Title Billers` above:

1. **List the candidates.** `VALUES` and `ADDCOLUMNS` build a small table, such as each biller with their actions and cash a day.
2. **Pick the one that matters.** `TOPN` finds the leader, or the largest group.
3. **Compare it.** Rank it against the others, or set it against a total.
4. **Write the sentence.** `FORMAT` turns the numbers into words and amounts.

A shorter example names the follow-up reason with the most money waiting:

```dax
Title Reasons =
VAR TopGroup = TOPN ( 1, VALUES ( 'Follow-up Reason'[Reason Group] ), [Open Balance], DESC )
VAR GroupName = MAXX ( TopGroup, 'Follow-up Reason'[Reason Group] )
VAR Plural = SWITCH ( GroupName, "Denial", "Denials", "Rejection", "Rejections", "Underpayment", "Underpayments",
    "Pending", "Claims pending at the payer", "No response", "Claims with no payer response", GroupName )
RETURN Plural & " hold the most: $" & FORMAT ( CALCULATE ( [Open Balance], TopGroup ) / 1000, "#,0" ) & "K in "
    & FORMAT ( CALCULATE ( [Open Claims], TopGroup ), "#,0" ) & " claims"
```

The work list uses the same idea at row level. A calculated column on `Claims` states the action each claim needs, and the list shows it in its own column:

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

- Translating a manager's weekly questions into KPIs, and replacing activity counts with measures tied to cash
- Star schema modeling with four fact tables at stated grains, one shared staff dimension and a snapshot fact kept apart from the date filter
- DAX: person-day denominators with `SUMMARIZE`, ranking with `TOPN` and `ADDCOLUMNS`, `KEEPFILTERS` for a fixed population, dynamic titles, measure-driven conditional formatting
- Power Query: typed CSV loads behind one folder parameter, a practice dimension derived from the service center list, sort-order columns for buckets
- Report design: one page per team, consistent color meaning, a work list that cross-filters from the scorecard
- Validation of every scorecard value against an independent SQL calculation
- Power BI project files (TMDL and PBIR) kept as text, so every change shows up as a readable diff

## Open it

Needs [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop) (free, Windows).

**Quickest:** download [`ClaimFollowUp.pbix`](ClaimFollowUp.pbix) and open it. The data is saved inside the file, so every page works right away.

**From the project files**, to read or change the model and report as text:

1. Clone the repo and open `powerbi/claim-follow-up/ClaimFollowUp.pbip`.
2. Go to **Transform data → Edit parameters** and set `DataFolder` to the full path of `powerbi/claim-follow-up/data` on your machine.
3. Click **Refresh**.

## Files

```
claim-follow-up/
├── ClaimFollowUp.pbix              # the report with its data saved inside: open this first
├── ClaimFollowUp.pbip              # the project file, for editing as text
├── ClaimFollowUp.SemanticModel/    # tables, relationships and measures as TMDL text
├── ClaimFollowUp.Report/           # the two pages, visuals and theme as PBIR JSON
├── data/                           # CSV exports of the SQL project's published tables
└── images/                         # screenshots used in this README
```

## About the data

The data is synthetic. It follows the fields of the real exports: the Claim Control Worksheet, Claim User Productivity, Guarantor Collections and Guarantor Productivity column names, aging buckets and follow-up reason structure are the ones used in production. The payments files are my addition. Practices, payers, staff, guarantors and every amount are invented, and the patterns described above were planted so the analysis has something real to find.

## Same data in SQL

The report reads the tables published by the [claim follow-up SQL project](../../sql/claim-follow-up), which cleans the work-queue exports and credits each payment to the rebill or appeal behind it.
