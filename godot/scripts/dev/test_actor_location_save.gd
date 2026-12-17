extends SceneTree
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Save = preload("res://scripts/world/world_save.gd")
const FRONT := {"Colonist0": Vector2i(130, -91), "Colonist1": Vector2i(-63, 32)}
const FINITE_INSIDE := {"Colonist0": Vector2i(95, -91), "Colonist1": Vector2i(-63, 32)}
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)
	return ok

func boot(save: RefCounted, finite: bool) -> bool:
	return bool(save.configure_new_world_mods({"uf.finite_world": finite}).ok)

func finish() -> void:
	print("ACTOR-LOCATION-SAVE %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)

func run() -> void:
	if Guard.exact_home("uf-290-save.") == "" or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	var old := Save.new("old")
	if not ck(old.save_world(Vector2i.ZERO, 0, {}) and Save.new("old").load_world().ok, "actual legacy v4 without optional state still loads"):
		finish()
		return
	var legacy := Save.new("old")
	var old_hash := FileAccess.get_sha256(legacy.save_path())
	ck(legacy.load_world().ok and legacy.actor_location_section() == null
		and FileAccess.get_sha256(legacy.save_path()) == old_hash, "old optional state absent, read leaves its bytes alone")
	for finite in [false, true]:
		var name := "finite" if finite else "open"
		var s := Save.new(name)
		if not ck(boot(s, finite), "configure " + name):
			finish()
			return
		s.set_actor_locations(FINITE_INSIDE if finite else FRONT)
		var expected: Dictionary = s.actor_location_section()
		if not ck(s.save_world(Vector2i.ZERO, 0, {}), "commit and verify actor locations: " + s.last_save_error()):
			finish()
			return
		var reload := Save.new(name)
		var loaded := reload.load_world()
		ck(loaded.ok and reload.actor_location_section() == expected and int(loaded.version) == (6 if finite else 5),
			"independent WorldSave reopens exact signed tiles for v5/v6 " + name)
		var again := reload.actor_location_section() as Dictionary
		again.tiles.clear()
		ck(reload.actor_location_section() == expected, "snapshot accessor is not an alias")
		# A detached target save retains its own locations, not a live actor array.
		ck(reload.save_world(Vector2i.ZERO, 2, {}) and reload.load_world().ok
			and reload.actor_location_section() == expected, "detached target recommit preserves its own snapshot")
	# Copy the isolated, valid nonfinite save to another slot without changing the
	# metadata. Other game state remains readable; location hints are ignored.
	var copied := Save.new("copied")
	DirAccess.make_dir_recursive_absolute(copied.slot_dir())
	ck(DirAccess.copy_absolute(Save.new("open").save_path(), copied.save_path()) == OK, "create synthetic copied-slot fixture")
	var alien_hash := FileAccess.get_sha256(copied.save_path())
	ck(copied.load_world().ok and copied.actor_location_section() == null
		and FileAccess.get_sha256(copied.save_path()) == alien_hash, "foreign snapshot ignored without rewriting copied save")
	finish()
