extends Node

## Issue #30 verification driver: colonist cargo (pick up / carry / drop).
##
## Modes (--uf-cargo-mode=):
##   unit           pure data: cargo ledger, capacity, schema 2 round-trip and the
##                  schema 1 -> 2 migration, plus every rejection path;
##   scene          the real colony controller: atomic transfers, competition,
##                  negative coordinates, cross-chunk, unload/reload, in-process
##                  save -> load, and the right-click / G interaction;
##   persist_write  real world -> pick up -> drop some -> save to disk;
##   persist_read   NEW process: load that slot and compare ground + carried;
##   shot           real 1280x720 window through the main menu, with real input.
##
## The exit code is the verdict (0 pass, 2 failure, 3 missing precondition).
## No marker string inside a log is ever parsed.

const ItemTypesScript = preload("res://scripts/world/item_types.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const ChunkCoordsScript = preload("res://scripts/world/chunk_coords.gd")
const ChunkDataScript = preload("res://scripts/world/chunk_data.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const REPORT_PATH: String = "user://issue30_report.json"
const EXPECTED_PATH: String = "user://issue30_expected.json"
const SLOT: String = "issue30_cargo"
const SHOT_PREFIX_FALLBACK: String = "user://"

const MAIN_MENU_PATH: String = "res://scenes/menus/main_menu/main_menu.tscn"
const COLONY_SCENE: String = "res://scenes/game/colony_world.tscn"
## Ground items are addressed in tiles; the art and the game both use 16 px.
const TILE_PX: float = 16.0

## Walkable land near the origin colonists; the generator makes this a grass
## region, and the 8-tile vision radius covers all of them.
const TILE_A := Vector2i(3, 1)
const TILE_B := Vector2i(5, 1)
## Chunk (-1, 0): tile x in [-32, 0). Exercises negative world coordinates.
const TILE_NEG := Vector2i(-2, 1)
## Chunk (1, 0): the neighbour of the start chunk, so "drop across a chunk
## border" is a real chunk boundary and not just a distant coordinate.
const TILE_CROSS := Vector2i(33, 2)
## Somewhere inside the start chunk that no assertion looks at, used to park a
## carried stack when a later step needs an empty-handed colonist. Dumping there
## is a real drop through ChunkData, not a discard.
const TILE_DUMP := Vector2i(7, 3)
## Dedicated tile for the two-colonist race.
const TILE_RACE := Vector2i(9, 3)

var _controller: Object = null
var _mode: String = "unit"
var _head: String = ""
var _shot_prefix: String = ""
var _is_proxy: bool = false
var _checks: Array = []
var _failed: int = 0
var _report: Dictionary = {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-cargo-mode="):
			_mode = str(arg.trim_prefix("--uf-cargo-mode="))
		elif arg.begins_with("--uf-head="):
			_head = str(arg.trim_prefix("--uf-head="))
		elif arg.begins_with("--uf-cargo-shot-prefix="):
			_shot_prefix = str(arg.trim_prefix("--uf-cargo-shot-prefix="))
	_controller = get_parent()
	_report = {
		"mode": _mode,
		"head": _head,
		"godot": Engine.get_version_info().get("string", "unknown"),
		"os": OS.get_name(),
		"checks": _checks,
		"ok": false,
	}
	call_deferred("_dispatch")


func _dispatch() -> void:
	match _mode:
		"unit":
			_run_unit()
		"scene":
			await _run_scene()
		"persist_write":
			await _run_persist_write()
		"persist_read":
			await _run_persist_read()
		"shot":
			# change_scene_to_file() frees whichever node is the current scene, and
			# this driver lives in that scene. The run therefore moves to a proxy
			# node parked on the tree root before the first scene change.
			if not _is_proxy:
				_spawn_proxy()
				return
			await _run_shot()
		_:
			_check("known_mode", false, "unknown mode '%s'" % _mode)
	_finish()


## Start the same driver again as a child of the tree root, which survives
## change_scene_to_file().
func _spawn_proxy() -> void:
	var proxy := Node.new()
	proxy.name = "CargoShotDriver"
	proxy.set_script(get_script())
	proxy.set("_is_proxy", true)
	proxy.set("_mode", "shot")
	proxy.set("_head", _head)
	proxy.set("_shot_prefix", _shot_prefix)
	get_tree().root.add_child(proxy)


func _finish() -> void:
	_report["ok"] = _failed == 0 and _checks.size() > 0
	_report["passed"] = _checks.size() - _failed
	_report["failed"] = _failed
	_write_json(REPORT_PATH, _report)
	print("[CARGO_RESULT] mode=%s ok=%s passed=%d failed=%d exit=%d head=%s"
		% [_mode, str(_report["ok"]).to_lower(), int(_report["passed"]), _failed,
			0 if _report["ok"] else 2, _head])
	var code: int = 0 if bool(_report["ok"]) else 2
	if _checks.is_empty():
		code = 3
	await _wait_frames(3)
	get_tree().quit(code)


func _check(name: String, ok: bool, detail: String = "") -> bool:
	if not ok:
		_failed += 1
	_checks.append({"name": name, "ok": ok, "detail": detail})
	print("[CARGO_CHECK] %s=%s%s" % [name, str(ok).to_lower(), ("  " + detail) if detail != "" else ""])
	return ok


func _write_json(path: String, data: Dictionary) -> bool:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	return true


func _read_json(path: String) -> Variant:
	var text: String = _read_text(path)
	if text == "":
		return null
	return JSON.parse_string(text)


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text: String = f.get_as_text()
	f.close()
	return text


func _write_text(path: String, text: String) -> bool:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


func _wait_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _wait_until(predicate: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		if bool(predicate.call()):
			return true
		await get_tree().process_frame
	return bool(predicate.call())


func _item_total(items: Array) -> int:
	var total: int = 0
	for stack_v in items:
		total += int((stack_v as Dictionary).get("count", 0))
	return total


func _type_total(items: Array, type_id: String) -> int:
	var total: int = 0
	for stack_v in items:
		if str((stack_v as Dictionary).get("item_type_id", "")) == type_id:
			total += int((stack_v as Dictionary).get("count", 0))
	return total


# ---------------------------------------------------------------------------
# unit: cargo ledger + schema migration, no world
# ---------------------------------------------------------------------------

func _valid_payload() -> Dictionary:
	var colony: Object = ColonyStateScript.new()
	return colony.call("serialize")


func _accepts(payload: Variant) -> bool:
	var probe: Object = ColonyStateScript.new()
	return bool(probe.call("deserialize", payload))


func _cargo_payload(held: Array, next_id: int = 1) -> Dictionary:
	var base: Dictionary = _valid_payload()
	base["cargo"] = {"next_cargo_id": next_id, "held": held}
	return base


func _v1_payload(extra_cargo: bool = false) -> Dictionary:
	# A real MVP-02C-A payload: schema 1, no cargo field at all.
	var base: Dictionary = _valid_payload()
	base["schema_version"] = 1
	base.erase("cargo")
	if extra_cargo:
		base["cargo"] = {"next_cargo_id": 1, "held": []}
	return base


func _run_unit() -> void:
	var colony: Object = ColonyStateScript.new()
	_check("schema_is_2", ColonyStateScript.SCHEMA_VERSION == 2, "schema=%d" % ColonyStateScript.SCHEMA_VERSION)
	_check("legacy_schema_is_1", ColonyStateScript.LEGACY_SCHEMA_VERSION == 1)
	_check("capacity_within_stack_limit",
		ItemTypesScript.CARRY_CAPACITY >= 1 and ItemTypesScript.CARRY_CAPACITY <= ItemTypesScript.MAX_STACK_COUNT,
		"capacity=%d max_stack=%d" % [ItemTypesScript.CARRY_CAPACITY, ItemTypesScript.MAX_STACK_COUNT])

	# --- basic add / merge / remove ---
	_check("cargo_starts_empty", colony.call("cargo_holder_ids").is_empty() and colony.call("cargo_total") == 0)
	var added: Dictionary = colony.call("add_cargo", "Colonist0", ItemTypesScript.ID_IRON_ORE, 12)
	_check("add_cargo_ok", bool(added.get("ok", false)), str(added))
	var cargo_id: String = str(added.get("cargo_id", ""))
	_check("cargo_id_uses_own_namespace", cargo_id.begins_with(ColonyStateScript.CARGO_ID_PREFIX), cargo_id)
	_check("cargo_id_is_not_a_ground_stack_id", not cargo_id.begins_with("s:"), cargo_id)
	_check("cargo_total_after_add", int(colony.call("cargo_total")) == 12)

	var merged: Dictionary = colony.call("add_cargo", "Colonist0", ItemTypesScript.ID_IRON_ORE, 8)
	_check("merge_same_type_keeps_id",
		bool(merged.get("ok", false)) and str(merged.get("cargo_id")) == cargo_id
		and int(colony.call("carried_count", "Colonist0")) == 20, str(merged))

	var second: Dictionary = colony.call("add_cargo", "Colonist0", ItemTypesScript.ID_COPPER_ORE, 1)
	_check("refuses_second_item_type", not bool(second.get("ok", false)), str(second.get("error", "")))
	_check("refusal_left_count_untouched", int(colony.call("carried_count", "Colonist0")) == 20)

	# --- capacity ---
	var gate: Dictionary = colony.call("can_accept_cargo", "Colonist1", ItemTypesScript.ID_IRON_ORE, 999)
	_check("capacity_gate_clamps", bool(gate.get("ok", false))
		and int(gate.get("accepted", 0)) == ItemTypesScript.CARRY_CAPACITY, str(gate))
	var filled: Dictionary = colony.call("add_cargo", "Colonist1", ItemTypesScript.ID_IRON_ORE, ItemTypesScript.CARRY_CAPACITY)
	_check("fill_to_capacity", bool(filled.get("ok", false))
		and int(colony.call("carried_count", "Colonist1")) == ItemTypesScript.CARRY_CAPACITY, str(filled))
	var over: Dictionary = colony.call("add_cargo", "Colonist1", ItemTypesScript.ID_IRON_ORE, 1)
	_check("capacity_full_refused", not bool(over.get("ok", false)), str(over.get("error", "")))

	# --- partial / full removal ---
	var partial: Dictionary = colony.call("remove_cargo", "Colonist0", 5)
	_check("partial_remove_ok", bool(partial.get("ok", false))
		and int(partial.get("remaining", -1)) == 15, str(partial))
	_check("partial_remove_keeps_cargo_id",
		str(colony.call("cargo_id_of", "Colonist0")) == cargo_id)
	var too_much: Dictionary = colony.call("remove_cargo", "Colonist0", 99)
	_check("remove_more_than_held_refused", not bool(too_much.get("ok", false)), str(too_much.get("error", "")))
	_check("refused_remove_left_count", int(colony.call("carried_count", "Colonist0")) == 15)
	var cleared: Dictionary = colony.call("remove_cargo", "Colonist0", 15)
	_check("full_remove_empties", bool(cleared.get("ok", false))
		and colony.call("cargo_of", "Colonist0").is_empty() and int(cleared.get("remaining", -1)) == 0, str(cleared))
	var re_add: Dictionary = colony.call("add_cargo", "Colonist0", ItemTypesScript.ID_IRON_ORE, 3)
	_check("retired_cargo_id_is_not_reused",
		str(re_add.get("cargo_id", "")) != cargo_id, "%s vs %s" % [str(re_add.get("cargo_id", "")), cargo_id])

	# --- serialize / deserialize round-trip ---
	var payload: Dictionary = colony.call("serialize")
	_check("serialize_schema_2", int(payload.get("schema_version", -1)) == 2)
	_check("serialize_carries_cargo", payload.has("cargo")
		and (payload["cargo"] as Dictionary).has("held")
		and (payload["cargo"] as Dictionary).has("next_cargo_id"))
	var restored: Object = ColonyStateScript.new()
	_check("roundtrip_accepted", bool(restored.call("deserialize", payload)), str(restored.get("last_error")))
	_check("roundtrip_cargo_equal",
		int(restored.call("cargo_total")) == int(colony.call("cargo_total"))
		and str(restored.call("cargo_id_of", "Colonist0")) == str(colony.call("cargo_id_of", "Colonist0"))
		and int(restored.call("carried_count", "Colonist0")) == int(colony.call("carried_count", "Colonist0")))
	_check("roundtrip_preserves_next_id",
		int((restored.call("serialize")["cargo"] as Dictionary).get("next_cargo_id", 0))
		== int((payload["cargo"] as Dictionary).get("next_cargo_id", -1)))

	# --- schema 1 migration ---
	var v1: Dictionary = _v1_payload()
	var migrated: Object = ColonyStateScript.new()
	_check("v1_payload_accepted", bool(migrated.call("deserialize", v1)), str(migrated.get("last_error")))
	_check("v1_migrates_to_empty_cargo", migrated.call("cargo_holder_ids").is_empty()
		and int(migrated.call("cargo_total")) == 0)
	var rewritten: Dictionary = migrated.call("serialize")
	_check("v1_rewrites_as_schema_2", int(rewritten.get("schema_version", -1)) == 2 and rewritten.has("cargo"))
	_check("v1_with_cargo_rejected", not _accepts(_v1_payload(true)), "a schema 1 file must not smuggle cargo")

	# --- rejection paths ---
	var ok_entry: Dictionary = {"cargo_id": "cargo:1", "holder_id": "Colonist0",
		"item_type_id": ItemTypesScript.ID_IRON_ORE, "count": 5}
	_check("cargo_payload_baseline_ok", _accepts(_cargo_payload([ok_entry], 2)), "baseline")
	_check("duplicate_cargo_id_rejected", not _accepts(_cargo_payload([
		ok_entry, {"cargo_id": "cargo:1", "holder_id": "Colonist1",
			"item_type_id": ItemTypesScript.ID_COPPER_ORE, "count": 1}], 2)))
	_check("duplicate_holder_rejected", not _accepts(_cargo_payload([
		ok_entry, {"cargo_id": "cargo:2", "holder_id": "Colonist0",
			"item_type_id": ItemTypesScript.ID_COPPER_ORE, "count": 1}], 3)))
	_check("zero_count_rejected", not _accepts(_cargo_payload([
		{"cargo_id": "cargo:1", "holder_id": "Colonist0",
			"item_type_id": ItemTypesScript.ID_IRON_ORE, "count": 0}], 2)))
	_check("over_stack_count_rejected", not _accepts(_cargo_payload([
		{"cargo_id": "cargo:1", "holder_id": "Colonist0",
			"item_type_id": ItemTypesScript.ID_IRON_ORE, "count": ItemTypesScript.MAX_STACK_COUNT + 1}], 2)))
	_check("fractional_count_rejected", not _accepts(_cargo_payload([
		{"cargo_id": "cargo:1", "holder_id": "Colonist0",
			"item_type_id": ItemTypesScript.ID_IRON_ORE, "count": 1.5}], 2)))
	_check("unknown_item_type_rejected", not _accepts(_cargo_payload([
		{"cargo_id": "cargo:1", "holder_id": "Colonist0",
			"item_type_id": "wood.log", "count": 1}], 2)))
	_check("malformed_cargo_id_rejected", not _accepts(_cargo_payload([
		{"cargo_id": "cargo:01", "holder_id": "Colonist0",
			"item_type_id": ItemTypesScript.ID_IRON_ORE, "count": 1}], 2)))
	_check("ground_stack_id_rejected", not _accepts(_cargo_payload([
		{"cargo_id": "s:0:0:5:ore.iron:1", "holder_id": "Colonist0",
			"item_type_id": ItemTypesScript.ID_IRON_ORE, "count": 1}], 2)))
	_check("empty_holder_rejected", not _accepts(_cargo_payload([
		{"cargo_id": "cargo:1", "holder_id": "",
			"item_type_id": ItemTypesScript.ID_IRON_ORE, "count": 1}], 2)))
	_check("counter_not_ahead_rejected", not _accepts(_cargo_payload([ok_entry], 1)))
	_check("missing_cargo_field_rejected", not _accepts(_erased(_valid_payload(), "cargo")))
	_check("cargo_not_object_rejected", not _accepts(_mutated(_valid_payload(), "cargo", [])))

	# --- holder validation is the controller's job ---
	var holder_probe: Object = ColonyStateScript.new()
	holder_probe.call("add_cargo", "Colonist0", ItemTypesScript.ID_IRON_ORE, 1)
	_check("unknown_holder_rejected",
		str(holder_probe.call("validate_cargo_holders", ["Colonist1"])) != "")
	_check("known_holder_accepted",
		str(holder_probe.call("validate_cargo_holders", ["Colonist0", "Colonist1"])) == "")

	# --- refused calls are no-ops ---
	# An over-capacity request is NOT refused: add_cargo accepts what fits, which
	# is what makes partial pickups work. Only the calls below are pure refusals.
	var stable: Object = ColonyStateScript.new()
	stable.call("add_cargo", "Colonist0", ItemTypesScript.ID_IRON_ORE, 4)
	var before: Dictionary = stable.call("serialize")
	stable.call("add_cargo", "Colonist0", ItemTypesScript.ID_COPPER_ORE, 4)
	stable.call("remove_cargo", "Colonist0", 99)
	stable.call("add_cargo", "", ItemTypesScript.ID_IRON_ORE, 4)
	stable.call("add_cargo", "Colonist0", "wood.log", 1)
	_check("refusals_do_not_mutate",
		JSON.stringify(before) == JSON.stringify(stable.call("serialize")),
		"state must be byte-identical after refused calls")

	# A stack filled to the ceiling refuses one more unit and stays identical.
	var ceiling: Object = ColonyStateScript.new()
	ceiling.call("add_cargo", "Colonist0", ItemTypesScript.ID_IRON_ORE, ItemTypesScript.CARRY_CAPACITY)
	var ceiling_before: Dictionary = ceiling.call("serialize")
	_check("ceiling_add_rejected",
		not bool((ceiling.call("add_cargo", "Colonist0", ItemTypesScript.ID_IRON_ORE, 1) as Dictionary).get("ok", false)))
	_check("ceiling_add_does_not_mutate",
		JSON.stringify(ceiling_before) == JSON.stringify(ceiling.call("serialize")))


func _mutated(source: Dictionary, key: String, value: Variant) -> Dictionary:
	var copy: Dictionary = source.duplicate(true)
	copy[key] = value
	return copy


func _erased(source: Dictionary, key: String) -> Dictionary:
	var copy: Dictionary = source.duplicate(true)
	copy.erase(key)
	return copy


# ---------------------------------------------------------------------------
# scene: real controller
# ---------------------------------------------------------------------------

func _world() -> Object:
	return _controller


func _ground(world_tile: Vector2i) -> Array:
	return (_controller.call("ground_items_at", world_tile).get("items", []) as Array)


func _seed(world_tile: Vector2i, type_id: String, count: int) -> bool:
	var result: Dictionary = _controller.call("debug_add_ground_items", world_tile, type_id, count)
	return bool(result.get("ok", false))


func _carried(colonist_id: String) -> int:
	return int(_controller.call("carried_count_of", colonist_id))


func _reveal(world_tile: Vector2i) -> void:
	# Fog is refreshed from the real controller, so a teleport plus a few frames
	# is what makes a tile genuinely visible to the interaction path.
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(world_tile))
	await _wait_frames(4)


## Give a colonist empty hands without cheating: the carried stack is really
## dropped into the world at a tile nothing else asserts on.
func _empty_carry(index: int) -> int:
	var cid: String = str(_controller.call("colonist_id_of", index))
	var held: int = _carried(cid)
	if held > 0:
		var result: Dictionary = _controller.call("drop_cargo_for", cid, TILE_DUMP, true)
		if not bool(result.get("ok", false)):
			_check("empty_carry_drop_%d" % index, false, str(result))
	await _wait_frames(2)
	return held


func _run_scene() -> void:
	if _controller == null:
		_check("controller_present", false, "no parent controller")
		return
	await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	_check("world_ready", bool(_controller.call("chunk_active", Vector2i.ZERO)))
	_check("colonist_count", int(_controller.call("get_colonist_count")) >= 2,
		"count=%d" % int(_controller.call("get_colonist_count")))

	var c0: String = str(_controller.call("colonist_id_of", 0))
	var c1: String = str(_controller.call("colonist_id_of", 1))
	_check("stable_ids_distinct", c0 != "" and c1 != "" and c0 != c1, "%s / %s" % [c0, c1])

	# --- full pickup ---
	await _reveal(TILE_A)
	_check("seed_ground_A", _seed(TILE_A, ItemTypesScript.ID_IRON_ORE, 10))
	var ground_before: int = _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE)
	var result: Dictionary = _controller.call("pickup_from_tile", c0, TILE_A, -1)
	_check("full_pickup_ok", bool(result.get("ok", false)) and int(result.get("taken", 0)) == 10, str(result))
	_check("full_pickup_ground_empty", _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) == 0)
	_check("full_pickup_carried", _carried(c0) == 10, "carried=%d" % _carried(c0))
	_check("conservation_after_pickup",
		_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) + _carried(c0) == ground_before)

	# --- drop ---
	var dropped: Dictionary = _controller.call("drop_cargo_for", c0)
	_check("drop_ok", bool(dropped.get("ok", false)) and int(dropped.get("dropped", 0)) == 10, str(dropped))
	_check("drop_clears_cargo", _carried(c0) == 0)
	_check("drop_restores_ground", _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) == 10)
	_check("conservation_after_drop",
		_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) + _carried(c0) == ground_before)
	var drop_empty: Dictionary = _controller.call("drop_cargo_for", c0)
	_check("drop_with_nothing_refused", not bool(drop_empty.get("ok", false)), str(drop_empty.get("error", "")))

	# --- partial pickup against capacity ---
	await _reveal(TILE_B)
	_check("seed_ground_B", _seed(TILE_B, ItemTypesScript.ID_COPPER_ORE, ItemTypesScript.CARRY_CAPACITY + 25))
	var partial: Dictionary = _controller.call("pickup_from_tile", c0, TILE_B, ItemTypesScript.CARRY_CAPACITY)
	_check("partial_pickup_takes_capacity",
		bool(partial.get("ok", false)) and int(partial.get("taken", 0)) == ItemTypesScript.CARRY_CAPACITY, str(partial))
	_check("partial_pickup_leaves_rest",
		_type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE) == 25,
		"left=%d" % _type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE))
	_check("partial_pickup_capacity_reported", int(partial.get("remaining", -1)) == 25)

	# capacity already full: a second pickup must refuse without touching anything
	var full_before: int = _type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE)
	var full_pickup: Dictionary = _controller.call("pickup_from_tile", c0, TILE_B, 5)
	_check("pickup_at_capacity_refused", not bool(full_pickup.get("ok", false)), str(full_pickup.get("error", "")))
	_check("pickup_at_capacity_ground_untouched",
		_type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE) == full_before)

	# a different type while carrying: refused, ground untouched
	await _reveal(TILE_A)
	var iron_here: int = _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE)
	_check("seed_ground_A2", _seed(TILE_A, ItemTypesScript.ID_IRON_ORE, 4))
	var iron_after_seed: int = _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE)
	_check("second_seed_landed", iron_after_seed == iron_here + 4,
		"%d -> %d" % [iron_here, iron_after_seed])
	var wrong_type: Dictionary = _controller.call("pickup_from_tile", c0, TILE_A, 1)
	_check("pickup_second_type_refused", not bool(wrong_type.get("ok", false)), str(wrong_type.get("error", "")))
	_check("pickup_second_type_ground_untouched",
		_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) == iron_after_seed,
		"%d vs %d" % [_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE), iron_after_seed])

	# --- competition: both colonists want the same stack ---
	# Both must start empty-handed; the copper from the previous step is really
	# dropped into the world rather than deleted.
	var dumped_c0: int = await _empty_carry(0)
	var dumped_c1: int = await _empty_carry(1)
	_check("competition_started_empty",
		_carried(c0) == 0 and _carried(c1) == 0 and dumped_c0 == ItemTypesScript.CARRY_CAPACITY,
		"dumped_c0=%d c0=%d c1=%d" % [dumped_c0, _carried(c0), _carried(c1)])
	await _reveal(TILE_RACE)
	_check("race_seed", _seed(TILE_RACE, ItemTypesScript.ID_IRON_ORE, 4))
	var first: Dictionary = _controller.call("pickup_from_tile", c0, TILE_RACE, -1)
	var second: Dictionary = _controller.call("pickup_from_tile", c1, TILE_RACE, -1)
	_check("competition_first_wins", bool(first.get("ok", false)) and int(first.get("taken", 0)) == 4, str(first))
	_check("competition_second_gets_nothing", not bool(second.get("ok", false)), str(second.get("error", "")))
	_check("competition_no_duplication",
		_type_total(_ground(TILE_RACE), ItemTypesScript.ID_IRON_ORE) + _carried(c0) + _carried(c1) == 4,
		"ground=%d c0=%d c1=%d" % [_type_total(_ground(TILE_RACE), ItemTypesScript.ID_IRON_ORE), _carried(c0), _carried(c1)])

	# clear both so later steps start from empty hands
	await _empty_carry(0)
	await _empty_carry(1)

	# --- negative world coordinates ---
	await _reveal(TILE_NEG)
	_check("negative_tile_chunk_is_negative", ChunkCoordsScript.world_to_chunk(TILE_NEG).x < 0)
	_check("seed_negative", _seed(TILE_NEG, ItemTypesScript.ID_IRON_ORE, 7))
	var neg_pick: Dictionary = _controller.call("pickup_from_tile", c0, TILE_NEG, -1)
	_check("negative_pickup_ok", bool(neg_pick.get("ok", false)) and int(neg_pick.get("taken", 0)) == 7, str(neg_pick))
	var neg_drop: Dictionary = _controller.call("drop_cargo_for", c0)
	_check("negative_drop_ok", bool(neg_drop.get("ok", false))
		and (neg_drop.get("tile", Vector2i.ZERO) as Vector2i) == TILE_NEG, str(neg_drop))
	_check("negative_roundtrip_amount",
		_type_total(_ground(TILE_NEG), ItemTypesScript.ID_IRON_ORE) == 7)

	# --- cross-chunk ---
	var iron_at_a: int = _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE)
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(TILE_CROSS))
	var cross_active: bool = await _wait_until(
		func(): return bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(TILE_CROSS))), 600)
	_check("cross_chunk_active", cross_active, str(ChunkCoordsScript.world_to_chunk(TILE_CROSS)))
	await _reveal(TILE_CROSS)
	_check("seed_cross", _seed(TILE_CROSS, ItemTypesScript.ID_IRON_ORE, 6))
	var cross_pick: Dictionary = _controller.call("pickup_from_tile", c0, TILE_CROSS, -1)
	_check("cross_chunk_pickup_ok", bool(cross_pick.get("ok", false))
		and int(cross_pick.get("taken", 0)) == 6, str(cross_pick))
	# carry it back into the origin chunk and drop it there
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(TILE_A))
	await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	var cross_drop: Dictionary = _controller.call("drop_cargo_for", c0, TILE_A, true)
	_check("cross_chunk_drop_ok", bool(cross_drop.get("ok", false)), str(cross_drop))
	_check("cross_chunk_conserved",
		_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) == iron_at_a + 6,
		"%d vs %d" % [_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE), iron_at_a + 6])

	# --- chunk unload / reload keeps the ground stack ---
	var iron_before_reload: int = _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE)
	var copper_before_reload: int = _type_total(_ground(TILE_A), ItemTypesScript.ID_COPPER_ORE)
	_controller.call("debug_move_camera", Vector2(220 * 16, 220 * 16))
	var left: bool = await _wait_until(func(): return not bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	_check("chunk_unloaded_cargo_kept", left and _carried(c0) == 0)
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(TILE_A))
	var back: bool = await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	await _wait_frames(6)
	_check("chunk_reloaded", back)
	_check("reload_keeps_ground_stack",
		_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) == iron_before_reload
		and _type_total(_ground(TILE_A), ItemTypesScript.ID_COPPER_ORE) == copper_before_reload,
		"iron %d vs %d, copper %d vs %d" % [_type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE),
			iron_before_reload, _type_total(_ground(TILE_A), ItemTypesScript.ID_COPPER_ORE), copper_before_reload])

	# --- carrying survives a chunk unload (cargo is not chunk data) ---
	var carry_pick: Dictionary = _controller.call("pickup_from_tile", c0, TILE_A, 5)
	_check("pickup_before_unload", bool(carry_pick.get("ok", false)), str(carry_pick))
	_controller.call("debug_move_camera", Vector2(220 * 16, 220 * 16))
	await _wait_until(func(): return not bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	_check("cargo_survives_chunk_unload", _carried(c0) == 5, "carried=%d" % _carried(c0))
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(TILE_A))
	await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	await _wait_frames(4)

	# --- inactive chunk refuses both directions ---
	var far_tile := Vector2i(4000, 4000)
	_check("far_chunk_inactive", not bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(far_tile))))
	var far_pick: Dictionary = _controller.call("pickup_from_tile", c0, far_tile, -1)
	_check("pickup_in_inactive_chunk_refused", not bool(far_pick.get("ok", false)), str(far_pick.get("error", "")))
	var carried_before: int = _carried(c0)
	var far_drop: Dictionary = _controller.call("drop_cargo_for", c0, far_tile, true)
	_check("drop_in_inactive_chunk_refused", not bool(far_drop.get("ok", false)), str(far_drop.get("error", "")))
	_check("failed_drop_keeps_cargo", _carried(c0) == carried_before and carried_before > 0,
		"carried=%d" % _carried(c0))

	# --- interaction: right-click pickup then G drop, through real commands ---
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(TILE_B))
	await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	await _reveal(TILE_B)
	# The block above left 5 iron in hand; the interaction must start from a
	# colonist that actually has room for the copper stack.
	var iron_handed: int = await _empty_carry(0)
	_check("interaction_starts_empty", iron_handed == 5 and _carried(c0) == 0,
		"handed=%d carried=%d" % [iron_handed, _carried(c0)])
	_controller.call("select_colonist", 0)
	var tile_b_items: int = _type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE)
	_controller.call("teleport_colonist", 0, ExplorationScript.tile_center_world(TILE_B))
	await _wait_frames(4)
	var dispatch: String = str(_controller.call("command_selected_at",
		ExplorationScript.tile_center_world(TILE_B)))
	_check("right_click_dispatches_pickup", dispatch == "pickup", "dispatch=%s" % dispatch)
	var stepped: bool = await _wait_until(
		func(): return int(_controller.call("carried_count_of", c0)) > 0, 240)
	_check("interaction_pickup_carried", stepped,
		"carried=%d" % int(_controller.call("carried_count_of", c0)))
	var carried_now: int = _carried(c0)
	_check("interaction_pickup_amount", carried_now == mini(ItemTypesScript.CARRY_CAPACITY, tile_b_items),
		"carried=%d ground_before=%d" % [carried_now, tile_b_items])

	var colonist_node: Node = _controller.call("colonist_node", 0)
	_check("cargo_badge_visible", colonist_node != null
		and int(colonist_node.get("cargo_count")) == carried_now, "badge=%s" % str(colonist_node.get("cargo_count")))

	var drop_result: Dictionary = _controller.call("command_selected_drop")
	_check("interaction_drop_ok", bool(drop_result.get("ok", false)), str(drop_result))
	_check("interaction_drop_cleared_cargo", _carried(c0) == 0)
	_check("interaction_badge_cleared", int(colonist_node.get("cargo_count")) == 0)
	_check("interaction_conservation",
		_type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE) + _carried(c0) == tile_b_items,
		"ground=%d carried=%d before=%d" % [_type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE), _carried(c0), tile_b_items])

	# --- interrupted by a direct move command: cargo is kept ---
	_controller.call("pickup_from_tile", c0, TILE_B, 7)
	var kept: int = _carried(c0)
	_controller.call("select_colonist", 0)
	_controller.call("command_selected_move", ExplorationScript.tile_center_world(TILE_A))
	_check("direct_move_cancels_pickup_only", _carried(c0) == kept and kept == 7,
		"carried=%d" % _carried(c0))
	_check("interrupted_work_not_working", not bool(colonist_node.call("is_working")))

	# --- in-process save -> load round-trip ---
	_check("scene_bound_to_slot", str(_controller.call("session_slot")) == SLOT,
		"bound=%s expected=%s" % [str(_controller.call("session_slot")), SLOT])
	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_check("save_ok", saved and str(_controller.call("last_save_error")) == "",
		str(_controller.call("last_save_error")))
	var loaded: Dictionary = _controller.call("load_slot", SLOT)
	_check("load_ok", bool(loaded.get("ok", false)), str(loaded.get("error", "")))
	_check("load_restores_cargo", _carried(c0) == kept and _carried(c1) == 0,
		"c0=%d c1=%d expected=%d" % [_carried(c0), _carried(c1), kept])
	_check("load_restores_badge", int(colonist_node.get("cargo_count")) == kept)

	var expected: Dictionary = {
		"head": _head,
		"slot": SLOT,
		"c0": c0,
		"c1": c1,
		"carried_c0": _carried(c0),
		"tile_a": [TILE_A.x, TILE_A.y],
		"tile_b": [TILE_B.x, TILE_B.y],
		"tile_neg": [TILE_NEG.x, TILE_NEG.y],
		"ground_a": _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE),
		"ground_b": _type_total(_ground(TILE_B), ItemTypesScript.ID_COPPER_ORE),
		"ground_neg": _type_total(_ground(TILE_NEG), ItemTypesScript.ID_IRON_ORE),
	}
	_check("expected_written", _write_json(EXPECTED_PATH, expected), EXPECTED_PATH)

	# --- a save whose cargo names a missing colonist is refused, not trimmed ---
	# Dropping such a record would silently delete items, so the load must fail
	# and lock the slot instead of adopting a world with the stack removed.
	var save_path: String = "user://saves/%s/world.json" % SLOT
	var raw: Variant = JSON.parse_string(_read_text(save_path))
	if _check("corrupt_source_readable", raw is Dictionary, save_path):
		var payload: Dictionary = (raw as Dictionary).duplicate(true)
		var colony_payload: Variant = payload.get("colony_state", null)
		if _check("corrupt_source_has_colony", colony_payload is Dictionary, "colony_state"):
			(colony_payload as Dictionary)["cargo"] = {
				"next_cargo_id": 1000,
				"held": [{
					"cargo_id": "cargo:999",
					"holder_id": "Ghost",
					"item_type_id": ItemTypesScript.ID_IRON_ORE,
					"count": 3,
				}],
			}
			_check("corrupt_save_written", _write_text(save_path, JSON.stringify(payload, "  ")), save_path)
			var refused: Dictionary = _controller.call("load_slot", SLOT)
			var error_text: String = str(refused.get("error", ""))
			_check("ghost_holder_load_refused", not bool(refused.get("ok", false)), error_text)
			_check("ghost_holder_error_names_cargo", error_text.contains("cargo"), error_text)
			_check("ghost_holder_save_blocked", bool(_controller.call("save_blocked")))


