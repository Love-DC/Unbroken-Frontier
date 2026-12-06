#!/usr/bin/env bash
# Issue #25 evidence sweep. A suite passes only when its process exit code and
# exactly one structured [UF_SUITE_RESULT] both agree.
#
# Usage:
#   PROJ=/path/to/checkout/godot OUT=/path/to/evidence/regression \
#     UF_TEST_APPDATA=/tmp/uf-sweep bash run_regression.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/../validate_suite_result.sh"

BIN="${BIN:-D:/工具/Godot_v4.7.2-stable_win64_console.exe}"
PROJ="${PROJ:-E:/Unbroken-Frontier-25/godot}"
OUT="${OUT:-$SCRIPT_DIR/regression}"
APPDATA="${UF_TEST_APPDATA:-$OUT/appdata}"
mkdir -p "$OUT" "$APPDATA"
export APPDATA
cd "$PROJ" || exit 1

SUITE_NAMES=()
SUITE_CODES=()
SUITE_STATUS=()
FAILED=0
TOTAL=0
PREFLIGHT_NAMES=()
PREFLIGHT_CODES=()
PREFLIGHT_STATUS=()
PREFLIGHT_FAILED=0
GUARD_TOTAL=0
GUARD_FAILED=0

echo "APPDATA=$APPDATA"
echo "OUT=$OUT"
echo "HEAD=$(git -C .. rev-parse HEAD 2>/dev/null || echo unknown)"
ENGINE_VERSION="$("$BIN" --version 2>&1 | head -1)"
echo "engine=$ENGINE_VERSION"

if [ "${IMPORT_DONE:-0}" != "1" ]; then
	"$BIN" --headless --path . --import > "$OUT/import.stdout.log" 2> "$OUT/import.stderr.log"
	IMPORT_CODE=$?
	printf '%s\n' "$IMPORT_CODE" > "$OUT/import.exit"
	if [ "$IMPORT_CODE" -ne 0 ]; then
		printf '[FAIL] Godot import exit=%s stdout=%s stderr=%s\n' "$IMPORT_CODE" "$OUT/import.stdout.log" "$OUT/import.stderr.log"
		exit 1
	fi
	printf '[PASS] Godot import completed (exit=%s)\n' "$IMPORT_CODE"
else
	echo "[PASS] Godot import already completed by parent runner"
fi

run_contract_selftests() {
	local name log code
	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_banner_only"
	log="$OUT/$name.stdout.log"
	# A real child process exits 0 while printing only the engine banner.
	bash -c 'printf "Godot Engine v4.7.2.stable.official\\n"; exit 0' > "$log" 2> "$OUT/$name.stderr.log"
	code=$?
	if validate_suite_result "$name" "$code" "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted banner-only fake suite with exit=0\n'
	else
		printf '[PASS] runner rejects banner-only fake suite with exit=0\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_zero_assertions"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=%s total=0 passed=0 failed=0 ok=true\n' "$name" > "$log"
	if validate_suite_result "$name" 0 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted zero-assertion fake suite\n'
	else
		printf '[PASS] runner rejects zero-assertion fake suite\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_duplicate_summary"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=%s total=1 passed=1 failed=0 ok=true\n[UF_SUITE_RESULT] suite=%s total=1 passed=1 failed=0 ok=true\n' "$name" "$name" > "$log"
	if validate_suite_result "$name" 0 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted duplicate result summaries\n'
	else
		printf '[PASS] runner rejects duplicate result summaries\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_malformed_summary"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=%s total=three passed=3 failed=0 ok=true\n' "$name" > "$log"
	if validate_suite_result "$name" 0 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted malformed result summary\n'
	else
		printf '[PASS] runner rejects malformed result summary\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_inconsistent_counts"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=%s total=3 passed=2 failed=0 ok=true\n' "$name" > "$log"
	if validate_suite_result "$name" 0 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted inconsistent assertion counts\n'
	else
		printf '[PASS] runner rejects inconsistent assertion counts\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_failed_assertion"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=%s total=3 passed=2 failed=1 ok=false\n' "$name" > "$log"
	if validate_suite_result "$name" 0 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted failed assertions\n'
	else
		printf '[PASS] runner rejects failed assertions\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_wrong_suite_id"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=another_suite total=1 passed=1 failed=0 ok=true\n' > "$log"
	if validate_suite_result "$name" 0 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted result for another suite id\n'
	else
		printf '[PASS] runner rejects a result from another suite id\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_nonzero_exit"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=%s total=1 passed=1 failed=0 ok=true\n' "$name" > "$log"
	if validate_suite_result "$name" 2 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner accepted non-zero child exit\n'
	else
		printf '[PASS] runner rejects non-zero child exit\n'
	fi

	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	name="contract_valid_control"
	log="$OUT/$name.stdout.log"
	printf '[UF_SUITE_RESULT] suite=%s total=3 passed=3 failed=0 ok=true\n' "$name" > "$log"
	if validate_suite_result "$name" 0 "$log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		printf '[PASS] runner accepts valid structured result\n'
	else
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] runner rejected valid structured result\n'
	fi
}

