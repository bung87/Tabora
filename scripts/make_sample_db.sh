#!/usr/bin/env bash
# Recreate the demo SQLite database used by the tests and screenshots.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DB="$ROOT/examples/shop.db"

if ! command -v sqlite3 >/dev/null 2>&1; then
  echo "error: the sqlite3 CLI is required to create the sample database." >&2
  exit 1
fi

rm -f "$DB"
sqlite3 "$DB" < "$ROOT/examples/sample.sql"
echo "Created $DB"
