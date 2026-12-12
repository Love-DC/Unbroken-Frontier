extends Node

## Issue #82 graphical evidence: screenshots taken from the *official* entry
## scene, not from a mirrored test scene.
##
## The scene this script is attached to instantiates
## `res://scenes/game/colony_world.tscn` unchanged as its only child, so the
## pixels below come from the real controller, the real ChunkStreamer, the real
## player HUD and the real FaunaLayer. Nothing here re-implements a rule: the
## driver only starts a world, walks the observer to a real herd, and captures
## the viewport.
##
## Usage (windowed, not --headless):
##   res://scenes/dev/fauna_world_shot.tscn -- --uf-fauna-shot-prefix=<dir>/fw_

const CoordsScript = preload("res://scripts/world/chunk_coords.gd")
const FaunaEcologyScript = preload("res://scripts/world/fauna_ecology.gd")
const FaunaTypesScript = preload("res://scripts/world/fauna_types.gd")
const PlantTypesScript = preload("res://scripts/world/plant_types.gd")
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")

const OFFICIAL_SCENE: String = "res://scenes/game/colony_world.tscn"
const SLOT: String = "fauna_world_shot"
const REPORT_PATH: String = "user://fauna_world_shot_report.json"

var _world: Node = null
var _prefix: String = ""
var _checks: Dictionary = {}
var _order: Array = []
var _failed: int = 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-fauna-shot-prefix="):
			_prefix = str(arg.trim_prefix("--uf-fauna-shot-prefix="))
	_world = get_node_or_null("../World")
	call_deferred("_run")


func _run() -> void:
	await _frames(4)
	_check("official_scene_instantiated",
		_world != null and str(_world.scene_file_path) == OFFICIAL_SCENE,
		"" if _world == null else str(_world.scene_file_path))
	_check("official_scene_binds_fauna_layer",
		_world != null and _world.get_node_or_null("FaunaLayer") != null,
		"FaunaLayer")
	_check("official_scene_binds_player_hud",
		_world != null and _world.get_node_or_null("HUD") != null, "HUD")
	if _world == null:
		_finish()
		return

	_world.call("start_new_world", SLOT)
	await _frames(4)
	# The first-entry guide is a modal panel over the centre of the screen; it is
	# the player's onboarding, not part of this evidence.
	var hud: Object = _world.get_node_or_null("HUD")
	if hud != null and hud.has_method("dismiss_guide"):
		hud.call("dismiss_guide")
	var found: Dictionary = await _find_herd()
	_check("herd_found_in_resident_chunk", not found.is_empty(), str(found))
	if found.is_empty():
		_finish()
		return
	var tile: Vector2i = found["tile"]
	var centre: Vector2 = Vector2(tile.x * 16.0 + 8.0, tile.y * 16.0 + 8.0)
	_world.call("debug_move_camera", centre)
	_world.call("debug_set_camera_zoom", 3.0)
	# Both observers stand two tiles off the herd so no colonist sprite covers the
	# animals: vision is the colonists' union, and the cells must read VISIBLE
	# instead of remembered-dim.
	_world.call("teleport_colonist", 0, centre + Vector2(2 * 16.0, 2 * 16.0))
	_world.call("teleport_colonist", 1, centre + Vector2(-2 * 16.0, 2 * 16.0))
	# Food the herd can be seen eating, placed through the real plant channel.
	for dy in range(-6, 7):
		for dx in range(-6, 7):
			_world.call("debug_set_plant", Vector2i(tile.x + dx, tile.y + dy),
				PlantTypesScript.WILD, 24.0, true)
	await _frames(8)

	_check("herd_drawn_on_fauna_layer",
		int((_world.call("fauna_view_stats") as Dictionary).get("fauna_drawn_cells", 0)) > 0,
		str(_world.call("fauna_view_stats")))
	await _shot("world_herd")
	await _frames(3)

	_world.call("debug_advance_fauna", FaunaEcologyScript.SLICE_SECONDS * 2.0, true)
	await _frames(6)
	await _shot("world_herd_after_tick")
	var stats: Dictionary = _world.call("fauna_stats")
	_check("world_tick_ran", int(stats.get("slices_total", 0)) > 0, str(stats.get("slices_total", 0)))
	_check("world_population_live",
		(_world.call("fauna_population") as Array).size() > 0,
		"%d" % (_world.call("fauna_population") as Array).size())

	# The fog boundary that only this issue adds: walk both observers away and let
	# the camera stay. The cells become EXPLORED, so the layer must paint the last
	# OBSERVED individual dimmed -- and must not read the hidden live record.
	_world.call("teleport_colonist", 0, centre + Vector2(24 * 16.0, 0))
	_world.call("teleport_colonist", 1, centre + Vector2(24 * 16.0, 4 * 16.0))
	await _frames(10)
	var state: int = int(_world.call("fog_state_at", tile))
	var kind: String = str(_world.call("rendered_fauna_kind", tile))
	_check("herd_cell_became_explored", state == ExplorationScript.EXPLORED, "state=%d" % state)
	_check("explored_herd_is_drawn_dimmed", kind.begins_with("dim_"), kind)
	await _shot("world_fog_memory")
	_finish()


## First individual standing in a resident chunk, so the camera looks at a real
## herd instead of an empty valley.
func _find_herd() -> Dictionary:
	# The densest cluster of REAL individuals, not the first one found: a single
	# animal at the centre of the frame would prove nothing about the layer.
	for attempt in 60:
		var list: Array = _world.call("fauna_population")
		if list.size() >= 3:
			var best: Vector2i = Vector2i.ZERO
			var best_score: int = -1
			for animal_v in list:
				var pos: Array = (animal_v as Dictionary).get("pos", [])
				if pos.size() != 2:
					continue
				var p := Vector2i(int(pos[0]), int(pos[1]))
				var score: int = 0
				for other_v in list:
					var q: Array = (other_v as Dictionary).get("pos", [])
					if q.size() != 2:
						continue
					if maxi(absi(int(q[0]) - p.x), absi(int(q[1]) - p.y)) <= 4:
						score += 1
				if score > best_score:
					best_score = score
					best = p
			if best_score >= 3:
				return {"tile": best, "score": best_score}
		await _frames(10)
	return {}


func _shot(tag: String) -> void:
	if _prefix == "":
		return
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var path: String = "%s%s.png" % [_prefix, tag]
	var err: int = img.save_png(path)
	_check("shot_" + tag, err == OK and FileAccess.file_exists(path), path)


func _frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame


func _check(tag: String, ok: bool, detail: String) -> void:
	_checks[tag] = {"ok": ok, "detail": detail}
	_order.append(tag)
	if not ok:
		_failed += 1
	print("%s %s  (%s)" % ["[PASS]" if ok else "[FAIL]", tag, detail])


func _finish() -> void:
	var total: int = _order.size()
	var report: Dictionary = {
		"suite": "fauna_world_shot",
		"engine": Engine.get_version_info().get("string", "unknown"),
		"scene": OFFICIAL_SCENE,
		"checks": _checks,
		"total": total,
		"failed": _failed,
		"ok": _failed == 0,
	}
	var f: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  ", true))
		f.close()
	print("[FAUNA_WORLD_SHOT] total=%d failed=%d ok=%s" % [total, _failed, str(_failed == 0)])
	get_tree().quit(0 if _failed == 0 else 1)