# ---------------------------------------------------------------------------
# persist_write / persist_read: cross-process
# ---------------------------------------------------------------------------

func _run_persist_write() -> void:
	await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 600)
	# Saving into a slot the session was not opened for is a *slot switch*, which
	# deliberately does not carry colony or chunk data across. Assert the launch
	# was configured for this slot so the run tests the same-slot path.
	_check("pw_scene_bound_to_slot", str(_controller.call("session_slot")) == SLOT,
		"bound=%s expected=%s" % [str(_controller.call("session_slot")), SLOT])
	var c0: String = str(_controller.call("colonist_id_of", 0))
	await _reveal(TILE_A)
	_check("pw_seed", _seed(TILE_A, ItemTypesScript.ID_IRON_ORE, 30))
	var picked: Dictionary = _controller.call("pickup_from_tile", c0, TILE_A, 25)
	_check("pw_pickup", bool(picked.get("ok", false)) and int(picked.get("taken", 0)) == 25, str(picked))
	_check("pw_ground_left", _type_total(_ground(TILE_A), ItemTypesScript.ID_IRON_ORE) == 5)
	_check("pw_carried", _carried(c0) == 25, "carried=%d" % _carried(c0))
	var saved: bool = bool(_controller.call("save_slot", SLOT))
	_check("pw_save", saved and str(_controller.call("last_save_error")) == "",
		str(_controller.call("last_save_error")))
	_check("pw_expected_written", _write_json(EXPECTED_PATH, {
		"head": _head,
		"slot": SLOT,
		"c0": c0,
		"tile": [TILE_A.x, TILE_A.y],
		"carried": 25,
		"ground": 5,
		"cargo_id": str(_controller.call("cargo_id_of_holder", c0)),
	}), EXPECTED_PATH)


