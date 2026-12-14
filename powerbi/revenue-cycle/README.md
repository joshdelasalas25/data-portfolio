# Revenue cycle executive dashboard in Power BI

A one-page Power BI report for the owners of three physician practices. It answers three monthly questions: is billing turning into cash, is unpaid money getting older, and which practice needs help first.

I built this kind of reporting for an insurance billing company that serves healthcare providers. This version runs on synthetic data.

![Picking one practice, then another, in the practice filter](images/00_demo.gif)

## The problem

A billing company runs billing and collections for three practices: orthopedics, internal medicine and rheumatology. Every month the owners ask the same three questions:

1. Is cash keeping up with what we bill?
2. Is the money we're owed getting older?
3. Which practice needs help first, and with what?

The answers sit in three exports from the billing system: the transaction ledger, the denial report and the month-end aging report. Each practice got the same long report every month, on track or not.

**Terms used here.** *Charge*: a billed service at the practice's list price. *A/R* (accounts receivable): money billed and not yet collected. *Days in A/R*: open A/R divided by average daily charges over the last three months. Lower is better. *Net collection rate*: cash collected divided by what was collectible (charges minus the discounts payer contracts require). *Denial rate*: the share of claim lines the payer refused. *Aging bucket*: how long a balance has been open, counted from the date of service.

## The dashboard

The owners make one decision each month: where the billing team spends its time next. I kept six KPIs that feed that decision: charges, receipts, net collection rate, days in A/R, denial rate, and the share of insurance A/R aged 61 to 90 days. Three of them have targets the billing team already reported against:

| KPI | Target |
|---|---|
| Days in A/R | 45 or less |
| Denial rate | 8% or less |
| Insurance A/R in the 61 to 90 day bucket | 6% or less |

Each chart title is a DAX measure that states the result for the selected month, for example "3 of 3 practices miss at least one target in December 2025."

## Findings

### Is cash keeping up with billing?

![Monthly charges and receipts](images/02_cash_trend.jpg)

No. Charges grew 10% from 2024 to 2025 ($15.7M to $17.3M). Receipts have stayed near $0.5M a month since April 2024. The 2025 net collection rate was 77.6%, and practices commonly aim for 95% or more.

| Practice | 2025 net collection rate |
|---|---:|
| Cedar Valley Rheumatology | 81.9% |
| Riverbend Internal Medicine | 77.4% |
| Lakeside Orthopedics | 68.8% |

Lakeside's collection process is the first one I'd review. Denials are a large part of the gap: $737K of denied charges are still open, and $515K of that is already past the payer's filing limit. A denial follow-up page is the next one I'd add.

### Is the money we're owed getting older?

![A/R by aging bucket, month by month](images/03_ar_aging.jpg)

Yes. At the end of 2025, 39% of A/R was more than 90 days old, up from 25% a year earlier. Total A/R grew 36% that year ($1.99M to $2.69M) while charges grew 10%. Days in A/R went from 46.3 to 54.8, against a target of 45.

I'd put follow-up time on the payers holding the oldest balances before those claims pass their filing limits.

### Which practice needs help first?

![Practice scorecard for December 2025](images/04_practice_scorecard.jpg)

In December 2025 all three practices missed at least one target.

| Practice | Missed targets |
|---|---|
| Riverbend Internal Medicine | Days in A/R 61.8 (target 45), denial rate 10.9% (target 8%), 8.1% of insurance A/R at 61 to 90 days (target 6%) |
| Cedar Valley Rheumatology | 12.0% of insurance A/R at 61 to 90 days (target 6%), on the largest balance of the three ($1.41M) |
| Lakeside Orthopedics | Days in A/R 52.8 |

I'd send the denial team to Riverbend and the follow-up team to Cedar Valley's 61 to 90 day insurance claims before they age past 90.

## Checking the numbers

The SQL pipeline that feeds this report calculates the same KPIs for each practice and month. I compared all 16 measures against it for all 72 practice months, and every one matches.

## Design choices

- The cards and scorecard follow the month filter. The trend and aging charts always show every month.
- Red text means a missed target. In the aging chart, amber is 91 to 120 days and red is over 120.

