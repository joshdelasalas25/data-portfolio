# Data portfolio

Eleven case studies that rebuild analytics work I did in production, on synthetic data: four in SQL, three in Python and four in Power BI. Each link opens a short write-up covering the problem, what I built, what it found, and how to run it.

## SQL (T-SQL on Microsoft SQL Server)

1. **[Revenue cycle reporting](sql/revenue-cycle)**
   - **Problem:** a medical billing export of 109,103 transactions had to become trusted reporting on charges, cash, A/R, denials and underpayments for three practices.
   - **Found:** the A/R rebuilt from the ledger ties to the billing system within $1, after fixing a parser that had turned 304 voided charges into new charges. Two locations enter charges three times slower than the rest. One payer paid drug lines $62,031 below contract.

2. **[Claim follow-up and collections](sql/claim-follow-up)**
   - **Problem:** billers and collectors were ranked on notes and calls, and nobody could see which work brought in cash or which claims sat untouched.
   - **Found:** crediting each payment to the rebill or appeal behind it reverses the leaderboard: the biller with the most actions ranks last on cash. Each status note pushed a claim off the shared list for a week, which is how 186 claims ($127,394) that need a rebill or appeal have only ever had notes.

3. **[Customer acquisition cost](sql/customer-acquisition-cost)**
   - **Problem:** ad spend, signups, billing and AI costs sat in four systems, so nobody could see what a customer cost to win or how long payback took.
   - **Found:** $190 to win a customer, 8.8 months to pay it back. Once double-fired checkout events are removed, product analytics and billing agree buyer for buyer. AI cost is about $6 per paying customer a month, a fifth of what they pay.

More SQL:

- **[Call center agent KPIs](sql/call-center-agent-kpis):** one agent scorecard and a cold call pipeline (dial, pickup, conversation, open, meeting, won) from dialer, phone system, CRM and QA exports. The top dialer ranks 20th of 22 on closed revenue per hour, and leads called within 5 minutes answer twice as often, yet only 4% of inbound leads got that call.

## Python (pandas, scikit-learn)

1. **[Cash forecast and denial risk](python/revenue-cycle-forecast)**
   - **Problem:** overlapping daily billing exports, loaded with a key that counted $43,475 of charges twice, plus a need to forecast cash and rank claims by denial risk.
   - **Found:** every transaction kept once and every balance tied to the billing system. Next month's cash forecast within 4.7% in backtests, against 7.4% for a 3-month average. The riskiest 10% of claims were denied 2.2x as often as average.

2. **[Checkout tracking audit](python/checkout-tracking-audit)**
   - **Problem:** Meta Ads Manager, product analytics and billing each reported a different number of sales.
   - **Found:** Ads Manager reported 2,465 purchases and billing confirms 910. 70 double-fired checkout events explain the analytics gap. The ad set Ads Manager put at $85 per purchase costs $344 per real sale.

3. **[Lead list cleanup and response analysis](python/lead-list-cleanup)**
   - **Problem:** four overlapping lead lists, with customers and unsubscribes mixed in, had to become one send list, and the team wanted to know what got replies.
   - **Found:** 7,709 rows were 5,200 people, and 489 of them must not be emailed. The problem-first script got 19.9% positive replies, against 10.0% for the credentials-first script.

## Power BI

1. **[Revenue cycle executive dashboard](powerbi/revenue-cycle)**
   - **Problem:** the owners of three practices needed to see each month whether billing was turning into cash, whether unpaid balances were aging, and which practice needed help first.
   - **Found:** A/R over 90 days rose from 25% to 39% in 2025 while charges grew 10%. All three practices missed at least one target in December 2025. Every measure matches the SQL pipeline for all 72 practice months.

2. **[Claim follow-up and collections dashboard](powerbi/claim-follow-up)**
   - **Problem:** a billing manager needed a weekly view of which claims to work now, which billers turn work into cash, and which collectors get patient balances paid.
   - **Found:** the busiest biller (34 actions a day) ranks last of 6 on cash recovered. 186 open claims ($127K) that need a rebill or appeal have only had notes, listed with whoever touched each one last. Collectors who reach guarantors within 14 days collect 74%.

3. **[Customer acquisition cost dashboard](powerbi/customer-acquisition-cost)**
   - **Problem:** the founders of an AI video app needed to see which Meta ad sets bring in customers worth more than they cost, how long each takes to pay back, and whether revenue is outgrowing ad spend.
   - **Found:** the ad set with the most spend (Broad 25-54, $37,818) returns 0.97x, and two ad sets took a third of the budget while earning back less than they cost. Retargeting pricing-page visitors returns 5.03x and pays back in 4 months. Every ad set matches the SQL unit economics to the cent.

4. **[Cold call pipeline dashboard](powerbi/call-center-agent-kpis)**
   - **Problem:** the manager of an outbound calling floor needed to see where cold call leads drop out between the first dial and a won deal, which lead sources pay off, and which agent is weak at which step.
   - **Found:** the biggest drop is the pitch: only 37% of leads who talk are open to more. Referral leads end in a deal 6.2% of the time, purchased list leads 1.4%. The agent who books the most meetings wins 11% of them against 38% for the floor. Every total and rate matches the SQL pipeline.

## How the SQL and Python projects are built

- One command runs it end to end. Data checks run before anything is published, and a failed blocking check keeps the last good output in place.
- Rejected rows are kept with their reason.
- Outputs are shaped for Power BI: SQL projects publish star-schema tables, Python projects write Parquet and CSV.
- GitHub Actions runs every project on each push. Python projects are tested with pytest against a planted answer key.
- Charts in each write-up come from a real run.

All names, companies, figures and records are synthetic.
