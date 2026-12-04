#!/usr/bin/env bash
# Issue #34-A evidence sweep. Verdict is the child process exit code of every
# stage, plus an assertion-count guard (a suite with zero checks must not pass).
#
# Godot has no --user-data-dir: APPDATA is redirected for the whole script so
# no test can touch the player's real save slots.
#
# Usage:
#   BIN="D:/工具/Godot_v4.7.2-stable_win64_console.exe" \
#   PROJ="E:/UF-issue34A/godot" OUT=".../issue34a" APPDATA=".../tmp/appdata" \
#     bash run_issue34a.sh
set -u

# Resolve our own directory BEFORE cd'ing into the project, so every later path
# stays valid no matter whether the caller used a relative or absolute $0.
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"

BIN="${BIN:-D:/工具/Godot_v4.7.2-stable_win64_console.exe}"
PROJ="${PROJ:-E:/UF-issue34A/godot}"
OUT="${OUT:-$SELF_DIR/sweep}"
HEAD_VALUE="${HEAD_VALUE:-local}"
SCENE="res://scenes/dev/tree_loop_test.tscn"
mkdir -p "$OUT/shots"
cd "$PROJ" || exit 1

NAMES=()
CODES=()
CHECKS=()
FAILED=0
TOTAL=0

echo "APPDATA=${APPDATA:-<unset>}"
echo "PROJ=$PROJ"
echo "OUT=$OUT"
echo "HEAD=$HEAD_VALUE"
echo "engine=$("$BIN" --version 2>&1 | head -1)"

record() { # record <name> <code> <assertion-count>
	NAMES+=("$1")
	CODES+=("$2")
	CHECKS+=("$3")
	TOTAL=$((TOTAL + 1))
	if [ "$2" -ne 0 ] || [ "$3" -le 0 ]; then
		FAILED=$((FAILED + 1))
	fi
}

_count_marker() { # _count_marker <log> <regex>
	grep -E "$2" "$1" 2>/dev/null | tail -1
}

run_tree() { # run_tree <name> <slot-args...>
	local name="$1"
	shift
	local code
	"$BIN" --headless --path . --quit-after 3600 "$SCENE" -- \
		"$@" --uf-tree-mode="$name" --uf-head="$HEAD_VALUE" \
		> "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	code=$?
	printf '\nexit=%s\n' "$code" >> "$OUT/$name.stdout.log"
	printf '%s\n' "$code" > "$OUT/$name.exit"
	local marker
	marker="$(_count_marker "$OUT/$name.stdout.log" '\[ISSUE34A_RESULT\]')"
	local passed
	passed="$(printf '%s' "$marker" | sed -n 's/.*passed=\([0-9][0-9]*\).*/\1/p')"
	passed="${passed:-0}"
	if [ "$passed" -le 0 ]; then
		code=3
	fi
	record "$name" "$code" "$passed"
}

# 1-3: pure rules, real colonist dispatch, real save write.
run_tree unit
run_tree integration
run_tree persist_write

# 4: real WorldSave v4 legacy tree migration (runtime corruption + terrain edit).
run_tree migration

# 5: strict tree-schema negative cases with no partial world replacement.
run_tree schema

# 6: a NEW Godot process reads the slot written above. --uf-save-slot is a user
# argument and therefore must be after `--`.
"$BIN" --headless --path . --quit-after 3600 "$SCENE" -- \
	--uf-save-slot=issue34a --uf-autoload-save \
	--uf-tree-mode=persist_read --uf-head="$HEAD_VALUE" \
	> "$OUT/persist_read.stdout.log" 2> "$OUT/persist_read.stderr.log"
code=$?
printf '\nexit=%s\n' "$code" >> "$OUT/persist_read.stdout.log"
printf '%s\n' "$code" > "$OUT/persist_read.exit"
marker="$(_count_marker "$OUT/persist_read.stdout.log" '\[ISSUE34A_RESULT\]')"
passed="$(printf '%s' "$marker" | sed -n 's/.*passed=\([0-9][0-9]*\).*/\1/p')"
passed="${passed:-0}"
[ "$passed" -le 0 ] && code=3
record persist_read "$code" "$passed"

# 7: real window screenshots.
("$BIN" --path . --quit-after 3600 "$SCENE" -- \
	--uf-tree-mode=shot --uf-head="$HEAD_VALUE" \
	--uf-tree-shot-prefix="$OUT/shots/" \
	> "$OUT/shot.stdout.log" 2> "$OUT/shot.stderr.log")
code=$?
printf '\nexit=%s\n' "$code" >> "$OUT/shot.stdout.log"
printf '%s\n' "$code" > "$OUT/shot.exit"
marker="$(_count_marker "$OUT/shot.stdout.log" '\[ISSUE34A_RESULT\]')"
passed="$(printf '%s' "$marker" | sed -n 's/.*passed=\([0-9][0-9]*\).*/\1/p')"
passed="${passed:-0}"
[ "$passed" -le 0 ] && code=3
record shot "$code" "$passed"

# 8: the 15 existing regression suites, unchanged command lines.
REG_SCRIPT="$(cd "$SELF_DIR/../issue-25" && pwd)/run_regression.sh"
if [ ! -f "$REG_SCRIPT" ]; then
	echo "FATAL: regression runner not found at $REG_SCRIPT" >&2
	exit 2
fi
REGOUT="$OUT/regression"
mkdir -p "$REGOUT"
(export OUT="$REGOUT"; bash "$REG_SCRIPT") > "$OUT/regression.log" 2>&1
reg_code=$?
printf '%s\n' "$reg_code" > "$OUT/regression.exit"
# Count a suite as evidence only when its marker reports at least one check.
reg_pass=0
for f in "$REGOUT"/*.stdout.log; do
	line="$(_count_marker "$f" '\[[A-Z0-9_]+_RESULT\]')"
	if printf '%s' "$line" | grep -Eq 'passed=[1-9]|total=[1-9]|checks=[1-9]'; then
		reg_pass=$((reg_pass + 1))
	fi
done
record regression "$reg_code" "$reg_pass"

echo "--- summary (verdict = exit code + nonzero assertion count) ---"
for i in "${!NAMES[@]}"; do
	if [ "${CODES[$i]}" -eq 0 ]; then verdict="PASS"; else verdict="FAIL"; fi
	printf '%-4s %-16s exit=%-3s checks=%s\n' "$verdict" "${NAMES[$i]}" "${CODES[$i]}" "${CHECKS[$i]}"
done

if [ "$FAILED" -ne 0 ]; then
	printf 'SWEEP FAIL: %s of %s stages failed\n' "$FAILED" "$TOTAL"
	exit 1
fi
printf 'SWEEP PASS: all %s stages exited 0 with checks\n' "$TOTAL"
exit 0
