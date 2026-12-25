extends RefCounted

## Test-only clone of the current generated fixture's referenced history pages.
## Reuse the shipped reader to validate page paths and data; no save format
## rules belong in this fixture helper.
const Save = preload("res://scripts/world/world_save.gd")


static func copy_for(source_slot: String, target_dir: String, saved: Dictionary) -> bool:
	var source := Save.new(source_slot)
	var pages: Dictionary = source.call("_read_plant_history_archive_manifest_v3",
		saved.get("plant_history_archive_manifest", {}), float(saved["world_time"]))
	if not pages.get("ok", false):
		return false
	for page: String in pages["files"]:
		if DirAccess.copy_absolute(source.slot_dir().path_join(page), target_dir.path_join(page)) != OK:
			return false
	return true
