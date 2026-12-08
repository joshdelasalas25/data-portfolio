"""One cleaner per output table. Each returns clean rows and logs what it rejected and why."""

from __future__ import annotations  # modern type hints

import pandas as pd  # dataframe ops

from billing_cleanup import cleaning as c  # shared cleaning primitives
from billing_cleanup.config import Settings  # typed settings


def clean_claims(settings: Settings, rejects: c.RejectLog) -> c.CleanOutput:
    raw = c.read_raw_csv(settings.raw_dir / "claims_export.csv")  # every column as text
    rows_in = len(raw)  # before any filtering
    deduped = raw.drop_duplicates()  # exact re-exports of the same row
    fmts = settings.date_formats  # short alias, used four times below

    aliases = c.read_raw_csv(settings.reference_dir / "payer_aliases.csv")  # hand-maintained mapping
    alias_map = dict(zip(c.normalize_lookup(aliases["alias"]), aliases["payer_id"], strict=True))  # lookup key -> P01

    df = pd.DataFrame(
        {
            "claim_id": c.normalize_key(deduped["claim_id"]),  # canonical key
            "provider_id": c.normalize_key(deduped["provider_id"]),  # canonical key
            "payer_id": c.normalize_lookup(deduped["payer_name"]).map(alias_map),  # free text -> payer id
            "patient_ref": c.normalize_key(deduped["patient_ref"]),  # synthetic patient key
            "service_date": c.parse_dates(deduped["service_date"], fmts),  # three formats -> one
            "submitted_date": c.parse_dates(deduped["submitted_date"], fmts),  # same
            "cpt_code": c.normalize_key(deduped["cpt_code"]),  # procedure code as text, keeps leading zeros
            "units": c.parse_int(deduped["units"]),  # "one" -> NA, caught below
            "billed_amount": c.parse_money(deduped["billed_amount"]),  # "$1,234.50" -> 1234.50
        }
    )

    df = rejects.take(df, df["claim_id"].isna(), "missing claim_id")  # can't reconcile without a key
    df = rejects.take(df, df["payer_id"].isna(), "payer name not in payer_aliases.csv")  # unknown payer
    df = rejects.take(df, df["service_date"].isna(), "unparseable service_date")  # e.g. 2025-13-45
    df = rejects.take(df, df["submitted_date"].isna(), "unparseable submitted_date")  # same rule
    df = rejects.take(df, df["units"].isna() | (df["units"] <= 0), "invalid units")  # non-numeric or zero
    df = rejects.take(df, df["billed_amount"].isna(), "missing billed_amount")  # blank charge
    df = rejects.take(df, df["claim_id"].duplicated(keep=False), "claim_id reused with different values")
    return c.CleanOutput(df.reset_index(drop=True), rows_in, rows_in - len(deduped))  # survivors + counts


def clean_remittances(settings: Settings, rejects: c.RejectLog) -> c.CleanOutput:
    raw = c.read_raw_csv(settings.raw_dir / "remittance_export.csv")  # payer payment lines, as text
    rows_in = len(raw)  # before filtering
    deduped = raw.drop_duplicates()  # identical lines from a re-sent payment file
    fmts = settings.date_formats  # short alias

    df = pd.DataFrame(
        {
            "remit_id": c.normalize_key(deduped["remit_id"]),  # payer trace number
            "claim_id": c.normalize_key(deduped["claim_ref"]),  # " clm-000123 " -> "CLM-000123"
            "payer_id": c.normalize_key(deduped["payer_id"]),  # already an id on this file
            "paid_date": c.parse_dates(deduped["paid_date"], fmts),  # three formats -> one
            "paid_amount": c.parse_money(deduped["paid_amount"]),  # currency text -> number
            "patient_resp_amount": c.parse_money(deduped["patient_resp_amount"]).fillna(0),  # blank = none
            "contractual_adj_amount": c.parse_money(deduped["contractual_adj_amount"]).fillna(0),  # same
            "adj_reason_code": c.normalize_key(deduped["adj_reason_code"]),  # CO-45, CO-16, ...
        }
    )
    df = rejects.take(df, df["remit_id"].isna(), "missing remit_id")  # untraceable payment
    df = rejects.take(df, df["paid_date"].isna(), "unparseable paid_date")  # bad date
    df = rejects.take(df, df["paid_amount"].isna(), "missing paid_amount")  # blank amount
    df = rejects.take(df, df["remit_id"].duplicated(keep=False), "remit_id reused with different values")
    # A claim_id with no matching claim is kept on purpose: it's a business finding, not bad data.
    return c.CleanOutput(df.reset_index(drop=True), rows_in, rows_in - len(deduped))  # survivors + counts


def clean_fee_schedule(settings: Settings, rejects: c.RejectLog) -> c.CleanOutput:
    raw = c.read_raw_csv(settings.raw_dir / "fee_schedule.csv")  # contract rates
    df = pd.DataFrame(
        {
            "payer_id": c.normalize_key(raw["payer_id"]),  # payer
            "cpt_code": c.normalize_key(raw["cpt_code"]),  # procedure
            "allowed_amount": c.parse_money(raw["allowed_amount"]),  # contracted rate per unit
            "effective_from": c.parse_dates(raw["effective_from"], settings.date_formats),  # contract start
        }
    )
    df = rejects.take(df, df["allowed_amount"].isna(), "missing allowed_amount")  # unusable rate
    key = ["payer_id", "cpt_code", "effective_from"]  # one rate per payer, code and start date
    df = rejects.take(df, df.duplicated(key, keep=False), "duplicate rate")  # ambiguous contract
    return c.CleanOutput(df.reset_index(drop=True), len(raw))  # no dedupe step on reference data


def clean_payers(settings: Settings, rejects: c.RejectLog) -> c.CleanOutput:
    raw = c.read_raw_csv(settings.raw_dir / "payers.csv")  # payer master
    df = pd.DataFrame(
        {
            "payer_id": c.normalize_key(raw["payer_id"]),  # primary key
            "payer_name": c.normalize_text(raw["payer_name"]),  # display name
            "payer_type": c.to_title(raw["payer_type"]),  # Commercial / Medicare / Medicaid
        }
    )
    df = rejects.take(df, df["payer_id"].duplicated(keep=False), "duplicate payer_id")  # primary key guard
    return c.CleanOutput(df.reset_index(drop=True), len(raw))  # survivors + count


def clean_providers(settings: Settings, rejects: c.RejectLog) -> c.CleanOutput:
    raw = c.read_raw_csv(settings.raw_dir / "providers.csv")  # provider master
    df = pd.DataFrame(
        {
            "provider_id": c.normalize_key(raw["provider_id"]),  # primary key
            "provider_name": c.to_title(raw["provider_name"]),  # "NORTHSIDE FAMILY MEDICINE" -> title case
            "specialty": c.to_title(raw["specialty"]),  # consistent labels for slicers
            "state": c.normalize_key(raw["state"]),  # two-letter code
        }
    )
    df = rejects.take(df, df["provider_id"].duplicated(keep=False), "duplicate provider_id")  # PK guard
    return c.CleanOutput(df.reset_index(drop=True), len(raw))  # survivors + count


CLEANERS = {  # output table -> cleaner, in run order
    "claims": clean_claims,
    "remittances": clean_remittances,
    "fee_schedule": clean_fee_schedule,
    "payers": clean_payers,
    "providers": clean_providers,
}
