extends SceneTree

## godot --headless --path godot --script res://scripts/rules/test_recipe_extension.gd
const Validate := preload("res://scripts/rules/recipe_extension.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Colony := preload("res://scripts/world/colony_state.gd")
const Menu := preload("res://scripts/world/architect_menu.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const PRESS := {"id": "reed.press", "name": "Reed press",
	"input": {"plant.material": 2}, "output": {"wood.plank": 1}, "seconds": 5}
const MILL := {"id": "reed.mill", "name": "Reed mill",
	"input": {"wood.log": 1}, "output": {"plant.material": 2}, "seconds": 3}
var checks := 0
var failures := 0


func _initialize() -> void:
	var rows: Array = JSON.parse_string(JSON.stringify([MILL, PRESS]))
	_check(Validate.validate(rows).is_empty(), "valid JSON including integral floats")
	_check(not Validate.validate([MILL, MILL]).is_empty(), "duplicate across packs")
	var overflow := []
	for i in 33:
		overflow.append(MILL.merged({"id": "reed.mill%d" % i}, true))
	_check(Validate.validate(overflow).is_empty(), "past the old fixed table")
	var original := Menu.entries("function")
	Active.swap({"recipes": overflow})
	var large := Menu.entries("function")
	_check(large.size() == original.size() + 33 and large.is_read_only() and large[0].is_read_only()
		and is_same(large, Menu.entries("function")) and Recipes.recipe_for_building("reed.mill32") == "reed.mill32",
		"immutable world index")
	Active.swap({})
	_check(Menu.entries("function") == original and Recipes.recipe_for_building("reed.mill32") == "", "release world")
	for patch in [
		{"id": "plank"}, {"id": "wood_workshop"}, {"id": "uf.forge"}, {"id": "../forge"},
		{"id": null}, {"name": ""}, {"name": "a\nb"}, {"name": "1234567890123"},
		{"script": "unused"}, {"input": []}, {"input": {}}, {"input": {"fake": 1}},
		{"output": {"wood.log": 1, "food.berry": 1}}, {"output": {"plant.material": 1}},
		{"input": {"wood.log": 0.5}}, {"input": {"wood.log": 61}}, {"input": {"wood.log": "1"}},
		{"output": {"wood.log": -1}}, {"seconds": 0}, {"seconds": NAN}, {"seconds": true},
	]:
		_check(not Validate.validate([PRESS.merged(patch, true)]).is_empty(), str(patch))
	_check(not Buildings.is_known(PRESS.id) and not Recipes.is_known(PRESS.id), "inactive")
	var vanilla := Active.swap({"recipes": rows, "work_time_factor": 0.5})
	_check(Recipes.recipe_for_building(PRESS.id) == PRESS.id
		and Recipes.input_item(PRESS.id) == Recipes.output_item(MILL.id)
		and Recipes.input_count(PRESS.id) == Recipes.output_count(MILL.id), "chain")
	_check(Recipes.seconds_of(PRESS.id) == 2.5 and Recipes.seconds_of("plank") == 2, "work rate")
	_check(Menu.label_for(PRESS.id) == PRESS.name and Text.building_name(MILL.id) == MILL.name,
		"menu and in-world labels")
	_check(Buildings.storage_accepted_items("wood_storehouse").has("plant.material"), "fibre")
	var colony := Colony.new()
	var press: String = colony.place_blueprint(PRESS.id, Vector2i.ZERO).get("id", "")
	_check(press != "" and colony.missing_materials(press) == {"wood.log": 8}
		and not colony.set_production_enabled(press, true, 1).ok, "real blueprint")
	_check(colony.deliver_material(press, "wood.log", 8).ok and colony.advance_construction(press, 10).ok
		and colony.is_complete(press), "construction")
	_check(colony.set_production_enabled(press, true, 1).ok
		and not colony.advance_production(press, 2).completed, "partial production")
	var snapshot: Dictionary = JSON.parse_string(JSON.stringify(colony.serialize()))
	var content := Active.swap(vanilla)
	_check(not Recipes.is_known(PRESS.id) and not Buildings.is_placeable(PRESS.id)
		and not Buildings.storage_accepted_items("wood_storage").has("plant.material")
		and Recipes.seconds_of("plank") == 4, "deactivation")
	var loaded := Colony.new()
	_check(not loaded.deserialize(snapshot), "unavailable workshop fails closed")
	Active.swap(content)
	_check(loaded.deserialize(snapshot) and loaded.production_progress(press) == 2
		and loaded.advance_production(press, 0.5).completed, "resume at adjusted duration")
	Active.swap(vanilla)
	print("Recipe extension: %d/%d passed" % [checks - failures, checks])
	quit(1 if failures else 0)


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)
