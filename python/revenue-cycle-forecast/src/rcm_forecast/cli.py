"""Command line entry point: `rcm-forecast`. Exits 1 on any failure so schedulers notice."""

from __future__ import annotations  # modern type hints

import argparse  # CLI parsing
import logging  # configured once, here
import os  # LOG_LEVEL env var
import sys  # exit codes

from rcm_forecast.config import load_settings  # settings loader
from rcm_forecast.pipeline import run  # the pipeline


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="rcm-forecast", description=__doc__)  # help from docstring
    parser.add_argument("--config", help="settings YAML (default: config/settings.yaml)")  # per-environment file
    args = parser.parse_args(argv)  # argv=None reads sys.argv
    logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"),  # DEBUG when troubleshooting
                        format="%(asctime)s %(levelname)-7s %(name)s  %(message)s")  # one line per event
    try:
        run(load_settings(args.config))  # do the work
    except Exception:  # log the traceback, return non-zero
        logging.getLogger("rcm_forecast").exception("run failed")  # full stack in the log
        return 1  # failure exit code
    return 0  # success


if __name__ == "__main__":  # `python -m rcm_forecast.cli`
    sys.exit(main())  # propagate exit code
