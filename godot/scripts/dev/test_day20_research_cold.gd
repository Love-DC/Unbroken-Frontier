extends SceneTree
## Cross-build test only: use the same script in the old and new Godot projects
## with an empty, dedicated XDG_DATA_HOME shared by the two independent processes.

const Clock = preload("res://scripts/world/simulation_clock.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const Research = preload("res://scripts/world/research_tree.gd")
const Save = preload("res://scripts/world/world_save.gd")
const SLOT := "day20_research_probe"
const WORLD_TIME := 725.0
const TECH_IDS: Array[String] = ["stock_planning", "deep_drilling", "ground_penetrating_scanner"]
const SECONDS: Array[float] = [50.0, 100.0, 150.0]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0] in ["--prepare", "--verify"]:
		_finish("choose --prepare (600-second baseline) or --verify (1200-second candidate)")
		return
	if OS.get_environment("XDG_DATA_HOME").is_empty():
		_finish("set a dedicated XDG_DATA_HOME before running")
		return
	var save := Save.new(SLOT)
	if args[0] == "--prepare":
		_finish(_prepare(save))
	else:
		_finish(_verify(save))


func _prepare(save: WorldSave) -> String:
	if Clock.SECONDS_PER_COLONY_DAY != 600.0 or FileAccess.file_exists(save.save_path()):
		return "writer needs the 600-second baseline and a fresh slot"
	var colony := Colony.new()
	for i in TECH_IDS.size():
		if Research.required_seconds(TECH_IDS[i]) != SECONDS[i]:
			return "unexpected baseline research cost: " + TECH_IDS[i]
		var result: Dictionary = colony.add_research_seconds(TECH_IDS[i], SECONDS[i])
		if not result.get("ok", false) or not result.get("completed", false):
			return "baseline failed to complete research: " + TECH_IDS[i]
	if not save.save_world(Vector2i.ZERO, WORLD_TIME, {}, [], {}, colony):
		return "baseline save failed: " + save.last_save_error()
	return ""


func _verify(save: WorldSave) -> String:
	if Clock.SECONDS_PER_COLONY_DAY != 1200.0:
		return "reader needs the 1200-second candidate"
	var before := FileAccess.get_sha256(save.save_path())
	if before.is_empty():
		return "baseline save not found"
	var result: Dictionary = save.load_world()
	if not result.get("ok", false):
		return "candidate load failed: " + str(result.get("error", "unknown"))
	if float(result.get("world_time", -1.0)) != WORLD_TIME:
		return "raw saved world time changed"
	var colony: ColonyState = result.get("colony_state") as ColonyState
	if colony == null:
		return "candidate returned no colony state"
	for i in TECH_IDS.size():
		var tech := TECH_IDS[i]
		if not colony.is_unlocked(tech) or colony.progress_of(tech) != SECONDS[i] or Research.required_seconds(tech) != SECONDS[i]:
			return "candidate changed research unlock, progress or cost: " + tech
	if FileAccess.get_sha256(save.save_path()) != before:
		return "candidate read changed the baseline save file"
	return ""


func _finish(error: String) -> void:
	if not error.is_empty():
		printerr("DAY20_RESEARCH_COLD FAIL: " + error)
		quit(1)
		return
	print("DAY20_RESEARCH_COLD PASS ", OS.get_cmdline_user_args()[0])
	quit(0)
