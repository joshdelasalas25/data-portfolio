"""Incremental load: a base pull plus daily drops that overlap, merged into one clean ledger.

Each daily drop repeats the last 7 days of postings, so most rows arrive more than once. The newest
copy of each transaction wins. Rows that can't be typed go to quarantine with the reason.
"""

from __future__ import annotations  # modern type hints

import re  # drop dates from file names
from dataclasses import dataclass  # load result
from pathlib import Path  # file paths

import numpy as np  # vectorized flags
import pandas as pd  # frames

from rcm_forecast.config import Settings  # typed settings

DROP_DATE = re.compile(r"(\d{4}-\d{2}-\d{2})")  # waterfall_2025-12-15.csv -> 2025-12-15


@dataclass
class LoadResult:
    ledger: pd.DataFrame  # one typed row per transaction
    rejects: pd.DataFrame  # rows that failed typing, with a reason
    stats: dict  # counts for the run report


def read_pulls(settings: Settings) -> pd.DataFrame:
    frames = []  # one frame per file
    base = pd.read_csv(settings.raw_dir / "waterfall_base.csv", dtype=str)  # everything as text first
    base["_pulled"] = settings.base_extract_date  # the base file has no date in its name
    frames.append(base)  # first in line
    for path in sorted((settings.raw_dir / "drops").glob("*.csv")):  # oldest drop first
        frame = pd.read_csv(path, dtype=str)  # text, no guessing
        frame["_pulled"] = DROP_DATE.search(path.name).group(1)  # pull date from the name
        frames.append(frame)  # keep order
    out = pd.concat(frames, ignore_index=True)  # one stack of every row received
    out["_pulled"] = pd.to_datetime(out["_pulled"])  # sortable
    return out  # raw stack


def parse_dates(s: pd.Series, formats: list[str]) -> pd.Series:
    out = pd.Series(pd.NaT, index=s.index)  # start empty
    for fmt in formats:  # each known format, in order
        missing = out.isna()  # only rows not parsed yet
        out[missing] = pd.to_datetime(s[missing], format=fmt, errors="coerce")  # strict format, junk -> NaT
    return out  # NaT where no format matched


def parse_money(s: pd.Series) -> pd.Series:
    t = s.fillna("0").str.strip()  # blank means zero in this export
    neg = t.str.startswith("-") | (t.str.startswith("(") & t.str.endswith(")"))  # voids and reversals
    num = pd.to_numeric(t.str.replace(r"[$,()\-]", "", regex=True), errors="coerce")  # '$1,234.50' -> 1234.5
    return np.where(neg, -num, num)  # sign back on


def type_ledger(raw: pd.DataFrame, settings: Settings) -> tuple[pd.DataFrame, pd.DataFrame]:
    df = pd.DataFrame({
        "practice_code": raw["Practice Code"].str.strip().str.upper(),  # 'lko ' -> 'LKO'
        "acct_nbr": pd.to_numeric(raw["Acct Nbr"], errors="coerce"),  # account
        "charge_sid": pd.to_numeric(raw["Charge SID"], errors="coerce"),  # charge id
        "activity_cnt": pd.to_numeric(raw["Chg Activity Cnt"], errors="coerce"),  # activity number on the charge
        "payment_sid": pd.to_numeric(raw["PaymentSID"], errors="coerce"),  # payments only
        "record_type": raw["Record Type Desc"].str.strip(),  # Charge / Payment / Adjustment
        "service_date": parse_dates(raw["Date Svc From"], settings.date_formats),  # date of service
        "post_date": parse_dates(raw["Date Post"], settings.date_formats),  # date posted to the ledger
        "procedure_code": raw["Procedure Code"].str.strip().str.upper().str[:5],  # code without glued modifier
        "modifier": raw["Procedure Code"].str.strip().str.upper().str[5:].replace("", None),  # '25', 'RT', 'JW'
        "units": pd.to_numeric(raw["Units"], errors="coerce"),  # billed units
        "svc_cntr_code": raw["Svc Cntr Code"].str.strip().str.upper(),  # location
        "carrier_code": raw["Credited Carrier Code"].str.strip().str.upper(),  # payer
        "plan_code": raw["Credited Plan Code"].str.strip().str.upper(),  # ' kmu01 ' -> 'KMU01'
        "resp_party": raw["Resp Party Type"].str.strip(),  # Insurance / Guarantor
        "charge_amount": parse_money(raw["Amount Charge"]),  # money as text -> number
        "receipt_amount": parse_money(raw["Total Receipts"]),  # payments
        "adjustment_amount": parse_money(raw["Amount Adjust"]),  # write-offs, contractuals
        "gl_acct_tag": raw["GL Acct Tag"].str.strip().str.upper(),  # adjustment code
        "pat_resp_amount": parse_money(raw["Pat Resp Amt"].fillna("0")),  # patient share set by the payer
        "balance1": parse_money(raw["Balance1"]),  # charge balance on the day of the pull
        "pulled": raw["_pulled"],  # which pull this copy came from
    })
    reason = pd.Series(None, index=df.index, dtype="object")  # first failing rule wins
    rules = [  # (bad rows, reason)
        (df.charge_sid.isna(), "missing Charge SID"),
        (df.activity_cnt.isna(), "missing Chg Activity Cnt"),
        (df.post_date.isna(), "unparseable Date Post"),
        (df.service_date.isna(), "unparseable Date Svc From"),
        (~df.record_type.isin(["Charge", "Payment", "Adjustment"]), "unknown Record Type Desc"),
        (df[["charge_amount", "receipt_amount", "adjustment_amount"]].isna().any(axis=1), "unparseable amount"),
    ]
    for bad, why in rules:  # apply in order
        reason = reason.mask(reason.isna() & bad, why)  # only set where no earlier rule fired
    rejects = raw.loc[reason.notna()].assign(reject_reason=reason[reason.notna()])  # original text kept
    return df.loc[reason.isna()].copy(), rejects  # typed rows, rejected rows


