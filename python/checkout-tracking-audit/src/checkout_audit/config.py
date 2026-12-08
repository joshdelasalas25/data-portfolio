"""Settings: one YAML file per environment, with env-var overrides for paths."""

from __future__ import annotations  # modern type hints on 3.11

import os  # env-var overrides
from dataclasses import dataclass, field  # immutable settings object
from pathlib import Path  # paths stay Path objects end to end
from typing import Any  # loose typing for the threshold block

import yaml  # config format

PROJECT_ROOT = Path(__file__).resolve().parents[2]  # src/checkout_audit/config.py -> repo root
DEFAULT_CONFIG = PROJECT_ROOT / "config" / "settings.yaml"  # used when PIPELINE_CONFIG is unset

# Env vars beat the YAML so a scheduler or CI job can redirect I/O without editing files.
_PATH_ENV_VARS = {
    "raw_dir": "PIPELINE_RAW_DIR",  # source exports
    "output_dir": "PIPELINE_OUTPUT_DIR",  # reconciliation tables, read by Power BI
    "quarantine_dir": "PIPELINE_QUARANTINE_DIR",  # rejects, removed duplicates, run report
}


@dataclass(frozen=True)  # settings never change mid-run
class Settings:
    raw_dir: Path  # where exports land
    output_dir: Path  # where reconciliation tables go
    quarantine_dir: Path  # where rejected and removed rows go
    dedupe_seconds: int = 60  # double-fire window for checkout events
    click_window_days: int = 7  # Ads Manager click attribution window
    thresholds: dict[str, Any] = field(default_factory=dict)  # validation limits

    def ensure_dirs(self) -> None:
        for path in (self.output_dir, self.quarantine_dir):  # output folders only; inputs must exist
            path.mkdir(parents=True, exist_ok=True)  # idempotent


def _resolve(value: str | os.PathLike[str]) -> Path:
    path = Path(value)  # accept str or Path
    return path if path.is_absolute() else PROJECT_ROOT / path  # relative paths anchor to the repo


def load_settings(config_path: str | os.PathLike[str] | None = None) -> Settings:
    path = Path(config_path or os.getenv("PIPELINE_CONFIG", DEFAULT_CONFIG))  # explicit > env > default
    cfg = yaml.safe_load(path.read_text())  # safe_load: plain data only
    paths = cfg["paths"]  # required block; KeyError is the right failure if missing
    audit = cfg.get("audit", {})  # optional block; defaults below
    resolved = {key: _resolve(os.getenv(env, paths[key])) for key, env in _PATH_ENV_VARS.items()}
    return Settings(
        **resolved,  # the three overridable paths
        dedupe_seconds=int(audit.get("dedupe_seconds", 60)),  # double-fire window
        click_window_days=int(audit.get("click_window_days", 7)),  # attribution window
        thresholds=cfg.get("thresholds", {}),  # validation limits
    )
