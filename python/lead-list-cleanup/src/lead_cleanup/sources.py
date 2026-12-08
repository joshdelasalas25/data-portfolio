"""Load every lead source into one standard schema, using the column map in settings.yaml."""

from __future__ import annotations  # modern type hints

from dataclasses import dataclass  # result container

import pandas as pd  # frames

from lead_cleanup.cleaning import (  # shared primitives
    RejectLog,
    company_key,
    normalize_company,
    normalize_email,
    normalize_name,
    normalize_phone,
    normalize_text,
    read_raw_csv,
    seniority,
    split_full_name,
    title_from_headline,
)
from lead_cleanup.config import Settings  # paths and column maps

STANDARD = ["source", "priority", "record_id", "first_name", "last_name", "email", "phone", "company", "company_key",
            "title", "seniority", "industry", "employees", "state", "lifecycle_stage", "notes", "profile_url"]


@dataclass
class Loaded:
    """One source after standardizing: clean rows, rejects and what was fixed."""

    frame: pd.DataFrame  # standard schema
    rejects: RejectLog  # rows that can't be a real contact
    stats: dict  # counts for the run report


def load_source(name: str, spec: dict, settings: Settings) -> Loaded:
    raw = read_raw_csv(settings.raw_dir / spec["file"])  # every value as text
    rows_in = len(raw)  # before anything is removed
    raw = raw.drop_duplicates().reset_index(drop=True)  # vendors re-send rows; identical rows add nothing
    cols = spec["columns"]  # standard name -> this source's column name
    df = pd.DataFrame({std: raw[src] for std, src in cols.items()})  # rename into the standard schema
    df["source"], df["priority"] = name, int(spec["priority"])  # provenance for survivorship
    if "record_id" not in df:  # sources without their own id get a stable one
        df["record_id"] = name + "-" + (df.index + 1).astype(str).str.zfill(5)  # row number in the file
    if "full_name" in df:  # "MARIA  garcia" in one field
        df["first_name"], df["last_name"] = split_full_name(df.pop("full_name"))  # first token vs the rest
    else:  # already split
        df["first_name"], df["last_name"] = normalize_name(df["first_name"]), normalize_name(df["last_name"])

    email_given = normalize_text(df["email"]).notna()  # something was typed in the field
    df["email"] = normalize_email(df["email"])  # lowercase, trimmed, valid or NA
    phone_given = normalize_text(df.get("phone", pd.Series(pd.NA, index=df.index))).notna()  # phone typed
    df["phone"] = normalize_phone(df.get("phone", pd.Series(pd.NA, index=df.index, dtype="string")))  # E.164 or NA
    emails_invalid = int((email_given & df["email"].isna()).sum())  # typed but unusable, e.g. no "@"
    phones_invalid = int((phone_given & df["phone"].isna()).sum())  # typed but not a 10-digit number
    df["company_key"] = company_key(df["company"])  # matching form
    df["company"] = normalize_company(df["company"])  # display form
    df["title"] = title_from_headline(df["title"])  # LinkedIn headlines carry "Title at Company"
    df["seniority"] = seniority(df["title"])  # five buckets
    for col in STANDARD:  # fill columns this source doesn't have
        if col not in df:
            df[col] = pd.NA
    for col in ("industry", "employees", "state", "lifecycle_stage", "notes", "profile_url"):  # free text
        df[col] = normalize_text(df[col].astype("string"))  # trim and blank handling
    df = df[STANDARD]  # fixed column order

    rejects = RejectLog()  # this source's quarantine
    first = df["first_name"].str.lower()  # junk-name check is case-insensitive
    domain = df["email"].str.split("@").str[1]  # email domain or NA
    df = rejects.take(df, df["first_name"].isna() | df["last_name"].isna(), "missing first or last name")
    df = rejects.take(df, first.reindex(df.index).isin(settings.junk_names), "placeholder name")
    df = rejects.take(df, domain.reindex(df.index).isin(settings.junk_email_domains), "test email domain")
    df = rejects.take(df, df["company_key"].isna() & df["email"].isna(), "no company and no email")
    stats = {  # what happened to this source
        "source": name,
        "rows_in": rows_in,
        "exact_duplicates": rows_in - len(raw),
        "rows_rejected": len(rejects),
        "emails_invalid": emails_invalid,
        "phones_invalid": phones_invalid,
        "rows_out": len(df),
    }
    return Loaded(df.reset_index(drop=True), rejects, stats)  # standard rows


def load_all(settings: Settings) -> tuple[pd.DataFrame, dict[str, RejectLog], list[dict]]:
    frames, rejects, stats = [], {}, []  # per-source results
    for name, spec in settings.sources.items():  # YAML order
        loaded = load_source(name, spec, settings)  # one source
        frames.append(loaded.frame)  # rows
        rejects[name] = loaded.rejects  # quarantine
        stats.append(loaded.stats)  # counts
    return pd.concat(frames, ignore_index=True), rejects, stats  # one table of every record
