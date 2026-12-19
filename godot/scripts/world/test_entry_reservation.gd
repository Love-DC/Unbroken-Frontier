extends SceneTree
const C = preload("res://scripts/world/colony_state.gd")
const STORE := Vector2i(-8, 9)
const ENTRY := Vector2i(-8, 10)
var failures := 0
var total := 0
func _initialize() -> void:
	run.call_deferred()
func ck(ok: bool, tag: String) -> void:
	total += 1
	print("PASS " if ok else "FAIL ", tag)
	if not ok:
		failures += 1
func run() -> void:
	for blueprint in [false, true]:
		var c := C.new()
		var storage := c.place_blueprint("wood_storage", STORE) if blueprint else c.place_building("wood_storage", STORE)
		ck(bool(storage.ok), "storage setup")
		var preview := c.can_place("wood_workshop", ENTRY)
		var commit := c.place_blueprint("wood_workshop", ENTRY)
		ck(not preview.ok and not commit.ok and preview.error == commit.error, "preview/commit reserve prior entrance")
		var shifted := C.new()
		shifted.place_building("wood_storage", STORE)
		ck(not shifted.can_place("wood_workshop", ENTRY + Vector2i.LEFT).ok, "second footprint cell covers entrance")
		var clear := C.new()
		clear.place_building("wood_storage", STORE)
		ck(clear.can_place("wood_workshop", ENTRY + Vector2i.DOWN).ok, "nearby clear layout accepted")
		ck(clear.can_place("wood_door", ENTRY).ok and clear.can_place("wood_floor", ENTRY).ok, "door and floor permitted")
		clear.remove_building("building:1", true)
		ck(clear.can_place("wood_workshop", ENTRY).ok, "removing storage frees entrance")
	var roof_colony := C.new()
	roof_colony.place_building("wood_storage", STORE)
	for tile in [STORE + Vector2i.UP, STORE + Vector2i.LEFT, STORE + Vector2i.RIGHT, ENTRY + Vector2i.LEFT, ENTRY + Vector2i.RIGHT, ENTRY + Vector2i.DOWN]:
		roof_colony.place_building("wood_wall", tile)
	ck(bool(roof_colony.room_at(ENTRY).get("enclosed", false)), "fixture really is enclosed")
	ck(roof_colony.can_place("wood_roof", ENTRY).ok, "roof over enclosed entrance permitted")
	var legacy := C.new()
	ck(bool(legacy.place_building("wood_workshop", ENTRY).ok) and bool(legacy.place_building("wood_storage", STORE).ok), "legacy fixture contains both previously accepted buildings")
	var old_payload := legacy.serialize()
	var restored := C.new()
	ck(restored.deserialize(old_payload) and restored.serialize() == old_payload, "legacy overlap remains loadable and unchanged")
	print("ENTRY_RESERVATION_RESULT ", total-failures, "/", total)
	quit(1 if failures else 0)
