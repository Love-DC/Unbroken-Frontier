"""Build the failing-set comparison for the Issue #42 regression evidence.

Reads the three suites that fail on this branch from their final-HEAD logs,
uses the recorded base/branch failing sets from ../baseline/comparison.json, and
writes one machine-readable file next to this script. No assertion is copied by
hand: names come from the logs, the verdict is computed.

Run from anywhere:
  python docs/technical/evidence/issue-42/food-loop/commit-gate/compare_failing_sets.py
"""

import json
import os
import re

GATE = os.path.dirname(os.path.abspath(__file__))
EVIDENCE = os.path.dirname(GATE)
BASELINE = os.path.join(EVIDENCE, "baseline", "comparison.json")
OUT = os.path.join(GATE, "comparison_final.json")

SUITES = {
    # suite name -> (failing-line pattern, key in baseline/comparison.json)
    "art_scene": (r"^\[ART_CHECK\] (\S+)=false ?(.*)$", "art_scene"),
    "ground_items": (r"^\[ISSUE28_CHECK\] (\S+)=false ?(.*)$", "ground_items"),
    "placement": (r"^\[FAIL\] (\S+) +(\{.*\}|.*)$", "placement_legality"),
}


def failing_from_log(path, pattern):
    found = []
    if not os.path.exists(path):
        return found
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            match = re.match(pattern, line.strip())
            if match:
                found.append({"check": match.group(1), "detail": match.group(2).strip()})
    return found


def totals_from_log(path):
    if not os.path.exists(path):
        return None
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if "RESULT]" not in line or "passed=" not in line:
                continue
            passed = re.search(r"passed=(\d+)", line)
            failed = re.search(r"failed=(\d+)", line)
            if passed and failed:
                return int(passed.group(1)), int(failed.group(1))
            # placement prints "passed=17/25" (done/total), not passed + failed.
            ratio = re.search(r"passed=(\d+)/(\d+)", line)
            if ratio:
                done = int(ratio.group(1))
                return done, int(ratio.group(2)) - done
    return None


def head_commit():
    probe = GATE
    while probe and probe != os.path.dirname(probe):
        if os.path.exists(os.path.join(probe, ".git")):
            out = os.popen("git -C %s rev-parse HEAD" % probe).read().strip()
            if out:
                return out
        probe = os.path.dirname(probe)
    return ""


with open(BASELINE, "r", encoding="utf-8") as handle:
    baseline = json.load(handle)

result = {
    "engine": baseline.get("engine"),
    "binary": baseline.get("binary"),
    "method": baseline.get("method"),
    "commits": {
        "base": baseline["commits"]["base"],
        "branch_previous": baseline["commits"]["branch"],
        "final": head_commit(),
    },
    "suites": {},
}

new_failures = []
for name, (pattern, base_key) in SUITES.items():
    log_path = os.path.join(GATE, "logs", name + "_clean.log")
    final_failing = failing_from_log(log_path, pattern)
    totals = totals_from_log(log_path)
    base = baseline["suites"][base_key]["base"]
    previous = baseline["suites"][base_key]["branch"]
    base_names = [item["check"] for item in base["failing_checks"]]
    final_names = [item["check"] for item in final_failing]
    result["suites"][name] = {
        "base": {"passed": base["passed"], "failed": base["failed"], "failing_checks": base_names},
        "branch_previous": {
            "passed": previous["passed"],
            "failed": previous["failed"],
            "failing_checks": [item["check"] for item in previous["failing_checks"]],
        },
        "final": {
            "passed": totals[0] if totals else None,
            "failed": totals[1] if totals else None,
            "failing_checks": final_failing,
        },
        "same_failing_names_as_base": sorted(base_names) == sorted(final_names),
        "same_failure_count_as_base": len(base_names) == len(final_names),
        "verdict": (
            "pre-existing, failing set identical on the untouched base commit"
            if sorted(base_names) == sorted(final_names)
            else "changed: review the new or fixed checks"
        ),
    }
    for check in final_names:
        if check not in base_names:
            new_failures.append("%s/%s" % (name, check))

result["new_failures"] = new_failures
result["introduced_by_this_branch"] = len(new_failures)

with open(OUT, "w", encoding="utf-8") as handle:
    json.dump(result, handle, indent=2, ensure_ascii=False)
    handle.write("\n")

print("wrote", OUT)
print("new failures:", new_failures or "none")
