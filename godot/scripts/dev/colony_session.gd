extends RefCounted

## Own the held slot and its single disk provider. Scene callbacks supply live
## state at commit time and rebind visibility and streaming on a slot change.
## WorldSave remains the only reader and writer of the save format.
const WorldSave := preload("res://scripts/world/world_save.gd")
const ColonyState := preload("res://scripts/world/colony_state.gd")
const WorkSettings := preload("res://scripts/world/work_settings.gd")
const Modules := preload("res://scripts/rules/official_mods.gd")
const SlotAdoption := preload("res://scripts/dev/slot_adoption.gd")
const ActorLocationRestore := preload("res://scripts/dev/actor_location_restore.gd")

var active: Object
var slot := ""
var switch_error := ""
var failed := false
var load_error := ""
var autoload_requested := false
var autoload_result: Dictionary = {}
var locations := ActorLocationRestore.new()

var _adoption: SlotAdoption
var _camera_chunk: Callable
var _capture: Callable
var _seed_identity: Callable
var _bind_provider: Callable


func _init(checks: SlotAdoption, camera_chunk: Callable, capture: Callable,
		seed_identity: Callable, bind_provider: Callable) -> void:
	_adoption = checks
	_camera_chunk = camera_chunk
	_capture = capture
	_seed_identity = seed_identity
	_bind_provider = bind_provider


## A menu launch takes precedence over command line and scene defaults.
func open_initial(launch: Dictionary, args: PackedStringArray, resume_existing: bool) -> String:
	var requested := "default"
	for arg in args:
		if arg.begins_with("--uf-save-slot="):
			requested = arg.substr(15)
		elif arg == "--uf-autoload-save":
			autoload_requested = true
	if not launch.is_empty():
		if not bool(launch.get("ok", false)):
			return "invalid world launch: " + str(launch.get("error", ""))
		requested = str(launch.slot)
		autoload_requested = launch.intent == "continue"
	elif resume_existing and WorldSave.new(requested).has_save_file():
		autoload_requested = true
	active = WorldSave.new(requested)
	slot = requested
	if launch.get("intent") == "new":
		var configured: Dictionary = active.call("configure_new_world_mods", launch.enabled, launch.snapshot)
		if not bool(configured.get("ok", false)):
			return str(configured.get("error", "could not configure new world MODs"))
	return "" if autoload_requested else _adoption.extent_error(active)


func read_initial() -> String:
	autoload_result = active.call("load_world")
	if not bool(autoload_result.get("ok", false)):
		return str(autoload_result.get("error", "unknown error"))
	return _adoption.extent_error(active)


func abandon(error: String) -> void:
	locations.cancel()
	failed = true
	load_error = error
	active = null
	slot = ""


func start_new(requested: String) -> bool:
	if requested.is_empty():
		switch_error = "start_new_world: empty slot"
		return false
	locations.reset()
	active = WorldSave.new(requested)
	slot = requested
	failed = false
	load_error = ""
	switch_error = ""
	return true


func blocked() -> bool:
	return failed or locations.pending() or locations.failed


## Leave a usable current world intact on refusal. At startup there is no
## fallback, so an unreadable file must prevent an accidental overwrite.
func load_slot(requested: String, fog_ready: bool, reject_scene: Callable) -> Dictionary:
	var fresh := WorldSave.new(requested)
	var result: Dictionary = fresh.load_world()
	if not bool(result.get("ok", false)):
		if active == null:
			failed = true
			load_error = str(result.get("error", "unknown error"))
		return result
	var error := _adoption.preflight(fresh, result, fog_ready)
	if not error.is_empty():
		if active == null:
			reject_scene.call(error)
		result["ok"] = false
		result["error"] = error
		return result
	active = fresh
	slot = requested
	failed = false
	load_error = ""
	_bind_provider.call(active)
	return result


