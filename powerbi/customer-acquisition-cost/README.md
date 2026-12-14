# Customer acquisition cost dashboard in Power BI

A two-page Power BI report for the founders of a subscription AI video app. It shows which Meta ad sets bring in customers worth more than they cost, how long each takes to pay back, and whether revenue is outgrowing ad spend.

I built this kind of acquisition and unit economics reporting for an AI video startup that bought its users on Meta Ads. This version is rebuilt in Power BI on synthetic data.

![Clicking through both pages, then picking one campaign](images/00_demo.gif)

## The problem

The app buys most of its users through Meta Ads and pays per generation to two AI providers. Ads Manager reports cost per result, product analytics reports signups, billing reports revenue, and the providers report cost. None of them shows what a paying customer costs to win or how long it takes to earn that back.

The founders ask three questions each month:

1. Which ad sets earn back more than they cost?
2. How long does each ad set take to pay back?
3. Is the business growing, and where can it save?

**Terms used here.** *Ad set*: a group of Meta ads with one audience and budget. *Customer*: a signup who started a paid subscription. *Cost to win a customer* (CAC): ad spend plus the AI cost of free users who never paid, divided by customers won. *Margin a month*: what a paying customer brings in each month after card fees and AI cost. *Lifetime value* (LTV): margin a month divided by the monthly cancel rate. *Value / cost*: lifetime value over the cost to win a customer. Below 1x, an ad set loses money. *Payback*: months of margin it takes to earn back the cost to win a customer.

## The dashboard

Page 1 covers Meta Ads only and answers where the next dollar of spend should go. Page 2 covers every channel and shows revenue, retention and AI cost by month.

Free users generate videos too, and the app pays for each one. The cost to win a customer adds that AI cost to ad spend ($2,936 across Meta Ads this year), so ad sets that bring in free users who never pay carry their real cost.

The SQL project publishes unit economics per ad set. The report rebuilds every ratio in DAX from user-level rows instead, so the numbers stay correct when someone filters to one campaign.

Chart titles are DAX measures that rewrite themselves for the current filters, for example "Two ad sets took $57K (34% of spend) and earn back less than they cost."

## Findings

### Which ad sets earn back more than they cost?

![Spend and return by ad set](images/02_spend_and_return.jpg)

Meta Ads cost $170,121 this year and won 910 customers at $190 each. Those customers are worth $310 over their lifetime, 1.63x what they cost.

| Ad set | Value / cost |
|---|---:|
| Visited Pricing 14d (retargeting) | 5.03x |
| Lookalike 1% Purchasers | 2.34x |
| Broad 25-54 | 0.97x |
| Lookalike 3% Signups | 0.63x |

Broad 25-54 got the most spend of any ad set ($37,818). The two ad sets below 1x took $57,444, a third of the budget. Retargeting customers cost $94 to win and are worth $472. I'd move part of the losing budget to retargeting and Lookalike 1% Purchasers first. Retargeting audiences are small, so its return will likely drop as spend on it grows.

### How long does each ad set take to pay back?

![Unit economics table](images/03_unit_economics.jpg)

Across Meta Ads, a customer earns $21.61 a month after card fees and AI cost, and 7.0% cancel each month, so the $190 cost is earned back in 8.8 months.

| Ad set | Months to pay back |
|---|---:|
| Visited Pricing 14d | 4 |
| Broad 25-54 | 12.1 |
| Lookalike 3% Signups | 17 |

Margin a month barely changes across ad sets ($20.63 to $23.66). Payback differs because of what each customer costs to win and how fast they cancel. Lookalike 3% Signups has both problems: $350 per customer, the most of any ad set, and 9.4% cancelling a month.

### Is the business growing, and where can it save?

![Growth and retention page](images/04_growth_and_retention.jpg)

![Retention and AI providers](images/05_retention_and_providers.jpg)

Revenue passed ad spend in May ($13,490 against $13,253) and was 1.9x spend by December ($34,054 against $18,327). Paying subscribers grew from 78 in January to 1,109 in December. Six months after starting, 60% to 70% of each month's new customers are still paying.

AI generation cost $50,519 this year, $5.88 per paying customer a month. The same models run on both providers, and running all wan-video on WaveSpeed instead of fal.ai would have saved $1,837. That's small next to ad spend, but it's a configuration change.

## Checking the numbers

A DAX query over all eight segments returns the same spend, customers, cost to win, margin, cancel rate, lifetime value, value / cost and payback as the SQL `unit_economics` table, to the cent. The Meta Ads total matches the SQL subtotal, and the page 2 cards match the SQL `kpi_monthly` table.

## Design choices

- The theme follows Meta Ads Manager's colors (blue, cool greys, white cards), since that's the tool the audience works in every day. It carries no Meta logo or branding.
- Red marks an ad set below 1x on the spend chart and in the table. In the table, a green tag marks 3x or better and red text marks payback longer than a year.
- Page 1 is filtered to Meta Ads. Organic signups cost almost nothing to win, and their 149x return would flatten every chart.
- Lifetime value against cost uses columns, since seven pairs of horizontal bars would need a scrollbar.

## Limitations

