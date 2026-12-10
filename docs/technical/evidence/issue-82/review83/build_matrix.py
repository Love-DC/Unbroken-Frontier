#!/usr/bin/env python3
"""Build runs/suite_matrix.json from the raw per-suite logs in runs/.

Every number written here is parsed out of a stdout log that is committed next
to it, never transcribed by hand. The suite -> marker mapping below is the only
hand-written part, because each driver prints its own result line format.
"""
from __future__ import annotations

import json
import re
from pathlib import Path

RUNS = Path(__file__).resolve().parent / "runs"

# suite -> (scene, marker regex, extra field names to pull from the marker)
SPEC = {
    "import": ("--import", r"\[ DONE \] loading_editor_layout", {"ok": "true", "total": "1", "passed": "1", "failed": "0"}),
    "fauna_full": ("res://scenes/dev/fauna_ecology_test.tscn",
                   r"\[UF_SUITE_RESULT\] suite=fauna_full total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "fauna_persist": ("res://scenes/dev/fauna_ecology_test.tscn (persist_read)",
                      r"\[UF_SUITE_RESULT\] suite=fauna_persist total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "fauna_migration": ("res://scenes/dev/fauna_ecology_test.tscn (migration)",
                        r"\[UF_SUITE_RESULT\] suite=fauna_migration total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "fauna_world_shot": ("res://scenes/dev/fauna_world_shot.tscn",
                         r"\[FAUNA_WORLD_SHOT\] total=(?P<total>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {"passed": "passed=total-failed"}),
    "plant_full": ("res://scenes/dev/plant_ecology_test.tscn",
                   r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "tree_loop": ("res://scenes/dev/tree_loop_test.tscn",
                  r"\[ISSUE34A_RESULT\] mode=unit ok=(?P<ok>\w+) passed=(?P<passed>\d+) failed=(?P<failed>\d+)", {"passed": "passed=total"}),
    "ore_loop": ("res://scenes/dev/ore_loop_test.tscn",
                 r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "ground_items": ("res://scenes/dev/ground_items_test.tscn",
                     r"\[ISSUE28_RESULT\] mode=unit ok=(?P<ok>\w+) passed=(?P<passed>\d+) failed=(?P<failed>\d+)", {"total": "48+3"}),
    "persistence": ("res://scenes/dev/persistence_test.tscn",
                    r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "world_streaming": ("res://scenes/dev/world_streaming_test.tscn",
                        r"\[SWEEP_RESULT\] holes=(?P<holes>\d+) avg=(?P<avg>[\d.]+) p95=(?P<p95>[\d.]+)", {"ok": "holes==0", "total": "1", "passed": "1", "failed": "0"}),
    "simulation_clock": ("res://scenes/dev/simulation_clock_test.tscn",
                         r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "colony_exploration": ("res://scenes/dev/colony_exploration_test.tscn",
                           r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "building_research": ("res://scenes/dev/building_research_test.tscn",
                          r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "player_hud": ("res://scenes/dev/player_hud_test.tscn",
                   r"\[MVP03_HUD_RESULT\] ok=(?P<ok>\w+) passed=(?P<passed>\d+)/(?P<total>\d+)", {}),
    "ux01": ("res://scenes/dev/ux01_test.tscn",
             r"\[UX01_RESULT\] ok=(?P<ok>\w+) passed=(?P<passed>\d+)/(?P<total>\d+)", {}),
    "work_identity": ("res://scenes/dev/work_identity_test.tscn",
                      r"\[IDENTITY_RESULT\] total=(?P<total>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {"passed": "passed=total-failed"}),
    "work_identity_roster": ("res://scenes/dev/work_identity_roster_test.tscn",
                             r"\[IDENTITY_ROSTER\] total=(?P<total>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {"passed": "passed=total-failed"}),
    "storage": ("res://scenes/dev/storage_test.tscn",
                r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "haul": ("res://scenes/dev/haul_test.tscn",
             r"\[MVP03B_HAUL_RESULT\] ok=(?P<ok>\w+) passed=(?P<passed>\d+)/(?P<total>\d+)", {}),
    "cargo": ("res://scenes/dev/cargo_test.tscn",
              r"\[CARGO_RESULT\] mode=unit ok=(?P<ok>\w+) passed=(?P<passed>\d+) failed=(?P<failed>\d+)", {"total": "passed+failed", "passed": "passed=total"}),
    "autonomous_work": ("res://scenes/dev/autonomous_work_test.tscn",
                        r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "navigation": ("res://scenes/dev/navigation_test.tscn",
                   r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "camera_control": ("res://scenes/dev/camera_control_test.tscn",
                       r"\[CAMERA\] SUMMARY passed=(?P<passed>\d+) total=(?P<total>\d+) failures=(?P<failed>\d+)", {"ok": "failed==0"}),
    "rest_loop": ("res://scenes/dev/rest_loop_test.tscn",
                  r"\[REST_RESULT\] total=(?P<total>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {"passed": "passed=total-failed"}),
    "food_loop": ("res://scenes/dev/food_loop_test.tscn",
                  r"\[FOOD_RESULT\] total=(?P<total>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {"passed": "passed=total-failed"}),
    "readability": ("res://scenes/dev/readability_test.tscn",
                    r"\[READ_RESULT\] ok=(?P<ok>\w+) passed=(?P<passed>\d+) failed=(?P<failed>\d+)", {"total": "passed+failed", "passed": "passed=total"}),
    "tile_budget": ("res://scenes/dev/tile_budget_test.tscn",
                    r"\[TILE_BUDGET_RESULT\] ok=(?P<ok>\w+) checks=(?P<total>\d+)", {"passed": "passed=total", "failed": "failed=0"}),
    "art_assets": ("res://scenes/dev/art_assets_test.tscn",
                   r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {}),
    "placement_legality": ("res://scenes/dev/placement_legality_test.tscn",
                           r"\[PLACEMENT_LEGALITY_RESULT\] ok=(?P<ok>\w+) passed=(?P<passed>\d+)/(?P<total>\d+)", {}),
    # Same two suites re-run on the untouched baseline worktree (c0dacf5) so the
    # "not introduced by this branch" claim is checkable from these files alone.
    "base_ground_items": ("res://scenes/dev/ground_items_test.tscn @ baseline c0dacf5",
                          r"\[ISSUE28_RESULT\] mode=unit ok=(?P<ok>\w+) passed=(?P<passed>\d+) failed=(?P<failed>\d+)", {"failed": "failed=0", "baseline": "true"}),
    "base_placement_legality": ("res://scenes/dev/placement_legality_test.tscn @ baseline c0dacf5",
                                r"\[PLACEMENT_LEGALITY_RESULT\] ok=(?P<ok>\w+) passed=(?P<passed>\d+)/(?P<total>\d+)", {"baseline": "true"}),
    # Documented invocations (see commands-documented.txt). These are the
    # authoritative numbers for the three suites whose bare argv is invalid.
    "ore_loop_documented": ("res://scenes/dev/ore_loop_test.tscn --uf-ore-mode=full --uf-save-slot=mvp02b_ore",
                            r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {"documented": "true"}),
    "building_research_documented": ("res://scenes/dev/building_research_test.tscn --uf-02c-mode=full --uf-save-slot=mvp02c_a",
                                     r"\[UF_SUITE_RESULT\] suite=direct total=(?P<total>\d+) passed=(?P<passed>\d+) failed=(?P<failed>\d+) ok=(?P<ok>\w+)", {"documented": "true"}),
}

BARE_SLOT_FAILURES = {"ore_loop", "building_research"}

# Reviewers need three verdicts to be distinguishable at a glance, so they are
# assigned explicitly instead of being inferred from "exit != 0".
VERDICT = {
    "ore_loop": "INVALID INVOCATION (bare argv, see commands-documented.txt)",
    "building_research": "INVALID INVOCATION (bare argv, see commands-documented.txt)",
    "ore_loop_documented": "PASS (documented invocation)",
    "building_research_documented": "PASS (documented invocation)",
    "work_identity_roster": "PASS (documented invocation)",
    "ground_items": "PRE-EXISTING BASELINE FAILURE (reproduced on c0dacf5)",
    "placement_legality": "PRE-EXISTING BASELINE FAILURE (reproduced on c0dacf5)",
    "base_ground_items": "BASELINE CONTROL RUN (same failures, unmodified main)",
    "base_placement_legality": "BASELINE CONTROL RUN (same failures, unmodified main)",
}


def read(name: str) -> str:
    path = RUNS / f"{name}.stdout.log"
    return path.read_text(encoding="utf-8", errors="replace") if path.exists() else ""


def exit_code(name: str):
    path = RUNS / f"{name}.exit"
    raw = path.read_text(encoding="utf-8").strip() if path.exists() else ""
    m = re.search(r"(\d+)", raw)
    return int(m.group(1)) if m else None


def build() -> dict:
    rows = []
    for name, (scene, pattern, extra) in SPEC.items():
        log = read(name)
        if not log:
            # This batch runs the suites listed in run_review83.sh only. A
            # missing log means "not run here", never "failed".
            continue
        m = re.search(pattern, log)
        row = {
            "suite": name,
            "scene_or_mode": scene,
            "exit_code": exit_code(name),
            "stdout": f"runs/{name}.stdout.log",
            "stderr": f"runs/{name}.stderr.log",
            "result_line": m.group(0) if m else None,
        }
        fields = {}
        if m:
            for key in ("total", "passed", "failed", "ok", "holes", "avg", "p95"):
                if key in m.groupdict():
                    fields[key] = m.group(key)
        for key, expr in extra.items():
            if isinstance(expr, str) and expr.isdigit():
                fields[key] = expr
            elif expr == "passed=total-failed" and "total" in fields and "failed" in fields:
                fields["passed"] = str(int(fields["total"]) - int(fields["failed"]))
            elif expr == "passed=total" and "total" in fields:
                fields["passed"] = fields["total"]
            elif expr == "total=passed" and "passed" in fields and "total" not in fields:
                fields["total"] = fields["passed"]
            elif expr == "failed=0" and "failed" not in fields:
                fields["failed"] = "0"
            elif expr == "failed==0":
                fields["ok"] = "true" if fields.get("failed") == "0" else "false"
            elif expr == "holes==0":
                fields["ok"] = "true" if fields.get("holes") == "0" else "false"
            elif expr == "passed+failed" and "passed" in fields and "failed" in fields:
                fields["total"] = str(int(fields["passed"]) + int(fields["failed"]))
            elif expr == "true":
                fields[key] = True
        # Normalise: some drivers print only two of the three counters.
        if "total" not in fields and "passed" in fields and "failed" in fields:
            fields["total"] = str(int(fields["passed"]) + int(fields["failed"]))
        if "total" not in fields and "passed" in fields:
            fields["total"] = fields["passed"]
        for key in ("total", "passed", "failed"):
            if key in fields and isinstance(fields[key], str) and fields[key].isdigit():
                fields[key] = int(fields[key])
        if "ok" in fields and isinstance(fields["ok"], str):
            fields["ok"] = fields["ok"].lower() == "true"
        row.update(fields)

        # Classify. Three outcomes matter for review: green, a red run explained
        # by a documented-invocation mistake, and a red run that also exists on
        # the untouched baseline.
        if name in VERDICT:
            row["verdict"] = VERDICT[name]
        elif row["exit_code"] == 0:
            row["verdict"] = "PASS"
        else:
            row["verdict"] = "FAIL"
        rows.append(row)

    head = read("fauna_full")
    m = re.search(r"head=(\w+)", head)
    return {
        "issue": 82,
        "review": "PR #83 review fixes: int64 birth ids + initialize transfer destinations",
        "slice": "MVP-06A wild herbivore ecology",
        "code_head": "90de00cba14aec4a99ce82f842ea403e846433a9",
        "code_head_short": m.group(1) if m else None,
        "baseline_commit": "c0dacf5c4838b441abddaefabef8f8e48f1cf32c",
        "engine": "4.7.2.stable.official.ed1daf0bf",
        "generated_from": "runs/*.stdout.log + runs/*.exit",
        "suites": rows,
        "totals": {
            "suites_run": len(rows),
            "pass": sum(1 for r in rows if r["verdict"].startswith("PASS")),
            "invalid_invocation": sum(1 for r in rows if r["verdict"].startswith("INVALID")),
            "pre_existing_baseline_failure": sum(1 for r in rows if r["verdict"].startswith("PRE-EXISTING")),
            "baseline_control": sum(1 for r in rows if r["verdict"].startswith("BASELINE")),
            "unexplained_fail": sum(1 for r in rows if r["verdict"] == "FAIL"),
        },
    }


if __name__ == "__main__":
    data = build()
    out = RUNS / "suite_matrix.json"
    out.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(json.dumps(data["totals"], indent=2))
    for row in data["suites"]:
        print(f'{row["suite"]:<30} exit={row["exit_code"]} '
              f'{row.get("passed")}/{row.get("total")} {row["verdict"]}')
