# Lead list cleanup and response analysis in Python

A pandas pipeline that turns four overlapping B2B lead lists into one clean contact list, removes everyone who must not be emailed, and then measures which script, titles, company sizes and lists produced replies.

Based on lead list cleanup and outreach analysis I did for a B2B client, rebuilt here on synthetic data.

![Rows to people](images/01_rows_to_people.png)

## The problem

A B2B services company built its outreach list from four places: its CRM, badge scans from a trade show, a purchased vendor list and a LinkedIn export. Each one had its own columns and its own mess:

- The same person showed up on several lists, written differently each time: names in upper case or with double spaces, emails in mixed case, phones in six formats, the company with and without "Inc" or "LLC".
- Some rows had no email, a broken email, a test address or a placeholder name.
- Existing customers, unsubscribes and past bounces were mixed in with new leads.

Before the campaign, the list needed to be one row per real person, with nobody on it who shouldn't be emailed. After the campaign, the team wanted to know which opening script worked and which lists were worth paying for.

## The pipeline

**A cleanup pipeline** (`src/lead_cleanup/`), run with one command:

1. Reads each list as text and maps its columns to one standard schema. The mapping lives in YAML, so adding a source means adding a config block.
2. Normalizes every field: names split and title-cased, emails lowercased and checked, phones converted to one international format, company names compared without case, punctuation or "LLC" and "Inc".
3. Rejects junk rows (test domains, placeholder names, no company and no email) into a file with the reason.
4. Groups records that are the same person: same email, or same first name, last name and company. Matching is transitive, so a LinkedIn row with no email still joins the right person.
5. Builds one golden record per person, taking each field from the most trusted source that has it. A merge audit file says why every record was merged.
6. Applies the suppression list and removes existing customers.
7. Joins the campaign results back to the master list and calculates response rates with 95% ranges.
8. Runs 8 checks. If a blocking check fails, nothing is written and the last good send list stays in place.

**An analysis notebook** ([`notebooks/analysis.ipynb`](notebooks/analysis.ipynb)) that answers four questions about the lists and the campaign.

## Findings

- **7,709 list rows are 5,200 people.** 1,938 people (37%) sit on two to four lists. Emailing every row would have reached them 2,371 extra times.
- **489 people must not be emailed:** 251 existing customers, 148 unsubscribes and 90 past bounces. With 354 people who have no usable email, the send list is 4,357.
- **Script B (problem first) won clearly.** 19.9% positive replies, against 10.0% for script A (credentials first) and 13.5% for script C (case study). Both gaps are far too large to be chance (p below 0.0001). B also booked 189 meetings to A's 76.
- **Directors answer most, C-level and individual contributors least.** Directors 19.6%, Managers and VPs 15.9%, C-level 9.6%, individual contributors 7.8%. Managers, Directors and VPs at 51 to 200 employee companies reply at 21.6% (827 contacted); companies over 1,000 employees reply at 7.8%.
- **Trade show contacts respond best and the purchased list worst.** Trade show 22.4%, CRM 19.8%, LinkedIn 17.6%, purchased vendor list 13.9%. The vendor list is the biggest (3,732 contacted) and carries every data problem found: 127 exact duplicate rows, 11 test or placeholder rows and 156 invalid emails.

![Script response](images/02_script_response.png)

![Title by company size](images/03_title_by_size.png)

![Response by list](images/04_list_response.png)

## Checking the numbers

![Validation checks](images/08_validation_checks.png)

`emails_unique` and `no_over_merge` check the merge from both sides: one email must never sit on two people (under-merge), and one person must never carry two emails (over-merge). `suppression_respected` and `outreach_not_suppressed` make sure nobody on the do-not-contact list reaches the send list or the campaign. The `warn` check flags a run where more than 10% of people have no usable email, which points to a bad export.

One test adds a contacted person to the unsubscribe list and checks that the run fails on `outreach_not_suppressed` and publishes nothing.

## The Python

One person, four lists, four spellings:

![One person on four lists](images/05a_one_person_four_lists.png)

The matching is a union-find over two keys. Any two records that share an email, or share a name and company, end up in the same cluster:

```python
for key in (records["email"], name_key):  # each match rule
    for members in key.dropna().groupby(key.dropna()).groups.values():  # records sharing this key value
        root = _find(parent, members[0])  # first member's cluster
        for m in members[1:]:  # attach the rest
            parent[_find(parent, m)] = root  # union
```

The golden record takes each field from the most trusted source. `first()` skips blanks, so a gap in the CRM fills from the next list down:

```python
ranked = records.sort_values(["person_id", "priority"])  # best source first inside each person
golden = ranked.groupby("person_id")[FIELDS].first()  # first() skips NA, so gaps fill from lower sources
```

![Golden record](images/05b_golden_record.png)

What cleanup did to each list, and what it rejected:

![Source stats](images/06_source_stats.png)

![Rejects](images/07_rejects.png)

## Tools

| | |
|---|---|
| **Built with** | Python, pandas, matplotlib, pytest |
| **Data** | 7,709 lead rows from 4 sources, a suppression list, 4,357 outreach results, synthetic |
| **Output** | master contact list, send list, outreach results and response rates (Parquet and CSV), plus a merge audit and a reject file |
| **Tests** | 10, including end-to-end runs against a planted answer key |

- pandas: per-source column mapping, string normalization with regex, groupby survivorship, validated merges
- Entity resolution: union-find clustering with transitive matches, plus an audit file a reviewer can check
- Statistics a stakeholder can use: Wilson 95% ranges and a two-proportion z-test written from first principles
- Configuration in YAML with environment-variable overrides, so the same code runs locally, in CI or on a server
- Logging, exit codes and a JSON run report for scheduled runs
- pytest: unit tests for each cleaning rule plus end-to-end tests that compare results to a planted answer key
- Packaging with `pyproject.toml` and `uv`, linting with ruff, CI with GitHub Actions

## Run it

Needs Python 3.11+ and [uv](https://docs.astral.sh/uv/).

```bash
git clone <this repo>
cd lead-list-cleanup
uv sync --extra analysis
uv run lead-cleanup             # clean, merge, suppress, analyze, validate, write data/clean/
uv run pytest                   # 10 tests
```

Open `notebooks/analysis.ipynb` to rerun the analysis. To make a fresh synthetic dataset: `uv run python scripts/generate_data.py data/raw --seed 5`.

To run on real exports, copy `config/settings.yaml` to `config/settings.prod.yaml`, point the paths and column maps at the real files and run with `PIPELINE_CONFIG=config/settings.prod.yaml uv run lead-cleanup`.

## Files

```
data/raw/                   four lead lists, suppression list, outreach log (synthetic, committed)
config/settings.yaml        paths, per-source column maps and priority, junk values, thresholds
src/lead_cleanup/
  cleaning.py               reusable normalization rules (names, emails, phones, companies, titles)
  sources.py                loads any source through its column map
  dedupe.py                 clustering, merge audit, golden records
  response.py               outreach join, response rates, confidence ranges
  validate.py               checks that block a bad run
  pipeline.py               load -> merge -> suppress -> analyze -> validate -> write
  cli.py                    command line entry point
notebooks/analysis.ipynb    who is on the lists, and who answered
tests/                      unit and end-to-end tests
images/                     charts and tables from a real run
```

## About the data

This project rebuilds lead list cleanup and outreach analysis I did for a B2B client. That data can't be shared, so this version runs on synthetic data with the same structure and the same problems. All names, companies and emails are made up.
