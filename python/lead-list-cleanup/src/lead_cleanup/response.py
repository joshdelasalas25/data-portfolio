"""Response analysis: who answered the outreach, by script and by segment, with confidence intervals."""

from __future__ import annotations  # modern type hints

import math  # z-test and Wilson interval without scipy

import pandas as pd  # frames

from lead_cleanup.cleaning import normalize_email, normalize_text  # same rules as the master list

SEGMENTS = ["script", "seniority", "employees", "industry"]  # dimensions reported side by side


def wilson(successes: int, n: int, z: float = 1.96) -> tuple[float, float]:
    """95% Wilson interval: stays sensible for small groups, unlike the plain +/- formula."""
    if n == 0:  # empty segment
        return float("nan"), float("nan")
    p = successes / n  # observed rate
    centre = (p + z * z / (2 * n)) / (1 + z * z / n)  # shifted centre
    half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / (1 + z * z / n)  # half width
    return centre - half, centre + half  # low, high


def two_proportion_p(x1: int, n1: int, x2: int, n2: int) -> float:
    """Two-sided p-value for "these two rates are the same"."""
    pooled = (x1 + x2) / (n1 + n2)  # rate if there were no difference
    se = math.sqrt(pooled * (1 - pooled) * (1 / n1 + 1 / n2))  # standard error under that assumption
    z = (x1 / n1 - x2 / n2) / se  # distance in standard errors
    return math.erfc(abs(z) / math.sqrt(2))  # two-sided normal tail


def load_outreach(settings, master: pd.DataFrame) -> pd.DataFrame:
    log = pd.read_csv(settings.raw_dir / settings.outreach_file, dtype="string", keep_default_na=False)  # as text
    log["email"] = normalize_email(log["contact_email"])  # same key as the master list
    log["replied"] = normalize_text(log["replied_on"]).notna()  # any reply at all
    log["positive"] = log["reply_type"].str.lower().eq("positive")  # interested
    log["meeting"] = log["meeting_booked"].str.upper().eq("Y")  # booked a call
    log["won"] = log["deal_won"].str.upper().eq("Y")  # became a customer
    cols = ["person_id", "email", "seniority", "employees", "industry", "sources"]  # who they are
    attrs = master.loc[master["email"].notna(), cols]  # people without an email were never emailed
    return log.merge(attrs, on="email", how="left", validate="one_to_one")  # one outreach row per person


def rates(outreach: pd.DataFrame) -> pd.DataFrame:
    """Long table: one row per dimension and segment, ready for a Power BI slicer."""
    rows = []  # collected segments
    for dim in SEGMENTS:  # each dimension
        for seg, g in outreach.groupby(dim, dropna=False):  # each segment
            n, pos = len(g), int(g["positive"].sum())  # size and successes
            low, high = wilson(pos, n)  # interval on the positive rate
            rows.append({"dimension": dim, "segment": seg if pd.notna(seg) else "(unknown)", "contacted": n,
                         "replied": int(g["replied"].sum()), "positive": pos, "meetings": int(g["meeting"].sum()),
                         "won": int(g["won"].sum()), "positive_rate": pos / n, "ci_low": low, "ci_high": high,
                         "win_rate_of_positive": g["won"].sum() / pos if pos else float("nan")})
    for src in ("crm", "trade_show", "vendor_list", "linkedin"):  # a person can sit on several lists
        g = outreach[outreach["sources"].str.contains(src, na=False)]  # everyone on this list
        n, pos = len(g), int(g["positive"].sum())  # size and successes
        low, high = wilson(pos, n)  # interval
        rows.append({"dimension": "on_list", "segment": src, "contacted": n, "replied": int(g["replied"].sum()),
                     "positive": pos, "meetings": int(g["meeting"].sum()), "won": int(g["won"].sum()),
                     "positive_rate": pos / n, "ci_low": low, "ci_high": high,
                     "win_rate_of_positive": g["won"].sum() / pos if pos else float("nan")})
    out = pd.DataFrame(rows)  # one table
    out[["positive_rate", "ci_low", "ci_high", "win_rate_of_positive"]] = out[
        ["positive_rate", "ci_low", "ci_high", "win_rate_of_positive"]].round(4)  # readable
    return out
