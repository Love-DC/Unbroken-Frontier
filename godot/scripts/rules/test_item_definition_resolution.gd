extends SceneTree
## A one-process contract probe: no world clock, files, or rendering.
const Active := preload("res://scripts/rules/active_content.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Item := preload("res://scripts/world/item_types.gd")
const Food := preload("res://scripts/world/food_config.gd")
const Buildings := preload("res://scripts/world/building_types.gd")

const PLANT_PACK := "contract.plants"
const FAUNA_PACK := "contract.fauna"
const STANDALONE_PACK := "contract.items"
const CROP := "crop.contract_reed"
const DROP := "game.contract_drop"
const CAKE := "game.contract_cake"

var _failures: int = 0


func _check(assertion: bool, label: String) -> void:
	if not assertion:
		_failures += 1
		push_error("Item definition resolution: " + label)


func _manifest(id: String, content: Dictionary) -> Dictionary:
	return {"schema": 1, "id": id, "version": 1, "provider": "content",
		"default_enabled": false}.merged(content)


func _initialize() -> void:
	var seed := _manifest(PLANT_PACK, {"plants": [
		{"id": 12, "name": "Reed", "color": "#81af50", "weight": 0.35, "harvest": CROP, "nutrition": 18}]})
	var animal := _manifest(FAUNA_PACK, {"animals": [
		{"key": "contract.grazer", "species_id": 13, "name": "Grazer",
			"template": "wild_herbivore", "appearance": "coat.ochre",
			"drop": {"item": DROP, "name": "Grazer slice", "nutrition": 19, "count": 1}}]})
	var stocked := _manifest(STANDALONE_PACK, {"items": [
		{"id": CAKE, "name": "Cake", "nutrition": 32}]})
	var manifests := {PLANT_PACK: seed, FAUNA_PACK: animal, STANDALONE_PACK: stocked}
	for id: String in Mods.INSTALLED:
		manifests[id] = Mods.Catalog.read(id, true).get("data", {})
	var choices := {PLANT_PACK: true, FAUNA_PACK: true, STANDALONE_PACK: true}
	var expected_digest := JSON.stringify(animal, "", true, true).sha256_text()
	var resolved := Mods._resolve(manifests, choices)
	_check(resolved.ok, str(resolved.get("error", "manifest resolution")))
	if not resolved.ok:
		quit(1)
		return
	_check(resolved.digests[FAUNA_PACK] == expected_digest and resolved.versions[FAUNA_PACK] == 1,
		"version and raw manifest pin unchanged")
	_check(not Item.is_valid_id(CROP) and not Item.is_valid_id(DROP) and not Item.is_valid_id(CAKE),
		"validation does not activate a world")
	var prior := Active.swap(resolved.content)
	_check(Item.display_key(CROP) == "Reed" and Food.restore_for(CROP) == 18.0
		and Item.display_key(DROP) == "Grazer slice" and Food.restore_for(DROP) == 19.0
		and Item.display_key(CAKE) == "Cake" and Food.restore_for(CAKE) == 32.0,
		"same lookup provides names and nutrition for all three origins")
	_check(Food.restore_for("food.berry") == 25.0 and Food.restore_for("food.raw_meat") == 0.0
		and Active.is_registered_item(DROP) and Active.is_registered_item(CAKE)
		and not Active.is_registered_item(CROP) and not Active.is_registered_item("food.berry"),
		"native defaults and the existing manual stove-source distinction are preserved")
	_check(CROP in Buildings.storage_accepted_items("wood_storage")
		and DROP not in Buildings.storage_accepted_items("wood_storage")
		and [CROP, DROP, CAKE, "food.raw_meat"].all(
			func(id): return id in Buildings.storage_accepted_items(Buildings.TYPE_WOOD_FOOD_BIN)),
		"base warehouse and pantry acceptance rules remain distinct")
	var captured := Active.swap({})
	_check(not Item.is_valid_id(CROP) and Food.restore_for(DROP) == 0.0
		and Food.restore_for("food.meal") == 40.0,
		"another world drops the extensions but retains built-ins")
	Active.swap(captured)
	_check(Item.is_valid_id(CROP) and Food.restore_for(DROP) == 19.0
		and CAKE in Food.pantry_order(), "nested world scope restores exact definitions")
	Active.swap(prior)
	var collision := manifests.duplicate(true)
	collision[STANDALONE_PACK].items[0].id = CROP
	var against_crop := Mods._resolve(collision, choices)
	_check(not against_crop.ok and "new game.* item id" in against_crop.error,
		"standalone content cannot replace a crop")
	collision[STANDALONE_PACK].items[0].id = DROP
	var against_drop := Mods._resolve(collision, choices)
	_check(not against_drop.ok and ("duplicate item " + DROP) in against_drop.error,
		"standalone content cannot replace an animal drop")
	seed.plants[0].nutrition = true
	_check(not Mods._resolve(manifests, choices).ok, "invalid authored crop nutrition is refused")
	seed.plants[0].nutrition = 18
	animal.animals[0].drop.nutrition = 101.0
	_check(not Mods._resolve(manifests, choices).ok, "invalid authored drop nutrition is refused")
	print("UF_ITEM_DEFINITION_RESOLUTION failures=%d" % _failures)
	quit(0 if _failures == 0 else 1)
