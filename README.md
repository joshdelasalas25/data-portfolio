# Data portfolio

Six projects that rebuild analytics work I did in production: three in SQL, three in Python. Each one runs end to end on synthetic data with the same structure and the same problems as the original, and each README is a short case study: the problem, what I built, what the analysis found, and how to run it.

## SQL (T-SQL on Microsoft SQL Server)

| Project | What it does |
|---|---|
| [Medical billing reconciliation](sql/billing-reconciliation) | Matches every insurance claim to its payments and contract rate, then flags denied, short-paid, double-paid and unpaid claims with how long each dollar has been outstanding. |
| [Customer acquisition cost](sql/customer-acquisition-cost) | Joins Meta Ads spend, signups, subscriptions, payments and AI generation cost to show which ad sets bring in customers worth more than they cost. |
| [Call center agent KPIs](sql/call-center-agent-kpis) | Joins dialer logs, login sessions, CRM outcomes and QA reviews into one agent scorecard that measures what each agent's calls are worth. |

## Python (pandas)

| Project | What it does |
|---|---|
| [Medical billing data cleanup](python/billing-data-cleanup) | Turns messy billing exports into validated tables, then finds where revenue is lost. |
| [Checkout tracking audit](python/checkout-tracking-audit) | Reconciles Meta Ads Manager, product analytics and billing, which all count sales differently, and finds why each one is off. |
| [Lead list cleanup and response analysis](python/lead-list-cleanup) | Merges four overlapping lead lists into one row per person, removes do-not-contact people, and measures which script, titles and lists got replies. |

## How every project is built

- Raw exports load as text, get typed and cleaned explicitly, and every rejected row is kept with its reason.
- Data checks run before anything is published. If a blocking check fails, the last good output stays in place.
- Outputs are shaped for Power BI: the SQL projects publish star-schema tables in SQL Server, and the Python projects write Parquet and CSV.
- GitHub Actions runs every project on each push, the SQL ones against a SQL Server container. Python projects are linted with ruff and tested with pytest against a planted answer key.
- The charts and tables in each README are screenshots of a real run.

All names, companies, figures and records are synthetic.
