"""Settings: one YAML file per environment, with env-var overrides for paths."""

from __future__ import annotations  # modern type hints on 3.11

import os  # env-var overrides
from dataclasses import dataclass, field  # immutable settings object
from pathlib import Path  # paths stay Path objects end to end
from typing import Any  # loose typing for nested blocks

import yaml  # config format

PROJECT_ROOT = Path(__file__).resolve().parents[2]  # src/rcm_forecast/config.py -> project root
DEFAULT_CONFIG = PROJECT_ROOT / "config" / "settings.yaml"  # used when PIPELINE_CONFIG is unset


@dataclass(frozen=True)  # settings never change mid-run
class Settings:
    raw_dir: Path  # where the pulls land
    output_dir: Path  # where results go
    as_of_date: str  # last day of data
    base_extract_date: str  # pull date of the base file
    key_columns: list[str]  # transaction identity
    legacy_key_columns: list[str]  # the old script's key, kept to measure what it double-counted
    date_formats: list[str] = field(default_factory=list)  # formats tried in order
    forecast: dict[str, Any] = field(default_factory=dict)  # forecast parameters
    risk: dict[str, Any] = field(default_factory=dict)  # risk model parameters
    thresholds: dict[str, Any] = field(default_factory=dict)  # validation limits

    @property
    def quarantine_dir(self) -> Path:
        return self.output_dir / "quarantine"  # rejected rows live next to the outputs


def _resolve(value: str) -> Path:
    path = Path(value)  # accept str
    return path if path.is_absolute() else PROJECT_ROOT / path  # relative paths anchor to the project


def load_settings(config_path: str | None = None) -> Settings:
    path = Path(config_path or os.getenv("PIPELINE_CONFIG") or DEFAULT_CONFIG)  # explicit > env > default
    raw = yaml.safe_load(path.read_text())  # plain dict
    paths = raw.pop("paths")  # handled separately for overrides
    return Settings(
        raw_dir=_resolve(os.getenv("PIPELINE_RAW_DIR", paths["raw_dir"])),  # env var wins
        output_dir=_resolve(os.getenv("PIPELINE_OUTPUT_DIR", paths["output_dir"])),  # env var wins
        **raw,  # everything else straight from YAML
    )
