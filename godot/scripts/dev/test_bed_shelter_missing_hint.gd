extends SceneTree

const Colony := preload("res://scripts/world/colony_state.gd")
const Text := preload("res://scripts/ui/player_text.gd")
const BED := Vector2i(10, 10)
var passed := 0

func place(c: RefCounted, kind: String, tile: Vector2i) -> String:
	return str(c.call("place_building", kind, tile).get("id", ""))

func check(ok: bool, label: String) -> void:
	passed += int(ok)
	print("UF_BED_SHELTER_HINT %s %s" % ["PASS" if ok else "FAIL", label])

func inspection(c: RefCounted, id: String, visible := true) -> String:
	var target := {"kind": "building", "visible": visible, "type": "wood_bed",
		"state": "complete", "room": c.call("room_at", BED)}
	if bool(c.call("bed_is_sheltered", id)):
		target["bed_shelter_bonus"] = 10
	return Text.inspection_lines(target)

func _initialize() -> void:
	var c := Colony.new()
	var id := place(c, "wood_bed", BED)
	if id.is_empty():
		quit(2)
		return
	TranslationServer.set_locale("en")
	check(inspection(c, id).contains("finish the walls or doors")
		and not inspection(c, id, false).contains("No bed shelter bonus"), "open ground explains shelter only while visible")
	var wall := ""
	for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i(-1, 1), Vector2i(1, 1), Vector2i(0, 2)]:
		wall = place(c, "wood_door" if direction == Vector2i.LEFT else "wood_wall", BED + direction)
		if wall.is_empty():
			quit(2)
			return
	check(inspection(c, id).contains("uncovered room squares: 2"), "enclosed unroofed room shows two uncovered cells")
	var roof := place(c, "wood_roof", BED)
	var p: Dictionary = c.place_blueprint("wood_roof", BED + Vector2i.DOWN)
	TranslationServer.set_locale("zh_CN")
	check(not roof.is_empty() and p.get("ok", false)
		and inspection(c, id).contains("还有 1 个房间格未盖好屋顶"), "a real pending roof stays missing in Chinese")
	c.deliver_material(str(p.id), "wood.log", 1)
	c.advance_construction(str(p.id), 1000.0)
	var covered := inspection(c, id)
	check(covered.contains("10") and not covered.contains("没有床位遮蔽加成")
		and bool(c.bed_is_sheltered(id)), "fully roofed room switches to the actual bonus")
	c.remove_building(wall)
	TranslationServer.set_locale("en")
	check(inspection(c, id).contains("finish the walls or doors")
		and not bool(c.bed_is_sheltered(id)), "opening a wall restores the enclosure reason")
	print("UF_BED_SHELTER_HINT_SUMMARY passed=%d total=5" % passed)
	quit(0 if passed == 5 else 1)
