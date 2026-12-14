# Customer acquisition cost dashboard in Power BI

A two-page Power BI report that shows the founders of a subscription AI video app which Meta ad sets bring in customers worth more than they cost to win, how long each takes to pay back, and whether the business is growing on revenue or on ad spend.

Based on the acquisition and unit economics reporting I built for an AI video startup that bought its users on Meta Ads, rebuilt here in Power BI on synthetic data.

![Clicking through both pages, then picking one campaign](images/00_demo.gif)

## The problem

The app buys most of its users through Meta Ads and pays per generation to two AI providers. Ads Manager reports cost per result, product analytics reports signups, billing reports revenue, and the providers report cost. None of them shows what a paying customer costs to win or how long it takes to earn that back.

The founders need answers to three questions each month:

1. **Which ad sets earn back more than they cost, and which lose money?**
2. **How long does each ad set take to pay back?**
3. **Is the business growing, and where can it save?**

**Terms used here.** *Ad set*: a group of Meta ads with one audience and budget, such as people who visited the pricing page in the last 14 days. *Customer*: a signup who started a paid subscription. *Cost to win a customer* (CAC): ad spend plus the AI cost of free users who never paid, divided by customers won. *Margin a month*: what a paying customer brings in each month after card fees and AI generation cost. *Lifetime value* (LTV): margin a month divided by the monthly cancel rate. *Value / cost*: lifetime value over the cost to win a customer; below 1x, an ad set loses money. *Payback*: months of margin it takes to earn back the cost to win a customer.

## The dashboard

**Count the full cost of a customer.** Free users generate videos too, and the app pays for every one. The cost to win a customer adds that AI cost to ad spend before dividing by customers, so ad sets that bring in many free users who never pay carry their real cost: $2,936 across Meta Ads this year.

**Rebuild unit economics in DAX.** The [SQL project](../../sql/customer-acquisition-cost) publishes a unit economics table with one row per ad set. The report rebuilds every ratio from user-level facts and spend, so the numbers stay correct when someone picks a campaign: totals are recalculated from the underlying rows.

**One page for the budget decision, one for the business.** Page 1 covers Meta Ads only and answers where the next dollar of spend should go. Page 2 covers every channel and shows revenue, retention and AI cost by month.

**Let the titles say the finding.** Each chart title is a DAX measure that writes the takeaway for the current filters, for example "Two ad sets took $57K (34% of spend) and earn back less than they cost." Pick a campaign and the sentence is rewritten for it.

## Findings

### Which ad sets earn back more than they cost?

![Spend and return by ad set](images/02_spend_and_return.jpg)

**What the dashboard shows.** Meta Ads cost $170,121 this year and won 910 customers: $190 each. Those customers are worth $310 over their lifetime, 1.63x what they cost. Two ad sets fall below 1x: Broad 25-54 took the most spend of any ad set ($37,818) and returns 0.97x, and Lookalike 3% Signups returns 0.63x. Together they took $57,444, a third of the budget. Retargeting people who visited the pricing page returns 5.03x: each customer costs $94 and is worth $472.

**How I read it.** Budget follows reach, and return runs the other way. The ad set with the most spend has the second-lowest return, and the best ad set gets the least money. Moving part of the two losing ad sets' budget into retargeting and Lookalike 1% Purchasers (2.34x) is the first change to test. Retargeting audiences are small, so its return will likely fall as spend on it grows.

### How long does each ad set take to pay back?

![Unit economics table](images/03_unit_economics.jpg)

**What the dashboard shows.** Across Meta Ads, a customer earns $21.61 a month after card fees and AI cost, and 7.0% of paying customers cancel each month, so the $190 cost to win one is earned back in 8.8 months. Visited Pricing 14d pays back in 4 months. Lookalike 3% Signups takes 17: its customers cost $350 to win, the most of any ad set, and cancel the fastest (9.4% a month). Broad 25-54 takes 12.1 months.

**How I read it.** Margin a month is nearly flat across ad sets ($20.63 to $23.66). The differences in payback come from the cost to win a customer and from how fast customers cancel, so the lever is targeting. Ad sets that take more than a year to pay back are marked red, because most of their customers will have cancelled before they earn their cost back.

### Is the business growing, and where can it save?

![Growth and retention page](images/04_growth_and_retention.jpg)

![Retention and AI providers](images/05_retention_and_providers.jpg)

