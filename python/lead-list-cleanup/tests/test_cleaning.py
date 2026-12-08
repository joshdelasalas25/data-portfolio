"""Unit tests for the cleaning and matching rules."""

from __future__ import annotations  # modern type hints

import pandas as pd  # frames

from lead_cleanup.cleaning import company_key, normalize_email, normalize_phone, seniority, split_full_name
from lead_cleanup.dedupe import cluster  # matching


def s(*values):
    return pd.Series(values, dtype="string")  # text series like the raw reader produces


def test_email_trims_lowercases_and_rejects_invalid():
    out = normalize_email(s(" JSmith@Acme.COM ", "jsmithacme.com", "info@", ""))  # common export variants
    assert out[0] == "jsmith@acme.com"  # one mailbox, one form
    assert out[1:].isna().all()  # no "@", no domain, blank


def test_phone_formats_become_e164():
    out = normalize_phone(s("(415) 555-0134", "415.555.0134", "+1 415 555 0134", "14155550134", "000-000-0000", "555"))
    assert out[:4].tolist() == ["+14155550134"] * 4  # four spellings, one number
    assert out[4:].isna().all()  # placeholder and too short


def test_company_key_ignores_case_punctuation_and_legal_form():
    out = company_key(s("Quarry Construction, L.L.C.", "QUARRY CONSTRUCTION", " quarry construction llc",
                        "Union Co Supply"))
    assert out[0] == out[1] == out[2] == "quarry construction"  # one company
    assert out[3] == "union co supply"  # "co" is only stripped at the end


def test_seniority_most_senior_rule_wins():
    out = seniority(s("Chief Operating Officer", "VP of Operations", "Director, Business Development",
                      "Operations Manager", "Analyst", None, "Vice President, Sales", "President"))
    assert out[:5].tolist() == ["C-level", "VP", "Director", "Manager", "Individual contributor"]
    assert pd.isna(out[5])  # no title is unknown, not junior
    assert out[6:].tolist() == ["VP", "C-level"]  # "president" alone is C-level, "vice president" is not


def test_split_full_name_handles_spacing_and_case():
    first, last = split_full_name(s("KEVIN  anderson", " Tara Anderson"))  # double space, leading space
    assert first.tolist() == ["Kevin", "Tara"] and last.tolist() == ["Anderson", "Anderson"]


def _records(rows):
    cols = ["first_name", "last_name", "company_key", "email"]  # what cluster() reads
    return pd.DataFrame(rows, columns=cols).astype("string")  # nullable text


def test_cluster_links_records_transitively():
    ids = cluster(_records([
        ("Erin", "Hill", "stonegate roofing", None),  # LinkedIn: no email
        ("Erin", "Hill", "stonegate roofing", "ehill@stonegate.com"),  # vendor: name + company + email
        ("Erin", "Hill", "stonegate roofing inc", "ehill@stonegate.com"),  # CRM: email only matches
        ("Erin", "Hill", "harbor logistics", "ehill@harbor.com"),  # same name, different company
    ]))
    assert ids[0] == ids[1] == ids[2]  # one person across three sources
    assert ids[3] != ids[0]  # a namesake stays separate
