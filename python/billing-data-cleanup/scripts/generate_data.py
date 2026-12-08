"""Synthetic source extracts (run: python scripts/generate_data.py data/raw) for a medical billing operation.

Mimics what a billing team receives: a claims export from the practice system, an 835-style
remittance export from payers, a payer fee schedule, and provider/payer masters. Known problems
are planted on purpose and returned as an answer key so tests can prove the pipeline finds them.
No real patients, payers or providers. Payer names are fictional apart from Medicare/Medicaid.
"""

from __future__ import annotations  # modern type hints

import numpy as np  # seeded randomness
import pandas as pd  # tabular output

import argparse  # CLI
import json  # answer key
from pathlib import Path  # output folder

# payer_id, name, type, fee multiplier vs Medicare, mean days to pay, denial rate, raw spellings
PAYERS = [
    ("P01", "Summit Health Plan", "Commercial", 1.30, 21, 0.06,
     ["Summit Health Plan", "SUMMIT HEALTH PLAN", "Summit Health", "Summit Hlth Plan"]),
    ("P02", "Keystone Mutual", "Commercial", 1.22, 28, 0.08,
     ["Keystone Mutual", "KEYSTONE MUTUAL", "Keystone Mutual Ins."]),
    ("P03", "Harbor Health Insurance", "Commercial", 1.25, 30, 0.07,
     ["Harbor Health Insurance", "Harbor Health Ins", "HARBOR HEALTH"]),
    ("P04", "Medicare", "Medicare", 1.00, 14, 0.05, ["Medicare", "MEDICARE", "Medicare Part B"]),
    ("P05", "State Medicaid", "Medicaid", 0.72, 45, 0.11, ["State Medicaid", "Medicaid", "MEDICAID - STATE"]),
    ("P06", "Pioneer Care PPO", "Commercial", 1.18, 35, 0.09,
     ["Pioneer Care PPO", "Pioneer Care", "PIONEER CARE P.P.O."]),
]

# cpt_code, description, Medicare base rate, practice charge (chargemaster)
CPT = [
    ("99213", "Office visit, established, low", 92.00, 185.00),
    ("99214", "Office visit, established, moderate", 131.00, 260.00),
    ("99203", "Office visit, new, low", 113.00, 230.00),
    ("93000", "Electrocardiogram", 17.00, 75.00),
    ("80053", "Comprehensive metabolic panel", 11.00, 60.00),
    ("85025", "Complete blood count", 8.00, 45.00),
    ("36415", "Venipuncture", 3.00, 20.00),
    ("90471", "Immunization administration", 22.00, 50.00),
    ("97110", "Therapeutic exercise", 30.00, 95.00),
    ("71046", "Chest X-ray, 2 views", 30.00, 140.00),
]
CPT_WEIGHTS = [0.22, 0.18, 0.07, 0.06, 0.1, 0.1, 0.12, 0.05, 0.06, 0.04]  # visit codes dominate

PROVIDERS = [  # fictional clinics
    ("PR001", "Northside Family Medicine", "Family Medicine", "NJ"),
    ("PR002", "Lakeview Internal Medicine", "Internal Medicine", "NJ"),
    ("PR003", "Cedar Ridge Pediatrics", "Pediatrics", "NY"),
    ("PR004", "Riverbend Cardiology", "Cardiology", "NY"),
    ("PR005", "Maple Street Clinic", "Family Medicine", "PA"),
    ("PR006", "Westgate Physical Therapy", "Physical Therapy", "PA"),
    ("PR007", "Harborview Urgent Care", "Urgent Care", "NJ"),
    ("PR008", "Oak Hollow Medical Group", "Internal Medicine", "CT"),
    ("PR009", "Brookside Diagnostics", "Diagnostics", "NY"),
    ("PR010", "Pinecrest Family Practice", "Family Medicine", "CT"),
]

DENIAL_CODES = ["CO-16", "CO-97", "CO-50", "CO-29"]  # missing info, bundled, not necessary, timely filing
DATE_FORMATS = ["%Y-%m-%d", "%m/%d/%Y", "%d-%b-%Y"]  # what the exports actually mix


def _fmt_dates(rng: np.random.Generator, dates: pd.Series, messy_share: float) -> pd.Series:
    out = dates.dt.strftime(DATE_FORMATS[0])  # ISO by default
    messy = rng.random(len(dates)) < messy_share  # rows that get another format
    alt = rng.choice(DATE_FORMATS[1:], size=len(dates))  # which alternate format per row
    for fmt in DATE_FORMATS[1:]:  # apply each alternate format to its rows
        rows = messy & (alt == fmt)  # this format's rows
        out[rows] = dates[rows].dt.strftime(fmt)  # reformat in place
    return out


