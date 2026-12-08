"""Settings: one YAML file per environment, with env-var overrides for paths."""

from __future__ import annotations  # modern type hints on 3.11

import os  # env-var overrides
from dataclasses import dataclass, field  # immutable settings object
from pathlib import Path  # paths stay Path objects end to end
from typing import Any  # loose typing for the threshold block

import yaml  # config format

PROJECT_ROOT = Path(__file__).resolve().parents[2]  # src/billing_cleanup/config.py -> repo root
DEFAULT_CONFIG = PROJECT_ROOT / "config" / "settings.yaml"  # used when PIPELINE_CONFIG is unset

# Env vars beat the YAML so a scheduler or CI job can redirect I/O without editing files.
_PATH_ENV_VARS = {
    "raw_dir": "PIPELINE_RAW_DIR",  # source extracts
    "clean_dir": "PIPELINE_CLEAN_DIR",  # typed output, read by Power BI
    "quarantine_dir": "PIPELINE_QUARANTINE_DIR",  # rejected rows with reasons
    "reference_dir": "PIPELINE_REFERENCE_DIR",  # hand-maintained mapping tables
}


@dataclass(frozen=True)  # settings never change mid-run
class Settings:
    raw_dir: Path  # where extracts land
    clean_dir: Path  # where clean tables go
    quarantine_dir: Path  # where rejected rows go
    reference_dir: Path  # payer alias table lives here
    date_formats: list[str] = field(default_factory=list)  # every format seen in the exports
    thresholds: dict[str, Any] = field(default_factory=dict)  # validation limits

    def ensure_dirs(self) -> None:
        for path in (self.clean_dir, self.quarantine_dir):  # output folders only; inputs must exist
            path.mkdir(parents=True, exist_ok=True)  # idempotent


def _resolve(value: str | os.PathLike[str]) -> Path:
    path = Path(value)  # accept str or Path
    return path if path.is_absolute() else PROJECT_ROOT / path  # relative paths anchor to the repo


def load_settings(config_path: str | os.PathLike[str] | None = None) -> Settings:
    path = Path(config_path or os.getenv("PIPELINE_CONFIG", DEFAULT_CONFIG))  # explicit > env > default
    cfg = yaml.safe_load(path.read_text())  # safe_load: plain data only
    paths = cfg["paths"]  # required block; KeyError is the right failure if missing
    resolved = {key: _resolve(os.getenv(env, paths[key])) for key, env in _PATH_ENV_VARS.items()}
    return Settings(
        **resolved,  # the four overridable paths
        date_formats=cfg.get("date_formats", ["%Y-%m-%d"]),  # ISO only if not configured
        thresholds=cfg.get("thresholds", {}),  # validation limits
    )
