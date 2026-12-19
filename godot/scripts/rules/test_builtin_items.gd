extends SceneTree

## godot --headless --path godot --script res://scripts/rules/test_builtin_items.gd
const Items := preload("res://scripts/world/item_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Active := preload("res://scripts/rules/active_content.gd")
const Builtin := preload("res://scripts/rules/builtin_items.gd")
var failures := 0
var checks := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--changed-bundled-nutrition"]):
		check(Food.restore_for(Items.ID_FOOD_BERRY) == 31.0
				and Food.restore_for(Items.ID_FOOD_MEAL) == 40.0,
				"runtime reads deliberately changed bundled nutrition in fresh process")
		print("Changed bundled nutrition: %d/%d passed" % [checks - failures, checks])
		quit(1 if failures else 0)
		return
	var expected := {
		"ore.iron": "iron ore", "ore.copper": "copper ore", "plant.material": "plant fibre",
		"wood.log": "wood", "food.berry": "berries", "food.meal": "meal",
		"food.raw_meat": "Raw meat", "wood.plank": "plank",
		"metal.iron": "iron ingot", "metal.copper": "copper ingot",
	}
	var expected_ids := expected.keys()
	expected_ids.sort()
	check(Builtin.error().is_empty() and Items.all_ids() == expected_ids, "all exact stable base IDs")
	for id: String in expected:
		check(Items.is_builtin(id) and Items.display_key(id) == expected[id], "preserved name: " + id)
	check(Food.restore_for("food.berry") == 25.0 and Food.restore_for("food.meal") == 40.0,
			"JSON nutrition seen by FoodConfig")
	check(Food.restore_for("food.raw_meat") == 0.0 and Food.pantry_order() == ["food.meal", "food.berry"],
			"raw meat still not edible, pantry preference unchanged")
	var text := FileAccess.get_file_as_string(Builtin.PATH)
	var changed: Dictionary = JSON.parse_string(text)
	for row: Dictionary in changed.items:
		if row.id == "food.berry":
			row.nutrition = 31
	var fixture := Builtin.parse_json(JSON.stringify(changed))
	check(not fixture.has("error") and fixture.items["food.berry"].profile.restore == 31.0,
			"same bundled loader consumes changed numeric data")
	check(Builtin.parse_json('{"items":[{"id":"test.item","name":"Test","nutrition":0}]}').has("error"),
			"invalid bundled nutrition rejected")
	var manifests := {}
	for id: String in Mods.INSTALLED:
		manifests[id] = Mods.Catalog.read(id, true).data
	var pack := {"schema": 1, "id": "game.fixture", "version": 1, "provider": "content",
			"default_enabled": false, "items": [{"id": "game.test_food", "name": "Fixture meal", "nutrition": 31}]}
	manifests[pack.id] = pack
	var plan := Mods._resolve(manifests, {"game.fixture": true})
	check(plan.ok, "valid MOD item resolved")
	if plan.ok:
		var previous := Active.swap(plan.content)
		check(Items.display_key("game.test_food") == "Fixture meal"
				and Food.restore_for("game.test_food") == 31.0, "shared validation and runtime lookups")
		check(Food.pantry_order() == ["food.meal", "food.berry", "game.test_food"],
				"MOD food follows base pantry preferences")
		Active.swap(previous)
	pack.items[0].id = "food.berry"
	check(not Mods._resolve(manifests, {"game.fixture": true}).ok, "MOD cannot replace base item")
	pack.items[0].id = "game.test_food"
	pack.items[0].nutrition = 0
	check(not Mods._resolve(manifests, {"game.fixture": true}).ok, "MOD malformed nutrition rejected")
	print("Builtin item definitions: %d/%d passed" % [checks - failures, checks])
	quit(1 if failures else 0)


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)
