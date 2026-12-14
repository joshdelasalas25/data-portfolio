# Checkout tracking audit in Python

A pandas pipeline that reconciles three systems that count sales differently (Meta Ads Manager, product analytics and billing), finds why each one is off, and publishes tables a dashboard can rely on.

At an AI video startup, Meta Ads and product analytics reported very different checkout counts. I traced the mismatch and worked with engineering to fix the tracking. This version runs on synthetic data with the same problems.

![Three counts](images/01_three_counts.png)

## The problem

A subscription AI video app buys its traffic on Facebook and Instagram. Marketing judged ad sets by the purchases Ads Manager reported. Product analytics showed fewer checkouts, and billing showed fewer still. Nobody could judge an ad set by cost per sale until the three numbers were reconciled.

Three things were going on:

- Ads Manager credits purchases with its own attribution rules (view-through, modeled conversions), and its numbers can't be checked against a customer list.
- The app's success page sometimes fired `checkout_completed` twice.
- Ad URLs were tagged by hand. Meta traffic arrived with seven different `utm_source` spellings, and some campaigns in upper case.

## The pipeline

Run with one command from `src/checkout_audit/`:

1. Loads each system's export as text, then types dates, money (some spend arrives as `$1,234.56`) and counts.
2. Cleans UTM tags (trim, lowercase) and maps them to a channel and to Ads Manager's campaign and ad set names.
3. Removes double-fired checkouts: a repeat from the same user within 60 seconds. Every removed event is saved with the gap in seconds.
4. Builds a purchase ledger, one row per buyer, joining billing and analytics with a full outer join so a sale missing from either side shows up.
5. Reconciles by ad set and by month: spend, Ads Manager purchases, raw and deduped checkouts, billing customers, and cost per sale both ways.
6. Runs 9 checks. If a blocking check fails, nothing is written and the last good output stays in place.

The [analysis notebook](notebooks/analysis.ipynb) answers six questions about where the counts split.

## Findings

| System | Count |
|---|---:|
| Ads Manager purchases | 2,465 |
| Analytics checkouts | 1,621 |
| Billing subscriptions | 1,551 |
| Billing customers from Meta ads | 910 |

**Ads Manager reports 2.7 times the sales billing confirms from Meta.** Its purchase value ($71,645) is 2.8 times the first-month revenue billing recorded from those buyers ($25,810). Retargeting is over-reported most: 841 purchases in Ads Manager, 203 in billing (4.1x). Prospecting is 2.3x.

![Over-reporting by ad set](images/02_overcount_by_adset.png)

**The over-reporting changes which ad sets look good.** Ads Manager puts Lookalike 3% Signups at $85 per purchase, level with three other prospecting ad sets. In billing it's $344 per sale, the worst of the seven. Across all ad sets, spend per sale is $69 in Ads Manager and $187 in billing.

![Cost per sale](images/03_cpa_meta_vs_billing.png)

**All 70 extra analytics checkouts are double fires**, a second `checkout_completed` from the same user 1 to 4 seconds after the first. With them removed, analytics and billing match buyer for buyer.

**8% of Meta buyers drop out of ad set reports without tag cleanup.** 70 of 910 arrived with an upper-case `utm_campaign`, and an exact-match join gives them no ad set.

**30% of Meta buyers paid more than 7 days after their first visit**, outside Ads Manager's default click window. So Ads Manager misses some real sales while over-reporting others.

![Days to purchase](images/04_days_to_purchase.png)

![Monthly counts](images/05_monthly_counts.png)

## Checking the numbers

![Validation checks](images/08_validation_checks.png)

The 8 error checks guard the data: every deduped checkout has a subscription and every subscription has a checkout, every signup from an ad maps to an ad set, and the totals tie out. The warning check flags any ad set where Ads Manager reports more than 2x what billing confirms, so the over-reporting shows up in every scheduled run's log.

One test deletes a single subscription from the billing export and confirms the run fails on `no_analytics_orphans` and publishes nothing.

## The Python

Double fires are easy to spot once events are sorted by user and time:

![Double fire](images/06_double_fire.png)

The dedupe takes the gap to the same user's previous checkout and applies a cutoff:

```python
checkouts = events[events["event_name"] == CHECKOUT].sort_values(["user_id", "event_ts", "event_id"])
gap = checkouts.groupby("user_id")["event_ts"].diff().dt.total_seconds()  # seconds since this user's last one
is_repeat = gap.lt(window_seconds).fillna(False)  # first event per user has no gap and is kept
```

Tag cleanup, and what an exact-match join would have lost:

![UTM cleanup](images/07_utm_cleanup.png)

The ledger uses an outer join with an indicator column, so a buyer who exists in only one system gets a status:

```python
ledger = billing.merge(first, on="user_id", how="outer", indicator=True)  # full outer: keep both orphans
ledger["match_status"] = ledger["_merge"].map(
    {"both": "matched", "left_only": "billing only", "right_only": "analytics only"}
)
```

The main output, one row per ad set, for Power BI:

![Ad set reconciliation](images/09_adset_reconciliation.png)

## Tools

| | |
|---|---|
| **Built with** | Python, pandas, matplotlib, pytest |
| **Data** | 10,220 ad rows, 14,824 users, 24,992 events, 1,551 subscriptions, synthetic |
| **Output** | 4 reconciliation tables (Parquet and CSV), a duplicate-event file, a run report |
| **Tests** | 8, including end-to-end runs against a planted answer key |

- pandas: typed parsing, outer joins with indicators, grouped time differences, groupby aggregation, monthly periods
- Three sources reconciled into one ledger, with every removed or unmatched row kept for audit
- YAML config with environment-variable overrides
- Logging, exit codes and a JSON run report for scheduled runs
- pytest unit tests plus end-to-end tests against a planted answer key
- Packaging with `pyproject.toml` and `uv`, ruff, CI on GitHub Actions

## Run it

Needs Python 3.11+ and [uv](https://docs.astral.sh/uv/).

```bash
git clone <this repo>
cd data-portfolio/python/checkout-tracking-audit
uv sync --extra analysis
uv run checkout-audit           # load, dedupe, reconcile, validate, write data/output/
uv run pytest                   # 8 tests
```

To make a fresh synthetic dataset: `uv run python scripts/generate_data.py data/raw --seed 11`.

To run on real exports, copy `config/settings.yaml` to `config/settings.prod.yaml`, point the paths at the real files, and run with `PIPELINE_CONFIG=config/settings.prod.yaml uv run checkout-audit`.

## Files

```
checkout-tracking-audit/
├── data/raw/                   # Ads Manager, analytics and billing exports
├── config/settings.yaml        # paths, dedupe window, click window, thresholds
├── src/checkout_audit/
│   ├── cleaning.py             # parsing functions
│   ├── sources.py              # one loader per system
│   ├── audit.py                # dedupe, ledger, reconciliation tables
│   ├── validate.py             # checks that block a bad run
│   ├── pipeline.py             # load -> reconcile -> validate -> write
│   └── cli.py                  # command line entry point
├── notebooks/analysis.ipynb
├── tests/
└── images/
```

## About the data

Campaign names, ad set names and users are invented. The exports follow the structure of the real ones and carry the same problems.

## Same data in SQL and Power BI

The [customer acquisition cost SQL project](../../sql/customer-acquisition-cost) uses the same dataset to calculate acquisition cost, payback and lifetime value, and the [customer acquisition cost dashboard](../../powerbi/customer-acquisition-cost) shows it in Power BI.
