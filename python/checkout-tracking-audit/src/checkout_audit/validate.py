"""Checks on the audit tables. Any failed 'error' check stops the run before files are written."""

from __future__ import annotations  # modern type hints

from collections.abc import Callable  # check function type
from dataclasses import asdict, dataclass  # result record

import pandas as pd  # table type


class ValidationError(RuntimeError):
    """Raised when a blocking check fails. The previous good output stays untouched."""


@dataclass(frozen=True)
class CheckResult:
    name: str  # short id
    severity: str  # "error" blocks the run, "warn" only reports
    description: str  # the rule in plain words
    failing_rows: int  # 0 = pass

    @property
    def passed(self) -> bool:
        return self.failing_rows == 0  # one definition of pass

    def as_dict(self) -> dict:
        return {**asdict(self), "passed": self.passed}  # for the JSON run report


Tables = dict[str, pd.DataFrame]  # table name -> frame
Check = Callable[[Tables, list[dict], dict], int]  # returns failing row count


def _reject_rate(t: Tables, stats: list[dict], limits: dict) -> int:
    # A spike in rejects usually means an export changed format upstream.
    return sum(1 for s in stats if s["rows_in"] and s["rows_rejected"] / s["rows_in"] > limits["max_reject_rate"])


def _ledger_status(status: str) -> Check:
    return lambda t, s, limits: int((t["purchase_ledger"]["match_status"] == status).sum())  # orphans of one kind


def _unique(table: str, key: str) -> Check:
    return lambda t, s, limits: int(t[table][key].duplicated().sum())  # repeated keys


def _paid_social_mapped(t: Tables, s: list[dict], limits: dict) -> int:
    users = t["users"]  # alias
    paid = users["utm_medium"] == "paid_social"  # came from an ad
    return int((paid & users["adset_name"].isna()).sum())  # ad traffic we cannot tie to an ad set


def _meta_buyers_tie_out(t: Tables, s: list[dict], limits: dict) -> int:
    per_adset = int(t["adset_reconciliation"]["billing_customers"].sum())  # sum of the ad set table
    ledger = t["purchase_ledger"]  # alias
    direct = int(((ledger["channel"] == "Meta Ads") & ledger["subscription_id"].notna()).sum())  # from the ledger
    return abs(per_adset - direct)  # 0 when the two paths agree


def _spend_ties_out(t: Tables, s: list[dict], limits: dict) -> int:
    diff = t["adset_reconciliation"]["spend"].sum() - t["ads"]["spend"].sum()  # rollup vs detail
    return int(abs(diff) > 0.01)  # 1 = lost or double-counted spend


def _meta_overcount(t: Tables, s: list[dict], limits: dict) -> int:
    ratio = t["adset_reconciliation"]["meta_overcount"]  # Ads Manager / billing
    return int((ratio > limits["max_meta_overcount"]).sum())  # ad sets past the warning line


CHECKS: list[tuple[str, str, str, Check]] = [  # name, severity, description, function
    ("reject_rate", "error", "no source rejects more than max_reject_rate of its rows", _reject_rate),
    ("event_ids_unique", "error", "event_id is unique", _unique("events", "event_id")),
    ("one_sub_per_buyer", "error", "billing has one subscription per user", _unique("subscriptions", "user_id")),
    ("no_analytics_orphans", "error", "every deduped checkout has a billing subscription",
     _ledger_status("analytics only")),
    ("no_billing_orphans", "error", "every billing subscription has a checkout event", _ledger_status("billing only")),
    ("paid_social_mapped", "error", "every paid_social signup maps to an ad set", _paid_social_mapped),
    ("meta_buyers_tie_out", "error", "ad set totals equal Meta-sourced buyers in the ledger", _meta_buyers_tie_out),
    ("spend_ties_out", "error", "ad set spend equals daily spend", _spend_ties_out),
    ("meta_overcount", "warn", "Ads Manager reports under max_meta_overcount x billing per ad set",
     _meta_overcount),
]


def run_checks(tables: Tables, stats: list[dict], limits: dict) -> list[CheckResult]:
    return [CheckResult(name, sev, desc, fn(tables, stats, limits)) for name, sev, desc, fn in CHECKS]  # all run


def enforce(results: list[CheckResult]) -> None:
    failed = [r.name for r in results if r.severity == "error" and not r.passed]  # blocking failures only
    if failed:  # stop before anything is published
        raise ValidationError(f"blocking checks failed: {', '.join(failed)}")  # names in the message
