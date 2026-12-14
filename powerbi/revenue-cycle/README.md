# Revenue cycle executive dashboard in Power BI

A one-page Power BI report that tells the owners of three physician practices, in under a minute, whether billing is turning into cash, whether unpaid balances are getting older, and which practice needs attention first.

Based on revenue cycle reporting I built for an insurance billing company that serves healthcare providers, rebuilt here on synthetic data.

![Picking one practice, then another, in the practice filter](images/00_demo.gif)

## The problem

A billing company runs the revenue cycle for three practices: an orthopedic group, an internal medicine group and a rheumatology group. Every month the owners need answers to the same three questions:

1. **Is the cash keeping up with what we bill?**
2. **Is the money we're owed getting older?**
3. **Which practice needs help first, and with what?**

The answers are spread across three billing system exports: the transaction ledger, the denial report and the month-end aging report. Read separately, they give every practice the same long report whether it is on track or not, and nobody can see at a glance where the problem is.

**Terms used here.** *Charge*: a billed service at the practice's list price. *A/R* (accounts receivable): money billed and not yet collected. *Days in A/R*: open A/R divided by average daily charges over the last three months; lower means cash arrives sooner. *Net collection rate*: cash collected divided by what was collectible (charges minus the discounts payer contracts require). *Denial rate*: share of claim lines the payer decided on that it refused. *Aging bucket*: how long a balance has been open, counted from the date of service.

## The dashboard

**Start from the decision.** The owners decide one thing each month: where the billing team spends its time next. So the page has to rank problems, and a KPI that doesn't change that decision doesn't belong on it.

**Pick a few KPIs and give each one a target.** Six numbers cover the cycle from billing to cash: charges, receipts, net collection rate, days in A/R, denial rate and the share of A/R over 90 days old. Three carry explicit targets the billing team already reported against: days in A/R at 45 or less, denial rate at 8% or less, and no more than 6% of insurance A/R sitting in the 61 to 90 day bucket. A number turns red only when it misses its target, so red always means "act on this."

**Order the page the way the conversation goes.** Top row: how did this month go? Middle: is it a trend, and which practice is behind? Bottom: why, in terms of how old the unpaid balances are. The month, practice and payer filters sit in a panel down the left side, with a Clear filters button, so anyone can narrow the page without hunting for them.

**Let the titles say the finding.** Each chart title is a DAX measure that writes the takeaway for whatever month is selected, for example "3 of 3 practices miss at least one target in December 2025." Someone who reads only the titles still gets the story.

## Findings

### Is the cash keeping up with billing?

![Monthly charges and receipts](images/02_cash_trend.jpg)

**What the dashboard shows.** Over the two years, receipts were 72% of collectible charges. In 2025 the net collection rate was 77.6%, against the 95% or more that practices commonly target. Charges grew 10% from 2024 to 2025 ($15.7M to $17.3M), while receipts have held near $0.5M a month since April 2024.

**How I read it.** A flat receipts line under rising charges means the billing team is producing claims faster than it turns them into cash. By practice, the 2025 net collection rate was 81.9% at Cedar Valley Rheumatology, 77.4% at Riverbend Internal Medicine and 68.8% at Lakeside Orthopedics, so Lakeside's collection process is the first one to review.

**Where the cash went.** The model behind the page shows $737K of denied charges still open, and $515K of that is already past the payer's filing limit. That points the fix at denial follow-up, which is the next page I would add.

### Is the money we're owed getting older?

![A/R by aging bucket, month by month](images/03_ar_aging.jpg)

**What the dashboard shows.** At the end of 2025, 39% of A/R was more than 90 days old, up from 25% a year earlier. Total A/R grew 36% in the same year ($1.99M to $2.69M) while charges grew 10%. Days in A/R went from 46.3 to 54.8, against a target of 45.

**How I read it.** Balances over 90 days are the hardest to collect, so I colored them amber (91 to 120 days) and red (over 120) and kept the younger buckets in shades of teal. The red band widening from left to right is the whole story in one glance: A/R is growing faster than billing because old balances aren't getting worked.

**What to do with it.** Use the payer filter to find which insurers hold the oldest balances, then put follow-up time there before those claims pass their filing limits.

### Which practice needs help first?

![Practice scorecard for December 2025](images/04_practice_scorecard.jpg)

