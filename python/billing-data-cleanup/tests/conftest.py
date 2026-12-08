"""Shared fixtures: a small synthetic dataset in a temp folder, plus settings pointed at it."""

from __future__ import annotations  # modern type hints

import dataclasses  # copy settings with new paths
import importlib.util  # load the generator script without making it a package
from pathlib import Path  # paths

import pytest  # fixtures

from billing_cleanup.config import PROJECT_ROOT, load_settings  # real settings as the base

_spec = importlib.util.spec_from_file_location("generate_data", PROJECT_ROOT / "scripts" / "generate_data.py")
generate_data = importlib.util.module_from_spec(_spec)  # module object
_spec.loader.exec_module(generate_data)  # run the script's top level (defines functions only)


@pytest.fixture()
def workspace(tmp_path: Path):
    raw = tmp_path / "raw"  # isolated landing zone per test
    key = generate_data.generate(raw, seed=7, n=1200, as_of="2026-01-31", messy=0.2, tolerance=0.5)  # small, messy
    settings = dataclasses.replace(  # same rules as production, different folders
        load_settings(),
        raw_dir=raw,
        clean_dir=tmp_path / "clean",
        quarantine_dir=tmp_path / "quarantine",
    )
    return settings, key  # tests get both the config and the planted truth
