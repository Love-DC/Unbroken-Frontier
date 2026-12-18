extends SceneTree
## Requires a fresh XDG_DATA_HOME named uf-load-rollback-test.*.
const Launch := preload("res://scripts/rules/world_launch.gd")
const Saves := preload("res://scripts/world/world_save.gd")
const Scene := "res://scenes/game/colony_world.tscn"
const ID := "uf.corruption"
const CLAIM := "mine:rollback-fixture"
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func expect(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)
	return ok

func write_slot(slot: String, payload: Dictionary) -> bool:
	var path: String = Saves.new(slot).save_path()
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return false
	var fp := FileAccess.open(path, FileAccess.WRITE)
	if fp == null:
		return false
	fp.store_string(JSON.stringify(payload))
	fp.close()
	return true

func run() -> void:
	var home := OS.get_environment("XDG_DATA_HOME").simplify_path()
	if not home.get_file().begins_with("uf-load-rollback-test.") \
			or not ProjectSettings.globalize_path("user://").begins_with(home + "/") \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if not Launch.stage_new(root, {ID: false}).ok or change_scene_to_file(Scene) != OK:
		quit(2)
		return
	for i in range(5):
		await process_frame
	var world := current_scene
	world.set_process(false)
	if not expect(world.session_slot() == "colony_1" and world.player_save().ok, "production OFF session saves"):
		quit(1)
		return
	var actor: Node = world.get_node("Colonists").get_child(0)
	var id: String = actor.get("stable_id")
	var original: String = Saves.new("colony_1").save_path()
	var digest := FileAccess.get_sha256(original)
	var valid_target: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(original))
	for pair in valid_target.colony_state.health.values:
		if pair[0] == id:
			pair[1] = 0.0
	valid_target.official_mods.enabled[ID] = true
	valid_target.official_mods.versions[ID] = 1
	var bad_target := valid_target.duplicate(true)
	bad_target.work_settings.assignments.erase(id)
	if not expect(write_slot("valid_target", valid_target) and write_slot("bad_target", bad_target), "write fixtures to disposable slots"):
		quit(1)
		return
	var refused := Saves.new("bad_target")
	var refused_hash := FileAccess.get_sha256(refused.save_path())
	var decoded := refused.load_world()
	if not expect(decoded.ok and not decoded.colony_state.is_alive(id) and not decoded.work_settings.validate_against([id]), "target codec accepts dead actor and leaves roster mismatch for scene validation"):
		quit(1)
		return
	var old_session: Object = world.get("_session")
	var old_colony: Object = world.get("colony")
	var old_work: Object = world.get("work_settings")
	var stream: Node = world.get_node("ChunkStreamer")
	var epoch: int = int(stream.get("_generation_epoch"))
	actor.call("command_move", actor.global_position + Vector2(160, 0))
	expect(actor.get("has_move_target") and world.call("_claim_manual", id, CLAIM) \
		and world.debug_claim_owner(CLAIM) == id, "real movement and manual scheduler reservation active")
	var result: Dictionary = world.load_slot("bad_target")
	expect(not result.ok and str(result.error).contains("work settings"), "late roster mismatch refuses load")
	expect(not actor.get("incapacitated") and actor.get("has_move_target") and old_colony.is_alive(id), "current actor remains alive and keeps moving")
	expect(world.debug_claim_owner(CLAIM) == id and world.get("_manual_claims").get(id) == CLAIM, "current manual reservation and owner unchanged")
	expect(world.get("_session") == old_session and world.get("colony") == old_colony and world.get("work_settings") == old_work \
		and world.session_slot() == "colony_1" and not world.save_blocked(), "current session and ledgers unchanged")
	expect(int(stream.get("_generation_epoch")) == epoch and not stream.get("_generate_corruption"), "OFF stream epoch and policy unchanged")
	expect(digest != "" and digest == FileAccess.get_sha256(original) and refused_hash != "" \
		and refused_hash == FileAccess.get_sha256(refused.save_path()), "neither actual save was rewritten")
	# save_slot intentionally flushes the source file before it reads the target.
	# The still-invalid target must nevertheless leave the live work intact.
	expect(not world.save_slot("bad_target") and str(world.last_switch_error()).contains("work settings"),
		"cross-slot save also rejects target roster mismatch")
	expect(not actor.get("incapacitated") and actor.get("has_move_target")
		and world.debug_claim_owner(CLAIM) == id and world.get("_session") == old_session
		and refused_hash == FileAccess.get_sha256(refused.save_path()),
		"cross-slot refusal preserves live actor, claim, held world and target bytes")
	var accepted: Dictionary = world.load_slot("valid_target")
	expect(accepted.ok and world.session_slot() == "valid_target", "same fixture with valid roster loads")
	expect(actor.get("incapacitated") and not world.get("colony").is_alive(id) \
		and world.debug_claim_owner(CLAIM).is_empty() and stream.get("_generate_corruption"), "successful adoption applies actor death, clears claim and switches to ON")
	print("Load-slot transaction: %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
