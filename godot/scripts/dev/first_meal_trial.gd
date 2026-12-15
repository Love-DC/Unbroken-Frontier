extends SceneTree

## Developer-only launcher for the existing colony scene, not the main menu.
## godot --path godot --script res://scripts/dev/first_meal_trial.gd -- --uf-save-slot=uf_first_meal_trial
const World = preload("res://scenes/game/colony_world.tscn")
const SLOT := "uf_first_meal_trial"
const ARRIVAL_ID := "Colonist0"
const ARRIVAL_FOOD := 30.0


func _initialize() -> void:
	var slots := PackedStringArray()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-save-slot="):
			slots.append(arg)
	if slots.size() != 1 or slots[0] != "--uf-save-slot=" + SLOT:
		push_error("Use an isolated user directory and --uf-save-slot=" + SLOT)
		quit(2)
		return
	call_deferred("_run")


func _run() -> void:
	if not _open(World.instantiate()):
		push_error("Could not open the first-meal trial")
		quit(2)


func _open(world: Node) -> bool:
	# Wait for the regular new-game / autoload selection, before its first tick.
	root.add_child(world)
	current_scene = world
	if world.load_failed() or world.session_slot() != SLOT:
		return false
	if not world.session_autoload_result.is_empty():
		return bool(world.session_autoload_result.get("ok", false))
	return world.colony_object().set_food_value(ARRIVAL_ID, ARRIVAL_FOOD)