def balance_mismatches(ledger: pd.DataFrame) -> int:
    # control total: Balance1 is the billing system's own balance on the day of the pull. On each charge's
    # newest row it must equal charges - receipts - adjustments posted up to that pull, or rows are missing.
    last = ledger.sort_values(["pulled", "activity_cnt"]).groupby("charge_sid").tail(1)  # newest row per charge
    cutoff = ledger.charge_sid.map(last.set_index("charge_sid").pulled)  # that row's pull date
    upto = ledger[ledger.post_date <= cutoff]  # activity the system had seen by then
    net = upto.groupby("charge_sid")[["charge_amount", "receipt_amount", "adjustment_amount"]].sum()  # ledger sums
    ours = net.charge_amount - net.receipt_amount - net.adjustment_amount  # balance per the ledger
    theirs = last.set_index("charge_sid").balance1  # balance per the system
    return int(((ours - theirs).abs() > 0.005).sum())  # charges that don't tie


def load(settings: Settings) -> LoadResult:
    raw = read_pulls(settings)  # every row from every pull
    typed, rejects = type_ledger(raw, settings)  # typed + quarantined
    typed = typed.sort_values("pulled")  # oldest pull first
    ledger = typed.drop_duplicates(subset=["charge_sid", "activity_cnt"], keep="last")  # newest copy wins
    legacy_cols = ["practice_code", "acct_nbr", "post_date", "payment_sid", "charge_sid", "activity_cnt",
                   "record_type", "balance1"]  # the old script's key, on typed values
    legacy = typed.drop_duplicates(subset=legacy_cols)  # what the old key would have kept
    extra = legacy[legacy.duplicated(["charge_sid", "activity_cnt"], keep="last")]  # second copies it let through
    stats = {
        "files_read": int(raw["_pulled"].nunique()),  # base + drops
        "rows_read": int(len(raw)),  # every row received
        "rows_rejected": int(len(rejects)),  # failed typing
        "rows_reexported": int(len(typed) - len(ledger)),  # same transaction pulled again
        "transactions": int(len(ledger)),  # unique transactions kept
        "legacy_key_rows": int(len(legacy)),  # rows the old key would have kept
        "legacy_double_counted": int(len(extra)),  # transactions counted twice by the old key
        "legacy_double_counted_charges": float(extra.charge_amount.sum()),  # charges those copies added
        "legacy_double_counted_receipts": float(extra.receipt_amount.sum()),  # receipts those copies added
        "balance_mismatches": balance_mismatches(ledger),  # charges whose system balance disagrees with the ledger
    }
    return LoadResult(ledger.drop(columns="pulled").reset_index(drop=True), rejects, stats)  # clean ledger


def read_reference(settings: Settings) -> dict[str, pd.DataFrame]:
    names = ["payers", "service_centers", "procedures", "gl_accounts", "charge_denials"]  # masters + denials
    return {n: pd.read_csv(Path(settings.raw_dir) / f"{n}.csv") for n in names}  # small, typed by pandas
