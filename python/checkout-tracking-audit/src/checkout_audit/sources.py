"""One loader per system: Ads Manager, product analytics, billing. Each returns typed rows plus rejects."""

from __future__ import annotations  # modern type hints

from checkout_audit.cleaning import (  # shared primitives
    Loaded,
    RejectLog,
    normalize_tag,
    normalize_text,
    parse_int,
    parse_money,
    parse_ts,
    read_raw_csv,
)
from checkout_audit.config import Settings  # paths

AD_KEYS = ["date", "campaign_name", "adset_name", "placement"]  # grain of both Ads Manager exports


def load_ads(settings: Settings) -> Loaded:
    """Daily spend and Ads Manager's reported purchases, one row per ad set, placement and day."""
    spend = read_raw_csv(settings.raw_dir / "meta_ads_daily.csv")  # delivery export
    reported = read_raw_csv(settings.raw_dir / "meta_reported_conversions.csv")  # conversions export
    rows_in = len(spend)  # the spend file defines the grain
    df = spend.merge(reported, on=AD_KEYS, how="left", validate="one_to_one")  # same grain, so 1:1
    rejects = RejectLog()  # parse failures land here
    for col in ("campaign_name", "adset_name", "placement"):  # labels
        df[col] = normalize_text(df[col])  # trim stray spaces from the export
    df["date"] = parse_ts(df["date"], "%Y-%m-%d")  # daily grain
    df["spend"] = parse_money(df["spend"])  # about 10% of rows arrive as "$1,234.56"
    for col in ("impressions", "clicks", "meta_purchases"):  # counts
        df[col] = parse_int(df[col])  # text -> Int64
    df["meta_purchase_value"] = parse_money(df["meta_purchase_value"])  # Ads Manager's revenue claim
    df = rejects.take(df, df["date"].isna(), "unparseable date")  # cannot place it in time
    df = rejects.take(df, df["spend"].isna() | (df["spend"] < 0), "missing or negative spend")  # bad money
    df = rejects.take(df, df["meta_purchases"].isna(), "no conversions row for this spend row")  # failed join
    return Loaded(df.reset_index(drop=True), rows_in, rejects)  # typed ad rows


def load_users(settings: Settings) -> Loaded:
    """Product analytics users, with UTM tags mapped to a channel, campaign and ad set."""
    users = read_raw_csv(settings.raw_dir / "users.csv")  # one row per signup
    utm_map = read_raw_csv(settings.raw_dir / "utm_map.csv")  # utm_source -> channel
    campaign_map = read_raw_csv(settings.raw_dir / "campaign_map.csv")  # UTM pair -> Ads Manager names
    rows_in = len(users)  # raw count
    rejects = RejectLog()  # parse failures land here
    users["signup_ts"] = parse_ts(users["signup_ts"])  # UTC timestamp
    # Keep the tag exactly as it arrived: the naive join on it shows what a dashboard without normalization sees.
    users["utm_campaign_raw"] = users["utm_campaign"]  # audit column
    for col in ("utm_source", "utm_medium", "utm_campaign", "utm_content"):  # every tag
        users[col] = normalize_tag(users[col])  # trim + lowercase
    utm_map["utm_source"] = normalize_tag(utm_map["utm_source"])  # same rule on the lookup side
    channels = utm_map.dropna(subset=["utm_source"]).drop_duplicates("utm_source")  # "" row means organic
    users = users.merge(channels, on="utm_source", how="left")  # 7 spellings of Facebook/Instagram -> "Meta Ads"
    users["channel"] = users["channel"].fillna("Organic")  # no source tag = direct or organic
    for col in ("utm_campaign", "utm_content"):  # lookup keys
        campaign_map[col] = normalize_tag(campaign_map[col])  # same rule on the lookup side
    users = users.merge(campaign_map, on=["utm_campaign", "utm_content"], how="left")  # Ads Manager names
    naive = campaign_map.rename(columns={"utm_campaign": "utm_campaign_raw", "adset_name": "naive_adset"})
    naive = naive[["utm_campaign_raw", "utm_content", "naive_adset"]]  # exact-match version of the same join
    users = users.merge(naive, on=["utm_campaign_raw", "utm_content"], how="left")  # misses upper-case tags
    users = rejects.take(users, users["user_id"].isna(), "missing user_id")  # cannot join anything
    users = rejects.take(users, users["signup_ts"].isna(), "unparseable signup_ts")  # cannot place in time
    return Loaded(users.reset_index(drop=True), rows_in, rejects)  # one row per user


def load_events(settings: Settings) -> Loaded:
    """Product analytics events. Only the event name and time matter for this audit."""
    events = read_raw_csv(settings.raw_dir / "events.csv")  # every tracked event
    rows_in = len(events)  # raw count
    rejects = RejectLog()  # parse failures land here
    events["event_name"] = normalize_tag(events["event_name"])  # "Checkout_Completed" == "checkout_completed"
    events["event_ts"] = parse_ts(events["event_ts"])  # UTC timestamp
    events = rejects.take(events, events["user_id"].isna(), "missing user_id")  # anonymous event, unusable
    events = rejects.take(events, events["event_ts"].isna(), "unparseable event_ts")  # cannot order it
    return Loaded(events.reset_index(drop=True), rows_in, rejects)  # typed events


def load_subscriptions(settings: Settings) -> Loaded:
    """Billing: one row per subscription. This is the system of record for a sale."""
    subs = read_raw_csv(settings.raw_dir / "subscriptions.csv")  # billing export
    rows_in = len(subs)  # raw count
    rejects = RejectLog()  # parse failures land here
    subs["started_at"] = parse_ts(subs["started_at"])  # first successful charge
    subs["canceled_at"] = parse_ts(subs["canceled_at"])  # blank = still active, NaT is correct here
    subs["monthly_price"] = parse_money(subs["monthly_price"])  # plan price
    subs = rejects.take(subs, subs["started_at"].isna(), "unparseable started_at")  # cannot place in time
    subs = rejects.take(subs, subs["monthly_price"].isna(), "missing monthly_price")  # cannot value it
    return Loaded(subs.reset_index(drop=True), rows_in, rejects)  # typed subscriptions


LOADERS = {  # source name -> loader; pipeline order
    "ads": load_ads,
    "users": load_users,
    "events": load_events,
    "subscriptions": load_subscriptions,
}