**What the dashboard shows.** Revenue passed ad spend in May ($13,490 against $13,253) and was 1.9x spend by December ($34,054 against $18,327). Paying subscribers grew from 78 in January to 1,109 in December. Six months after starting, 60% to 70% of each month's new customers are still paying. AI generation cost $50,519 this year, $5.88 per paying customer a month. The same two models run on both providers, and running all wan-video on WaveSpeed instead of fal.ai would have saved $1,837.

**How I read it.** Growth comes from customers who stay: retention holds between 60% and 70% at six months for every cohort, so each month's ad spend adds to a growing base of revenue. The provider saving is small next to ad spend, but the same model runs on both providers, so moving it is a configuration change.

## Checking the numbers

A DAX query over all eight segments returns the same spend, customers, cost to win, margin, cancel rate, lifetime value, value / cost and payback as `marts.unit_economics`, to the cent. The Meta Ads total row matches the SQL subtotal, and the page 2 cards match the SQL `kpi_monthly` table.

## Design choices

- **A palette marketers already know.** The report is styled after Meta Ads Manager: Meta blue for the main series, cool greys, a blue header band that holds the page buttons and the headline numbers on white cards, and white chart panels on a light grey canvas. It carries no Meta logo or branding.
- **Written for the person reading it.** Labels use plain words ("cost to win a customer", "months to pay back") with the standard terms defined above, and each title leads with the number that matters.
- **Color has a meaning.** Blue is the default. Red marks an ad set that earns back less than it costs, on the spend chart and in the table. In the table, a green tag marks 3x or better, a red tag marks below 1x, and red text marks payback longer than a year. The retention grid darkens as more of a cohort is still paying.
- **The decision page is filtered to Meta Ads.** Organic signups cost almost nothing to win, so their 149x return would flatten every chart. With a page filter, the table total is exactly the "All Meta Ads" figure finance reports.
- **Columns where bars would scroll.** Seven pairs of horizontal bars don't fit at this height without a scrollbar, so lifetime value against cost uses columns.
- **No scrolling anywhere.** Every table and the retention grid show all their rows at 1280 by 720.

## Limitations

- Lifetime value assumes this year's cancel rate holds. Cohorts from late 2025 have had little time to cancel, so their rates are less certain.
- Customers are credited to the ad set in their signup link. A customer who saw a prospecting ad and later converted on a retargeting ad counts only for retargeting, which flatters retargeting.
- Ad spend is matched to signups by month. Signups in December have had less time to convert than those in January.
- The thresholds (1x, 3x, 12 months) are fixed in the model. A real deployment would keep them in a table the team can edit.
- Provider prices are illustrative and are not quotes from WaveSpeed or fal.ai.

## The DAX and data model

### Data model

```mermaid
erDiagram
    CampaignSegment["Campaign Segment"] ||--o{ Users : "ad set or channel"
    CampaignSegment ||--o{ AdSetsByMonth["Ad Sets by Month"] : "ad set"
    Month ||--o{ Users : "signup month"
    Month ||--o{ AdSetsByMonth : "spend month"
    Month ||--o{ MonthlyKPIs["Monthly KPIs"] : "month"
```

`Users` has one row per signup with source, revenue, AI cost and whether they paid. `Ad Sets by Month` has one row per ad set and month with spend. Both dimensions are built in Power Query: `Campaign Segment` is the distinct ad sets from the user table, with organic signups as a segment of their own, and `Month` is the reporting months. `Cohort Retention` and `AI Provider Costs` stand alone, because they describe subscriptions and AI usage, which no ad set or signup month filters.

Tables and columns carry the names a report user would say, such as `Users` and `Campaign Name`. The CSV exports keep their warehouse names, and the model maps each column to its source. Keys and raw amounts that have a measure are hidden, so the field list offers the measure.

The cost to win a customer counts free users' AI cost along with ad spend:

```dax
CAC = DIVIDE ( [Ad Spend] + [Free User AI Cost], [Customers] )

Margin per Month = DIVIDE ( [Net Revenue] - [Customer AI Cost], [Paid Months] )

LTV = DIVIDE ( [Margin per Month], [Monthly Churn] )
```

The spend chart's title finds every ad set below 1x in the current filters and sums what they took:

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

### Unit economics, on dimensions built in Power Query

Each report in this portfolio shows one technique in depth. This one shows unit economics in DAX, on a model whose shared dimensions are built in Power Query.

