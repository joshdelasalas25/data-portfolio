"""The reconciliation: Ads Manager purchases vs product analytics checkouts vs billing subscriptions."""

from __future__ import annotations  # modern type hints

import pandas as pd  # frames

CHECKOUT = "checkout_completed"  # the product analytics event that should mean "a sale"


def _month(ts: pd.Series) -> pd.Series:
    return ts.dt.to_period("M").dt.to_timestamp()  # first day of the month, a clean Power BI date key


def dedupe_checkouts(events: pd.DataFrame, window_seconds: int) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Split checkout events into kept and removed. A repeat from the same user inside the window is a double fire."""
    checkouts = events[events["event_name"] == CHECKOUT].sort_values(["user_id", "event_ts", "event_id"])  # in order
    gap = checkouts.groupby("user_id")["event_ts"].diff().dt.total_seconds()  # seconds since this user's last one
    is_repeat = gap.lt(window_seconds).fillna(False)  # first event per user has no gap and is kept
    removed = checkouts[is_repeat].assign(seconds_after_previous=gap[is_repeat])  # the audit trail
    return checkouts[~is_repeat].reset_index(drop=True), removed.reset_index(drop=True)  # kept, removed


def purchase_ledger(users: pd.DataFrame, checkouts: pd.DataFrame, subs: pd.DataFrame, window_days: int) -> pd.DataFrame:
    """One row per buyer seen by either system, with where they came from and whether the systems agree."""
    first = checkouts.groupby("user_id", as_index=False)["event_ts"].min()  # first checkout per user
    first = first.rename(columns={"event_ts": "checkout_ts"})  # clearer name
    billing = subs[["user_id", "subscription_id", "plan", "monthly_price", "started_at"]]  # billing side
    ledger = billing.merge(first, on="user_id", how="outer", indicator=True)  # full outer: keep both orphans
    ledger["match_status"] = ledger["_merge"].map(  # plain-language status
        {"both": "matched", "left_only": "billing only", "right_only": "analytics only"}
    ).astype("string")
    ledger = ledger.drop(columns="_merge")  # merge marker no longer needed
    attrs = ["user_id", "signup_ts", "channel", "campaign_name", "adset_name", "naive_adset", "utm_campaign_raw"]
    ledger = ledger.merge(users[attrs], on="user_id", how="left")  # attribution from the signup's UTM tags
    purchased = ledger["started_at"].fillna(ledger["checkout_ts"])  # billing time when we have it
    ledger["days_to_purchase"] = (purchased - ledger["signup_ts"]).dt.total_seconds() / 86_400  # click -> sale
    ledger["inside_click_window"] = ledger["days_to_purchase"].le(window_days)  # Ads Manager could credit it
    return ledger.sort_values("user_id").reset_index(drop=True)  # stable order for diffs


def adset_reconciliation(ads: pd.DataFrame, events: pd.DataFrame, kept: pd.DataFrame,
                         ledger: pd.DataFrame, users: pd.DataFrame) -> pd.DataFrame:
    """Per ad set: spend, what Ads Manager claims, what analytics logged, what billing confirms."""
    meta = ads.groupby("adset_name").agg(  # Ads Manager side
        campaign_name=("campaign_name", "first"),
        spend=("spend", "sum"),
        meta_purchases=("meta_purchases", "sum"),
        meta_purchase_value=("meta_purchase_value", "sum"),
    )
    raw = events[events["event_name"] == CHECKOUT].merge(users[["user_id", "adset_name"]], on="user_id")  # raw events
    meta["analytics_checkouts_raw"] = raw.groupby("adset_name").size()  # before dedupe
    dedup = kept.merge(users[["user_id", "adset_name"]], on="user_id")  # after dedupe
    meta["analytics_checkouts"] = dedup.groupby("adset_name").size()  # one per buyer
    paid = ledger[ledger["subscription_id"].notna()]  # billing-confirmed buyers
    meta["billing_customers"] = paid.groupby("adset_name").size()  # system of record
    meta["first_month_revenue"] = paid.groupby("adset_name")["monthly_price"].sum()  # comparable to Meta's value
    meta["naive_dashboard_customers"] = paid.groupby("naive_adset").size()  # without tag normalization
    out = meta.reset_index().fillna(0)  # ad sets with no buyers show 0
    count_cols = ["analytics_checkouts_raw", "analytics_checkouts", "billing_customers", "naive_dashboard_customers"]
    out[count_cols] = out[count_cols].astype("int64")  # counts are whole numbers
    out["meta_overcount"] = (out["meta_purchases"] / out["billing_customers"]).round(2)  # 2.0 = Meta claims double
    out["meta_cpa"] = (out["spend"] / out["meta_purchases"]).round(2)  # cost per purchase in Ads Manager
    out["true_cpa"] = (out["spend"] / out["billing_customers"]).round(2)  # cost per purchase billing can confirm
    out["meta_rank"] = out["meta_cpa"].rank(method="min").astype("int64")  # 1 = cheapest per Ads Manager
    out["true_rank"] = out["true_cpa"].rank(method="min").astype("int64")  # 1 = cheapest per billing
    return out.sort_values("true_cpa").reset_index(drop=True)  # best ad set first


def monthly_reconciliation(ads: pd.DataFrame, events: pd.DataFrame, kept: pd.DataFrame,
                           ledger: pd.DataFrame) -> pd.DataFrame:
    """Per month, all channels and Meta only: the trend view for the dashboard."""
    meta = ads.groupby(_month(ads["date"]))["meta_purchases"].sum().rename("meta_purchases")  # Ads Manager
    raw = events[events["event_name"] == CHECKOUT]  # every checkout event, duplicates included
    raw = raw.groupby(_month(raw["event_ts"])).size().rename("analytics_checkouts_raw")  # before dedupe
    dedup = kept.groupby(_month(kept["event_ts"])).size().rename("analytics_checkouts")  # after dedupe
    paid = ledger[ledger["subscription_id"].notna()]  # billing-confirmed
    billing = paid.groupby(_month(paid["started_at"])).size().rename("billing_customers")  # all channels
    meta_paid = paid[paid["channel"] == "Meta Ads"]  # Meta-sourced only
    billing_meta = meta_paid.groupby(_month(meta_paid["started_at"])).size().rename("billing_meta_customers")
    out = pd.concat([meta, raw, dedup, billing, billing_meta], axis=1).fillna(0).astype("int64")  # one row/month
    out.index.name = "month"  # name the index before it becomes a column
    return out.reset_index()  # month as a column for Power BI


def count_bridge(ads: pd.DataFrame, events: pd.DataFrame, removed: pd.DataFrame, ledger: pd.DataFrame) -> pd.DataFrame:
    """The walk from each system's number to the confirmed one, as a small table for the README and the dashboard."""
    paid = ledger[ledger["subscription_id"].notna()]  # billing-confirmed buyers
    meta_buyers = int((paid["channel"] == "Meta Ads").sum())  # buyers whose signup came from a Meta ad
    meta_claim = int(ads["meta_purchases"].sum())  # Ads Manager's total
    raw = int((events["event_name"] == CHECKOUT).sum())  # product analytics total, duplicates included
    rows = [  # (system, step, purchases)
        ("Product analytics", "checkout_completed events", raw),
        ("Product analytics", "less double-fired events", -len(removed)),
        ("Billing", "subscriptions started", len(paid)),
        ("Billing", "less organic and direct buyers", -int((paid["channel"] != "Meta Ads").sum())),
        ("Billing", "buyers who came from a Meta ad", meta_buyers),
        ("Ads Manager", "reported purchases", meta_claim),
        ("Ads Manager", "purchases billing cannot confirm", meta_buyers - meta_claim),
    ]
    return pd.DataFrame(rows, columns=["system", "step", "purchases"])  # tidy, one step per row
