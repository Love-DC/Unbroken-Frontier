extends RefCounted

## A single main-menu request, not a global world setting. Consume before
## creating the save session. An empty result means no request (legacy or CLI);
## an explicit failure is terminal, never permission to start a different game.
const Save := preload("res://scripts/world/world_save.gd")
const ModSnapshot := preload("res://scripts/rules/official_mod_save.gd")
const VERSION := 1
const KEY := &"_uf_world_launch"
const DEFAULT := "default"
const PREFIX := "colony_"
const MAX_PROBES := 4096


static func _known_slot(slot: String) -> bool:
	if slot == DEFAULT:
		return true
	var suffix := slot.trim_prefix(PREFIX)
	return slot.begins_with(PREFIX) and suffix.is_valid_int() and suffix.to_int() > 0 \
		and suffix == str(suffix.to_int())


## Shared player-facing name; non-menu/internal slots are never shown raw.
static func display_slot_name(slot: String) -> String:
	if not _known_slot(slot):
		return ""
	if slot == DEFAULT:
		return str(TranslationServer.translate(&"Default colony"))
	return str(TranslationServer.translate(&"Colony %s")) % slot.trim_prefix(PREFIX)


static func _error(reason: String) -> Dictionary:
	return {"ok": false, "error": reason}


static func _root(create: bool) -> DirAccess:
	var user := DirAccess.open("user://")
	if user == null or user.is_link("saves"):
		return null
	if create and not user.dir_exists("saves"):
		var err := user.make_dir("saves")
		if err != OK and err != ERR_ALREADY_EXISTS:
			return null
	return DirAccess.open(Save.SAVE_ROOT)


## File-manager integration is limited to the Windows system volume. Do not
## reach a redirected profile over UNC, through a mapped drive, or a junction.
static func _fixed_drive_folder(raw: String, system_drive: String) -> String:
	var drive := system_drive.to_upper()
	if drive.length() != 2 or drive[1] != ":" or not "ABCDEFGHIJKLMNOPQRSTUVWXYZ".contains(drive[0]):
		return ""
	var path := raw.replace("\\", "/").trim_suffix("/")
	if not path.to_upper().begins_with(drive + "/") or path.length() <= 3 \
			or path.substr(2).contains(":") or path.simplify_path() != path:
		return ""
	return path


static func local_save_folder() -> String:
	if OS.get_name() != "Windows":
		return ""
	var folder := _fixed_drive_folder(ProjectSettings.globalize_path(Save.SAVE_ROOT), OS.get_environment("SystemDrive"))
	if folder.is_empty():
		return ""
	var directory := DirAccess.open(folder.left(3))
	if directory == null:
		return ""
	for part in folder.substr(3).split("/", false):
		if directory.is_link(part) or directory.change_dir(part) != OK:
			return ""
	return folder


static func _has_world(dir: DirAccess, slot: String) -> bool:
	return dir != null and _known_slot(slot) and not dir.is_link(slot) \
		and dir.dir_exists(slot) and not dir.is_link(slot + "/world.json") \
		and dir.file_exists(slot + "/world.json")


## Listing is cheap and never declares a corrupt file to be a free slot.
static func list_existing() -> Dictionary:
	var dir := _root(false)
	var slots: Array[String] = []
	if dir == null:
		var user := DirAccess.open("user://")
		if user == null or user.is_link("saves") or user.dir_exists("saves") or user.file_exists("saves"):
			return _error("unavailable")
	else:
		if dir.list_dir_begin() != OK:
			return _error("unavailable")
		var slot := dir.get_next()
		while not slot.is_empty():
			if _has_world(dir, slot):
				slots.append(slot)
			slot = dir.get_next()
		dir.list_dir_end()
		slots.sort_custom(func(a: String, b: String) -> bool:
			return a.trim_prefix(PREFIX).to_int() < b.trim_prefix(PREFIX).to_int())
	return {"ok": true, "slots": slots}


static func stage_new(root: Window, selection: Dictionary, prefer_default := false) -> Dictionary:
	if root.has_meta(KEY):
		return _error("pending")
	var resolved := ModSnapshot.for_new_world(selection)
	if not resolved.ok:
		return _error("modules")
	var dir := _root(true)
	if dir == null:
		return _error("unavailable")
	# Never claim a pre-existing directory, even when it only contains a
	# temporary file, partial archive or remnants of an abandoned new game.
	# A failed launch or quit before the first save deliberately leaves the
	# reservation in place. Never delete a path another process may now own.
	var index := 0 if prefer_default else 1
	for _attempt in MAX_PROBES:
		var slot := DEFAULT if index == 0 else PREFIX + str(index)
		var err := dir.make_dir(slot)
		if err == OK:
			root.set_meta(KEY, {"intent": "new", "slot": slot, "snapshot": resolved.payload.duplicate(true)})
			return {"ok": true}
		if err != ERR_ALREADY_EXISTS:
			return _error("unavailable")
		index += 1
	return _error("full")


static func stage_continue(root: Window, slot: String) -> Dictionary:
	if root.has_meta(KEY):
		return _error("pending")
	if not _has_world(_root(false), slot):
		return _error("missing")
	# Only preflight the clicked file, using a separate session. A broken
	# save must leave the menu available and cannot fall through to 'new'.
	var loaded := Save.new(slot).load_world()
	if not loaded.ok:
		if loaded.has("module_error"):
			return {"ok": false, "error": "modules", "detail": loaded.module_error}
		if loaded.get("category") == Save.INCOMPLETE_BUNDLE:
			return _error(Save.INCOMPLETE_BUNDLE)
		return _error("invalid")
	root.set_meta(KEY, {"intent": "continue", "slot": slot})
	return {"ok": true}


static func clear(root: Window) -> void:
	if root.has_meta(KEY):
		root.remove_meta(KEY)


static func take(root: Window) -> Dictionary:
	if not root.has_meta(KEY):
		return {}
	var request: Variant = root.get_meta(KEY)
	clear(root)
	if not request is Dictionary or not request.get("slot") is String or not _known_slot(request.slot):
		return _error("invalid")
	var dir := _root(false)
	if dir == null or dir.is_link(request.slot) or not dir.dir_exists(request.slot):
		return _error("missing")
	if request.get("intent") == "continue" and request.size() == 2:
		if not _has_world(dir, request.slot):
			return _error("missing")
		return {"ok": true, "intent": "continue", "slot": request.slot}
	if request.get("intent") != "new" or request.size() != 3 or not request.get("snapshot") is Dictionary:
		return _error("invalid")
	var reserved := DirAccess.open(Save.SAVE_ROOT + request.slot)
	if reserved == null:
		return _error("unavailable")
	reserved.include_hidden = true
	if reserved.list_dir_begin() != OK:
		return _error("unavailable")
	var occupied := not reserved.get_next().is_empty()
	reserved.list_dir_end()
	if occupied:
		return _error("occupied")
	var snapshot: Dictionary = request.snapshot
	var resolved := ModSnapshot.for_new_world(snapshot.get("enabled"))
	if not resolved.ok or resolved.payload != snapshot:
		return _error("modules")
	return {"ok": true, "intent": "new", "slot": request.slot, "enabled": resolved.enabled,
		"snapshot": snapshot}
