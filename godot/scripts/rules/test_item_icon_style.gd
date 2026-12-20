extends SceneTree

const View := preload("res://scripts/world/item_view.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Definition := preload("res://scripts/rules/item_definition.gd")
const RawMeat: String = Items.ID_FOOD_RAW_MEAT

var passed: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _gate(ok: bool) -> void:
	passed += int(ok)
	print("UF_ITEM_ICON_GATE pass=%d" % int(ok))


func _run() -> void:
	var changed: bool = "--changed-json" in OS.get_cmdline_user_args()
	var style: String = "plank" if changed else "meat"
	var view := View.new()
	root.add_child(view)
	var meat_icon := view.cargo_icon(RawMeat) as AtlasTexture
	var ground: int = view.icon_column(RawMeat)
	_gate(Items.is_valid_id(RawMeat) and Items.food_restore(RawMeat) == 0.0
		and Items.food_restore(Items.ID_FOOD_BERRY) == 25.0
		and Items.icon_style(RawMeat) == style)
	_gate(ground == Definition.ICON_STYLES.find(style) and meat_icon != null
		and meat_icon.region.position.x == float(ground * 16))
	var wood_icon := view.cargo_icon(Items.ID_WOOD_PLANK) as AtlasTexture
	_gate(wood_icon != null and meat_icon != null
		and (meat_icon.region == wood_icon.region) == changed)
	_gate(Definition.parse({"id": "game.fixture", "name": "Fixture", "icon": "meat"}).get("icon", "") == "meat"
		and Definition.parse({"id": "game.fixture", "name": "Fixture", "icon": "res://foreign.png"}).has("error")
		and Definition.parse({"id": "game.fixture", "name": "Fixture", "icon": false}).has("error"))
	print("UF_ITEM_ICON_RESULT passed=%d total=4" % passed)
	quit(0 if passed == 4 else 1)
