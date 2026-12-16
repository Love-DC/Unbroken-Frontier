#!/usr/bin/env bash
# Run from the source root after importing the project; no player profile is used.
set -euo pipefail
home=$(mktemp -d)
trap 'rm -rf -- "$home"' EXIT
mkdir -p "${1:?pass an output directory}"
export HOME="$home" XDG_DATA_HOME="$home/.local/share"
bin="${GODOT_BIN:-godot}"
timeout 5m "$bin" --headless --path godot --script res://scripts/world/test_save_roundtrip.gd 2>&1 | tee "$1/save.log"
grep -Eq '^\[SAVE_RESULT\] backend=[^[:space:]]+ ok=true checks=' "$1/save.log"
timeout 5m "$bin" --headless --path godot --script res://scripts/world/test_health_state.gd 2>&1 | tee "$1/health.log"
grep -Eq '^\[HEALTH_STATE_RESULT\] total=[1-9][0-9]* failed=0 ok=true' "$1/health.log"
