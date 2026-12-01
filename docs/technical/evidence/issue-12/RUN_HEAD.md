Issue #12 / SDD-09 navigation run-head mapping

PR: https://github.com/Love-DC/Unbroken-Frontier/pull/15 (open, linked to #12)
Branch: feat/issue-12-navigation
Base: origin/main a4cdb3a9746bd7954e6825207f08e80508bede93 (PR #14 already merged)
Implementation + tests + evidence commit:
  e750c8b300177d30b91e1e5c1d0bfbe55a40fb62
  short: e750c8b

All formal logs and JSON reports in this directory were produced from e750c8b
after the three counterproof edits were reverted. No source or test edits were
made after those runs. Later documentation-only commits only record the PR and
final head; the live PR SHA reported by GitHub is the authoritative final head.

Engine: Godot Engine v4.7.2.stable.official.ed1daf0bf (Windows 10)
Binary: D:/工具/Godot_v4.7.2-stable_win64_console.exe
Working directory: E:/Unbroken-Frontier/maaack's-game-template

Commands:
  res://scenes/dev/navigation_test.tscn                      21/21 headless
  res://scenes/dev/navigation_test.tscn + shot prefix        22/22 graphical
  res://scenes/dev/simulation_clock_test.tscn full           27/27 headless + 27/27 graphical
  res://scenes/dev/simulation_clock_test.tscn verify          8/8 separate process
  plus MVP-01/02 regression suite (see regression_summary.txt)

Counterproof logs: counterproof_corner_cut.log, counterproof_direct_move.log,
counterproof_modified_priority.log. They are deliberately failing runs from
temporary edits and are NOT part of the formal results.
