extends SceneTree
## Real normal save; run only with a disposable new user-data profile.
const Controller := preload("res://scripts/dev/colony_exploration.gd")
const Launch := preload("res://scripts/rules/world_launch.gd")

func _initialize() -> void:
	_verify.call_deferred()

func _verify() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-save-success-slot"]):
		quit(2)
		return
	var profile := DirAccess.open("user://")
	if profile == null or profile.dir_exists("saves") or profile.file_exists("saves") or profile.is_link("saves"):
		quit(2)
		return
	TranslationServer.set_locale("zh_CN")
	var numbered := _save_named("colony_7", "已保存：殖民地 7")
	var default_world := _save_named("default", "已保存：默认殖民地")
	print("UF_SAVE_SUCCESS_SLOT numbered=%d default=%d" % [int(numbered), int(default_world)])
	quit(0 if numbered and default_world else 1)

func _save_named(slot: String, expected: String) -> bool:
	var game := Controller.new()
	var session := Launch.Save.new(slot)
	game.set("_session_slot", slot)
	game.set("_session", session)
	var result: Dictionary = game.call("player_save", false)
	var ok: bool = bool(result.get("ok", false)) and str(result.get("slot", "")) == slot \
		and session.has_save_file() and str(game.call("toast_text")) == expected
	for key in ["_frontier_view", "_underground_view", "_frontier_runtime"]:
		var detached: Variant = game.get(key)
		if detached is Node and detached.get_parent() == null:
			detached.free()
	game.free()
	return ok
