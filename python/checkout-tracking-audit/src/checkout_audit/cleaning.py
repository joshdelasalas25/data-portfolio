"""Reusable cleaning primitives. Raw files are read as text; typing happens here, explicitly."""

from __future__ import annotations  # modern type hints

from dataclasses import dataclass, field  # small result containers
from pathlib import Path  # file inputs

import pandas as pd  # dataframe engine

ISO_TS = "%Y-%m-%dT%H:%M:%SZ"  # the UTC timestamp format all three systems export


def read_raw_csv(path: Path) -> pd.DataFrame:
    # dtype=string + keep_default_na=False: nothing is guessed, "NA" stays a string until we decide.
    return pd.read_csv(path, dtype="string", keep_default_na=False)


def normalize_text(series: pd.Series) -> pd.Series:
    out = series.astype("string").str.strip()  # trim edges
    out = out.str.replace(r"\s+", " ", regex=True)  # collapse inner whitespace
    return out.mask(out.isin(["", "NULL", "null", "N/A", "n/a", "NA", "(not set)"]))  # blank markers -> NA


def normalize_tag(series: pd.Series) -> pd.Series:
    # UTM values are free text typed into ad URLs: "Prospecting_Creators " and "prospecting_creators" are one tag.
    return normalize_text(series).str.lower()


def parse_ts(series: pd.Series, fmt: str = ISO_TS) -> pd.Series:
    return pd.to_datetime(normalize_text(series), format=fmt, errors="coerce")  # one explicit format; junk -> NaT


def parse_money(series: pd.Series) -> pd.Series:
    digits = normalize_text(series).str.replace(r"[^0-9.\-]", "", regex=True)  # drop $ and thousands commas
    return pd.to_numeric(digits, errors="coerce").round(2).astype("Float64")  # cents precision, nullable


def parse_int(series: pd.Series) -> pd.Series:
    return pd.to_numeric(normalize_text(series), errors="coerce").astype("Int64")  # nullable int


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
        return pd.concat(self.frames, ignore_index=True)  # one quarantine file per source

    def __len__(self) -> int:
        return sum(len(frame) for frame in self.frames)  # total rejected rows


@dataclass
class Loaded:
    """What a source loader hands back to the pipeline."""

    frame: pd.DataFrame  # clean, typed rows
    rows_in: int  # raw row count, for the reject-rate check
    rejects: RejectLog  # rows that failed parsing
