#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
uv run --locked --project "$repo_dir/mpvacious" python -m pytest "$repo_dir/mpvacious/history_server/tests" "$@"
for test_file in "$repo_dir"/mpvacious/history/tests/test_*.lua "$repo_dir"/mpvacious/anki/tests/test_*.lua; do
    MPVACIOUS_ROOT="$repo_dir/mpvacious" mpv --no-config --idle=yes --vo=null --ao=null \
        --load-scripts=no --script="$test_file"
done