**A chain of small measures.** Cost to win a customer, margin a month, cancel rate, lifetime value and payback each get their own measure, and each one builds on the ones before it:

```dax
Monthly Churn = DIVIDE ( [Cancellations], [Paid Months] )

LTV to CAC = DIVIDE ( [LTV], [CAC] )

Payback Months = DIVIDE ( [CAC], [Margin per Month] )
```

Every measure divides one sum by another. The total row and each campaign subtotal therefore recompute from the underlying rows for any filter, which is why the Meta Ads total matches the SQL subtotal to the cent. Each step can also be checked on its own when a number looks wrong.

**Dimensions the source doesn't have.** Spend arrives per ad set and month, and signups arrive per user. Neither export includes a list of ad sets or months to join them. Power Query builds both from the facts. `Campaign Segment` reads the user export, gives signups with no ad set their channel as a segment (so organic signups count as their own group), and keeps the distinct rows:

```powerquery
Add_segment = Table.AddColumn(Data, "segment", each if [adset_name] = null then [channel] else [adset_name], type text),
Result = Table.Distinct(Table.SelectColumns(Add_segment, {"channel", "campaign_name", "segment"}))
```

The spend table computes the same `segment` key, so both fact tables join to one dimension, and one campaign slicer filters spend and signups together.

## Tools

| | |
|---|---|
| **Built with** | Power BI Desktop (PBIP project: TMDL semantic model, PBIR report), DAX, Power Query |
| **Data** | 14,824 signups (8,641 from Meta Ads), 84 ad set months of spend, 12 months of company totals, cohort retention and AI provider cost for 2025, synthetic |
| **Model** | 2 dimensions built in Power Query, 5 fact tables, 39 measures (24 KPIs, 9 dynamic titles and headers, 6 color rules) |
| **Audience** | The founders and whoever sets the Meta Ads budget, once a month |

- Translating a budget question into unit economics: cost to win, margin, cancel rate, lifetime value, payback
- Modeling: two dimensions derived in Power Query, facts at stated grains, standalone tables kept out of filters that don't apply to them
- DAX: ratios rebuilt from components so they stay correct under any filter, ranking with `TOPN` and `ADDCOLUMNS`, dynamic titles, measure-driven conditional formatting
- Power Query: typed CSV loads behind one folder parameter, a segment key that covers paid and organic users
- Report design: a custom theme, one page per decision, consistent color meaning, nothing cropped or scrolling
- Validation of every ad set against an independent SQL calculation
- Power BI project files (TMDL and PBIR) kept as text, so every change shows up as a readable diff

## Open it

Needs [Power BI Desktop](https://www.microsoft.com/power-platform/products/power-bi/desktop) (free, Windows).

**Quickest:** download [`CustomerAcquisitionCost.pbix`](CustomerAcquisitionCost.pbix) and open it. The data is saved inside the file, so every page works right away.

**From the project files**, to read or change the model and report as text:

1. Clone the repo and open `powerbi/customer-acquisition-cost/CustomerAcquisitionCost.pbip`.
2. Go to **Transform data → Edit parameters** and set `DataFolder` to the full path of `powerbi/customer-acquisition-cost/data` on your machine.
3. Click **Refresh**.

## Files

```
customer-acquisition-cost/
├── CustomerAcquisitionCost.pbix              # the report with its data saved inside: open this first
├── CustomerAcquisitionCost.pbip              # the project file, for editing as text
├── CustomerAcquisitionCost.SemanticModel/    # tables, relationships and measures as TMDL text
├── CustomerAcquisitionCost.Report/           # the two pages, visuals and theme as PBIR JSON
├── data/                                     # CSV exports of the SQL project's published tables
└── images/                                   # screenshots used in this README
```

## About the data

The data is synthetic. It follows the structure of the real sources: Meta Ads daily exports by campaign, ad set and placement, product analytics events, subscription billing and AI provider usage logs. Campaign names, users and amounts are invented, and the patterns described above were planted so the analysis has something real to find.

## Same data in SQL and Python

The report reads the tables published by the [customer acquisition cost SQL project](../../sql/customer-acquisition-cost), which joins ad spend, signups, billing and AI cost at the user level. The [checkout tracking audit](../../python/checkout-tracking-audit) uses the same data in Python to find why Ads Manager, product analytics and billing count sales differently.
