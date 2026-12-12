"""Denial risk model: which billed claims are likely to be denied, scored while the payer is still deciding.

Logistic regression on facts known at billing time (payer, location, procedure, how long the charge
took to post). Trained on older services, measured on the next quarter, so the score is tested the
way it would be used.
"""

from __future__ import annotations  # modern type hints

import numpy as np  # math
import pandas as pd  # frames
from sklearn.compose import ColumnTransformer  # per-column encoding
from sklearn.linear_model import LogisticRegression  # interpretable classifier
from sklearn.metrics import roc_auc_score  # ranking quality
from sklearn.pipeline import Pipeline  # encode + fit as one object
from sklearn.preprocessing import OneHotEncoder, StandardScaler  # categoricals, numerics

CATEGORICAL = ["carrier_code", "svc_cntr_code", "procedure_class", "payer_x_location", "lag_bucket"]  # at billing
NUMERIC = ["log_charge_amount"]  # known at billing, scaled
FLAGS = ["new_patient", "plan_year_start"]  # yes/no, left as 0/1 so odds ratios read directly
FEATURES = CATEGORICAL + NUMERIC + FLAGS  # everything the model sees
LAG_EDGES = [-1, 10, 20, 30, 60, 10_000]  # same buckets the billing team reports charge lag in
LAG_LABELS = ["0-10", "11-20", "21-30", "31-60", "Over 60"]  # bucket names
NEW_PATIENT_CODES = ["99202", "99203", "99204", "99205"]  # new-patient office visits: first time registering


def charge_table(ledger: pd.DataFrame, ref: dict[str, pd.DataFrame]) -> pd.DataFrame:
    charges = ledger[ledger.record_type == "Charge"].sort_values("activity_cnt")  # charge rows only
    first = charges.drop_duplicates("charge_sid")  # the original charge line
    net = charges.groupby("charge_sid").charge_amount.sum()  # 0 when voided
    decided = ledger[(ledger.record_type == "Payment") & (ledger.resp_party == "Insurance")].charge_sid  # paid
    denied = set(ref["charge_denials"]["Charge SID (Chg Lvl)"])  # denied at least once
    payers = ref["payers"].rename(columns={"Plan Code": "plan_code", "Financial Class": "financial_class",
                                           "Timely Filing Days": "filing_days"})  # plan attributes
    centers = ref["service_centers"].rename(columns={"Svc Cntr Code": "svc_cntr_code",
                                                     "Svc Cntr Class": "svc_cntr_class"})  # location type
    procs = ref["procedures"].rename(columns={"Procedure Code": "procedure_code",
                                              "Procedure Class Desc": "procedure_class"})  # code family
    t = (first.merge(payers[["plan_code", "financial_class", "filing_days"]], on="plan_code", how="left")
         .merge(centers[["svc_cntr_code", "svc_cntr_class"]], on="svc_cntr_code", how="left")
         .merge(procs[["procedure_code", "procedure_class"]], on="procedure_code", how="left"))  # one row per charge
    t["net_charge"] = t.charge_sid.map(net)  # after voids
    t["charge_lag"] = (t.post_date - t.service_date).dt.days  # days to post the charge
    t["lag_bucket"] = pd.cut(t.charge_lag, LAG_EDGES, labels=LAG_LABELS).astype(str)  # buckets: no extrapolation
    t["log_charge_amount"] = np.log1p(t.charge_amount.clip(lower=0))  # big drug lines vs small labs
    t["past_filing_limit"] = (t.charge_lag > t.filing_days).astype(int)  # already too late to bill
    t["payer_x_location"] = t.carrier_code + " x " + t.svc_cntr_class  # payer rules differ by location type
    t["new_patient"] = t.procedure_code.isin(NEW_PATIENT_CODES).astype(int)  # insurance captured for the first time
    t["plan_year_start"] = t.service_date.dt.month.isin([1, 2]).astype(int)  # patients' plans just renewed
    t["denied"] = t.charge_sid.isin(denied).astype(int)  # target
    t["decided"] = t.charge_sid.isin(set(decided)) | t.charge_sid.isin(denied)  # payer has answered
    return t[(t.financial_class != "Self-pay") & (t.net_charge > 0)].reset_index(drop=True)  # insured, not voided


