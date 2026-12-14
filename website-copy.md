# Website copy draft: the Portfolio section

Draft for the Portfolio section of joshdelasalas.com. It follows the site's current format:

- **Card:** title, one-line question, tags.
- **Panel (opens on click):** Question, Data, Built with, What it shows, then a link.

"Built with" names the one technique each report shows best, so each card shows a different skill. These four cards replace the "Power BI report, In progress" placeholder and sit under the Power BI tool filter. The link on each panel goes to the report's folder on GitHub, where the README, the .pbix and the demo GIF are. The demo GIF (`images/00_demo.gif`) can serve as the card picture.

Not for the GitHub repo: delete this file once the copy is on the site.

---

## Portfolio intro line

Goes under the "Portfolio" heading, above the filters.

**Recommended:**

> Each project starts with a question a manager had to answer. The data is synthetic, modeled on reporting I've built, and every dashboard number is checked against its SQL source.

**Shorter:**

> Real business questions, synthetic data, and every number checked against its SQL source.

The recommended line does three jobs in two sentences. It frames the work as answering business questions. It says plainly that the data is synthetic, which protects you if someone asks. And it names the check against SQL, which few portfolios can claim.

---

## Card order

The grid shows two cards per row, so each row pairs different industries. Healthcare, sales and marketing then all show in the first four cards.

### Visualizations (the default view)

| # | Card | Tool | Why here |
|---|---|---|---|
| 1 | Revenue cycle performance | Power BI | Executive one-pager on real-world healthcare data; the strongest first impression |
| 2 | Cold call pipeline | Power BI | A different industry beside it, and the boldest design (black and gold) |
| 3 | Customer acquisition cost | Power BI | Marketing and unit economics |
| 4 | Collections | Power BI | Operations: a work queue a team acts on each week |
| 5 | HR analytics | Tableau | The most polished of the Tableau builds |
| 6 | Inventory analysis | Tableau | |
| 7 | Walmart retail analysis | Tableau | |
| 8 | Adidas US sales | Tableau | |
| | Show 6 #WorkoutWednesday builds | Tableau | Keep behind the button |

- **Remove the placeholder.** Cards 1 to 4 replace "Power BI report, In progress".
- **Rename the button** "Show 6 more Tableau builds" to "Show 6 #WorkoutWednesday builds". Naming the challenge says what they are: technique practice, which is a strength when labeled.
- **Tableau after Power BI.** The Tableau builds use well-known public datasets that reviewers often recognize, so they read better after the four projects built on real-world reporting.

### SQL (fills the empty "SQL projects" placeholder)

Same order as the Power BI cards, because each SQL project is the model behind the matching report.

| # | Card | Card question |
|---|---|---|
| 1 | Revenue cycle reporting | Do charges, cash, A/R and denials tie back to the billing system's own month-end report? |
| 2 | Call center agent KPIs | What is each agent's call worth, and where does each agent's pipeline leak? |
| 3 | Customer acquisition cost | Which ad sets bring in customers worth more than they cost? |
| 4 | Claim follow-up and collections | Which rebills, appeals and calls actually turn into cash? |

### Python (fills the empty "Python projects" placeholder)

| # | Card | Card question |
|---|---|---|
| 1 | Checkout tracking audit | Why do the ad platform, product analytics and billing count sales differently? |
| 2 | Cash forecast and denial risk | How much cash comes in over the next three months, and which claims are likely to be denied? |
| 3 | Lead list cleanup | Which script, titles and lists produced replies, once four overlapping lists are merged? |

The checkout audit goes first because it is the same story as the case study on your home page ("The checkout numbers that didn't match"), so a visitor who clicks through finds the work behind it.

### AI and automation

Keep the four cards as they are.

### Linking the pairs

Each Power BI panel can end with two links: "View on GitHub" and "See the SQL behind it". The matching SQL panel links back with "See the dashboard". A reviewer who clicks both sees one problem solved end to end, from raw exports to a model to the report.

---

## 1. Revenue cycle performance

**Card question:** Is billing turning into cash, and which practice needs attention first?

**Tags:** Power BI, DAX time intelligence