func _save_guard() -> String:
	if locations.failed:
		return "save blocked: actor locations could not be restored"
	if locations.pending():
		return "save waiting for actor locations"
	if failed:
		return "save blocked: slot could not be loaded (%s); call start_new_world() to abandon it" % load_error
	return ""


## Same-slot writes reuse the held provider and all its staged chunks.
## Only a successful switch returns a new set of ledgers for the scene.
func save_slot(requested: String, streamer: Object, fog_ready: bool) -> Dictionary:
	switch_error = _save_guard()
	if not switch_error.is_empty():
		return {"ok": false}
	if active == null:
		active = WorldSave.new(requested)
		slot = requested
		if streamer != null and streamer.has_method("set_disk_provider"):
			streamer.call("set_disk_provider", active)
	if requested == slot:
		return {"ok": _commit_current(streamer)}
	var target := _switch_to(requested, streamer, fog_ready)
	return {"ok": not target.is_empty(), "target": target}


func _commit_current(streamer: Object) -> bool:
	var data: Dictionary = _capture.call()
	active.call("set_actor_locations", data.locations)
	return _write(active, data, _collect_chunks(streamer))


## Collect once, after selecting the provider for this batch.
func _collect_chunks(streamer: Object) -> Array:
	if streamer != null and streamer.has_method("collect_modified_chunks"):
		return streamer.call("collect_modified_chunks")
	return []


func _write(provider: Object, data: Dictionary, chunks: Array) -> bool:
	return bool(provider.call("save_world", _camera_chunk.call(), data.world_time, {},
		chunks, data.exploration, data.colony_state, data.work_settings))


## A rejected target must leave the source untouched. Once preflight passes
## the source is committed separately, so target I/O can still fail later.
func _switch_to(requested: String, streamer: Object, fog_ready: bool) -> Dictionary:
	var target := WorldSave.new(requested)
	var data: Dictionary = {}
	if target.has_save_file():
		data = target.load_world()
		if not data.get("ok", false):
			switch_error = str(data.get("error", "target save could not be loaded"))
			return {}
		switch_error = _adoption.preflight(target, data, fog_ready)
		if not switch_error.is_empty():
			return {}
	if not _commit_current(streamer):
		switch_error = "current slot '%s' could not be saved: %s" % [
			slot, str(active.call("last_save_error"))]
		return {}
	if data.is_empty():
		data = _new_slot_data(requested)
		if data.is_empty():
			return {}
	else:
		data["world_time"] = SlotAdoption.decode_time(data.get("world_time", 0.0))
	if not _commit_target(requested, target, data, streamer):
		switch_error = "target slot '%s' could not be saved: %s" % [
			requested, str(target.last_save_error())]
		return {}
	return data


func _new_slot_data(requested: String) -> Dictionary:
	var settings := WorkSettings.new()
	_seed_identity.call(settings)
	if not _adoption.prepare_settings(settings):
		switch_error = "target slot '%s' could not prepare work settings" % requested
		return {}
	return {"exploration": {}, "colony_state": ColonyState.new(),
		"work_settings": settings, "world_time": 0.0}


func _commit_target(requested: String, target: Object, data: Dictionary, streamer: Object) -> bool:
	if SlotAdoption.extent(active) != null or SlotAdoption.extent(target) != null:
		# Finite worlds commit detached. Keep live chunks and pins until the
		# target's own content rules and saved terrain have been verified.
		var rules: Dictionary = target.call("get_bound_rules")
		var previous_content := Modules.Active.swap(rules.get("content", {}))
		var committed := _write(target, data, [])
		Modules.Active.swap(previous_content)
		if not committed:
			return false
		_bind_provider.call(target)
		active = target
		slot = requested
		return true

	# Legacy unbounded slots rebind before collecting the target chunks.
	var previous := active
	var previous_slot := slot
	_bind_provider.call(target)
	active = target
	slot = requested
	if _write(target, data, _collect_chunks(streamer)):
		return true
	active = previous
	slot = previous_slot
	_bind_provider.call(previous)
	return false
