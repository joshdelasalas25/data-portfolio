"""Group records that are the same person, then build one golden record per person."""

from __future__ import annotations  # modern type hints

import pandas as pd  # frames

FIELDS = ["first_name", "last_name", "email", "phone", "company", "title", "seniority", "industry", "employees",
          "state", "lifecycle_stage", "profile_url"]  # fields carried onto the golden record


def _find(parent: list[int], i: int) -> int:
    while parent[i] != i:  # walk up to the root
        parent[i] = parent[parent[i]]  # path halving keeps the trees flat
        i = parent[i]  # next step
    return i  # cluster root


def cluster(records: pd.DataFrame) -> pd.Series:
    """Union-find over two match keys: same email, or same first name + last name + company.

    Matching is transitive: a LinkedIn row with no email joins the vendor row by name and company,
    and the vendor row joins the CRM row by email, so all three end up as one person.
    """
    parent = list(range(len(records)))  # every record starts as its own cluster
    name_key = records["first_name"].str.lower() + "|" + records["last_name"].str.lower() + "|" + records["company_key"]
    for key in (records["email"], name_key):  # each match rule
        for members in key.dropna().groupby(key.dropna()).groups.values():  # records sharing this key value
            root = _find(parent, members[0])  # first member's cluster
            for m in members[1:]:  # attach the rest
                parent[_find(parent, m)] = root  # union
    roots = pd.Series([_find(parent, i) for i in range(len(records))], index=records.index)  # final cluster per row
    order = roots.drop_duplicates().rank(method="first").astype(int)  # number clusters in file order
    return roots.map(order).map(lambda n: f"P{n:05d}").astype("string")  # stable person ids


def match_audit(records: pd.DataFrame) -> pd.DataFrame:
    """Per record: which person it became and why it was merged. The file a reviewer reads to trust the merge."""
    name_key = records["first_name"].str.lower() + "|" + records["last_name"].str.lower() + "|" + records["company_key"]
    size = records.groupby("person_id")["record_id"].transform("size")  # records per person
    email_shared = records.groupby(["person_id", "email"])["record_id"].transform("size").gt(1)  # same email in cluster
    name_shared = records.assign(k=name_key).groupby(["person_id", "k"])["record_id"].transform("size").gt(1)
    reason = pd.Series("only record", index=records.index, dtype="string")  # default
    reason = reason.mask(size.gt(1) & name_shared, "same name and company")  # name rule fired
    reason = reason.mask(size.gt(1) & email_shared, "same email")  # email rule fired
    reason = reason.mask(size.gt(1) & email_shared & name_shared, "same email, name and company")  # both
    reason = reason.mask(size.gt(1) & ~email_shared & ~name_shared, "linked through another record")  # transitive
    cols = ["person_id", "source", "record_id", "first_name", "last_name", "email", "company"]  # what a reviewer needs
    return records[cols].assign(records_in_person=size, merged_because=reason).sort_values(["person_id", "source"])


def golden_records(records: pd.DataFrame) -> pd.DataFrame:
    """One row per person. Each field comes from the highest-priority source that has it."""
    ranked = records.sort_values(["person_id", "priority"])  # best source first inside each person
    golden = ranked.groupby("person_id")[FIELDS].first()  # first() skips NA, so gaps fill from lower sources
    golden["sources"] = ranked.groupby("person_id")["source"].agg(lambda s: ", ".join(sorted(set(s))))  # provenance
    golden["records"] = ranked.groupby("person_id").size()  # how many rows collapsed into this person
    golden["distinct_emails"] = ranked.groupby("person_id")["email"].nunique()  # >1 means an over-merge
    return golden.reset_index()  # person_id as a column
