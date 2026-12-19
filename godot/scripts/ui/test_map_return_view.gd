extends SceneTree

## Isolated HUD callback probe. This does not measure rendering or generation.
const HUD := preload("res://scripts/ui/player_hud.gd")
const Memory := preload("res://scripts/world/exploration_state.gd")
const START_TILE := Vector2i(1, 2)
const VISIT_TILE := Vector2i(14, 9)
const UNKNOWN_TILE := Vector2i(17, -12)
var passed := 0
var failed := 0


class ProbeController extends RefCounted:
	var memory := Memory.new()
	var camera := Camera2D.new()
	var pan_count := 0

	func map_memory() -> Object:
		return memory

	func camera_position() -> Vector2:
		return camera.global_position

	func pan_camera(delta: Vector2) -> void:
		pan_count += 1
		camera.global_position += delta

	func architect_status() -> Dictionary:
		return {}

	func combat_pending() -> String:
		return ""

	func is_simulation_paused() -> bool:
		return true

	func selected_colonist_ids() -> Array:
		return []

	func colonist_positions() -> Array:
		return []

	func colonist_ids() -> Array:
		return []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-map-return-check"]):
		quit(2)
		return
	var hud := HUD.new()
	root.add_child(hud)
	hud.set_process(false)
	var ctl := ProbeController.new()
	root.add_child(ctl.camera)
	ctl.camera.global_position = Memory.tile_center_world(START_TILE) + Vector2(1.25, -2.5)
	ctl.memory.mark_visible(START_TILE, 0)
	ctl.memory.mark_visible(VISIT_TILE, 0)
	hud.set("_controller", ctl)
	var canvas: Control = hud.get("_map_canvas")
	canvas.set_process(false)
	var button: Button = hud.get("_map_return")
	var original: Vector2 = ctl.camera.global_position

	hud.call("toggle_world_map")
	check(not button.visible and bool(hud.call("world_map_open")), "no return before first visit")
	canvas.emit_signal("jump_requested", UNKNOWN_TILE)
	check(ctl.camera.global_position == original and ctl.pan_count == 0 and bool(hud.call("world_map_open")),
			"unknown map tile cannot jump or record")
	canvas.emit_signal("jump_requested", VISIT_TILE)
	check(ctl.camera.global_position == Memory.tile_center_world(VISIT_TILE) and not bool(hud.call("world_map_open")),
			"successful known visit closes map")
	hud.call("toggle_world_map")
	check(button.visible, "same-world return appears after the successful visit")
	canvas.emit_signal("jump_requested", VISIT_TILE)
	hud.call("toggle_world_map")
	check(button.visible, "a same-position visit does not replace the previous view")
	button.pressed.emit()
	check(ctl.camera.global_position.is_equal_approx(original) and ctl.pan_count == 3 and not bool(hud.call("world_map_open")),
			"one return uses the original sub-tile view and consumes the bookmark")
	hud.call("toggle_world_map")
	check(not button.visible, "no return history after the entry is consumed")
	canvas.emit_signal("jump_requested", VISIT_TILE)
	hud.call("toggle_world_map")
	hud.call("clear_map_return_view")
	check(not button.visible and hud.get("_map_return_position") == null, "world adoption clears the entry")
	hud.call("close_world_map")

	ctl.camera.global_position = Memory.tile_center_world(UNKNOWN_TILE)
	hud.call("toggle_world_map")
	canvas.emit_signal("jump_requested", VISIT_TILE)
	hud.call("toggle_world_map")
	check(not button.visible, "cannot store a return into unexplored ground")
	hud.call("close_world_map")

	ctl.camera.global_position = original
	hud.call("toggle_world_map")
	canvas.emit_signal("jump_requested", VISIT_TILE)
	hud.call("toggle_world_map")
	ctl.memory = Memory.new()
	ctl.memory.mark_visible(START_TILE, 0)
	var prior_calls := ctl.pan_count
	button.pressed.emit()
	check(ctl.pan_count == prior_calls and not bool(hud.call("world_map_open"))
			and hud.get("_map_return_position") == null, "stale map button cannot move the new world")
	print("UF_MAP_RETURN_VIEW passed=%d total=%d" % [passed, passed + failed])
	quit(1 if failed else 0)


func check(ok: bool, detail: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(detail)