| | |
|---|---|
| **Question** | Is billing turning into cash, are unpaid balances getting older, and which of three practices needs attention first? |
| **Data** | 109,103 ledger transactions, 31,588 charge lines, 2,866 denials and 13 month-end A/R snapshots, January 2024 to December 2025, synthetic |
| **Built with** | Time intelligence in DAX on a star schema: a rolling three-month Days in A/R, balances read at a single month-end instead of summed, month-over-month and year-over-year comparisons, and a second date relationship switched on for denial decisions |
| **What it shows** | 39% of A/R is over 90 days old, up from 25% a year earlier, and all three practices miss at least one target in December 2025. |

**Link text:** View on GitHub

---

## 2. Collections

**Card question:** Which claims need work now, and which billers turn their work into cash?

**Tags:** Power BI, Dynamic titles

| | |
|---|---|
| **Question** | Which claims in the follow-up queue need work now, which billers turn their work into cash, and which collectors get patient balances paid? |
| **Data** | 5,845 queued claims, 14,719 biller actions, 2,377 patient accounts and 10,562 collector activities, May to December 2025, synthetic |
| **Built with** | Chart titles written by DAX measures that rank staff and state the finding for whatever filters are set, cash per day measured per day actually worked, and a work queue that tags each claim with the action it needs |
| **What it shows** | 186 claims need a rebill or appeal but have only had notes, and the busiest biller ranks last of six on cash recovered. |

**Link text:** View on GitHub

---

## 3. Cold call pipeline

**Card question:** Where do cold call leads drop out, and which agents lose them at which step?

**Tags:** Power BI, DAX benchmarking

| | |
|---|---|
| **Question** | How far do cold call leads get from the first dial to a won deal, where do they drop out, and which agents lose people at which step? |
| **Data** | One quarter of outbound calling: 112,323 dials to 33,306 leads, 4,490 booked meetings and 22 agents, synthetic |
| **Built with** | A seven-step funnel driven by a disconnected stage table, each agent compared with the floor median at every step, and color rules written as DAX measures that flag the step where each agent falls furthest behind |
| **What it shows** | The biggest drop is from conversation to interest, where only 37% go further, and three agents each fall behind at a different step. |

**Link text:** View on GitHub

---

## 4. Customer acquisition cost

**Card question:** Which ad sets bring in customers worth more than they cost to win?

**Tags:** Power BI, Unit economics

| | |
|---|---|
| **Question** | Which Meta ad sets bring in customers worth more than they cost to win, how long does each take to pay back, and is the business growing on revenue or on ad spend? |
| **Data** | 14,824 signups, 84 ad set months of spend, cohort retention and AI provider cost for a subscription app, 2025, synthetic |
| **Built with** | Unit economics built from DAX measures (cost to win a customer, lifetime value, payback months) and dimensions built in Power Query from the fact tables, so ad spend and signups filter together |
| **What it shows** | Two ad sets took $57K, 34% of spend, and earn back less than they cost, while the best returns 5.03x its cost. |

**Link text:** View on GitHub

---

# SQL cards

Each SQL card links to its GitHub folder ("View on GitHub") and to the Power BI report built on it ("See the dashboard"). Picture: the first chart or table image in the project's README.

## 5. Revenue cycle reporting

**Card question:** Do charges, cash, A/R and denials tie back to the billing system's own month-end report?

**Tags:** SQL, Data quality checks

| | |
|---|---|
| **Question** | How fast do charges get entered, how much cash comes in, how old is the A/R, and why do claims get denied, for three physician practices? |
| **Data** | 110,963 ledger rows, 2,866 denial lines and a month-end A/R report, 2024 to 2025, synthetic |
| **Built with** | T-SQL on SQL Server: raw exports cleaned with reusable parsing functions, a star schema of 11 tables, and 11 checks that tie every total to the billing system's own report; a failed check stops the run so Power BI keeps the last good tables |
| **What it shows** | $2.76M was denied over two years and $741K of it written off, and two locations take three times longer than the rest to enter charges. |

## 6. Call center agent KPIs

**Card question:** What is each agent's call worth, and where does each agent's pipeline leak?

**Tags:** SQL, Joining systems