run() { # run <name> <headless:yes|no> <scene> [user args...]
	local name="$1" hl="$2" scene="$3"
	shift 3
	local code=0 result_ok=0 status="FAIL" marker=""
	TOTAL=$((TOTAL + 1))
	if [ "$hl" = "yes" ]; then
		"$BIN" --headless --path . "$scene" -- "$@" "--uf-suite-id=$name" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	else
		"$BIN" --path . "$scene" -- "$@" "--uf-suite-id=$name" > "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	fi
	code=$?
	printf '%s\n' "$code" > "$OUT/$name.exit"
	if validate_suite_result "$name" "$code" "$OUT/$name.stdout.log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		result_ok=1
	fi
	marker="$(grep -E '\[(UF_SUITE_RESULT|[A-Z0-9_]+_RESULT)\]' "$OUT/$name.stdout.log" 2>/dev/null | tail -2 | tr '\n' ' ')"
	if [ "$code" -eq 0 ] && [ "$result_ok" -eq 1 ]; then
		status="PASS"
		printf '[PASS] %s exit=%s %s\n' "$name" "$code" "$marker"
	else
		status="FAIL"
		FAILED=$((FAILED + 1))
		printf '[FAIL] %s exit=%s structured_result=%s stdout=%s stderr=%s\n' \
			"$name" "$code" "$result_ok" "$OUT/$name.stdout.log" "$OUT/$name.stderr.log"
	fi
	printf '\nexit=%s result_valid=%s\n' "$code" "$result_ok" >> "$OUT/$name.stdout.log"
	SUITE_NAMES+=("$name")
	SUITE_CODES+=("$code")
	SUITE_STATUS+=("$status")
	return 0
}

block_suite() { # record a dependent suite not started because its producer fixture is invalid
	local name="$1" reason="$2"
	TOTAL=$((TOTAL + 1))
	FAILED=$((FAILED + 1))
	SUITE_NAMES+=("$name")
	SUITE_CODES+=("BLOCKED")
	SUITE_STATUS+=("BLOCKED")
	printf '[BLOCKED] %s: %s\n' "$name" "$reason"
}

fixture_dependency_ready() { # <producer-suite-status> <fixture-preflight-status>
	[ "$1" = "PASS" ] && [ "$2" = "PASS" ]
}

run_fixture_preflight() { # <name> <producer-id> <comma-separated slots>
	local name="$1" producer="$2" slots="$3"
	local code=0 result_ok=0 status="FAIL"
	"$BIN" --headless --path . res://scenes/dev/fixture_preflight_test.tscn -- \
		"--uf-fixture-producer=$producer" "--uf-fixture-slots=$slots" "--uf-suite-id=$name" \
		> "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	code=$?
	printf '%s\n' "$code" > "$OUT/$name.exit"
	if validate_suite_result "$name" "$code" "$OUT/$name.stdout.log" > "$OUT/$name.validate.stdout.log" 2> "$OUT/$name.validate.stderr.log"; then
		result_ok=1
	fi
	if [ "$code" -eq 0 ] && [ "$result_ok" -eq 1 ]; then
		status="PASS"
		printf '[PASS] fixture preflight %s producer=%s slots=%s\n' "$name" "$producer" "$slots"
	else
		status="FAIL"
		PREFLIGHT_FAILED=$((PREFLIGHT_FAILED + 1))
		printf '[FAIL] fixture preflight %s: upstream producer=%s did not create all required slots; see %s\n' "$name" "$producer" "$OUT/$name.stdout.log"
	fi
	printf '\nexit=%s result_valid=%s\n' "$code" "$result_ok" >> "$OUT/$name.stdout.log"
	PREFLIGHT_NAMES+=("$name")
	PREFLIGHT_CODES+=("$code")
	PREFLIGHT_STATUS+=("$status")
	return 0
}

