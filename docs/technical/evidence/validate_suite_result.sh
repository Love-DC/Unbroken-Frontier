#!/usr/bin/env bash
# Shared validator for [UF_SUITE_RESULT] emitted by RegressionResult.finish().
# A suite passes only when both its process exit and its structured report agree.
validate_suite_result() { # <expected-suite-id> <child-exit-code> <stdout-log>
	local expected="$1" code="$2" log="$3"
	local count line suite total passed failed ok

	if [ ! -f "$log" ]; then
		printf '[FAIL] %s result log is missing: %s\n' "$expected" "$log" >&2
		return 1
	fi
	count="$(grep -c '^\[UF_SUITE_RESULT\]' "$log" 2>/dev/null || true)"
	if [ "$count" -ne 1 ]; then
		printf '[FAIL] %s expected exactly one [UF_SUITE_RESULT], found %s\n' "$expected" "$count" >&2
		return 1
	fi
	line="$(grep '^\[UF_SUITE_RESULT\]' "$log")"
	if [[ ! "$line" =~ ^\[UF_SUITE_RESULT\][[:space:]]suite=([A-Za-z0-9_-]+)[[:space:]]total=([0-9]+)[[:space:]]passed=([0-9]+)[[:space:]]failed=([0-9]+)[[:space:]]ok=(true|false)$ ]]; then
		printf '[FAIL] %s result line has invalid format: %s\n' "$expected" "$line" >&2
		return 1
	fi
	suite="${BASH_REMATCH[1]}"
	total="${BASH_REMATCH[2]}"
	passed="${BASH_REMATCH[3]}"
	failed="${BASH_REMATCH[4]}"
	ok="${BASH_REMATCH[5]}"

	if [ "$suite" != "$expected" ]; then
		printf '[FAIL] %s result belongs to suite=%s\n' "$expected" "$suite" >&2
		return 1
	fi
	if [ "$code" -ne 0 ]; then
		printf '[FAIL] %s process exit=%s despite result marker\n' "$expected" "$code" >&2
		return 1
	fi
	if [ "$total" -le 0 ]; then
		printf '[FAIL] %s reported zero assertions\n' "$expected" >&2
		return 1
	fi
	if [ "$passed" -lt 0 ] || [ "$failed" -lt 0 ] || [ $((passed + failed)) -ne "$total" ]; then
		printf '[FAIL] %s inconsistent counts total=%s passed=%s failed=%s\n' "$expected" "$total" "$passed" "$failed" >&2
		return 1
	fi
	if [ "$failed" -ne 0 ] || [ "$passed" -ne "$total" ] || [ "$ok" != "true" ]; then
		printf '[FAIL] %s assertion failure total=%s passed=%s failed=%s ok=%s\n' "$expected" "$total" "$passed" "$failed" "$ok" >&2
		return 1
	fi
	printf '[PASS] %s assertions=%s\n' "$expected" "$total"
	return 0
}
