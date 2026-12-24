extends SceneTree

## Run write, source and target in separate Godot processes using the same
## disposable XDG data directory. Run once with --finite and once without.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")
const Mods := preload("res://scripts/rules/official_mods.gd")
const Items := preload("res://scripts/world/item_types.gd")
const Scene := "res://scenes/game/colony_world.tscn"
const SOURCE := "colony_1"
const TARGET := "colony_2"
var failed := 0
var checks := 0


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() != "headless" or Guard.exact_home("uf-blank-cross-slot.") == "" \
			or args.size() not in [1, 2] or args[0] not in ["write", "reject", "source", "target"] \
			or (args.size() == 2 and args[1] != "--finite"):
		quit(2)
		return
	var mode := args[0]
	var finite := args.has("--finite")
	var writes := mode in ["write", "reject"]
	var dirt := DirAccess.open("user://")
	if dirt == null or dirt.is_link("saves") or (writes and dirt.dir_exists("saves")):
		quit(2)
		return
	var slot := TARGET if mode == "target" else SOURCE
	var source_save := Launch.Save.new(SOURCE)
	var target_save := Launch.Save.new(TARGET)
	var old_source := _digest(source_save)
	var old_target := _digest(target_save)
	var launch := Launch.stage_new(root, {Mods.FINITE_WORLD: finite}) if writes else Launch.stage_continue(root, slot)
	if not want("menu accepts launch", launch.ok, str(launch)) or change_scene_to_file(Scene) != OK:
		finish(mode)
		return
	await scene_changed
	var game := current_scene
	if not want("real scene opens requested slot", game.call("session_slot") == slot \
			and not game.get("_load_failed"), str(game.get("_load_failed_error"))):
		finish(mode)
		return
	game.call("set_simulation_paused", true)
	for _i in 60:
		await process_frame
	var colonists: Array = game.call("colonist_ids")
	var state: Object = game.call("colony_object")
	if not want("founder actors exist", colonists.size() == 2):
		finish(mode)
		return
	var resident := str(colonists[0])
	want("appropriate map mode", (game.get("_session").world_extent_policy() != null) == (finite and mode != "target"))
	if writes:
		want("empty target before save", not target_save.has_save_file())
		want("source resident holds one log", state.call("add_cargo", resident, Items.ID_WOOD_LOG, 1).ok)
		want("ordinary save succeeds", game.call("player_save", false).ok)
		if mode == "reject":
			var occupied_path := "user://saves/" + TARGET
			var blocker := FileAccess.open(occupied_path, FileAccess.WRITE)
			if not want("target directory is blocked by a file", blocker != null):
				finish(mode)
				return
			blocker.store_string("test blocker")
			blocker.close()
			want("failed target write is reported", not game.call("save_slot", TARGET) \
				and not str(game.call("last_switch_error")).is_empty())
			want("source session and cargo survive", game.call("session_slot") == SOURCE \
				and int(game.call("colony_object").call("cargo_of", resident).get("count", 0)) == 1)
			want("obstruction untouched, no target save", FileAccess.get_file_as_string(occupied_path) == "test blocker" \
				and not target_save.has_save_file())
			finish(mode)
			return
		want("cross-slot save succeeds", game.call("save_slot", TARGET), str(game.call("last_switch_error")))
		want("new target is selected", game.call("session_slot") == TARGET)
		want("both snapshots exist", source_save.has_save_file() and target_save.has_save_file())
		var target_state: Object = game.call("colony_object")
		want("target did not inherit source cargo", (target_state.call("cargo_of", resident) as Dictionary).is_empty())
	else:
		var cargo: Dictionary = state.call("cargo_of", resident)
		want("only source retains its held log", int(cargo.get("count", 0)) == (1 if mode == "source" else 0), str(cargo))
		want("cold load kept both files byte-identical", old_source == _digest(source_save) and old_target == _digest(target_save))
	state = game.call("colony_object")
	var holders: Array = state.call("health_holder_ids")
	want("health ledger covers both founders", holders.size() == colonists.size() and colonists.all(func(id: Variant) -> bool: return holders.has(id)), str(holders))
	finish(mode)


func _digest(save: Object) -> String:
	var path: String = save.call("save_path")
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


func want(label: String, ok: bool, detail := "") -> bool:
	checks += 1
	if not ok:
		failed += 1
	print("[CROSS_SLOT] ", label, ": ", "PASS" if ok else "FAIL", " ", detail)
	return ok


func finish(mode: String) -> void:
	print("UF_BLANK_CROSS_SLOT mode=", mode, " passed=", checks - failed, "/", checks)
	quit(0 if failed == 0 else 1)