run_missing_fixture_negative_control() {
	local slot="__uf_missing_fixture_probe_$$"
	local name="fixture_missing_negative_control"
	local code=0
	GUARD_TOTAL=$((GUARD_TOTAL + 1))
	"$BIN" --headless --path . res://scenes/dev/fixture_preflight_test.tscn -- \
		--uf-fixture-producer=negative_control "--uf-fixture-slots=$slot" "--uf-suite-id=$name" \
		> "$OUT/$name.stdout.log" 2> "$OUT/$name.stderr.log"
	code=$?
	printf '%s\n' "$code" > "$OUT/$name.exit"
	if [ "$code" -ne 0 ] \
		&& grep -Fq "[FAIL] fixture slot=$slot producer=negative_control" "$OUT/$name.stdout.log" \
		&& grep -Fq "[UF_SUITE_RESULT] suite=$name total=1 passed=0 failed=1 ok=false" "$OUT/$name.stdout.log"; then
		printf '[PASS] fixture preflight rejects a missing fixture with upstream producer diagnostic\n'
	else
		GUARD_FAILED=$((GUARD_FAILED + 1))
		printf '[FAIL] missing-fixture negative control did not fail with the expected producer diagnostic\n'
	fi
}

GUARD_TOTAL=$((GUARD_TOTAL + 1))
if fixture_dependency_ready "FAIL" "PASS"; then
	GUARD_FAILED=$((GUARD_FAILED + 1))
	printf '[FAIL] stale existing files bypassed a failed fixture producer\n'
else
	printf '[PASS] failed fixture producer blocks consumers even when old files exist\n'
fi

GUARD_TOTAL=$((GUARD_TOTAL + 1))
if fixture_dependency_ready "PASS" "FAIL"; then
	GUARD_FAILED=$((GUARD_FAILED + 1))
	printf '[FAIL] missing fixture passed dependency gate\n'
else
	printf '[PASS] missing fixture blocks consumers\n'
fi

GUARD_TOTAL=$((GUARD_TOTAL + 1))
if fixture_dependency_ready "PASS" "PASS"; then
	printf '[PASS] successful producer and fixture preflight allow consumer\n'
else
	GUARD_FAILED=$((GUARD_FAILED + 1))
	printf '[FAIL] valid fixture dependency was rejected\n'
fi

run_contract_selftests
run_missing_fixture_negative_control
if [ "$GUARD_TOTAL" -ne 13 ]; then
	GUARD_FAILED=$((GUARD_FAILED + 1))
	printf '[FAIL] runner guard count changed: expected=13 actual=%s\n' "$GUARD_TOTAL"
else
	printf '[PASS] all %s runner guard controls executed\n' "$GUARD_TOTAL"
fi
printf 'RUNNER_GUARDS total=%s failed=%s\n' "$GUARD_TOTAL" "$GUARD_FAILED"
FAILED=$((FAILED + GUARD_FAILED))

