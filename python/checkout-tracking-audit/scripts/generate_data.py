"""Synthetic growth data for a subscription AI video app acquired through Meta Ads.

Files: meta_ads_daily (spend by campaign/ad set/placement), users, events (product analytics),
subscriptions, payments, ai_usage_daily (generation cost by provider and model),
meta_reported_conversions (what Ads Manager claims), utm_map.
Provider unit prices are illustrative, not quotes from WaveSpeed or fal.ai. This project does not
use AI usage; it is still simulated so the same seed gives the same data as the SQL CAC project.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
import pandas as pd

START, END = pd.Timestamp("2025-01-01"), pd.Timestamp("2025-12-31")
AS_OF = pd.Timestamp("2025-12-31 23:59:59")

# campaign, ad set, daily budget, CPM, CTR, signup per click, paid rate, monthly churn, Meta over-report factor
ADSETS = [
    ("Prospecting | Creators",      "Broad 25-54",                  95, 14.0, 0.011, 0.070, 0.080, 0.10, 1.6),
    ("Prospecting | Creators",      "Interest: Content Creators",   80, 17.0, 0.014, 0.085, 0.095, 0.09, 1.5),
    ("Prospecting | Creators",      "Lookalike 1% Purchasers",      85, 21.0, 0.013, 0.095, 0.130, 0.07, 1.4),
    ("Prospecting | Small Business", "Interest: Small Business",    60, 19.0, 0.010, 0.075, 0.110, 0.08, 1.5),
    ("Prospecting | Small Business", "Lookalike 3% Signups",        50, 15.0, 0.012, 0.065, 0.060, 0.12, 1.7),
    ("Retargeting | Signed Up",     "Signed Up, No Purchase 30d",   35, 32.0, 0.022, 0.050, 0.240, 0.07, 2.6),
    ("Retargeting | Site Visitors", "Visited Pricing 14d",          25, 28.0, 0.019, 0.110, 0.170, 0.08, 2.2),
]
PLACEMENTS = {"Facebook Feed": (0.22, 1.00), "Instagram Feed": (0.24, 1.05), "Instagram Reels": (0.38, 0.85),
              "Instagram Stories": (0.16, 0.95)}  # spend share, efficiency multiplier
ORGANIC = dict(daily=16, paid=0.11, churn=0.05)
UTM_SOURCES = ["facebook", "fb", "instagram", "ig", "Facebook", "IG", "meta"]
PLANS = {"Starter": (19.0, 0.7, 14), "Pro": (49.0, 0.3, 38)}  # price, share, generations per month

# provider, model, kind, illustrative price per output second (video) or per image
MODELS = [
    ("fal.ai", "kling-video", "video", 0.070),
    ("fal.ai", "wan-video", "video", 0.040),
    ("WaveSpeed", "wan-video", "video", 0.030),
    ("WaveSpeed", "seedance-video", "video", 0.036),
    ("fal.ai", "flux-image", "image", 0.030),
    ("WaveSpeed", "flux-image", "image", 0.022),
]
COUNTRIES = ["US", "US", "US", "US", "CA", "GB", "AU", "PH", "IN", "DE"]


def slug(s: str) -> str:
    return s.lower().replace(" | ", "_").replace(": ", "_").replace(", ", "_").replace(" ", "_").replace("%", "pct").replace("-", "_")


def routing(day: pd.Timestamp, rng) -> np.ndarray:
    """Model mix by date. In July the app moves most wan-video traffic from fal.ai to WaveSpeed."""
    if day < pd.Timestamp("2025-07-01"):
        w = [0.30, 0.30, 0.05, 0.10, 0.20, 0.05]
    else:
        w = [0.25, 0.07, 0.30, 0.13, 0.08, 0.17]
    return np.array(w)


def generate(out: Path, seed: int = 11) -> dict:
    rng = np.random.default_rng(seed)
    out.mkdir(parents=True, exist_ok=True)
    days = pd.date_range(START, END, freq="D")
    n_days = len(days)
    growth = np.linspace(0.8, 1.35, n_days)
    weekday = np.where(days.day_of_week >= 5, 0.85, 1.05)

    spend_rows, user_rows = [], []
    uid = 0
    for camp, adset, budget, cpm, ctr, su_rate, paid, churn, infl in ADSETS:
        daily = budget * growth * weekday * rng.lognormal(0, 0.12, n_days)
        for plc, (share, eff) in PLACEMENTS.items():
            spend = np.round(daily * share * rng.lognormal(0, 0.08, n_days), 2)
            impressions = (spend / (cpm * rng.lognormal(0, 0.1, n_days)) * 1000).astype(int)
            clicks = rng.binomial(impressions, ctr * eff)
            signups = rng.poisson(clicks * su_rate * eff)
            for d, s, im, cl, su in zip(days, spend, impressions, clicks, signups):
                spend_rows.append((d, camp, adset, plc, s, im, cl))
                for _ in range(su):
                    uid += 1
                    user_rows.append((uid, d + pd.Timedelta(seconds=int(rng.integers(0, 86400))), camp, adset, plc))
    for i, d in enumerate(days):
        for _ in range(rng.poisson(ORGANIC["daily"] * growth[i])):
            uid += 1
            user_rows.append((uid, d + pd.Timedelta(seconds=int(rng.integers(0, 86400))), None, None, None))

    users = pd.DataFrame(user_rows, columns=["uid", "signup_ts", "campaign", "adset", "placement"])
    users = users.sort_values("signup_ts").reset_index(drop=True)
    n = len(users)
    users["user_id"] = [f"U{i:06d}" for i in range(1, n + 1)]
    users["country"] = rng.choice(COUNTRIES, n)
    is_paid = users.campaign.notna().to_numpy()
    users["utm_source"] = np.where(is_paid, rng.choice(UTM_SOURCES, n), np.where(rng.random(n) < 0.5, "", "direct"))
    users["utm_medium"] = np.where(is_paid, "paid_social", "")
    users["utm_campaign"] = np.where(is_paid, users.campaign.fillna("").map(slug), "")
    users["utm_content"] = np.where(is_paid, users.adset.fillna("").map(slug), "")
    upper = rng.random(n) < 0.08
    users.loc[upper & is_paid, "utm_campaign"] = users.loc[upper & is_paid, "utm_campaign"].str.upper()

    lookup = {(c, a): (p, ch, inf) for c, a, *_x, p, ch, inf in [(r[0], r[1], r[6], r[7], r[8]) for r in ADSETS]}
    paid_p = np.array([lookup[(c, a)][0] if isinstance(c, str) else ORGANIC["paid"] for c, a in zip(users.campaign, users.adset)])
    churn_p = np.array([lookup[(c, a)][1] if isinstance(c, str) else ORGANIC["churn"] for c, a in zip(users.campaign, users.adset)])

    activated = rng.random(n) < 0.58
    act_ts = users.signup_ts + pd.to_timedelta(rng.exponential(16, n), unit="h")
    converts = activated & (rng.random(n) < np.minimum(paid_p / 0.58, 0.95))
    paid_ts = act_ts + pd.to_timedelta(rng.exponential(5, n) + 0.2, unit="D")
    converts &= (paid_ts <= AS_OF).to_numpy()
    activated &= (act_ts <= AS_OF).to_numpy()

    ev = [pd.DataFrame({"user_id": users.user_id, "event_name": "signup", "event_ts": users.signup_ts}),
          pd.DataFrame({"user_id": users.user_id[activated], "event_name": "first_video_created", "event_ts": act_ts[activated]})]
    pu = users[converts].copy()
    pu["paid_ts"] = paid_ts[converts]
    pu["plan"] = rng.choice(list(PLANS), len(pu), p=[v[1] for v in PLANS.values()])
    pu["churn"] = churn_p[converts]
    ev.append(pd.DataFrame({"user_id": pu.user_id, "event_name": "checkout_completed", "event_ts": pu.paid_ts}))
    events = pd.concat(ev, ignore_index=True)
    dbl = events[events.event_name == "checkout_completed"].sample(frac=0.045, random_state=seed)
    dbl = dbl.assign(event_ts=dbl.event_ts + pd.to_timedelta(rng.integers(1, 5, len(dbl)), unit="s"))
    events = pd.concat([events, dbl], ignore_index=True).sort_values("event_ts").reset_index(drop=True)
    events["event_id"] = [f"E{i:07d}" for i in range(1, len(events) + 1)]

    months_kept = rng.geometric(pu.churn.to_numpy())
    pu["canceled_ts"] = pu.paid_ts + pd.to_timedelta(months_kept * 30, unit="D")
    pu.loc[pu.canceled_ts > AS_OF, "canceled_ts"] = pd.NaT
    pu["price"] = pu.plan.map(lambda p: PLANS[p][0])

    pay_rows, use_rows = [], []
    mi = np.arange(len(MODELS))

    def add_usage(user_id, day, gens, plan_mult=1.0):
        w = routing(day, rng)
        picks = rng.choice(mi, size=gens, p=w / w.sum())
        for m in np.unique(picks):
            k = int((picks == m).sum())
            prov, model, kind, price = MODELS[m]
            secs = float(np.round(k * rng.normal(6.5, 1.2) * plan_mult, 1)) if kind == "video" else float(k)
            use_rows.append((user_id, day, prov, model, k, secs, round(secs * price, 4)))

    for r in pu.itertuples():
        end = r.canceled_ts if pd.notna(r.canceled_ts) else AS_OF
        k = 0
        while True:
            t = r.paid_ts + pd.Timedelta(days=30 * k)
            if t > end or t > AS_OF:
                break
            if rng.random() < 0.03:
                pay_rows.append((r.user_id, t, r.price, "failed"))
                pay_rows.append((r.user_id, t + pd.Timedelta(days=3), r.price, "succeeded"))
            else:
                pay_rows.append((r.user_id, t, r.price, "succeeded"))
            k += 1
        span = max((end - r.paid_ts).days, 1)
        n_active = max(1, int(span / 30 * 8))
        for d in sorted(set(r.paid_ts.normalize() + pd.to_timedelta(rng.integers(0, span, n_active), unit="D"))):
            if d <= AS_OF:
                add_usage(r.user_id, d, int(rng.poisson(PLANS[r.plan][2] / 8)) + 1, 1.3 if r.plan == "Pro" else 1.0)
    free_mask = activated & ~converts
    for u, ts in zip(users.user_id[free_mask], act_ts[free_mask]):
        for j in range(int(rng.integers(1, 3))):
            d = ts.normalize() + pd.Timedelta(days=int(j * rng.integers(0, 4)))
            if d <= AS_OF:
                add_usage(u, d, int(rng.integers(1, 4)))
    for u, ts in zip(pu.user_id, act_ts[converts]):
        add_usage(u, ts.normalize(), int(rng.integers(1, 3)))

    usage = pd.DataFrame(use_rows, columns=["user_id", "usage_date", "provider", "model", "generations", "output_units", "cost_usd"])
    usage = usage.groupby(["user_id", "usage_date", "provider", "model"], as_index=False).sum()

    subs = pu[["user_id", "plan", "price", "paid_ts", "canceled_ts"]].rename(
        columns={"price": "monthly_price", "paid_ts": "started_at", "canceled_ts": "canceled_at"})
    subs.insert(0, "subscription_id", [f"S{i:06d}" for i in range(1, len(subs) + 1)])
    payments = pd.DataFrame(pay_rows, columns=["user_id", "charged_at", "amount_usd", "status"]).sort_values("charged_at")
    payments.insert(0, "payment_id", [f"P{i:07d}" for i in range(1, len(payments) + 1)])

    spend = pd.DataFrame(spend_rows, columns=["date", "campaign_name", "adset_name", "placement", "spend", "impressions", "clicks"])
    # Ads Manager: 7-day click + 1-day view attribution, credited to the click/impression day.
    true_conv = pu.assign(date=pu.signup_ts.dt.normalize()).groupby(["campaign", "adset", "placement", "date"]).size()
    rep = spend[["date", "campaign_name", "adset_name", "placement"]].copy()
    tc = np.array([true_conv.get((c, a, p, d), 0) for c, a, p, d in zip(rep.campaign_name, rep.adset_name, rep.placement, rep.date)])
    infl = np.array([lookup[(c, a)][2] for c, a in zip(rep.campaign_name, rep.adset_name)])
    view_through = rng.poisson(infl * 0.06)
    rep["meta_purchases"] = rng.poisson(tc * infl * 0.85) + view_through
    rep["meta_purchase_value"] = (rep.meta_purchases * rng.choice([19.0, 19.0, 49.0], len(rep))).round(2)

    # ---- export, with the mess real exports have ----
    sp = spend.copy()
    sp["date"] = sp.date.dt.strftime("%Y-%m-%d")
    sp["spend"] = np.where(rng.random(len(sp)) < 0.1, sp.spend.map(lambda v: f"${v:,.2f}"), sp.spend.map(lambda v: f"{v:.2f}"))
    sp.to_csv(out / "meta_ads_daily.csv", index=False)
    iso = "%Y-%m-%dT%H:%M:%SZ"
    users[["user_id", "signup_ts", "utm_source", "utm_medium", "utm_campaign", "utm_content", "country"]].assign(
        signup_ts=users.signup_ts.dt.strftime(iso)).to_csv(out / "users.csv", index=False)
    events[["event_id", "user_id", "event_name", "event_ts"]].assign(event_ts=events.event_ts.dt.strftime(iso)).to_csv(
        out / "events.csv", index=False)
    subs.assign(started_at=subs.started_at.dt.strftime(iso), canceled_at=subs.canceled_at.dt.strftime(iso)).to_csv(
        out / "subscriptions.csv", index=False)
    payments.assign(charged_at=payments.charged_at.dt.strftime(iso)).to_csv(out / "payments.csv", index=False)
    rep.assign(date=rep.date.dt.strftime("%Y-%m-%d")).to_csv(out / "meta_reported_conversions.csv", index=False)
    pd.DataFrame(
        [(s, "Meta Ads") for s in sorted(set(UTM_SOURCES))] + [("direct", "Organic"), ("", "Organic")],
        columns=["utm_source", "channel"]).to_csv(out / "utm_map.csv", index=False)
    pd.DataFrame([(slug(c), c, slug(a), a) for c, a, *_ in ADSETS],
                 columns=["utm_campaign", "campaign_name", "utm_content", "adset_name"]).to_csv(out / "campaign_map.csv", index=False)

    return {
        "users": n, "paid_customers": int(converts.sum()),
        "paid_by_adset": pu.adset.fillna("Organic").value_counts().to_dict(),
        "spend_total": round(float(spend.spend.sum()), 2),
        "double_fired_checkouts": len(dbl),
        "meta_reported_purchases": int(rep.meta_purchases.sum()),
        "true_meta_customers": int(pu.campaign.notna().sum()),
        "ai_cost_total": round(float(usage.cost_usd.sum()), 2),
    }


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("out", type=Path)
    ap.add_argument("--seed", type=int, default=11)
    ap.add_argument("--key", type=Path)
    a = ap.parse_args()
    k = generate(a.out, a.seed)
    (a.key or a.out / "_answer_key.json").write_text(json.dumps(k, indent=2, default=str))
    print(json.dumps(k, indent=2, default=str))