func _run_persist_read() -> void:
	var expected: Variant = _read_json(EXPECTED_PATH)
	if not (expected is Dictionary):
		_check("pr_expected_present", false, "missing " + EXPECTED_PATH)
		return
	var exp: Dictionary = expected as Dictionary
	var slot: String = str(exp.get("slot", SLOT))
	# This process is a real restart: it was launched with --uf-save-slot and
	# --uf-autoload-save, so the state below was produced by the startup path
	# itself. Calling load_slot() here would mask a broken autoload, so the run
	# asserts the autoload instead.
	_check("pr_scene_bound_to_slot", str(_controller.call("session_slot")) == slot,
		"bound=%s expected=%s" % [str(_controller.call("session_slot")), slot])
	var autoload_result: Variant = _controller.get("session_autoload_result")
	var autoload_ok: bool = autoload_result is Dictionary and bool((autoload_result as Dictionary).get("ok", false))
	_check("pr_autoloaded_at_startup", autoload_ok,
		"ok" if autoload_ok else str((autoload_result as Dictionary).get("error", "no autoload")) if autoload_result is Dictionary else "no autoload result")
	var c0: String = str(exp.get("c0", ""))
	_check("pr_carried", _carried(c0) == int(exp.get("carried", -1)),
		"carried=%d expected=%d" % [_carried(c0), int(exp.get("carried", -1))])
	_check("pr_cargo_id_stable", str(_controller.call("cargo_id_of_holder", c0)) == str(exp.get("cargo_id", "")),
		"%s vs %s" % [str(_controller.call("cargo_id_of_holder", c0)), str(exp.get("cargo_id", ""))])
	var tile := Vector2i(int(exp["tile"][0]), int(exp["tile"][1]))
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(tile))
	await _wait_until(func(): return bool(_controller.call("chunk_active", ChunkCoordsScript.world_to_chunk(tile))), 900)
	await _wait_frames(6)
	_check("pr_ground_restored", _type_total(_ground(tile), ItemTypesScript.ID_IRON_ORE) == int(exp.get("ground", -1)),
		"ground=%d expected=%d" % [_type_total(_ground(tile), ItemTypesScript.ID_IRON_ORE), int(exp.get("ground", -1))])
	_check("pr_badge_restored", int((_controller.call("colonist_node", 0) as Node).get("cargo_count")) == int(exp.get("carried", -1)))


