"""Reusable cleaning primitives. Raw files are read as text; typing happens here, explicitly."""

from __future__ import annotations  # modern type hints

import re  # pattern checks
from dataclasses import dataclass, field  # small result containers
from pathlib import Path  # file inputs

import pandas as pd  # dataframe engine for the clean layer

_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[a-z]{2,}$")  # pragmatic check, not full RFC 5322


def read_raw_csv(path: Path) -> pd.DataFrame:
    # dtype=string + keep_default_na=False: nothing is guessed, "NA" stays a string until we decide.
    return pd.read_csv(path, dtype="string", keep_default_na=False)


def normalize_text(series: pd.Series) -> pd.Series:
    out = series.astype("string").str.strip()  # trim edges
    out = out.str.replace(r"\s+", " ", regex=True)  # collapse inner whitespace
    return out.mask(out.isin(["", "NULL", "null", "N/A", "n/a", "NA"]))  # common blank markers -> NA


def normalize_key(series: pd.Series) -> pd.Series:
    return normalize_text(series).str.upper().str.replace(" ", "", regex=False)  # IDs: upper, no spaces


def normalize_lookup(series: pd.Series) -> pd.Series:
    # Lookup form for messy labels: lowercase, letters and digits only ("Blue-Cross " -> "bluecross").
    return normalize_text(series).str.lower().str.replace(r"[^a-z0-9]", "", regex=True)


def parse_dates(series: pd.Series, formats: list[str]) -> pd.Series:
    # Try each known format in order; first match wins. Explicit formats beat dateutil guessing,
    # which silently swaps day and month on values like 03/04/2025.
    text = normalize_text(series)  # blanks become NA before parsing
    result = pd.Series(pd.NaT, index=series.index, dtype="datetime64[ns]")  # start all-missing
    for fmt in formats:  # order matters when formats overlap
        parsed = pd.to_datetime(text, format=fmt, errors="coerce")  # non-matches -> NaT
        result = result.fillna(parsed)  # only fill rows still missing
    return result  # NaT means "unparseable", caller decides whether to reject


def parse_money(series: pd.Series) -> pd.Series:
    text = normalize_text(series)  # trim and blank handling
    negative = text.str.match(r"^\(.*\)$", na=False)  # accounting format: (12.50) is negative
    digits = text.str.replace(r"[^0-9.\-]", "", regex=True)  # drop $, commas, parentheses
    amount = pd.to_numeric(digits, errors="coerce")  # garbage -> NaN
    amount = amount.where(~negative, -amount.abs())  # apply the parentheses sign
    return amount.round(2).astype("Float64")  # cents precision, nullable float


def parse_int(series: pd.Series) -> pd.Series:
    return pd.to_numeric(normalize_text(series), errors="coerce").astype("Int64")  # nullable int


def normalize_email(series: pd.Series) -> pd.Series:
    text = normalize_text(series).str.lower()  # emails are case-insensitive in practice
    return text.where(text.str.match(_EMAIL, na=False))  # invalid -> NA


def normalize_phone(series: pd.Series, country_code: str = "1") -> pd.Series:
    digits = normalize_text(series).str.replace(r"\D", "", regex=True)  # keep digits only
    has_prefix = digits.str.len().eq(11) & digits.str.startswith(country_code)  # 1-555-... form
    digits = digits.where(~has_prefix, digits.str[1:])  # strip the leading country code
    return ("+" + country_code + digits).where(digits.str.len().eq(10))  # E.164; anything else -> NA


def to_title(series: pd.Series) -> pd.Series:
    return normalize_text(series).str.title()  # "JANE  doe" -> "Jane Doe"


@dataclass
class RejectLog:
    """Collects rows removed during cleaning, each tagged with a reason."""

    frames: list[pd.DataFrame] = field(default_factory=list)  # one frame per reject rule

    def take(self, df: pd.DataFrame, mask: pd.Series, reason: str) -> pd.DataFrame:
        mask = mask.fillna(False).astype(bool)  # NA in a mask means "not rejected"
        if mask.any():  # skip empty frames
            rejected = df.loc[mask].astype("string")  # store as text so mixed types concat cleanly
            self.frames.append(rejected.assign(reject_reason=reason))  # tag with the rule that fired
        return df.loc[~mask]  # caller continues with the survivors

    def to_frame(self) -> pd.DataFrame:
        if not self.frames:  # nothing rejected
            return pd.DataFrame({"reject_reason": pd.Series(dtype="string")})  # keep a stable schema
        return pd.concat(self.frames, ignore_index=True)  # one quarantine file per table

    def __len__(self) -> int:
        return sum(len(frame) for frame in self.frames)  # total rejected rows


@dataclass
class CleanOutput:
    """What a table cleaner hands back to the pipeline."""

    frame: pd.DataFrame  # clean, typed rows
    rows_in: int  # raw row count, for the reject-rate check
    duplicates_removed: int = 0  # exact or key duplicates dropped