def _fmt_money(rng: np.random.Generator, amounts: pd.Series, messy_share: float) -> pd.Series:
    out = amounts.map(lambda v: f"{v:.2f}")  # plain decimal by default
    messy = rng.random(len(amounts)) < messy_share  # rows exported with currency formatting
    out[messy] = amounts[messy].map(lambda v: f"${v:,.2f}")  # "$1,234.50"
    return out


def _messy_key(rng: np.random.Generator, keys: pd.Series, messy_share: float) -> pd.Series:
    out = keys.copy()  # don't mutate the caller's series
    messy = rng.random(len(keys)) < messy_share  # rows keyed by hand on the payer side
    out[messy] = " " + keys[messy].str.lower() + " "  # lowercase with padding
    return out


def generate(out: Path, seed: int, n: int, as_of: str, messy: float, tolerance: float) -> dict:
    rng = np.random.default_rng(seed)  # one generator, fully reproducible
    as_of = pd.Timestamp(as_of)  # reporting date

    # Masters -------------------------------------------------------------------------------
    payers = pd.DataFrame(  # payer master, as the billing system stores it
        [(p[0], p[1], p[2]) for p in PAYERS], columns=["payer_id", "payer_name", "payer_type"]
    )
    providers = pd.DataFrame(PROVIDERS, columns=["provider_id", "provider_name", "specialty", "state"])
    providers["provider_name"] = np.where(  # some names exported in caps
        rng.random(len(providers)) < 0.3, providers["provider_name"].str.upper(), providers["provider_name"]
    )

    # Fee schedule: contracted allowed amount per payer and code -----------------------------
    fee = pd.DataFrame(  # cross join payers x codes
        [(p[0], c[0], round(c[2] * p[3], 2)) for p in PAYERS for c in CPT],
        columns=["payer_id", "cpt_code", "allowed_amount"],
    )
    fee["effective_from"] = "2025-01-01"  # one contract year

    # Claims (clean truth first, mess added at export) ----------------------------------------
    payer_idx = rng.choice(len(PAYERS), size=n, p=[0.22, 0.18, 0.15, 0.25, 0.12, 0.08])  # payer mix
    cpt_idx = rng.choice(len(CPT), size=n, p=CPT_WEIGHTS)  # procedure mix
    start = pd.Timestamp("2025-01-01")  # first service date
    span = (as_of - pd.Timedelta(days=30) - start).days  # leave a month before as-of
    service = start + pd.to_timedelta(rng.integers(0, span, n), unit="D")  # service dates
    submitted = service + pd.to_timedelta(rng.integers(1, 11, n), unit="D")  # 1-10 day billing lag
    units = rng.choice([1, 1, 1, 1, 2, 3], size=n)  # mostly single units

    claims = pd.DataFrame(
        {
            "claim_id": [f"CLM-{i:06d}" for i in range(1, n + 1)],  # system key
            "provider_id": rng.choice([p[0] for p in PROVIDERS], size=n),  # rendering clinic
            "payer_id": [PAYERS[i][0] for i in payer_idx],  # used for truth, swapped for name on export
            "payer_raw": [rng.choice(PAYERS[i][6]) for i in payer_idx],  # name as typed at intake
            "patient_ref": [f"PT-{x:05d}" for x in rng.integers(1, n // 3, n)],  # synthetic patient key
            "service_date": service,
            "submitted_date": submitted,
            "cpt_code": [CPT[i][0] for i in cpt_idx],
            "units": units,
            "billed_amount": [round(CPT[i][3] * u, 2) for i, u in zip(cpt_idx, units)],  # chargemaster x units
        }
    )
    mult = np.array([PAYERS[i][3] for i in payer_idx])  # payer fee multiplier per claim
    claims["allowed"] = np.round([CPT[i][2] for i in cpt_idx] * mult, 2) * units  # contracted total
    ptype = np.array([PAYERS[i][2] for i in payer_idx])  # Commercial / Medicare / Medicaid
    copay = np.where(rng.random(n) < 0.5, rng.choice([10, 20, 25, 40], size=n), 0)  # commercial copays
    claims["patient_resp"] = np.select(  # what the patient owes, per payer type
        [ptype == "Medicare", ptype == "Medicaid"],
        [np.round(claims["allowed"] * 0.2, 2), 0.0],  # 20% coinsurance / nothing
        default=np.minimum(copay, claims["allowed"]),  # copay, never more than allowed
    )
    claims["expected_paid"] = (claims["allowed"] - claims["patient_resp"]).round(2)  # payer's share

    # Outcomes ---------------------------------------------------------------------------------
    delay = np.array([PAYERS[i][4] for i in payer_idx])  # mean days to pay per claim's payer
    pay_lag = np.maximum(5, rng.normal(delay, delay * 0.3)).astype(int)  # realistic spread, min 5 days
    paid_date = submitted + pd.to_timedelta(pay_lag, unit="D")  # when the remit would land
    pending = paid_date > as_of  # not paid yet as of reporting date
    denial_rate = np.array([PAYERS[i][5] for i in payer_idx])  # payer-specific
    r = rng.random(n)  # one draw decides the planted outcome
    outcome = np.select(
        [
            pending,  # in flight
            r < 0.035,  # lost: never paid, will age into 90+
            r < 0.035 + denial_rate,  # denied
            r < 0.095 + denial_rate,  # underpaid ~6%
            r < 0.105 + denial_rate,  # overpaid ~1%
            r < 0.117 + denial_rate,  # paid twice ~1.2%
        ],
        ["pending", "lost", "denied", "underpaid", "overpaid", "duplicate"],
        default="paid",
    )
    claims["outcome"] = outcome  # truth column, dropped before export

    # Remittances --------------------------------------------------------------------------------
    paid_mask = ~np.isin(outcome, ["pending", "lost"])  # claims that got a remit
    rem = claims.loc[paid_mask].copy()  # one base remit per paid claim
    rem["paid_date"] = paid_date[paid_mask]  # landing date
    factor = np.ones(len(rem))  # 1.0 = paid correctly
    o = rem["outcome"].to_numpy()  # outcomes aligned to remits
    factor[o == "underpaid"] = rng.uniform(0.70, 0.94, (o == "underpaid").sum())  # short-paid
    factor[o == "overpaid"] = rng.uniform(1.06, 1.25, (o == "overpaid").sum())  # over-paid
    factor[o == "denied"] = 0.0  # nothing paid
    rem["paid_amount"] = (rem["expected_paid"] * factor).round(2)  # what the payer sent
    rem["patient_resp_amount"] = np.where(o == "denied", 0.0, rem["patient_resp"])  # none on denial
    rem["contractual_adj_amount"] = np.where(  # write-off to contract rate, or full charge on denial
        o == "denied", rem["billed_amount"], (rem["billed_amount"] - rem["allowed"]).round(2)
    )
    rem["adj_reason_code"] = np.where(o == "denied", rng.choice(DENIAL_CODES, len(rem)), "CO-45")
    dupes = rem[o == "duplicate"].copy()  # second, identical payment
    dupes["paid_date"] = dupes["paid_date"] + pd.to_timedelta(rng.integers(7, 30, len(dupes)), unit="D")
    rem = pd.concat([rem, dupes], ignore_index=True)  # both payments land
    rem = rem[rem["paid_date"] <= as_of]  # a second payment after as-of hasn't happened yet

    orphans = rem.sample(n=max(3, int(n * 0.004)), random_state=seed).copy()  # payments with bad refs
    orphans["claim_id"] = "CLM-9" + orphans["claim_id"].str[-5:]  # ids that don't exist in claims
    rem = pd.concat([rem, orphans], ignore_index=True)  # mix them in
    rem = rem.sample(frac=1, random_state=seed).reset_index(drop=True)  # exports aren't sorted
    rem["remit_id"] = [f"RMT-{i:07d}" for i in range(1, len(rem) + 1)]  # payer trace number

    # Truth after date filtering: a duplicate whose 2nd payment is after as-of is just "paid" today.
    dup_counts = rem[rem["paid_amount"] > 0].groupby("claim_id").size()  # positive payments per claim
    real_dupes = set(dup_counts[dup_counts > 1].index) & set(claims["claim_id"])  # exclude orphans
    single = rem[rem["outcome"].isin(["paid", "underpaid", "overpaid"])]  # one payment, non-zero
    single = single[single["claim_id"].isin(claims["claim_id"])]  # orphans excluded
    single = single.set_index("claim_id")  # one row per claim
    rem_variance = (single["paid_amount"] - single["expected_paid"]).round(2)  # paid minus expected
    answer_key = {
        "as_of_date": str(as_of.date()),
        "claims_generated": n,
        "underpaid": sorted(rem_variance.index[rem_variance < -tolerance]),  # short beyond tolerance
        "overpaid": sorted(rem_variance.index[rem_variance > tolerance]),  # over beyond tolerance
        "denied": sorted(claims.loc[claims["outcome"] == "denied", "claim_id"]),
        "duplicate_payment": sorted(real_dupes),
        "unpaid": sorted(claims.loc[claims["outcome"].isin(["pending", "lost"]), "claim_id"]),
        "orphan_remits": sorted(rem.loc[~rem["claim_id"].isin(claims["claim_id"]), "remit_id"]),
    }

    # Export with real-world mess ----------------------------------------------------------------
    raw_claims = pd.DataFrame(
        {
            "claim_id": claims["claim_id"],
            "provider_id": claims["provider_id"],
            "payer_name": claims["payer_raw"],  # free text, mapped back via reference/payer_aliases.csv
            "patient_ref": claims["patient_ref"],
            "service_date": _fmt_dates(rng, claims["service_date"], messy),
            "submitted_date": _fmt_dates(rng, claims["submitted_date"], messy),
            "cpt_code": claims["cpt_code"],
            "units": claims["units"].astype(str),
            "billed_amount": _fmt_money(rng, claims["billed_amount"], messy),
        }
    )
    dup_rows = raw_claims.sample(frac=0.02, random_state=seed)  # re-exported rows (exact duplicates)
    bad = raw_claims.sample(n=max(4, n // 200), random_state=seed + 1).copy()  # broken rows
    bad["claim_id"] = [f"CLM-8{i:05d}" for i in range(len(bad))]  # unique ids, no remits
    quarter = len(bad) // 4  # split the broken rows across four failure types
    bad.iloc[:quarter, bad.columns.get_loc("billed_amount")] = ""  # missing charge
    bad.iloc[quarter : 2 * quarter, bad.columns.get_loc("service_date")] = "2025-13-45"  # impossible date
    bad.iloc[2 * quarter : 3 * quarter, bad.columns.get_loc("payer_name")] = "SELF PAY?"  # unmapped payer
    bad.iloc[3 * quarter :, bad.columns.get_loc("units")] = "one"  # non-numeric units
    raw_claims = pd.concat([raw_claims, dup_rows, bad]).sample(frac=1, random_state=seed)  # shuffle
    answer_key["raw_duplicate_rows"] = len(dup_rows)  # cleaner should drop exactly these
    answer_key["raw_bad_rows"] = len(bad)  # cleaner should quarantine exactly these

    raw_remits = pd.DataFrame(
        {
            "remit_id": rem["remit_id"],
            "claim_ref": _messy_key(rng, rem["claim_id"], 0.08),  # hand-keyed refs on the payer side
            "payer_id": rem["payer_id"],
            "paid_date": _fmt_dates(rng, rem["paid_date"], messy),
            "paid_amount": _fmt_money(rng, rem["paid_amount"], messy),
            "patient_resp_amount": _fmt_money(rng, rem["patient_resp_amount"], messy),
            "contractual_adj_amount": _fmt_money(rng, rem["contractual_adj_amount"], messy),
            "adj_reason_code": rem["adj_reason_code"],
        }
    )

    out.mkdir(parents=True, exist_ok=True)  # landing zone
    raw_claims.to_csv(out / "claims_export.csv", index=False)  # practice system extract
    raw_remits.to_csv(out / "remittance_export.csv", index=False)  # payer 835 extract, flattened
    fee.to_csv(out / "fee_schedule.csv", index=False)  # contract rates
    payers.to_csv(out / "payers.csv", index=False)  # payer master
    providers.to_csv(out / "providers.csv", index=False)  # provider master
    return answer_key


def payer_aliases() -> pd.DataFrame:
    """Rows for reference/payer_aliases.csv. Kept here so the alias file can be regenerated."""
    return pd.DataFrame(
        [(alias, p[0]) for p in PAYERS for alias in p[6]], columns=["alias", "payer_id"]
    )


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("out", type=Path)
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--n", type=int, default=6000)
    ap.add_argument("--as-of", default="2026-01-31")
    ap.add_argument("--messy", type=float, default=0.15)
    ap.add_argument("--tolerance", type=float, default=0.5)
    ap.add_argument("--key", type=Path, help="where to write the answer key")
    a = ap.parse_args()
    key = generate(a.out, a.seed, a.n, a.as_of, a.messy, a.tolerance)
    (a.key or a.out / "_answer_key.json").write_text(json.dumps(key, indent=2, default=str))
