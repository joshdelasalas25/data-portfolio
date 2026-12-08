"""Synthetic B2B lead lists from four sources, a suppression list, and an outreach log.

The same person shows up in several sources with different formatting. Every variant is one a
cleanup rule can undo (case, spacing, punctuation, company suffixes, phone formats), so the
number of real people is known exactly and the pipeline can be tested against it.
Names and companies are fictional.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
import pandas as pd

FIRST = ["James", "Maria", "Robert", "Linda", "Michael", "Sarah", "David", "Karen", "Daniel", "Lisa", "Paul", "Nancy",
         "Mark", "Laura", "Steven", "Emily", "Kevin", "Angela", "Brian", "Rachel", "Jason", "Megan", "Eric", "Amanda",
         "Ryan", "Nicole", "Adam", "Julia", "Scott", "Diana", "Gregory", "Tara", "Victor", "Hannah", "Ian", "Olivia",
         "Marcus", "Priya", "Andre", "Sofia", "Trevor", "Leah", "Carlos", "Monica", "Derek", "Jasmine", "Nathan", "Erin"]
LAST = ["Smith", "Johnson", "Garcia", "Miller", "Davis", "Martinez", "Lopez", "Wilson", "Anderson", "Thomas", "Moore",
        "Jackson", "Martin", "Lee", "Thompson", "White", "Harris", "Clark", "Lewis", "Walker", "Young", "Allen", "King",
        "Wright", "Scott", "Torres", "Hill", "Green", "Adams", "Baker", "Nelson", "Carter", "Mitchell", "Perez",
        "Roberts", "Turner", "Phillips", "Campbell", "Parker", "Evans", "Edwards", "Collins", "Stewart", "Morris",
        "Reed", "Cook", "Morgan", "Bell", "Murphy", "Bailey", "Rivera", "Cooper", "Howard", "Ward", "Brooks", "Kelly"]
WORDS = ["Summit", "Harbor", "Pioneer", "Granite", "Beacon", "Northwind", "Cedar", "Silverline", "Bluewater", "Ironwood",
         "Redstone", "Clearview", "Brightpath", "Keystone", "Lakeside", "Westfield", "Evergreen", "Oakridge", "Riverbend",
         "Stonegate", "Highland", "Crescent", "Meridian", "Sterling", "Falcon", "Horizon", "Prairie", "Coastal", "Union",
         "Liberty", "Frontier", "Atlas", "Copper", "Maple", "Juniper", "Willow", "Anchor", "Compass", "Quarry", "Vista"]
NOUNS = ["Logistics", "Dental Group", "Manufacturing", "Property Management", "Construction", "Health Partners",
         "Insurance Agency", "Supply", "Distribution", "Home Services", "Legal Group", "Financial", "Roofing",
         "Plumbing", "Engineering", "Staffing", "Foods", "Auto Group", "Clinics", "Realty"]
SUFFIX = ["Inc", "LLC", "Co", ""]
INDUSTRY = {"Logistics": "Logistics", "Dental Group": "Healthcare", "Manufacturing": "Manufacturing",
            "Property Management": "Real Estate", "Construction": "Construction", "Health Partners": "Healthcare",
            "Insurance Agency": "Financial Services", "Supply": "Distribution", "Distribution": "Distribution",
            "Home Services": "Home Services", "Legal Group": "Professional Services", "Financial": "Financial Services",
            "Roofing": "Home Services", "Plumbing": "Home Services", "Engineering": "Professional Services",
            "Staffing": "Professional Services", "Foods": "Manufacturing", "Auto Group": "Retail", "Clinics": "Healthcare",
            "Realty": "Real Estate"}
SIZES = {"11-50": 0.9, "51-200": 1.35, "201-1000": 1.0, "1000+": 0.55}
TITLES = {  # seniority -> titles as people write them, response multiplier
    "C-level": (["CEO", "Chief Operating Officer", "President", "Owner", "COO"], 0.6),
    "VP": (["VP of Operations", "Vice President, Sales", "VP Finance", "VP, Customer Success"], 1.0),
    "Director": (["Director of Operations", "Operations Director", "Director, Business Development", "Sales Director"], 1.25),
    "Manager": (["Operations Manager", "Office Manager", "Sales Manager", "Project Manager"], 1.1),
    "Individual contributor": (["Account Executive", "Coordinator", "Analyst", "Specialist"], 0.5),
}
STATES = ["TX", "FL", "CA", "AZ", "GA", "NC", "OH", "PA", "IL", "CO"]
SOURCE_LIFT = {"vendor_list": 0.8, "trade_show": 1.5, "linkedin": 1.0, "crm": 1.2}
SCRIPTS = {"A: credentials first": 0.105, "B: problem first": 0.19, "C: case study": 0.14}


def company_variant(name: str, rng) -> str:
    base, suffix = name.rsplit(" ", 1) if name.split()[-1] in ("Inc", "LLC", "Co") else (name, "")
    pick = rng.integers(0, 6)
    sfx = {"Inc": ["Inc", "Inc.", ", Inc.", "Incorporated", ""], "LLC": ["LLC", "L.L.C.", ", LLC", ""],
           "Co": ["Co", "Co.", "Company", ""], "": [""]}[suffix]
    s = rng.choice(sfx)
    out = f"{base}{s}" if s.startswith(",") else f"{base} {s}".strip()
    if pick == 0:
        out = out.upper()
    elif pick == 1:
        out = "  " + out + " "
    elif pick == 2:
        out = out.lower()
    return out


def phone_variant(digits: str, rng) -> str:
    a, b, c = digits[:3], digits[3:6], digits[6:]
    return rng.choice([f"({a}) {b}-{c}", f"{a}-{b}-{c}", f"{a}.{b}.{c}", f"+1 {a} {b} {c}", f"1{a}{b}{c}", f"{a}{b}{c}"])


def email_variant(email: str, rng) -> str:
    pick = rng.integers(0, 5)
    return email.upper() if pick == 0 else (" " + email + " " if pick == 1 else (email.title() if pick == 2 else email))


def name_variant(s: str, rng) -> str:
    pick = rng.integers(0, 5)
    return s.upper() if pick == 0 else (s.lower() if pick == 1 else (" " + s if pick == 2 else s))


def generate(out: Path, seed: int = 5, n_people: int = 5200) -> dict:
    rng = np.random.default_rng(seed)
    out.mkdir(parents=True, exist_ok=True)

    # companies
    bases = set()
    while len(bases) < 700:  # base names are unique, so "X Inc" and "X LLC" are never two different companies
        bases.add(f"{rng.choice(WORDS)} {rng.choice(NOUNS)}")
    bases = sorted(bases)
    companies = pd.DataFrame({"base": bases, "company": [f"{b} {rng.choice(SUFFIX)}".strip() for b in bases]})
    companies["noun"] = [next(n for n in NOUNS if n in c) for c in companies.company]
    companies["industry"] = companies.noun.map(INDUSTRY)
    companies["size"] = rng.choice(list(SIZES), len(companies), p=[0.35, 0.3, 0.22, 0.13])
    companies["domain"] = companies.base.str.lower().str.replace(" ", "") + ".com"
    companies["state"] = rng.choice(STATES, len(companies))

    # people (unique by name + company)
    rows, seen = [], set()
    while len(rows) < n_people:
        ci = int(rng.integers(0, len(companies)))
        f, l = rng.choice(FIRST), rng.choice(LAST)
        if (f, l, ci) in seen:
            continue
        seen.add((f, l, ci))
        sen = rng.choice(list(TITLES), p=[0.12, 0.16, 0.24, 0.3, 0.18])
        rows.append((f, l, ci, sen, rng.choice(TITLES[sen][0]), f"{rng.integers(201, 989)}{rng.integers(200, 999)}{rng.integers(1000, 9999)}"))
    people = pd.DataFrame(rows, columns=["first", "last", "ci", "seniority", "title", "phone"])
    people = people.join(companies, on="ci")
    people["email"] = (people["first"].str[0] + people["last"]).str.lower() + "@" + people.domain
    dup_email = people.email.duplicated(keep=False)  # same initial + last name at one company
    people.loc[dup_email, "email"] = (people["first"] + "." + people["last"]).str.lower()[dup_email] + "@" + people.domain[dup_email]
    people["person_id"] = range(1, len(people) + 1)

    # which sources each person appears in
    p_in = {"vendor_list": 0.62, "trade_show": 0.16, "linkedin": 0.3, "crm": 0.2}
    member = {s: rng.random(len(people)) < p for s, p in p_in.items()}
    none = ~np.any(list(member.values()), axis=0)
    member["vendor_list"] |= none

    def subset(src):
        return people[member[src]].copy()

    v = subset("vendor_list")
    vendor = pd.DataFrame({
        "First Name": [name_variant(x, rng) for x in v["first"]], "Last Name": [name_variant(x, rng) for x in v["last"]],
        "Email Address": [email_variant(e, rng) if rng.random() > 0.04 else e.replace("@", "") for e in v.email],
        "Phone": [phone_variant(p, rng) if rng.random() > 0.08 else "" for p in v.phone],
        "Company": [company_variant(c, rng) for c in v.company], "Job Title": v.title.to_numpy(),
        "Industry": v.industry.to_numpy(), "Employees": v["size"].to_numpy(), "State": v.state.to_numpy(),
    })
    t = subset("trade_show")
    trade = pd.DataFrame({
        "name": [f"{name_variant(a, rng)} {name_variant(b, rng)}".strip() for a, b in zip(t["first"], t["last"])],
        "email": [email_variant(e, rng) for e in t.email], "phone_number": [phone_variant(p, rng) for p in t.phone],
        "company_name": [company_variant(c, rng) for c in t.company], "title": t.title.to_numpy(),
        "notes": rng.choice(["", "", "asked about pricing", "visited booth twice", "wants a demo"], len(t)),
    })
    li = subset("linkedin")
    linkedin = pd.DataFrame({
        "first_name": li["first"].to_numpy(), "last_name": li["last"].to_numpy(),
        "headline": [f"{ti} at {c}" for ti, c in zip(li.title, li.company)],
        "company": [company_variant(c, rng) for c in li.company],
        "email": [e if rng.random() < 0.35 else "" for e in li.email],
        "profile_url": [f"https://www.linkedin.com/in/{a.lower()}-{b.lower()}-{i}" for a, b, i in zip(li["first"], li["last"], li.person_id)],
    })
    cr = subset("crm")
    crm = pd.DataFrame({
        "contact_id": [f"CRM-{i:05d}" for i in cr.person_id], "full_name": [f"{a} {b}" for a, b in zip(cr["first"], cr["last"])],
        "email": cr.email.to_numpy(), "phone": [phone_variant(p, rng) for p in cr.phone],
        "account": cr.company.to_numpy(), "title": cr.title.to_numpy(),
        "lifecycle_stage": rng.choice(["Lead", "Lead", "Lead", "Customer"], len(cr)),
    })
    # exact duplicate rows inside the vendor file (vendor re-sent part of the list)
    junk = pd.DataFrame({  # rows every purchased list carries: tests, placeholders, blanks
        "First Name": ["Test", "", "N/A", "Sample", "", "Test", "", "John", "", "Jane", "Info", ""],
        "Last Name": ["Test", "", "N/A", "Contact", "Unknown", "User", "", "Doe", "", "Doe", "Desk", ""],
        "Email Address": ["test@test.com", "", "na@example.com", "sample@example.com", "", "qa@test.com", "",
                          "john.doe@example.com", "info@", "jane@example.com", "info@company.com", ""],
        "Phone": ["", "000-000-0000", "", "555-555-5555", "", "", "", "", "", "", "", ""],
        "Company": ["Test Co", "", "N/A", "Sample Company", "", "", "", "Acme", "", "Acme", "", ""],
        "Job Title": "", "Industry": "", "Employees": "", "State": "",
    })
    vendor = pd.concat([vendor, junk], ignore_index=True)
    vendor_dupes = vendor.iloc[:-len(junk)].sample(frac=0.03, random_state=seed)
    vendor = pd.concat([vendor, vendor_dupes]).sample(frac=1, random_state=seed + 1)

    # suppression: unsubscribes and bounces (customers come from the CRM's lifecycle_stage)
    sup = people.sample(frac=0.05, random_state=seed + 2)
    suppression = pd.DataFrame({"email": sup.email.str.upper().where(rng.random(len(sup)) < 0.3, sup.email),
                                "reason": rng.choice(["unsubscribed", "unsubscribed", "hard bounce"], len(sup)),
                                "added_on": "2025-03-01"})

    # who is reachable after cleanup: has a valid email somewhere, not suppressed, not a customer
    email_known = np.zeros(len(people), bool)
    for src, frame, col in (("vendor_list", vendor, "Email Address"), ("trade_show", trade, "email"),
                            ("linkedin", linkedin, "email"), ("crm", crm, "email")):
        good = frame[col].str.strip().str.lower()
        good = set(good[good.str.contains("@", na=False)])
        email_known |= people.email.isin(good).to_numpy()
    customers = set(crm.loc[crm.lifecycle_stage == "Customer", "email"])
    suppressed = set(sup.email) | customers
    reachable = people[email_known & ~people.email.isin(suppressed)].copy()

    # outreach: every reachable lead gets one sequence with a random script
    reachable["script"] = rng.choice(list(SCRIPTS), len(reachable))
    best_src = np.select([member["trade_show"][reachable.index], member["crm"][reachable.index], member["linkedin"][reachable.index]],
                         ["trade_show", "crm", "linkedin"], "vendor_list")
    p = (reachable.script.map(SCRIPTS) * reachable.seniority.map(lambda s: TITLES[s][1]) * reachable["size"].map(SIZES)
         * pd.Series(best_src, index=reachable.index).map(SOURCE_LIFT)).clip(upper=0.8)
    replied = rng.random(len(reachable)) < p * 1.9
    positive = replied & (rng.random(len(reachable)) < 1 / 1.9)
    reply_type = np.where(positive, "positive", np.where(replied, rng.choice(["not interested", "not now", "wrong person"], len(reachable)), ""))
    meeting = positive & (rng.random(len(reachable)) < 0.58)
    won = meeting & (rng.random(len(reachable)) < 0.3)
    sent = pd.Timestamp("2025-04-07") + pd.to_timedelta(rng.integers(0, 70, len(reachable)), unit="D")
    outreach = pd.DataFrame({
        "contact_email": reachable.email.to_numpy(), "sequence": "Q2 operations outreach", "script": reachable.script.to_numpy(),
        "first_sent_on": sent.strftime("%Y-%m-%d"),
        "replied_on": np.where(replied, (sent + pd.to_timedelta(rng.integers(1, 15, len(reachable)), unit="D")).strftime("%Y-%m-%d"), ""),
        "reply_type": reply_type, "meeting_booked": np.where(meeting, "Y", "N"), "deal_won": np.where(won, "Y", "N"),
    }).sample(frac=1, random_state=seed + 3)

    vendor.to_csv(out / "vendor_list.csv", index=False)
    trade.to_csv(out / "trade_show.csv", index=False)
    linkedin.to_csv(out / "linkedin_export.csv", index=False)
    crm.to_csv(out / "crm_contacts.csv", index=False)
    suppression.to_csv(out / "suppression.csv", index=False)
    outreach.to_csv(out / "outreach_log.csv", index=False)

    raw_rows = len(vendor) + len(trade) + len(linkedin) + len(crm)
    return {
        "raw_rows": raw_rows, "unique_people": len(people), "vendor_exact_dupes": len(vendor_dupes), "junk_rows": len(junk),
        "people_with_email": int(email_known.sum()),
        "suppressed_people": int(people.email.isin(suppressed).sum()), "customers": len(customers),
        "reachable": len(reachable), "positive": int(positive.sum()), "meetings": int(meeting.sum()), "won": int(won.sum()),
        "positive_by_script": pd.Series(positive, index=reachable.index).groupby(reachable.script).mean().round(4).to_dict(),
    }


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("out", type=Path)
    ap.add_argument("--seed", type=int, default=5)
    ap.add_argument("--key", type=Path)
    a = ap.parse_args()
    k = generate(a.out, a.seed)
    (a.key or a.out / "_answer_key.json").write_text(json.dumps(k, indent=2, default=str))
    print(json.dumps(k, indent=2, default=str))
