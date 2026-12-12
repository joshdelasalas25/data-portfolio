"""Checks that gate the outputs. Any failed 'error' check means nothing is written."""

from __future__ import annotations  # modern type hints

from dataclasses import dataclass  # check result

import pandas as pd  # frames


@dataclass
class Check:
    name: str  # short id
    severity: str  # 'error' blocks, 'warn' reports
    passed: bool  # outcome
    detail: str  # number behind the outcome


class ValidationError(RuntimeError):
    """Raised when a blocking check fails."""


def run_checks(ledger: pd.DataFrame, stats: dict, denials: pd.DataFrame, score: pd.DataFrame,
               metrics: dict, as_of: str, thresholds: dict) -> list[Check]:
    reject_rate = stats["rows_rejected"] / stats["rows_read"]  # share of received rows dropped
    dup = int(ledger.duplicated(["charge_sid", "activity_cnt"]).sum())  # must be 0 after the merge
    late = int((ledger.post_date > as_of).sum())  # nothing after the export date
    backwards = int((ledger.service_date > ledger.post_date).sum())  # posted before it happened
    orphan_den = int((~denials["Charge SID (Chg Lvl)"].isin(ledger.charge_sid)).sum())  # denial with no charge
    charge_ids = set(ledger.loc[ledger.record_type == "Charge", "charge_sid"])  # charges present
    orphan_txn = int((~ledger.charge_sid.isin(charge_ids)).sum())  # payment on a missing charge
    return [
        Check("reject_rate", "error", reject_rate <= thresholds["max_reject_rate"], f"{reject_rate:.4%}"),
        Check("one_row_per_transaction", "error", dup == 0, f"{dup} duplicate keys"),
        Check("balances_tie_to_system", "error", stats["balance_mismatches"] == 0,
              f"{stats['balance_mismatches']} charges where Balance1 differs from the ledger"),
        Check("dates_in_range", "error", late + backwards == 0, f"{late} after as-of, {backwards} backwards"),
        Check("every_txn_has_charge", "error", orphan_txn == 0, f"{orphan_txn} orphan transactions"),
        Check("denials_in_ledger", "error", orphan_den == 0, f"{orphan_den} denials without a charge"),
        Check("backtest_scored", "error", bool(len(score) > 0 and score.notna().all().all()), f"{len(score)} horizons"),
        Check("risk_model_useful", "warn", bool(metrics["test_auc"] >= thresholds["min_test_auc"]),
              f"AUC {metrics['test_auc']:.3f}"),
    ]


def enforce(results: list[Check]) -> None:
    failed = [c.name for c in results if c.severity == "error" and not c.passed]  # blocking failures
    if failed:  # stop before anything is written
        raise ValidationError(f"blocking checks failed: {', '.join(failed)}")
