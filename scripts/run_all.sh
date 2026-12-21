#!/usr/bin/env bash
# Build and run the headless regression suite against a real SQLite database.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
mkdir -p build/tests

"$ROOT/scripts/make_sample_db.sh"

for test_name in db_test recent_test sql_text_test sql_highlight_test sql_highlight_perf_test streaming_test import_export_test import_export_gui_test schema_ui_test app_integration_test sql_script_test long_text_ui_test hybrid_browse_test large_table_test polish_ui_test window_lifecycle_test render_hidpi_test render_test menu_hover_test; do
  echo "==> $test_name"
  nim c -d:release --noNimblePath -o:"build/tests/$test_name" "tests/$test_name.nim"
  "build/tests/$test_name"
done

echo
echo "All tests passed."
echo "HiDPI screenshots: /tmp/tabora_hidpi_browse.png, /tmp/tabora_hidpi_small.png, /tmp/tabora_hidpi_sql.png"
