"""Shared fixtures: a fresh synthetic dataset in a temp folder, plus settings pointed at it."""

from __future__ import annotations  # modern type hints

import dataclasses  # copy settings with new paths
import importlib.util  # load the generator script without making it a package
from pathlib import Path  # paths

import pytest  # fixtures

from lead_cleanup.config import PROJECT_ROOT, load_settings  # real settings as the base

_spec = importlib.util.spec_from_file_location("generate_data", PROJECT_ROOT / "scripts" / "generate_data.py")
generate_data = importlib.util.module_from_spec(_spec)  # module object
_spec.loader.exec_module(generate_data)  # run the script's top level (defines functions only)


@pytest.fixture(scope="session")
def dataset(tmp_path_factory: pytest.TempPathFactory):
    raw = tmp_path_factory.mktemp("raw")  # one generated dataset shared by every test (under a second)
    key = generate_data.generate(raw, seed=9, n_people=1500)  # smaller and a different seed from the sample data
    return raw, key  # files plus the planted truth


@pytest.fixture()
def workspace(dataset, tmp_path: Path):
    raw, key = dataset  # shared, read-only inputs
    settings = dataclasses.replace(  # same rules as production, fresh output folders per test
        load_settings(),
        raw_dir=raw,
        clean_dir=tmp_path / "clean",
        quarantine_dir=tmp_path / "quarantine",
    )
    return settings, key  # tests get both the config and the planted truth
