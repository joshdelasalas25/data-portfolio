"""Settings: one YAML file per environment, with env-var overrides for paths."""

from __future__ import annotations  # modern type hints on 3.11

import os  # env-var overrides
from dataclasses import dataclass, field  # immutable settings object
from pathlib import Path  # paths stay Path objects end to end
from typing import Any  # loose typing for nested YAML blocks

import yaml  # config format

PROJECT_ROOT = Path(__file__).resolve().parents[2]  # src/lead_cleanup/config.py -> repo root
DEFAULT_CONFIG = PROJECT_ROOT / "config" / "settings.yaml"  # used when PIPELINE_CONFIG is unset

# Env vars beat the YAML so a scheduler or CI job can redirect I/O without editing files.
_PATH_ENV_VARS = {
    "raw_dir": "PIPELINE_RAW_DIR",  # list exports
    "clean_dir": "PIPELINE_CLEAN_DIR",  # master list and analysis tables
    "quarantine_dir": "PIPELINE_QUARANTINE_DIR",  # rejects, merge audit, run report
}


@dataclass(frozen=True)  # settings never change mid-run
class Settings:
    raw_dir: Path  # where exports land
    clean_dir: Path  # where clean tables go
    quarantine_dir: Path  # where rejected rows and audits go
    sources: dict[str, dict[str, Any]] = field(default_factory=dict)  # per-source file, priority, column map
    suppression_file: str = "suppression.csv"  # do-not-contact list
    outreach_file: str = "outreach_log.csv"  # campaign results
    junk_email_domains: list[str] = field(default_factory=list)  # test domains
    junk_names: list[str] = field(default_factory=list)  # placeholder names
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
        **resolved,  # the three overridable paths
        sources=cfg["sources"],  # required: nothing to do without sources
        suppression_file=cfg.get("suppression_file", "suppression.csv"),  # do-not-contact list
        outreach_file=cfg.get("outreach_file", "outreach_log.csv"),  # campaign results
        junk_email_domains=[d.lower() for d in cfg.get("junk_email_domains", [])],  # compare lowercase
        junk_names=[n.lower() for n in cfg.get("junk_names", [])],  # compare lowercase
        thresholds=cfg.get("thresholds", {}),  # validation limits
    )
