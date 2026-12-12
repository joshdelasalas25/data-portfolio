"""Shared fixtures: one full run on the sample data, reused by every test."""

from __future__ import annotations  # modern type hints

import json  # answer key
from dataclasses import replace  # copy settings with a temp output dir
from pathlib import Path  # paths

import pytest  # fixtures

from rcm_forecast.config import load_settings  # settings loader
from rcm_forecast.pipeline import run  # the pipeline

HERE = Path(__file__).parent  # tests/


@pytest.fixture(scope="session")
def key() -> dict:
    return json.loads((HERE / "answer_key.json").read_text())  # planted truths from the data generator


@pytest.fixture(scope="session")
def settings(tmp_path_factory):
    out = tmp_path_factory.mktemp("output")  # never touch the real output folder
    return replace(load_settings(), output_dir=out)  # sample data in, temp folder out


@pytest.fixture(scope="session")
def report(settings) -> dict:
    return run(settings)  # one full run shared by the tests