- Lifetime value assumes this year's cancel rate holds. Cohorts from late 2025 have had little time to cancel.
- Customers are credited to the ad set in their signup link. Someone who saw a prospecting ad and later converted on retargeting counts only for retargeting, which flatters retargeting.
- Spend is matched to signups by month, so December signups have had less time to convert.
- The thresholds (1x, 3x, 12 months) are fixed in the model. In production I'd keep them in a table the team can edit.
- Provider prices are illustrative and are not quotes from WaveSpeed or fal.ai.

## The DAX and data model

### Data model

![Star schema: Users and Ad Sets by Month join Campaign Segment and Month; Monthly KPIs joins Month; Cohort Retention and AI Provider Costs stand alone](images/data_model.svg)

Neither export includes a list of ad sets or months, so Power Query builds both dimensions from the facts. `Campaign Segment` uses the ad set name, or the channel for signups with no ad set, so organic signups form their own segment:

```powerquery
Add_segment = Table.AddColumn(Data, "segment", each if [adset_name] = null then [channel] else [adset_name], type text),
Result = Table.Distinct(Table.SelectColumns(Add_segment, {"channel", "campaign_name", "segment"}))
```

The spend table builds the same key, so one campaign slicer filters spend and signups together. `Cohort Retention` and `AI Provider Costs` have no relationships, since no ad set or signup month applies to them.

### Unit economics in DAX

Each measure builds on the one before it, and every one divides a sum by a sum. The total row and campaign subtotals therefore recalculate from the underlying rows under any filter:

```dax
CAC = DIVIDE ( [Ad Spend] + [Free User AI Cost], [Customers] )

Margin per Month = DIVIDE ( [Net Revenue] - [Customer AI Cost], [Paid Months] )

Monthly Churn = DIVIDE ( [Cancellations], [Paid Months] )

LTV = DIVIDE ( [Margin per Month], [Monthly Churn] )

LTV to CAC = DIVIDE ( [LTV], [CAC] )

Payback Months = DIVIDE ( [CAC], [Margin per Month] )
```

The spend chart's title finds every ad set below 1x under the current filters and adds up what they took:

```dax
Title Losing Spend =
VAR Sets = ADDCOLUMNS ( VALUES ( 'Campaign Segment'[Segment] ), "@r", [LTV to CAC], "@s", [Ad Spend] )
VAR Losers = FILTER ( Sets, NOT ISBLANK ( [@r] ) && [@r] < 1 )
VAR N = COUNTROWS ( Losers )
VAR Lost = SUMX ( Losers, [@s] )
VAR Who = SWITCH ( N, 1, "One ad set", 2, "Two ad sets", 3, "Three ad sets", N & " ad sets" )
RETURN IF ( N = 0, "Every ad set earns back more than it costs",
    Who & " took $" & FORMAT ( Lost / 1000, "#,0" ) & "K (" & FORMAT ( DIVIDE ( Lost, [Ad Spend] ), "0%" )
    & " of spend) and " & IF ( N = 1, "earns back less than it costs", "earn back less than they cost" ) )
```

## Tools

| | |
|---|---|
| **Built with** | Power BI Desktop (PBIP project: TMDL semantic model, PBIR report), DAX, Power Query |
| **Data** | 14,824 signups (8,641 from Meta Ads), 84 ad set months of spend, 12 months of company totals, cohort retention and AI provider cost for 2025, synthetic |
| **Model** | 2 dimensions built in Power Query, 5 fact tables, 39 measures (24 KPIs, 9 dynamic titles and headers, 6 color rules) |
| **Audience** | The founders and whoever sets the Meta Ads budget, once a month |

- Unit economics: cost to win, margin, cancel rate, lifetime value, payback
- Dimensions built in Power Query from fact tables, with a segment key covering paid and organic users
- DAX: ratios rebuilt from sums so they hold under any filter, `TOPN` and `ADDCOLUMNS` for ranking, dynamic titles, conditional formatting from measures
- A custom theme and one page per decision
- Model and report saved as text (TMDL and PBIR), so changes show up in git diffs

## Open it

Open [`CustomerAcquisitionCost.pbix`](CustomerAcquisitionCost.pbix) in [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop).

To work from the text files instead, open `CustomerAcquisitionCost.pbip`, set the `DataFolder` parameter to this folder's `data/` path, and refresh.

## Files

```
customer-acquisition-cost/
├── CustomerAcquisitionCost.pbix              # report with data
├── CustomerAcquisitionCost.pbip              # project file
├── CustomerAcquisitionCost.SemanticModel/    # tables, relationships and measures (TMDL)
├── CustomerAcquisitionCost.Report/           # two pages, visuals and theme (PBIR)
├── data/                                     # CSV exports of the SQL project's tables
└── images/
```

## About the data

Campaign names, users and amounts are invented. The tables follow the real sources: Meta Ads daily exports by campaign, ad set and placement, product analytics events, subscription billing and AI provider usage logs. The patterns above were planted.

## Same data in SQL and Python

The [customer acquisition cost SQL project](../../sql/customer-acquisition-cost) joins ad spend, signups, billing and AI cost at the user level, and this report reads its tables. The [checkout tracking audit](../../python/checkout-tracking-audit) uses the same data in Python to find why Ads Manager, product analytics and billing count sales differently.
