extends SceneTree

const Menu = preload("res://scripts/world/architect_menu.gd")
const HUD = preload("res://scripts/ui/player_hud.gd")
const EXPECTED := {
	"en": {"iron_smelter": "Iron Smelter", "mineral_depot": "Mineral Depot", "reinforced_storehouse": "Reinforced Storehouse", "thatch_roof": "Thatch Roof"},
	"zh_CN": {"iron_smelter": "炼铁炉", "mineral_depot": "矿物仓", "reinforced_storehouse": "强化材料库", "thatch_roof": "茅草屋顶"},
}

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var hud := HUD.new()
	var passed := 0
	var total := 0
	for locale in EXPECTED:
		TranslationServer.set_locale(locale)
		var rows := {}
		for category in ["structure", "function"]:
			for row in Menu.entries(category):
				rows[row["type_id"]] = row
		for id in EXPECTED[locale]:
			total += 1
			var row: Dictionary = rows.get(id, {})
			var label: String = hud.call("_architect_row_label", 9, row)
			var expected: String = EXPECTED[locale][id]
			if row.get("label", "") == expected and label.begins_with(expected + "   ") and label.ends_with(str(row.get("cost", ""))):
				passed += 1
			else:
				printerr("Unexpected architect name ", locale, " ", id, " ", label)
		# Unknown types must still get a visible identifier, not an empty name.
		total += 1
		if Menu.label_for("qa_unknown_building") == "qa_unknown_building":
			passed += 1
	hud.free()
	print("UF_ARCHITECT_INDUSTRIAL_NAMES %d/%d" % [passed, total])
	quit(0 if passed == total and total == 10 else 1)
