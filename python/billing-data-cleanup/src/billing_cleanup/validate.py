"""Checks on the cleaned tables. Any failed 'error' check stops the run before files are written."""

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


Tables = dict[str, pd.DataFrame]  # table name -> clean frame
Check = Callable[[Tables, list[dict], dict], int]  # returns failing row count


def _reject_rate(t: Tables, stats: list[dict], limits: dict) -> int:
    # Count tables whose reject share is above the limit; a spike usually means the export format changed.
    return sum(1 for s in stats if s["rows_in"] and s["rows_rejected"] / s["rows_in"] > limits["max_reject_rate"])


def _unique(table: str, key: str) -> Check:
    return lambda t, s, limits: int(t[table][key].duplicated().sum())  # duplicate keys left after cleaning


def _not_null(table: str, cols: list[str]) -> Check:
    return lambda t, s, limits: int(t[table][cols].isna().any(axis=1).sum())  # rows with a missing required value


def _claims_priced(t: Tables, s: list[dict], limits: dict) -> int:
    rates = t["fee_schedule"][["payer_id", "cpt_code"]].drop_duplicates()  # every contracted pair
    joined = t["claims"].merge(rates, on=["payer_id", "cpt_code"], how="left", indicator=True)  # match
    return int((joined["_merge"] == "left_only").sum())  # claims with no contract rate


def _known_providers(t: Tables, s: list[dict], limits: dict) -> int:
    return int((~t["claims"]["provider_id"].isin(t["providers"]["provider_id"])).sum())  # orphan provider ids


def _amounts_positive(t: Tables, s: list[dict], limits: dict) -> int:
    return int((t["claims"]["billed_amount"] <= 0).sum())  # a charge is never zero or negative


def _dates_in_order(t: Tables, s: list[dict], limits: dict) -> int:
    claims = t["claims"]  # alias
    return int((claims["submitted_date"] < claims["service_date"]).sum())  # can't bill before the visit


def _unmatched_payments(t: Tables, s: list[dict], limits: dict) -> int:
    remits = t["remittances"]  # alias
    unmatched = (~remits["claim_id"].isin(t["claims"]["claim_id"])).mean()  # share with no claim
    return int(unmatched > limits["max_unmatched_rate"])  # 1 = over the limit


CHECKS: list[tuple[str, str, str, Check]] = [  # name, severity, description, function
    ("reject_rate", "error", "no table rejects more than max_reject_rate of its rows", _reject_rate),
    ("claims_unique", "error", "claim_id is unique", _unique("claims", "claim_id")),
    ("remits_unique", "error", "remit_id is unique", _unique("remittances", "remit_id")),
    ("claims_complete", "error", "required claim fields are filled",
     _not_null("claims", ["claim_id", "payer_id", "service_date", "billed_amount"])),
    ("claims_priced", "error", "every claim has a contract rate", _claims_priced),
    ("known_providers", "error", "every claim points to a known provider", _known_providers),
    ("amounts_positive", "error", "billed amounts are above zero", _amounts_positive),
    ("dates_in_order", "error", "no claim is submitted before its service date", _dates_in_order),
    ("unmatched_payments", "warn", "payments with no claim stay under max_unmatched_rate", _unmatched_payments),
]


def run_checks(tables: Tables, stats: list[dict], limits: dict) -> list[CheckResult]:
    # Run every check, even after a failure, so one run reports everything that's wrong.
    return [CheckResult(name, sev, desc, fn(tables, stats, limits)) for name, sev, desc, fn in CHECKS]


def enforce(results: list[CheckResult]) -> None:
    failed = [r.name for r in results if r.severity == "error" and not r.passed]  # blocking failures
    if failed:  # stop here; nothing gets written
        raise ValidationError(f"blocking checks failed: {', '.join(failed)}")  # one clear message