# ---------------------------------------------------------------------------
# shot: real window, real mouse and keyboard, screen captures
# ---------------------------------------------------------------------------

## Real window flow: main menu -> "Enter Colony" -> pick a stack up with the
## mouse, walk with it, drop it with G. Nothing here calls the transfer API to
## make the pickup happen; the only non-input call is seeding a ground stack,
## because a fresh save legitimately has nothing lying around yet.
func _run_shot() -> void:
	var tree: SceneTree = get_tree()
	tree.change_scene_to_file(MAIN_MENU_PATH)
	await _wait_frames(12)
	await _shot("01_main_menu")
	_check("shot_menu_loaded", _at_scene(MAIN_MENU_PATH), _scene_path())

	var button: Button = _find_button(tree.current_scene, "NewGameButton")
	if not _check("shot_menu_entry_button", button != null, "NewGameButton"):
		return
	button.emit_signal("pressed")

	var arrived: bool = await _wait_until(func(): return _at_scene(COLONY_SCENE), 2400)
	if not _check("shot_entered_colony", arrived, _scene_path()):
		return
	await _wait_frames(40)
	_controller = tree.current_scene
	await _wait_until(func(): return bool(_controller.call("chunk_active", Vector2i.ZERO)), 900)
	await _wait_frames(10)
	if not _check("shot_world_ready", bool(_controller.call("chunk_active", Vector2i.ZERO))):
		return

	var c0: String = str(_controller.call("colonist_id_of", 0))
	var positions: Array = _controller.call("colonist_positions")
	if not _check("shot_has_colonist", positions.size() >= 1, "n=%d" % positions.size()):
		return
	var start: Vector2 = positions[0] as Vector2
	var start_tile: Vector2i = _tile_of(start)
	# Two tiles east of the colonist: inside the starting vision radius (so the
	# stack is genuinely visible), but far enough that the pickup needs a real walk
	# rather than an instant hand-over.
	var crate_tile: Vector2i = start_tile + Vector2i(2, 0)

	# Zoom in so the ground stack and the carry badge are legible in the capture.
	_controller.call("debug_move_camera", ExplorationScript.tile_center_world(start_tile) + Vector2(16, 0))
	for i in 40:
		if float(_controller.call("camera_zoom")) >= 3.9:
			break
		_controller.call("zoom_camera", 2.0, get_viewport().get_visible_rect().size * 0.5)
		await _wait_frames(1)
	await _wait_frames(8)

	if not _check("shot_seeded_crate", _seed(crate_tile, ItemTypesScript.ID_IRON_ORE, 12), str(crate_tile)):
		return
	await _wait_frames(8)
	var ground_before: int = _type_total(_ground(crate_tile), ItemTypesScript.ID_IRON_ORE)
	_check("shot_crate_on_ground", ground_before == 12, "ground=%d" % ground_before)
	await _shot("02_ground_stack")

	# --- real left click selects the colonist ---------------------------------
	_click_world(start, MOUSE_BUTTON_LEFT, true)
	_click_world(start, MOUSE_BUTTON_LEFT, false)
	await _wait_frames(6)
	_check("shot_clicked_selection", int(_controller.call("get_selected_index")) == 0,
		"index=%d" % int(_controller.call("get_selected_index")))

	# --- real right click on the stack dispatches the pickup -------------------
	var before_pos: Vector2 = (_controller.call("colonist_positions") as Array)[0] as Vector2
	_click_world(ExplorationScript.tile_center_world(crate_tile), MOUSE_BUTTON_RIGHT, true)
	_click_world(ExplorationScript.tile_center_world(crate_tile), MOUSE_BUTTON_RIGHT, false)
	var carried: bool = await _wait_until(
		func(): return int(_controller.call("carried_count_of", c0)) > 0, 900)
	if not _check("shot_right_click_picked_up", carried,
			"carried=%d" % int(_controller.call("carried_count_of", c0))):
		await _shot("03_pickup_failed")
		return
	var after_pos: Vector2 = (_controller.call("colonist_positions") as Array)[0] as Vector2
	_check("shot_colonist_walked", before_pos.distance_to(after_pos) > TILE_PX,
		"%s -> %s" % [str(before_pos), str(after_pos)])
	_check("shot_carried_amount", int(_controller.call("carried_count_of", c0)) == 12,
		"carried=%d" % int(_controller.call("carried_count_of", c0)))
	_check("shot_ground_emptied", _type_total(_ground(crate_tile), ItemTypesScript.ID_IRON_ORE) == 0,
		"ground=%d" % _type_total(_ground(crate_tile), ItemTypesScript.ID_IRON_ORE))
	var node0: Node = _controller.call("colonist_node", 0)
	_check("shot_badge_on_screen", int(node0.get("cargo_count")) == 12,
		"badge=%d" % int(node0.get("cargo_count")))
	await _wait_frames(10)
	await _shot("03_carrying")

	# --- real G key drops the whole stack at the colonist's own tile -----------
	var drop_tile: Vector2i = _tile_of((_controller.call("colonist_positions") as Array)[0] as Vector2)
	_press_key(KEY_G)
	await _wait_frames(6)
	_press_key(KEY_G, false)
	var dropped: bool = await _wait_until(
		func(): return int(_controller.call("carried_count_of", c0)) == 0, 300)
	_check("shot_key_g_dropped", dropped, "carried=%d" % int(_controller.call("carried_count_of", c0)))
	_check("shot_badge_cleared", int(node0.get("cargo_count")) == 0,
		"badge=%d" % int(node0.get("cargo_count")))
	_check("shot_ground_restored", _type_total(_ground(drop_tile), ItemTypesScript.ID_IRON_ORE) == 12,
		"tile=%s ground=%d" % [str(drop_tile), _type_total(_ground(drop_tile), ItemTypesScript.ID_IRON_ORE)])
	# The colonist may have dropped onto the very tile it picked up from, so the
	# two tiles are only summed when they are actually different.
	var total_after: int = _type_total(_ground(drop_tile), ItemTypesScript.ID_IRON_ORE)
	if drop_tile != crate_tile:
		total_after += _type_total(_ground(crate_tile), ItemTypesScript.ID_IRON_ORE)
	_check("shot_conserved", total_after == ground_before,
		"total=%d before=%d drop_tile=%s crate_tile=%s" % [total_after, ground_before,
			str(drop_tile), str(crate_tile)])
	await _wait_frames(10)
	await _shot("04_dropped")

	# --- the same stack can be picked up again, so nothing was silently lost ---
	_click_world(ExplorationScript.tile_center_world(drop_tile), MOUSE_BUTTON_RIGHT, true)
	_click_world(ExplorationScript.tile_center_world(drop_tile), MOUSE_BUTTON_RIGHT, false)
	var again: bool = await _wait_until(
		func(): return int(_controller.call("carried_count_of", c0)) > 0, 900)
	_check("shot_pickup_again", again, "carried=%d" % int(_controller.call("carried_count_of", c0)))
	await _wait_frames(10)
	await _shot("05_carrying_again")


