extends SceneTree

## Developer-only launcher for the existing colony scene, not the main menu.
## Before starting Godot, set UF_FIRST_MEAL_TRIAL_ROOT and APPDATA (Windows)
## or XDG_DATA_HOME (Linux) to the same new uf-first-meal-trial-* directory.
## godot --path godot --script res://scripts/dev/first_meal_trial.gd -- --uf-save-slot=uf_first_meal_trial
const World = preload("res://scenes/game/colony_world.tscn")
const SLOT := "uf_first_meal_trial"
const ARRIVAL_ID := "Colonist0"
const ARRIVAL_FOOD := 30.0
const ROOT_ENV := "UF_FIRST_MEAL_TRIAL_ROOT"
const ROOT_PREFIX := "uf-first-meal-trial-"


func _initialize() -> void:
	var slots := PackedStringArray()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-save-slot="):
			slots.append(arg)
	if slots.size() != 1 or slots[0] != "--uf-save-slot=" + SLOT:
		push_error("Use an isolated user directory and --uf-save-slot=" + SLOT)
		quit(2)
		return
	if not _has_isolated_data_root():
		push_error("Set " + ROOT_ENV + " and APPDATA (Windows) or XDG_DATA_HOME (Linux) to the same dedicated " + ROOT_PREFIX + "* directory before launch.")
		quit(2)
		return
	call_deferred("_run")


func _has_isolated_data_root() -> bool:
	var windows := OS.get_name() == "Windows"
	if not windows and OS.get_name() != "Linux":
		return false
	var base := _directory_path(OS.get_environment(ROOT_ENV))
	var override := _directory_path(OS.get_environment("APPDATA" if windows else "XDG_DATA_HOME"))
	var actual := _directory_path(OS.get_user_data_dir())
	if base.is_empty() or override.is_empty() or actual.is_empty():
		return false
	if windows:
		base = base.to_lower()
		override = override.to_lower()
		actual = actual.to_lower()
	var leaf := base.get_file()
	if base != override or not leaf.begins_with(ROOT_PREFIX) or leaf == ROOT_PREFIX:
		return false
	if not actual.begins_with(base + "/"):
		return false
	# A dedicated-looking alias must not point back at player data.
	var directory := DirAccess.open(base.get_base_dir())
	if directory == null or directory.is_link(leaf):
		return false
	var path := base
	for segment in actual.substr(base.length() + 1).split("/", false):
		directory = DirAccess.open(path)
		if directory == null or directory.is_link(segment):
			return false
		path = path.path_join(segment)
	return DirAccess.dir_exists_absolute(actual)


func _directory_path(raw: String) -> String:
	var normalized := raw.replace("\\", "/")
	if normalized.is_empty() or not normalized.is_absolute_path() or normalized.contains("://"):
		return ""
	return normalized.simplify_path().trim_suffix("/")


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
