#!/usr/bin/env bash
# Build one SQL project in the local SQL Server container.
#   docker compose up -d --wait
#   ./run.sh billing-reconciliation
set -euo pipefail

project="${1:?usage: ./run.sh <project-folder>}"
cd "$(dirname "$0")"
test -f "$project/run_all.sql" || { echo "no run_all.sql in $project" >&2; exit 1; }

# -b stops at the first error (a failed data check raises one), -I turns on quoted identifiers,
# -C trusts the container's self-signed certificate. :r paths in run_all.sql resolve from the project folder.
docker compose exec -T -w "/work/$project" mssql /opt/mssql-tools18/bin/sqlcmd \
    -S localhost -U sa -P "${MSSQL_SA_PASSWORD:-Local_Dev_Only_2025}" -C -b -I \
    -v data_dir="/work/$project/data" \
    -i run_all.sql
