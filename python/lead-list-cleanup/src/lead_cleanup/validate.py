"""Checks on the master list and outreach join. Any failed 'error' check stops the run before files are written."""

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
    # A spike in rejects usually means a vendor changed their file layout.
    return sum(1 for s in stats if s["rows_in"] and s["rows_rejected"] / s["rows_in"] > limits["max_reject_rate"])


def _emails_unique(t: Tables, s: list[dict], limits: dict) -> int:
    email = t["master_contacts"]["email"].dropna()  # people with an email
    return int(email.duplicated().sum())  # two people sharing an email = an under-merge


def _no_over_merge(t: Tables, s: list[dict], limits: dict) -> int:
    return int((t["master_contacts"]["distinct_emails"] > 1).sum())  # one person, two emails = an over-merge


def _all_assigned(t: Tables, s: list[dict], limits: dict) -> int:
    return int(t["records"]["person_id"].isna().sum())  # every record must land on a person


def _suppression_respected(t: Tables, s: list[dict], limits: dict) -> int:
    ready = t["outreach_ready"]  # the list that goes to the sequencer
    return int(ready["email"].isin(t["suppression"]["email"]).sum())  # unsubscribed people on the send list


def _outreach_matched(t: Tables, s: list[dict], limits: dict) -> int:
    return int(t["outreach"]["person_id"].isna().sum())  # campaign rows we can't tie to a person


def _outreach_not_suppressed(t: Tables, s: list[dict], limits: dict) -> int:
    contacted = t["outreach"]["email"]  # who the campaign reached
    blocked = t["master_contacts"].loc[t["master_contacts"]["suppression_reason"].notna(), "email"]  # do-not-contact
    return int(contacted.isin(blocked).sum())  # contacted anyway


def _no_email_rate(t: Tables, s: list[dict], limits: dict) -> int:
    share = t["master_contacts"]["email"].isna().mean()  # people we can only call
    return int(share > limits["max_no_email_rate"])  # 1 = over the limit


CHECKS: list[tuple[str, str, str, Check]] = [  # name, severity, description, function
    ("reject_rate", "error", "no source rejects more than max_reject_rate of its rows", _reject_rate),
    ("all_records_assigned", "error", "every source record belongs to one person", _all_assigned),
    ("emails_unique", "error", "no email appears on two people (under-merge)", _emails_unique),
    ("no_over_merge", "error", "no person carries two different emails (over-merge)", _no_over_merge),
    ("suppression_respected", "error", "nobody on the suppression list is on the send list", _suppression_respected),
    ("outreach_matched", "error", "every outreach row matches a person in the master list", _outreach_matched),
    ("outreach_not_suppressed", "error", "the campaign contacted nobody marked do-not-contact",
     _outreach_not_suppressed),
    ("no_email_rate", "warn", "people with no usable email under max_no_email_rate", _no_email_rate),
]


def run_checks(tables: Tables, stats: list[dict], limits: dict) -> list[CheckResult]:
    return [CheckResult(name, sev, desc, fn(tables, stats, limits)) for name, sev, desc, fn in CHECKS]  # all run


def enforce(results: list[CheckResult]) -> None:
    failed = [r.name for r in results if r.severity == "error" and not r.passed]  # blocking failures only
    if failed:  # stop before anything is published
        raise ValidationError(f"blocking checks failed: {', '.join(failed)}")  # names in the message