run eco_full no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=full --uf-mvp-hud
ECO_FULL_INDEX=$((${#SUITE_STATUS[@]} - 1))
ECO_FULL_STATUS="${SUITE_STATUS[$ECO_FULL_INDEX]}"
run_fixture_preflight eco_legacy_fixtures eco_full "eco_legacy,eco_legacy_v2,eco_sparse,eco_bad_sparse,eco_bad_sparse_terrain"
LAST_PREFLIGHT_INDEX=$((${#PREFLIGHT_STATUS[@]} - 1))
if fixture_dependency_ready "$ECO_FULL_STATUS" "${PREFLIGHT_STATUS[$LAST_PREFLIGHT_INDEX]}"; then
	run eco_legacy no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=legacy --uf-mvp-hud --uf-save-slot=eco_legacy --uf-autoload-save
else
	block_suite eco_legacy "eco_full status=$ECO_FULL_STATUS; required legacy fixtures missing or invalid"
fi
run_fixture_preflight eco_broken_fixtures eco_full "eco_broken,eco_bad_mixed,eco_bad_version,eco_bad_generator"
LAST_PREFLIGHT_INDEX=$((${#PREFLIGHT_STATUS[@]} - 1))
if fixture_dependency_ready "$ECO_FULL_STATUS" "${PREFLIGHT_STATUS[$LAST_PREFLIGHT_INDEX]}"; then
	run eco_broken no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=broken --uf-mvp-hud --uf-save-slot=eco_broken --uf-autoload-save
else
	block_suite eco_broken "eco_full status=$ECO_FULL_STATUS; required broken-save fixtures missing or invalid"
fi
run eco_shot no res://scenes/dev/plant_ecology_test.tscn --uf-eco-mode=shot --uf-mvp-hud --uf-eco-shot-prefix="$OUT/eco_"

run sd01_full yes res://scenes/dev/autonomous_work_test.tscn --uf-work-mode=full
run sd01_verify yes res://scenes/dev/autonomous_work_test.tscn --uf-save-slot=work_a --uf-autoload-save --uf-work-mode=verify
run sd01_broken yes res://scenes/dev/autonomous_work_test.tscn --uf-save-slot=work_bad --uf-autoload-save --uf-work-mode=broken
run sd01_dup yes res://scenes/dev/autonomous_work_duplicate_test.tscn --uf-work-mode=dup
run sd01_shot no res://scenes/dev/autonomous_work_test.tscn --uf-work-mode=shot --uf-mvp-hud --uf-work-shot-prefix="$OUT/sd01_"
run mvp01_auto yes res://scenes/dev/colony_exploration_test.tscn --uf-mvp-auto --uf-save-slot=mvp01_auto
run clock_full yes res://scenes/dev/simulation_clock_test.tscn --uf-clock-mode=full
run nav_full yes res://scenes/dev/navigation_test.tscn
run mvp02a_persist yes res://scenes/dev/persistence_test.tscn --uf-persist-mode=full --uf-mvp-speed=2400
run mvp02b_ore yes res://scenes/dev/ore_loop_test.tscn --uf-ore-mode=full --uf-save-slot=mvp02b_ore --uf-mvp-speed=2400
run mvp02c_a yes res://scenes/dev/building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a --uf-mvp-speed=2400

echo "--- summary (process exit + structured assertion report required) ---"
for i in "${!SUITE_NAMES[@]}"; do
	printf '%-7s %-18s exit=%-7s\n' "${SUITE_STATUS[$i]}" "${SUITE_NAMES[$i]}" "${SUITE_CODES[$i]}"
done
echo "--- fixture preflight ---"
for i in "${!PREFLIGHT_NAMES[@]}"; do
	printf '%-7s %-24s exit=%s\n' "${PREFLIGHT_STATUS[$i]}" "${PREFLIGHT_NAMES[$i]}" "${PREFLIGHT_CODES[$i]}"
done

if [ "$PREFLIGHT_FAILED" -ne 0 ]; then
	FAILED=$((FAILED + PREFLIGHT_FAILED))
fi
if [ "$FAILED" -ne 0 ] || [ "$TOTAL" -ne 15 ]; then
	printf 'REGRESSION FAIL: failed=%s suites=%s expected_suites=15 fixture_preflight_failures=%s runner_guard_failures=%s\n' \
		"$FAILED" "$TOTAL" "$PREFLIGHT_FAILED" "$GUARD_FAILED"
	exit 1
fi
printf 'REGRESSION PASS: all %s suites, fixture prerequisites and runner guard checks passed\n' "$TOTAL"
exit 0
