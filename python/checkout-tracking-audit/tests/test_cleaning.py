"""Unit tests for the primitives the audit depends on."""

from __future__ import annotations  # modern type hints

import pandas as pd  # frames

from checkout_audit.audit import dedupe_checkouts  # double-fire logic
from checkout_audit.cleaning import normalize_tag, parse_money, parse_ts  # parsers


def test_parse_money_handles_export_formats():
    out = parse_money(pd.Series(["$1,234.56", "17.94", "", "abc"], dtype="string"))  # mixed export
    assert out.tolist()[:2] == [1234.56, 17.94]  # both formats parse
    assert out.isna().tolist()[2:] == [True, True]  # blank and junk become NA


def test_normalize_tag_merges_case_and_spacing():
    out = normalize_tag(pd.Series([" Prospecting_Creators", "prospecting_creators", "(not set)"], dtype="string"))
    assert out[0] == out[1] == "prospecting_creators"  # one tag, not two
    assert pd.isna(out[2])  # analytics placeholder means "no tag"


def test_parse_ts_rejects_other_formats():
    out = parse_ts(pd.Series(["2025-03-01T10:00:00Z", "03/01/2025 10:00"], dtype="string"))  # ISO and US
    assert out[0] == pd.Timestamp("2025-03-01 10:00:00")  # the export format parses
    assert pd.isna(out[1])  # anything else is NaT, never guessed


def _events(rows):
    df = pd.DataFrame(rows, columns=["event_id", "user_id", "event_name", "event_ts"])  # minimal events table
    return df.assign(event_ts=pd.to_datetime(df["event_ts"]))  # typed time


def test_dedupe_drops_repeat_inside_window_only():
    events = _events([
        ("E1", "U1", "checkout_completed", "2025-01-01 10:00:00"),  # original
        ("E2", "U1", "checkout_completed", "2025-01-01 10:00:03"),  # double fire, 3 s later
        ("E3", "U2", "checkout_completed", "2025-01-01 10:00:00"),  # different user, same second
        ("E4", "U2", "checkout_completed", "2025-02-01 10:00:00"),  # same user, a month later: real
        ("E5", "U1", "signup", "2025-01-01 10:00:01"),  # other event names are ignored
    ])
    kept, removed = dedupe_checkouts(events, window_seconds=60)  # production window
    assert removed["event_id"].tolist() == ["E2"]  # only the double fire goes
    assert removed["seconds_after_previous"].tolist() == [3.0]  # audit trail records the gap
    assert sorted(kept["event_id"]) == ["E1", "E3", "E4"]  # everything else stays