**What the dashboard shows.** In December 2025 all three practices missed at least one target.

- **Riverbend Internal Medicine** missed three: 61.8 days in A/R (target 45), a 10.9% denial rate (target 8%) and 8.1% of insurance A/R in the 61 to 90 day bucket (target 6%).
- **Cedar Valley Rheumatology** had 12.0% of insurance A/R in the 61 to 90 day bucket, twice the target, on the largest balance of the three ($1.41M).
- **Lakeside Orthopedics** missed only days in A/R, at 52.8.

**How I read it.** The scorecard separates two kinds of priority. Riverbend has the most broken process, with the most red cells and the highest denial rate. Cedar Valley has the most money at stake, so a few points of improvement there recover the most dollars. I'd send the denial team to Riverbend and the follow-up team to Cedar Valley's 61 to 90 day insurance claims before they age past 90.

## Checking the numbers

The SQL pipeline that feeds this report computes the same KPIs per practice per month. I compared all 16 measures against it for every practice and month (72 combinations) and they match.

## Design choices

- **One page, one month.** The cards and scorecard follow the month filter. The trend and aging charts always show every month, because their job is to show direction.
- **Color has a meaning.** Teal is the default. Red text appears only on a missed target. Amber and red in the aging chart mark balances past 90 days.
- **No scrolling.** Every visual fits its space at 1280 by 720, column headers are plain words, and the table has fixed column widths so nothing gets cut off.

## Limitations

- Net collection rate is cash collected in a month against that month's charges, so a single month swings with payment timing. Lakeside's December value of 138% reflects payments for earlier months' work. Read it with the trend chart, which uses the full period.
- A/R is aged from the date of service, as the billing team reported it. Aging from the bill date would show younger balances.
- 2024 starts with no prior A/R, so early 2024 receipts are low while the first claims get paid. Year-over-year comparisons use year-end snapshots for that reason.
- Targets are fixed in the model. A real deployment would keep them in a table the billing manager can edit.

## The DAX and data model

### Data model

The report reads the tables the [SQL project](../../sql/revenue-cycle) publishes, exported to CSV so the report opens and refreshes without a database.

```mermaid
erDiagram
    Date ||--o{ Transactions : "posting date"
    Date ||--o{ ARSnapshot["AR Snapshot"] : "month end"
    Date ||--o{ Denials : "denial date"
    Date ||--o{ ChargeLines["Charge Lines"] : "charge post date"
    Date ||--o{ MonthlyKPIs["Monthly KPIs"] : "month end"
    Payer ||--o{ Transactions : ""
    Payer ||--o{ ARSnapshot : ""
    Payer ||--o{ Denials : ""
    ServiceCenter["Service Center"] ||--o{ Transactions : ""
    ServiceCenter ||--o{ ARSnapshot : ""
    Practice ||--o{ ServiceCenter : ""
    Practice ||--o{ MonthlyKPIs : ""
```

Provider, procedure and adjustment type dimensions connect to the fact tables the same way. Each fact table keeps one grain: one row per ledger transaction, per charge line, per charge per month-end, per denial, and per practice per month.

Tables and columns carry the names a report user would say, such as `Charge Lines` and `Payer`. The CSV exports keep their warehouse names, and the model maps each column to its source. Keys, sort columns and raw amounts that have a measure are hidden, so the field list offers the measure.

Two measures show how the KPIs are built. A/R is a balance, so it is read at a single month-end instead of summed across months:

```dax
Days in A/R =
VAR Snap = [Last Snapshot Date]
VAR Charges3m =
    CALCULATE ( [Charges], REMOVEFILTERS ( 'Date' ),
        DATESBETWEEN ( 'Date'[Date], EOMONTH ( Snap, -3 ) + 1, Snap ) )
VAR DaysInWindow = INT ( Snap - EDATE ( Snap, -3 ) )
RETURN DIVIDE ( [Ending A/R], DIVIDE ( Charges3m, DaysInWindow ) )
```

```dax
Net Collection Rate = DIVIDE ( [Receipts], [Charges] - [Contractual Adj] )
```

### Time intelligence on one date table

Each report in this portfolio shows one technique in depth. This one shows time intelligence: making every measure read the right date.