## Limitations

- Net collection rate compares a month's cash with that month's charges, so one month swings with payment timing. Lakeside's December value of 138% includes payments for earlier months. The trend chart, which covers the full period, is the better read.
- A/R is aged from the date of service, as the billing team reported it. Aging from the bill date would show younger balances.
- 2024 starts with no prior A/R, so early 2024 receipts are low while the first claims get paid. Year-over-year comparisons use year-end snapshots for that reason.
- Targets are fixed in the model. In production I'd keep them in a table the billing manager can edit.

## The DAX and data model

### Data model

The report reads the tables the [SQL project](../../sql/revenue-cycle) publishes, exported to CSV so it opens without a database.

![Star schema: four claim-level fact tables share Date, Payer, Provider, Procedure and Service Center; Monthly KPIs joins Date and Practice](images/data_model.svg)

```dax
Net Collection Rate = DIVIDE ( [Receipts], [Charges] - [Contractual Adj] )
```

```dax
Days in A/R =
VAR Snap = [Last Snapshot Date]
VAR Charges3m =
    CALCULATE ( [Charges], REMOVEFILTERS ( 'Date' ),
        DATESBETWEEN ( 'Date'[Date], EOMONTH ( Snap, -3 ) + 1, Snap ) )
VAR DaysInWindow = INT ( Snap - EDATE ( Snap, -3 ) )
RETURN DIVIDE ( [Ending A/R], DIVIDE ( Charges3m, DaysInWindow ) )
```

### Time intelligence

All the dates in the model connect to one `Date` table. Posting dates are the active relationships, so charges and cash land in the month they were posted, matching the billing system's month-end report. Service and decision dates are inactive, and a measure turns one on when it needs it. Denial rate is counted in the month the payer made its decision:

```dax
Adjudicated Lines =
CALCULATE ( COUNTROWS ( 'Charge Lines' ),
    USERELATIONSHIP ( 'Charge Lines'[decision_date], 'Date'[Date] ),
    NOT ISBLANK ( 'Charge Lines'[decision_date] ) )
```

A/R is a balance, so adding month-end values together would count the same dollars more than once. `Ending A/R` reads only the last month-end in the filter:

```dax
Ending A/R =
VAR Snap = [Last Snapshot Date]
RETURN CALCULATE ( SUM ( 'AR Snapshot'[total_balance] ), REMOVEFILTERS ( 'Date' ), 'Date'[Date] = Snap )
```

The aging chart's title compares the selected month with the same month a year earlier:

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

- Star schema with one date table serving posting, service, decision and month-end dates
- DAX: time intelligence (`DATESBETWEEN`, `EOMONTH`, `EDATE`, `DATEADD`), `USERELATIONSHIP`, balances read at a point in time, dynamic titles, conditional formatting from measures
- Power Query: typed CSV loads behind one folder parameter, a practice dimension built from the service center list
- Model and report saved as text (TMDL and PBIR), so changes show up in git diffs

## Open it

Open [`RevenueCycle.pbix`](RevenueCycle.pbix) in [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop).

To work from the text files instead, open `RevenueCycle.pbip`, set the `DataFolder` parameter to this folder's `data/` path, and refresh.

## Files

```
revenue-cycle/
├── RevenueCycle.pbix               # report with data
├── RevenueCycle.pbip               # project file
├── RevenueCycle.SemanticModel/     # tables, relationships and measures (TMDL)
├── RevenueCycle.Report/            # page, visuals and theme (PBIR)
├── data/                           # CSV exports of the SQL project's tables
└── images/
```

## About the data

Practices, providers, payers, patients and amounts are invented. The ledger grain, the month-end aging report and the denial reason codes follow a real billing system export, and the patterns above were planted.

## Same data in SQL and Python

The [revenue cycle SQL project](../../sql/revenue-cycle) cleans the billing exports and ties A/R to the billing system's month-end report before publishing the tables this report reads. The [cash forecast and denial risk project](../../python/revenue-cycle-forecast) uses the same ledger in Python to forecast cash and rank claims by denial risk.
