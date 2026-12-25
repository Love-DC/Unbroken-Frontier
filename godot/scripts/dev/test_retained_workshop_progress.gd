extends SceneTree

## Headless display probe with real production ledger mutations; no saved files.
const Colony := preload("res://scripts/world/colony_state.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const KIND := "wood_workshop"
const EN := "Work kept for next output: %.1f / %.1f s"
const ZH := "下一次产出已保留的工时：%.1f / %.1f 秒"
var count := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, label: String) -> void:
	count += int(ok)
	print("UF_RETAINED_WORK %s %s" % ["PASS" if ok else "FAIL", label])


func inspect_work(colony: RefCounted, workshop: String) -> String:
	var enabled: bool = colony.call("production_enabled", workshop)
	return Text.inspection_lines({
		"kind": "building", "type": KIND, "visible": true, "state": "complete",
		"production": {
			"complete": true, "enabled": enabled,
			"remaining": colony.call("production_remaining", workshop),
			"progress": colony.call("production_progress", workshop),
			"seconds": colony.call("production_seconds", workshop),
			"status": "working" if enabled else "order off",
		},
	})


func run() -> void:
	var colony := Colony.new()
	var placed: Dictionary = colony.place_building(KIND, Vector2i(2, 3))
	if not bool(placed.get("ok", false)):
		quit(2)
		return
	var workshop := str(placed.id)
	TranslationServer.set_locale("en")
	check(not inspect_work(colony, workshop).contains("Work kept for next output:"), "an unopened order has no retained work line")
	if not colony.set_production_enabled(workshop, true, 4).ok:
		quit(2)
		return
	var required := colony.production_seconds(workshop)
	var partial := required / 2.0
	if not colony.advance_production(workshop, partial).ok:
		quit(2)
		return
	check(not inspect_work(colony, workshop).contains("Work kept for next output:"), "an active batch is not labeled paused")
	if not colony.set_production_enabled(workshop, false).ok:
		quit(2)
		return
	var en := inspect_work(colony, workshop)
	TranslationServer.set_locale("zh_CN")
	check(en.contains(EN % [partial, required]) and inspect_work(colony, workshop).contains(ZH % [partial, required])
		and colony.production_remaining(workshop) == 4 and is_equal_approx(colony.production_progress(workshop), partial),
		"paused batch exposes the exact elapsed and required work in en and zh_CN without changing its count")
	if not colony.set_production_enabled(workshop, true).ok:
		quit(2)
		return
	check(not inspect_work(colony, workshop).contains("下一次产出已保留的工时")
		and colony.production_remaining(workshop) == 4 and is_equal_approx(colony.production_progress(workshop), partial),
		"resuming hides the note and retains the work and remaining order")
	print("UF_RETAINED_WORK passed=%d total=4" % count)
	quit(0 if count == 4 else 1)
