"""Unit tests for the cleaning primitives: the edge cases that broke real exports."""

import pandas as pd  # test data

from billing_cleanup import cleaning as c  # functions under test

FORMATS = ["%Y-%m-%d", "%m/%d/%Y", "%d-%b-%Y"]  # same order as config/settings.yaml


def s(*values):
    return pd.Series(values, dtype="string")  # raw columns are always text


def test_parse_dates_handles_every_export_format():
    out = c.parse_dates(s("2025-03-04", "03/04/2025", "04-Mar-2025"), FORMATS)  # same day, three spellings
    assert out.nunique() == 1 and out.iloc[0] == pd.Timestamp("2025-03-04")  # all land on March 4


def test_parse_dates_rejects_impossible_and_blank():
    out = c.parse_dates(s("2025-13-45", "", "N/A"), FORMATS)  # invalid month, blank, marker
    assert out.isna().all()  # all become missing, none guessed


def test_parse_money_strips_symbols_and_reads_accounting_negatives():
    out = c.parse_money(s("$1,234.50", "40", "(12.50)", "abc", ""))  # common export shapes
    assert out.tolist()[:3] == [1234.50, 40.0, -12.50]  # parsed values
    assert out.iloc[3:].isna().all()  # junk and blank -> missing


def test_normalize_key_fixes_hand_keyed_ids():
    assert c.normalize_key(s(" clm-000123 ")).iloc[0] == "CLM-000123"  # padding and case


def test_normalize_lookup_matches_payer_spellings():
    out = c.normalize_lookup(s("PIONEER CARE P.P.O.", "Pioneer Care PPO"))  # two spellings
    assert out.iloc[0] == out.iloc[1] == "pioneercareppo"  # same lookup key


def test_normalize_phone_and_email():
    assert c.normalize_phone(s("(555) 123-4567", "1-555-123-4567", "123")).tolist()[:2] == ["+15551234567"] * 2
    assert c.normalize_phone(s("123")).isna().all()  # too short -> missing
    assert c.normalize_email(s(" Jane@Example.COM ", "not-an-email")).tolist()[0] == "jane@example.com"
    assert c.normalize_email(s("not-an-email")).isna().all()  # invalid -> missing


def test_reject_log_keeps_reason_and_returns_survivors():
    log = c.RejectLog()  # empty log
    df = pd.DataFrame({"id": ["A", "B", "C"], "amount": [1.0, None, 3.0]})  # one bad row
    kept = log.take(df, df["amount"].isna(), "missing amount")  # move it out
    assert kept["id"].tolist() == ["A", "C"]  # survivors
    assert log.to_frame()["reject_reason"].tolist() == ["missing amount"]  # reason recorded
