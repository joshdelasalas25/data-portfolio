"""Reusable cleaning primitives for contact data. Raw files are read as text; typing happens here."""

from __future__ import annotations  # modern type hints

import re  # pattern checks
from dataclasses import dataclass, field  # small result containers
from pathlib import Path  # file inputs

import pandas as pd  # dataframe engine

_EMAIL = re.compile(r"^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$")  # pragmatic check, not full RFC 5322
_COMPANY_SUFFIXES = {"inc", "incorporated", "llc", "co", "company", "corp", "corporation", "ltd"}  # legal forms
_SENIORITY_RULES = [  # first matching pattern wins, so the most senior patterns come first
    ("C-level", r"\b(?:ceo|coo|cfo|cto|chief|owner|founder|(?<!vice )president)\b"),  # not "vice president"
    ("VP", r"\b(?:vp|vice president)\b"),
    ("Director", r"\bdirector\b"),
    ("Manager", r"\bmanager\b"),
]


def read_raw_csv(path: Path) -> pd.DataFrame:
    # dtype=string + keep_default_na=False: nothing is guessed, "NA" stays a string until we decide.
    return pd.read_csv(path, dtype="string", keep_default_na=False)


def normalize_text(series: pd.Series) -> pd.Series:
    out = series.astype("string").str.strip()  # trim edges
    out = out.str.replace(r"\s+", " ", regex=True)  # collapse inner whitespace
    return out.mask(out.isin(["", "NULL", "null", "N/A", "n/a", "NA", "-"]))  # blank markers -> NA


def normalize_name(series: pd.Series) -> pd.Series:
    return normalize_text(series).str.title()  # "MARIA  garcia" -> "Maria Garcia"


def split_full_name(series: pd.Series) -> tuple[pd.Series, pd.Series]:
    parts = normalize_name(series).str.split(" ", n=1, expand=True)  # first token vs the rest
    parts = parts.reindex(columns=[0, 1])  # always two columns, even when nobody has a last name
    return parts[0].astype("string"), parts[1].astype("string")  # first, last


def normalize_email(series: pd.Series) -> pd.Series:
    text = normalize_text(series).str.lower()  # mailbox matching is case-insensitive in practice
    return text.where(text.str.match(_EMAIL, na=False))  # invalid -> NA, caller logs how many


def normalize_phone(series: pd.Series, country_code: str = "1") -> pd.Series:
    digits = normalize_text(series).str.replace(r"\D", "", regex=True)  # keep digits only
    has_prefix = digits.str.len().eq(11) & digits.str.startswith(country_code)  # 1-555-... form
    digits = digits.where(~has_prefix, digits.str[1:])  # strip the leading country code
    valid = digits.str.len().eq(10) & ~digits.str.match(r"^(\d)\1{9}$", na=False)  # 10 digits, not 000-000-0000
    return ("+" + country_code + digits).where(valid)  # E.164; anything else -> NA


def normalize_company(series: pd.Series) -> pd.Series:
    out = normalize_text(series)  # trim and blank handling
    shouting = out.eq(out.str.upper()) | out.eq(out.str.lower())  # ALL CAPS or all lower from a form field
    fixed = out.str.title().str.replace(r"\bLlc\b", "LLC", regex=True)  # title case, keep LLC readable
    return out.where(~shouting, fixed)  # leave mixed-case names as the source wrote them


def company_key(series: pd.Series) -> pd.Series:
    # Matching form: "Quarry Construction, L.L.C." and "QUARRY CONSTRUCTION" -> "quarry construction".
    text = normalize_text(series).str.lower().str.replace(r"[^a-z0-9 ]", "", regex=True)  # drop punctuation
    words = text.str.split()  # tokens
    return words.map(  # strip legal-form words from the end only, so "Union Co Supply" keeps its middle
        lambda ws: " ".join(_strip_suffix(ws)) if isinstance(ws, list) else pd.NA
    ).astype("string")


def _strip_suffix(words: list[str]) -> list[str]:
    while words and words[-1] in _COMPANY_SUFFIXES:  # "acme company inc" -> "acme"
        words = words[:-1]  # drop one trailing suffix at a time
    return words  # may be empty for junk like "Inc"


def title_from_headline(series: pd.Series) -> pd.Series:
    return normalize_text(series).str.split(" at ", n=1).str[0]  # "Sales Director at Acme" -> "Sales Director"


def seniority(series: pd.Series) -> pd.Series:
    text = normalize_text(series).str.lower()  # rules are lowercase
    out = pd.Series("Individual contributor", index=series.index, dtype="string")  # default bucket
    out = out.mask(text.isna())  # no title -> unknown, not "individual contributor"
    matched = pd.Series(False, index=series.index)  # rows already assigned
    for label, pattern in _SENIORITY_RULES:  # most senior first
        hit = text.str.contains(pattern, regex=True, na=False) & ~matched  # first match wins
        out = out.mask(hit, label)  # assign
        matched |= hit  # lock it
    return out  # one of five buckets, or NA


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
        return pd.concat(self.frames, ignore_index=True)  # one quarantine file

    def __len__(self) -> int:
        return sum(len(frame) for frame in self.frames)  # total rejected rows