**One date table, several roles.** A transaction has a posting date and a service date. A charge line has a post date, a service date and a decision date, the day the payer paid or denied it. All of them connect to the same `Date` table. The posting dates are the active relationships, so charges and cash land in the month they were posted, as in the billing system's month-end report. The other dates are inactive relationships, and the measure that needs one switches it on:

```dax
Adjudicated Lines =
CALCULATE ( COUNTROWS ( 'Charge Lines' ),
    USERELATIONSHIP ( 'Charge Lines'[decision_date], 'Date'[Date] ),
    NOT ISBLANK ( 'Charge Lines'[decision_date] ) )
```

Denial rate divides denied lines by this count, so it is reported in the month the payer decided.

**Balances read at one point in time.** A/R is a balance, and adding up month-end balances would count the same dollars many times. `Ending A/R` reads the snapshot at the last month-end in the filter, and Days in A/R above builds on it:

```dax
Ending A/R =
VAR Snap = [Last Snapshot Date]
RETURN CALCULATE ( SUM ( 'AR Snapshot'[total_balance] ), REMOVEFILTERS ( 'Date' ), 'Date'[Date] = Snap )
```

**Comparisons written into the titles.** `DATEADD` moves the filter back a month or a year. The aging chart's title compares the selected month with the same month a year earlier, which is how it writes "39% of A/R is over 90 days old, up from 25% a year earlier":

```dax
VAR YearAgo = CALCULATE ( [% A/R Over 90], DATEADD ( 'Date'[Date], -12, MONTH ) )
```

## Tools

| | |
|---|---|
| **Built with** | Power BI Desktop (PBIP project: TMDL semantic model, PBIR report), DAX, Power Query |
| **Data** | 109,103 ledger transactions, 31,588 charge lines, 2,866 denials and 13 month-end A/R snapshots for three practices, January 2024 to December 2025, synthetic |
| **Model** | Star schema: 5 fact tables, 7 dimensions, 49 measures |
| **Audience** | Practice owners and the billing manager, once a month |

- Translating stakeholder questions into KPIs with definitions and targets
- Star schema modeling: one date dimension serving service, posting, decision and month-end dates, with one active relationship per fact table
- DAX: time intelligence (`DATESBETWEEN`, `EOMONTH`, `EDATE`), semi-additive measures for balances, dynamic titles, measure-driven conditional formatting
- Power Query: typed CSV loads behind one folder parameter, a practice dimension derived from the service center list, and derived columns on the charges table (the heavy cleaning happens upstream in SQL)
- Report design: visual hierarchy, consistent color meaning, slicer interactions set per visual
- Validation of every measure against an independent SQL calculation
- Power BI project files (TMDL and PBIR) kept as text, so every change shows up as a readable diff

## Open it

Needs [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop) (free, Windows).

**Quickest:** download [`RevenueCycle.pbix`](RevenueCycle.pbix) and open it. The data is saved inside the file, so every page works right away.

**From the project files**, to read or change the model and report as text:

1. Clone the repo and open `powerbi/revenue-cycle/RevenueCycle.pbip`.
2. Go to **Transform data → Edit parameters** and set `DataFolder` to the full path of `powerbi/revenue-cycle/data` on your machine.
3. Click **Refresh**.

## Files

```
revenue-cycle/
├── RevenueCycle.pbix               # the report with its data saved inside: open this first
├── RevenueCycle.pbip               # the project file, for editing as text
├── RevenueCycle.SemanticModel/     # tables, relationships and measures as TMDL text
├── RevenueCycle.Report/            # the report page, visuals and theme as PBIR JSON
├── data/                           # CSV exports of the SQL project's published tables
└── images/                         # screenshots used in this README
```

## About the data

The data is synthetic. It follows the layout of a real billing system export: the ledger grain, the month-end aging report and the denial reason codes match what production revenue cycle reporting uses. Practices, providers, payers, patients and every amount are invented, and the patterns described above were planted so the analysis has something real to find.

## Same data in SQL and Python

The report reads the tables published by the [revenue cycle SQL project](../../sql/revenue-cycle), which cleans the billing exports and ties A/R to the billing system's month-end report before publishing. The [cash forecast and denial risk project](../../python/revenue-cycle-forecast) loads the same ledger in Python to forecast cash and rank claims by denial risk.