func _tile_of(world_pos: Vector2) -> Vector2i:
	return Vector2i(int(floor(world_pos.x / TILE_PX)), int(floor(world_pos.y / TILE_PX)))


func _at_scene(path: String) -> bool:
	var current: Node = get_tree().current_scene
	return current != null and str(current.scene_file_path) == path


func _scene_path() -> String:
	var current: Node = get_tree().current_scene
	return str(current.scene_file_path) if current != null else "null"


func _click_world(world_pos: Vector2, index: MouseButton, pressed: bool) -> void:
	# Go through the viewport exactly like the OS does, so the game's own
	# screen_to_world() conversion decides which tile was clicked.
	var screen_pos: Vector2 = get_viewport().get_canvas_transform() * world_pos
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.position = screen_pos
	ev.global_position = screen_pos
	ev.button_index = index
	ev.pressed = pressed
	if pressed:
		ev.button_mask = MOUSE_BUTTON_MASK_LEFT if index == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	get_viewport().push_input(ev, true)


func _press_key(keycode: int, pressed: bool = true) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	Input.parse_input_event(ev)


func _find_button(root: Node, name_hint: String) -> Button:
	if root == null:
		return null
	if root is Button and (str(root.name).contains("NewGame") or str(root.name) == name_hint):
		return root as Button
	for child in root.get_children():
		var found: Button = _find_button(child, name_hint)
		if found != null:
			return found
	return null


func _shot(tag: String) -> void:
	if _shot_prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_shot_prefix, tag]
	# A prefix may point at an evidence directory that does not exist yet; create
	# it rather than reporting a save failure that is really a missing folder.
	var dir: String = path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var err: int = img.save_png(path)
	_check("shot_saved_%s" % tag, err == OK, path)