def build_model() -> Pipeline:
    pre = ColumnTransformer([
        ("cat", OneHotEncoder(handle_unknown="ignore", min_frequency=20), CATEGORICAL),  # rare combos pooled
        ("num", StandardScaler(), NUMERIC),  # comparable coefficient sizes
        ("flag", "passthrough", FLAGS),  # scaling a rare 0/1 flag would blow up its score
    ])
    return Pipeline([("pre", pre), ("lr", LogisticRegression(max_iter=2000))])  # mild regularization


def evaluate(table: pd.DataFrame, cfg: dict) -> dict:
    decided = table[table.decided]  # only claims with a known outcome can teach or test
    rule = decided[decided.past_filing_limit == 1]  # posted after the payer's limit: a rule, not a model
    scored = decided[decided.past_filing_limit == 0]  # everything else is what the model ranks
    train = scored[scored.service_date <= cfg["train_end"]]  # past
    test = scored[(scored.service_date > cfg["train_end"]) & (scored.service_date <= cfg["test_end"])]  # next qtr
    model = build_model().fit(train[FEATURES], train.denied)  # fit on the past only
    test = test.assign(risk=model.predict_proba(test[FEATURES])[:, 1])  # score the future
    cut = test.risk.quantile(1 - cfg["top_share"])  # threshold for the work list
    top = test[test.risk >= cut]  # riskiest 10%
    base_rate = test.denied.mean()  # denial rate with no model
    metrics = {
        "rule_rows": int(len(rule)),  # charges caught by the filing-limit rule
        "rule_denial_rate": float(rule.denied.mean()) if len(rule) else 0.0,  # how often the rule is right
        "train_rows": int(len(train)), "test_rows": int(len(test)),  # sample sizes
        "test_auc": float(roc_auc_score(test.denied, test.risk)),  # 0.5 = coin flip
        "base_denial_rate": float(base_rate),  # everyone
        "top_share_denial_rate": float(top.denied.mean()),  # the work list
        "lift": float(top.denied.mean() / base_rate),  # how much richer the work list is
        "denials_caught_in_top_share": float(top.denied.sum() / test.denied.sum()),  # recall at the cut
        "denied_dollars_in_top_share": float(top.loc[top.denied == 1, "net_charge"].sum()),  # money at stake
    }
    return {"model": model, "metrics": metrics, "test": test}  # everything the pipeline writes


def drivers(model: Pipeline, top_n: int = 10) -> pd.DataFrame:
    names = model.named_steps["pre"].get_feature_names_out()  # encoded feature names
    coef = model.named_steps["lr"].coef_[0]  # log-odds per feature
    out = pd.DataFrame({"feature": names, "odds_ratio": np.exp(coef)})  # >1 raises denial odds
    out["feature"] = out.feature.str.replace(r"^(cat|num|flag)__", "", regex=True)  # readable names
    return out.sort_values("odds_ratio", ascending=False).head(top_n).reset_index(drop=True)  # strongest risks


def work_list(model: Pipeline, table: pd.DataFrame, cfg: dict) -> pd.DataFrame:
    open_ = table[~table.decided].copy()  # billed, no payer answer yet
    open_["risk"] = model.predict_proba(open_[FEATURES])[:, 1]  # score each
    open_["reason"] = "model score"  # why it is on the list
    late = open_.past_filing_limit == 1  # the rule wins over the score
    open_.loc[late, ["risk", "reason"]] = [1.0, "posted after filing limit"]  # write-off review, fix entry delay
    cut = open_.loc[~late, "risk"].quantile(1 - cfg["top_share"])  # same cut as tested
    cols = ["charge_sid", "practice_code", "svc_cntr_code", "carrier_code", "plan_code", "procedure_code",
            "service_date", "post_date", "net_charge", "risk", "dollars_at_risk", "reason"]  # what a biller needs
    open_["dollars_at_risk"] = open_.risk * open_.net_charge  # a $37K drug line outranks a $40 lab at the same risk
    return open_.loc[late | (open_.risk >= cut), cols].sort_values("dollars_at_risk", ascending=False)  # money first
