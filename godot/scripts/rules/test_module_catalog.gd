extends SceneTree

const Mods := preload("res://scripts/rules/official_mods.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const Fog := preload("res://scripts/world/fog_controller.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const FOG := "uf.fog_of_war"
const SIGHT := "demo.sight"
const MILL := "demo.mill"
const REED := "demo.reed"
const CHOICES := {FOG: false, MILL: true, REED: true, SIGHT: true}
const BASE := {"schema": 1, "version": 1, "provider": "content", "default_enabled": false}
var checks := 0
var failures := 0


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func _definitions() -> Dictionary:
	var definitions := {}
	for id: String in Mods.INSTALLED:
		var entry := Mods.Catalog.read(id, true)
		if entry.has("error"):
			push_error(str(entry.error))
			return {}
		var manifest: Dictionary = entry.data
		# Preserve the fixture fog default; unrelated official modules are inactive.
		manifest["default_enabled"] = id == FOG
		definitions[id] = manifest
	definitions.merge({
		MILL: BASE.merged({"id": MILL, "requires": {REED: 1}, "work_time_factor": 0.5,
			"recipes": [{"id": MILL, "name": "Press", "input": {"crop.reed": 3},
				"output": {"wood.plank": 1}, "seconds": 8}]}),
		REED: BASE.merged({"id": REED, "work_time_factor": 1.5, "plants": [
			{"id": 12, "name": "Reed", "weight": 0.2, "color": "#815623", "harvest": "crop.reed"}]}),
		SIGHT: BASE.merged({"provider": "visibility", "id": SIGHT,
			"visibility": {"shape": "diamond", "radius": 3}}, true),
	})
	return definitions


func _initialize() -> void:
	var base_ids := Items.all_ids()
	var builtin_ids := Items.Builtin.definitions().keys()
	builtin_ids.sort()
	_check(base_ids == builtin_ids and Items.is_valid_id("metal.iron") \
		and Items.is_valid_id("metal.copper") and not Items.is_valid_id("crop.reed"), "isolated bundled catalog")
	var definitions := _definitions()
	var plan := Mods._resolve(definitions, CHOICES)
	if not plan.ok:
		push_error(plan.error)
		quit(1)
		return
	_check(plan.order == [REED, MILL, SIGHT], "dependency order independent of file order")
	var broken := _definitions()
	broken[REED].recipes = broken[MILL].recipes.duplicate(true)
	var conflict := Mods._resolve(broken, CHOICES)
	_check(not conflict.ok and "demo.mill.json: recipes[0]" in conflict.error
		and "demo.reed.json: recipes[0]" in conflict.error, "identify both conflicting manifests")
	broken[MILL].recipes[0].id = "demo.bad-id"
	var malformed := Mods._resolve(broken, CHOICES)
	_check(not malformed.ok and malformed.error.begins_with("demo.mill.json: recipes[0].id")
		and not SIGHT in malformed.error, "file-local recipe error")
	_check(plan.content.work_time_factor == 0.75, "compose work rates")
	_check(plan.visibility.id == SIGHT, "replace official sight")
	_check(not Items.is_valid_id("crop.reed"), "resolution alone does not activate")
	var vanilla := Active.swap(plan.content)
	_check(Items.is_valid_id("crop.reed") and Items.harvest_item_id(12) == "crop.reed", "dedicated crop")
	var with_reed := base_ids.duplicate()
	with_reed.append("crop.reed")
	with_reed.sort()
	_check(Text.item_name("crop.reed") == "Reed" and Items.all_ids() == with_reed, "only the explicit crop ID joins bundled items")
	_check("crop.reed" in Buildings.storage_accepted_items("wood_storage"), "new material accepted")
	var separate := _definitions()
	separate[MILL].erase("requires")
	_check(not Mods._resolve(separate, {MILL: true}).ok, "previous world cannot satisfy a missing input")
	Active.swap(vanilla)
	_check(Items.all_ids() == base_ids and not Items.is_valid_id("crop.reed")
		and not "crop.reed" in Buildings.storage_accepted_items("wood_storage"), "clear catalog")
	var ids := Items.all_ids()
	ids.clear()
	_check(Items.all_ids() == base_ids and Items.is_valid_id("metal.iron") and not Items.is_valid_id(1), "base catalog")
	_check(not Mods._resolve(definitions, {SIGHT: true}).ok, "two visibility providers")
	_check(not Mods._resolve(definitions, {MILL: true}).ok, "missing dependency")
	for patch in [{"requires": {MILL: 1}}, {"version": 2}, {"default_enabled": true},
			{"requires": []}, {"requires": {MILL: "1"}}, {"script": "anything"}, {"plants": false},
			{"work_time_factor": 0.25}, {"work_time_factor": "2"}, {"provider": "other"}]:
		var bad := _definitions()
		bad[REED].merge(patch, true)
		_check(not Mods._resolve(bad, CHOICES).ok, "reject " + str(patch))
	for v in [{}, {"shape": "disk"}, {"shape": "circle", "radius": 0},
			{"shape": "square", "radius": 33}, {"shape": "circle", "url": "x"}]:
		var bad := _definitions()
		bad[SIGHT].visibility = v
		_check(not Mods._resolve(bad, CHOICES).ok, "reject invalid sight")
	for id in ["uf.override", "abc", "x.y.z", "a.b/", "a.1", "../x", "a.🧭"]:
		_check(not Mods.Catalog.valid_id(id), "reject " + id)
	var actor := Node2D.new()
	actor.position = Memory.tile_center_world(Vector2i(-8, -3))
	for shape in ["circle", "diamond", "square"]:
		var fog := Fog.new()
		fog.set_colonists([actor])
		fog.bind_rule({"radius": 3, "shape": shape}, 8, null)
		fog.refresh_visible()
		var expected := {"circle": 29, "diamond": 25, "square": 49}
		_check(fog.state.visible_count() == expected[shape], "actual observed tile count for " + shape)
	actor.free()
	print("[MOD_CATALOG] checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
