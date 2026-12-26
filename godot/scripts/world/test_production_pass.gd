extends SceneTree

const ProductionPass := preload("res://scripts/world/production_pass.gd")
const Settings := preload("res://scripts/world/work_settings.gd")

var reads := 0
var checks := 0
var failures := 0
var carried := 0


func cargo_of(_actor: String) -> Dictionary:
	return {"item_type_id": "wood", "count": carried} if carried > 0 else {}


func building_interact_tile(id: String) -> Vector2i:
	return Vector2i.ZERO if id == "crate" else Vector2i.ONE


func _stock(_item: String) -> Dictionary:
	reads += 1
	return {"owner": {"crate": ""}, "free": {"crate": 2}, "physical": {"crate": 2}}


func _ground(workshop: String, _key: String, _item: String, _count: int) -> Dictionary:
	return {"ground": workshop}


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _initialize() -> void:
	var policy := Settings.new()
	policy.seed_shared_profile("Production", ["worker"], {Settings.JOB_PRODUCTION: 1})
	var inputs := {"item": "wood", "count": 2}
	var batch := ProductionPass.new(self, policy, {}, {}, 0, _stock)
	var first := batch.candidate(["worker"], "A", inputs, _ground)
	var second := batch.candidate(["worker"], "B", inputs, _ground)
	_check(first.get("storage") == "crate" and first.get("count") == 2, "first bench takes shared stock")
	_check(second == {"ground": "B"}, "second bench falls back to ground")
	_check(reads == 1, "one ownership scan per item")

	carried = 1
	batch = ProductionPass.new(self, policy, {}, {}, 1, _stock)
	first = batch.candidate(["worker"], "B", inputs, _ground)
	second = batch.candidate(["worker"], "A", inputs, _ground)
	_check(first.get("carrier") == "worker" and first.get("count") == 1, "resume partial cargo next pass")
	_check(second == {"ground": "A"}, "continuation cannot be offered twice")
	_check(reads == 2, "refresh ownership on next pass")

	carried = 2
	batch = ProductionPass.new(self, policy, {}, {}, 2, _stock)
	first = batch.candidate(["worker"], "A", inputs, _ground)
	_check(first.get("work_kind") == "produce" and first.get("carrier") == "worker", "use complete cargo")
	_check(reads == 2, "complete cargo needs no crate scan")
	print("[PRODUCTION_PASS] passed=%d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
