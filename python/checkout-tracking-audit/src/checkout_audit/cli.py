"""Command line entry point: `checkout-audit`. Exits 1 on any failure so schedulers notice."""

from __future__ import annotations  # modern type hints

import argparse  # CLI parsing
import logging  # configured once, here
import os  # LOG_LEVEL env var
import sys  # exit codes

from checkout_audit.config import load_settings  # settings loader
from checkout_audit.pipeline import run  # the pipeline


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="checkout-audit", description=__doc__)  # help from docstring
    parser.add_argument("--config", help="settings YAML (default: config/settings.yaml)")  # per-environment file
    args = parser.parse_args(argv)  # argv=None reads sys.argv

    logging.basicConfig(  # one line per event, easy to grep in scheduler logs
        level=os.getenv("LOG_LEVEL", "INFO"),  # DEBUG when troubleshooting
        format="%(asctime)s %(levelname)-7s %(name)s  %(message)s",  # time, level, source, message
    )
    try:
        run(load_settings(args.config))  # do the work
    except Exception:  # anything: log the traceback, return non-zero
        logging.getLogger("checkout_audit").exception("run failed")  # full stack in the log
        return 1  # failure exit code
    return 0  # success


if __name__ == "__main__":  # `python -m checkout_audit.cli`
    sys.exit(main())  # propagate exit code
