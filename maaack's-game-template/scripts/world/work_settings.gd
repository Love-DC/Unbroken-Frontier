class_name WorkSettings
extends RefCounted

## MVP-03 autonomous mining: persistent per-colonist work toggles.
##
## Deliberately tiny. This class owns no nodes, no clock and no target choice;
## it only answers "is job X enabled for colonist N" and survives a save/load.
## A colonist is identified by its stable scene index, which is fixed for the
## lifetime of a save in this prototype.
##
## The payload is optional in a version 3 save. Saves written before MVP-03 have
## no `work_settings` field and load with every toggle off, so enabling the new
## behaviour is opt-in and an old save can never surprise the player by sending
## colonists off to mine. A malformed payload, on the other hand, is corruption:
## deserialize() rejects the whole file rather than guessing an index.

const SCHEMA_VERSION: int = 1
## Hard ceiling so a hostile save cannot allocate an unbounded lookup table.
const MAX_COLONISTS: int = 64

var enabled: Dictionary = {}
var modified: bool = false
var last_error: String = ""


static func _is_index(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return int(v) >= 0 and int(v) < MAX_COLONISTS
	if t == TYPE_FLOAT:
		var f: float = float(v)
		return is_finite(f) and f == floor(f) and f >= 0.0 and float(f) < float(MAX_COLONISTS)
	return false


func is_enabled(index: int) -> bool:
	return bool(enabled.has(index))


func set_enabled(index: int, value: bool) -> void:
	if index < 0 or index >= MAX_COLONISTS:
		return
	if value:
		if not enabled.has(index):
			enabled[index] = true
			modified = true
	else:
		if enabled.has(index):
			enabled.erase(index)
			modified = true


func enabled_indices() -> Array:
	var indices: Array = enabled.keys()
	indices.sort()
	return indices


func serialize() -> Dictionary:
	return {"version": SCHEMA_VERSION, "auto_mine": enabled_indices()}


## An absent/empty payload means "no colonist has a job enabled", which is the
## only sane migration for saves made before this field existed. Any present
## payload is checked field by field into a temporary dictionary; nothing is
## adopted until the whole record is legal.
func deserialize(data: Variant) -> bool:
	last_error = ""
	if data == null:
		enabled = {}
		modified = false
		return true
	if not (data is Dictionary):
		last_error = "work_settings is not an object"
		return false
	var d: Dictionary = data as Dictionary
	if d.is_empty():
		enabled = {}
		modified = false
		return true
	var version_v: Variant = d.get("version", null)
	if not _is_index(version_v) or int(version_v) != SCHEMA_VERSION:
		last_error = "work_settings version is not %d" % SCHEMA_VERSION
		return false
	var raw: Variant = d.get("auto_mine", null)
	if not (raw is Array):
		last_error = "work_settings.auto_mine is not an array"
		return false
	var decoded: Dictionary = {}
	for item in (raw as Array):
		if not _is_index(item):
			last_error = "work_settings.auto_mine has an invalid colonist index"
			return false
		var index: int = int(item)
		if decoded.has(index):
			last_error = "work_settings.auto_mine has a duplicate colonist index"
			return false
		decoded[index] = true
	enabled = decoded
	modified = false
	return true
