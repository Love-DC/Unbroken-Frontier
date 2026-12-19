extends SceneTree

## Focused inspector contract: no test world, save or runtime time progression.
const Text := preload("res://scripts/ui/player_text.gd")
const Content := preload("res://scripts/rules/active_content.gd")
const Ores := preload("res://scripts/world/surface_ore.gd")
const Definition := preload("res://scripts/rules/item_definition.gd")

var passed := 0
var failed := 0


func _initialize() -> void:
	var locale := TranslationServer.get_locale()
	TranslationServer.set_locale("en")
	var prior := Content.swap({})
	var plank := {"kind": "item", "visible": true, "items": [{"item_type_id": "wood.plank", "count": 2}]}
	var iron := {"kind": "ore", "visible": true, "ore_id": Ores.ORE_IRON, "remaining": 3}
	var copper := iron.merged({"ore_id": Ores.ORE_COPPER}, true)
	var pile := {"kind": "item", "visible": true, "items": [{"item_type_id": "ore.copper", "count": 2}]}

	check(Text.inspection_lines(_pile("food.berry")).contains("Satiation restored per unit: 25")
			and Text.inspection_lines(_pile("food.meal")).contains("Satiation restored per unit: 40"),
			"native berry and meal expose their actual distinct nutrition")
	check(not Text.inspection_lines(_pile("food.raw_meat")).contains("Satiation restored per unit:")
			and not Text.inspection_lines(_pile("food.berry").merged({"visible": false}, true)).contains("Satiation"),
			"raw meat and fogged food are not advertised as edible")
	var authored := Definition.parse({"id": "game.treat", "name": "Treat", "nutrition": 31.5})
	authored.origin = "standalone"
	Content.swap({"item_definitions": {"game.treat": authored}})
	check(Text.inspection_lines(_pile("game.treat")).contains("Satiation restored per unit: 31.5"),
			"precise nutrition comes from the currently active authored profile")
	Content.swap({})

	var plank_details := Text.inspection_lines(plank)
	check(plank_details.contains("Construction uses include:") and plank_details.contains("Wood Storehouse")
			and plank_details.contains("Reinforced Storehouse"), "plank names actual building costs")
	check(not plank_details.contains("Production uses include:"), "producing a plank is not using it")
	check(Text.inspection_lines(iron).contains("Production uses include: Iron Smelter"),
			"iron vein names its real production building")
	check(Text.inspection_lines(copper).contains("Production uses include: Iron Smelter")
			and Text.inspection_lines(pile).contains("Production uses include: Iron Smelter"),
			"native copper recipe is not mistaken for unused ore")
	check(not Text.inspection_lines(copper.merged({"remaining": 0}, true)).contains("Production uses"),
			"exhausted veins have no current material")
	var fog := Text.inspection_lines(pile.merged({"visible": false}, true))
	check(not fog.contains("Production uses") and not fog.contains("Iron Smelter"), "fog hides uses")
	var mixed := pile.duplicate(true)
	mixed.items.append({"item_type_id": "wood.plank", "count": 1})
	check(not Text.inspection_lines(mixed).contains("uses include:"), "mixed pile has no misleading common use")

	Content.swap({"recipes": [
		{"id": "fixture.copper_input", "name": "Copper press", "input": {"ore.copper": 1},
			"output": {"metal.iron": 1}, "seconds": 4.0},
		{"id": "fixture.copper_output", "name": "Copper maker", "input": {"wood.log": 1},
			"output": {"ore.copper": 1}, "seconds": 4.0},
	]})
	var changed := Text.inspection_lines(pile)
	check(changed.contains("Copper press") and not changed.contains("Copper maker"),
			"only active recipe inputs count, not outputs")
	TranslationServer.set_locale("zh_CN")
	check(Text.inspection_lines(iron).contains("可用于生产：炼铁炉"), "labels localize without reindexing")
	check(Text.inspection_lines(_pile("food.berry")).contains("每份恢复 25 点饱食"), "nutrition label localizes")
	Content.swap({})
	check(not Text.inspection_lines(pile).contains("Copper press"), "previous world uses are not retained")
	Content.swap(prior)
	TranslationServer.set_locale(locale)
	print("Material inspector: %d/%d passed" % [passed, passed + failed])
	quit(1 if failed > 0 else 0)


func _pile(id: String) -> Dictionary:
	return {"kind": "item", "visible": true, "items": [{"item_type_id": id, "count": 2}]}


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)
