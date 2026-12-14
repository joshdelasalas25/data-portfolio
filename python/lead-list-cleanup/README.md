# Lead list cleanup and response analysis in Python

A pandas pipeline that merges four overlapping B2B lead lists into one contact list, removes everyone who must not be emailed, and then measures which script, titles, company sizes and lists got replies.

I did lead list cleanup and outreach analysis for a B2B client. This version runs on synthetic data with the same problems.

![Rows to people](images/01_rows_to_people.png)

## The problem

A B2B services company built its outreach list from four sources: its CRM, trade show badge scans, a purchased vendor list and a LinkedIn export. Each had its own columns and its own mess:

- The same person appeared on several lists, written differently each time: names in upper case or with double spaces, emails in mixed case, phones in six formats, companies with and without "Inc" or "LLC".
- Some rows had no email, a broken email, a test address or a placeholder name.
- Existing customers, unsubscribes and past bounces were mixed in with new leads.

Before the campaign, the list had to be one row per person, with nobody on it who shouldn't be emailed. After the campaign, the team wanted to know which opening script worked and which lists were worth paying for.

## The pipeline

Run with one command from `src/lead_cleanup/`:

1. Reads each list as text and maps its columns to one schema. The mapping lives in YAML, so a new source is a new config block.
2. Normalizes every field: names split and title-cased, emails lowercased and checked, phones converted to one international format, company names compared without case, punctuation, "LLC" or "Inc".
3. Rejects junk rows (test domains, placeholder names, no company and no email) to a file with the reason.
4. Groups records that are the same person: same email, or same first name, last name and company. Matching is transitive, so a LinkedIn row with no email still joins the right person.
5. Builds one record per person, taking each field from the most trusted source that has it. A merge audit file says why each record was merged.
6. Applies the suppression list and removes existing customers.
7. Joins the campaign results back to the master list and calculates response rates with 95% ranges.
8. Runs 8 checks. If a blocking check fails, nothing is written and the last good send list stays in place.

The [analysis notebook](notebooks/analysis.ipynb) answers four questions about the lists and the campaign.

## Findings

**7,709 list rows are 5,200 people.** 1,938 people (37%) are on two to four lists. Emailing every row would have reached them 2,371 extra times.

**489 people must not be emailed:** 251 existing customers, 148 unsubscribes and 90 past bounces. Another 354 have no usable email, which leaves a send list of 4,357.

**The problem-first script won.**

![Script response](images/02_script_response.png)

| Script | Positive replies |
|---|---:|
| B, problem first | 19.9% |
| C, case study | 13.5% |
| A, credentials first | 10.0% |

Both gaps are far too large to be chance (p below 0.0001). Script B also booked 189 meetings to script A's 76.

**Directors answer most.** Directors 19.6%, managers and VPs 15.9%, C-level 9.6%, individual contributors 7.8%. Managers, directors and VPs at 51 to 200 employee companies reply at 21.6% (827 contacted). Companies over 1,000 employees reply at 7.8%.

![Title by company size](images/03_title_by_size.png)

**Trade show contacts respond best and the purchased list worst.**

| List | Positive replies |
|---|---:|
| Trade show | 22.4% |
| CRM | 19.8% |
| LinkedIn | 17.6% |
| Purchased vendor list | 13.9% |

The vendor list is the biggest (3,732 contacted) and had every data problem: 127 exact duplicate rows, 11 test or placeholder rows and 156 invalid emails.

![Response by list](images/04_list_response.png)

## Checking the numbers

![Validation checks](images/08_validation_checks.png)

`emails_unique` and `no_over_merge` check the merge from both sides: one email never sits on two people, and one person never carries two emails. `suppression_respected` and `outreach_not_suppressed` make sure nobody on the do-not-contact list reaches the send list or the campaign. The warning check flags a run where more than 10% of people have no usable email, which points to a bad export.

One test adds a contacted person to the unsubscribe list and confirms the run fails on `outreach_not_suppressed` and publishes nothing.

## The Python

One person, four lists, four spellings:

![One person on four lists](images/05a_one_person_four_lists.png)

Matching is a union-find over two keys. Records that share an email, or a name and company, end up in the same cluster:

```python
for key in (records["email"], name_key):  # each match rule
    for members in key.dropna().groupby(key.dropna()).groups.values():  # records sharing this key value
        root = _find(parent, members[0])  # first member's cluster
        for m in members[1:]:  # attach the rest
            parent[_find(parent, m)] = root  # union
```

The merged record takes each field from the most trusted source. `first()` skips blanks, so a gap in the CRM fills from the next list down:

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
| **Output** | Master contact list, send list, outreach results and response rates (Parquet and CSV), a merge audit and a reject file |
| **Tests** | 10, including end-to-end runs against a planted answer key |

- pandas: per-source column mapping, regex normalization, groupby survivorship, validated merges
- Entity resolution: union-find clustering with transitive matches, plus an audit file
- Statistics: Wilson 95% ranges and a two-proportion z-test written from first principles
- YAML config with environment-variable overrides
- Logging, exit codes and a JSON run report for scheduled runs
- pytest unit tests for each cleaning rule plus end-to-end tests against a planted answer key
- Packaging with `pyproject.toml` and `uv`, ruff, CI on GitHub Actions

## Run it

Needs Python 3.11+ and [uv](https://docs.astral.sh/uv/).

```bash
git clone <this repo>
cd data-portfolio/python/lead-list-cleanup
uv sync --extra analysis
uv run lead-cleanup             # clean, merge, suppress, analyze, validate, write data/clean/
uv run pytest                   # 10 tests
```

To make a fresh synthetic dataset: `uv run python scripts/generate_data.py data/raw --seed 5`.

To run on real exports, copy `config/settings.yaml` to `config/settings.prod.yaml`, point the paths and column maps at the real files, and run with `PIPELINE_CONFIG=config/settings.prod.yaml uv run lead-cleanup`.

## Files

```
lead-list-cleanup/
├── data/raw/                   # four lead lists, suppression list, outreach log
├── config/settings.yaml        # paths, column maps and priority, junk values, thresholds
├── src/lead_cleanup/
│   ├── cleaning.py             # normalization rules (names, emails, phones, companies, titles)
│   ├── sources.py              # loads any source through its column map
│   ├── dedupe.py               # clustering, merge audit, merged records
│   ├── response.py             # outreach join, response rates, confidence ranges
│   ├── validate.py             # checks that block a bad run
│   ├── pipeline.py             # load -> merge -> suppress -> analyze -> validate -> write
│   └── cli.py                  # command line entry point
├── notebooks/analysis.ipynb
├── tests/
└── images/
```

## About the data

Names, companies and emails are invented. The lists follow the structure of the real ones and carry the same problems.
