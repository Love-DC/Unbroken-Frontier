extends SceneTree

const Colony := preload("res://scripts/world/colony_state.gd")
var passed := 0

func check(ok: bool, label: String) -> void:
	passed += int(ok)
	print("UF_DISCARD_PAUSED_BATCH %s %s" % ["PASS" if ok else "FAIL", label])

func _initialize() -> void:
	var c := Colony.new()
	var first: Dictionary = c.place_building("wood_workshop", Vector2i(2, 3))
	var other: Dictionary = c.place_building("wood_workshop", Vector2i(8, 3))
	if not first.get("ok", false) or not other.get("ok", false):
		quit(2)
		return
	var id := str(first.id)
	var neighbor := str(other.id)
	check(not c.discard_paused_batch(id), "an unopened workshop has no batch to discard")
	c.set_production_enabled(id, true, 4)
	c.set_production_enabled(neighbor, true, 1)
	var seconds: float = c.production_seconds(id) / 2.0
	c.advance_production(id, seconds)
	check(not c.discard_paused_batch(id) and c.production_remaining(id) == 4
		and is_equal_approx(c.production_progress(id), seconds), "live order is unchanged")
	c.set_production_enabled(id, false)
	check(c.discard_paused_batch(id) and not c.production_enabled(id)
		and c.production_remaining(id) == 0 and c.production_progress(id) == 0.0,
		"paused finite batch and partial effort are cleared")
	check(not c.discard_paused_batch(id) and c.production_enabled(neighbor)
		and c.production_remaining(neighbor) == 1, "repeat is rejected and another order stays live")
	c.set_production_enabled(id, true, 1)
	check(c.production_enabled(id) and c.production_remaining(id) == 1
		and c.production_progress(id) == 0.0, "next batch starts at zero")
	print("UF_DISCARD_PAUSED_BATCH_SUMMARY passed=%d total=5" % passed)
	quit(0 if passed == 5 else 1)