| | |
|---|---|
| **Question** | Which agents bring in value, beyond making the most calls, and at which pipeline step does each one lose leads? |
| **Data** | One quarter: 113,711 dialer rows, 2,770 login sessions, 33,308 CRM leads and 965 QA reviews for 22 agents, synthetic |
| **Built with** | T-SQL on SQL Server: four systems (dialer, phone logins, CRM, QA) joined at the call, day, week and quarter level, with checks that prove the dialer and the CRM agree on every qualified lead in both directions |
| **What it shows** | The top dialer ranks 20th of 22 on value, and the top qualifier's leads are rejected by the client 42.5% of the time. |

## 7. Customer acquisition cost

**Card question:** Which ad sets bring in customers worth more than they cost?

**Tags:** SQL, Unit economics

| | |
|---|---|
| **Question** | What does a paying customer cost to win from each Meta ad set, what do they earn back after AI costs, and how long does payback take? |
| **Data** | One year: 10,220 Meta Ads rows, 14,824 signups, 7,959 charges and 138,280 AI usage rows, synthetic |
| **Built with** | T-SQL on SQL Server: ad, product, billing and AI cost data joined per user, duplicate checkout events removed with a window function, and CAC, LTV and payback per ad set with subtotals from `GROUPING SETS` |
| **What it shows** | A customer costs $190 to win and is worth $310, and two ad sets took a third of all spend while returning less than they cost. |

## 8. Claim follow-up and collections

**Card question:** Which rebills, appeals and calls actually turn into cash?

**Tags:** SQL, Attribution

| | |
|---|---|
| **Question** | What is stuck in the follow-up queue, and which billers and collectors turn their work into cash? |
| **Data** | 5,845 queued claims, 14,719 biller actions, 5,271 claim payments and 10,562 collector activities, May to December 2025, synthetic |
| **Built with** | T-SQL on SQL Server: an attribution rule that credits each insurance payment to the last rebill or appeal in the 60 days before it, and staff names under several spellings resolved to one person |
| **What it shows** | The busiest biller logs 34 actions a day and brings in the least cash, while one biller's fixes brought in 56% of the team's $740,707. |

---

# Python cards

Each Python card links to its GitHub folder. Picture: the first chart in the project's README.

## 9. Checkout tracking audit

**Card question:** Why do the ad platform, product analytics and billing count sales differently?

**Tags:** Python, Reconciliation

| | |
|---|---|
| **Question** | Ads Manager, product analytics and billing each report a different number of sales. Which one is right, and why are the others off? |
| **Data** | 10,220 ad rows, 14,824 users, 24,992 events and 1,551 subscriptions, synthetic |
| **Built with** | pandas: a buyer-level match across three systems that traces each gap to its cause, and 8 pytest tests that run the whole pipeline against a planted answer key |
| **What it shows** | Ads Manager reported 2,465 purchases where billing confirms 910, and the gap reorders which ad sets look best. |

## 10. Cash forecast and denial risk

**Card question:** How much cash comes in next quarter, and which claims are likely to be denied?

**Tags:** Python, Forecasting

| | |
|---|---|
| **Question** | How much cash will three practices collect over the next three months, and which claims still waiting on the payer should the billing team check first? |
| **Data** | A base export plus 31 overlapping daily drops, 139,459 billing ledger rows, 2024 to 2025, synthetic |
| **Built with** | pandas and scikit-learn: a payment-curve forecast backtested against a simple average over 9 months, and a denial risk model scored on a quarter it never saw |
| **What it shows** | The forecast misses by 4.7% one month ahead against 7.4% for the average, and the riskiest 10% of claims are denied 2.2 times as often. |

## 11. Lead list cleanup

**Card question:** Which script, titles and lists produced replies, once four overlapping lists are merged?

**Tags:** Python, A/B testing

| | |
|---|---|
| **Question** | Who is actually on four overlapping lead lists, who must not be emailed, and which script, titles and lists produced replies? |
| **Data** | 7,709 lead rows from 4 sources, a suppression list and 4,357 outreach results, synthetic |
| **Built with** | pandas: people matched across four lists, customers, unsubscribes and bounces removed before sending, and a significance test on three email scripts |
| **What it shows** | 7,709 rows were 5,200 people, and the problem-first script drew twice the positive replies of the credentials-first one. |
