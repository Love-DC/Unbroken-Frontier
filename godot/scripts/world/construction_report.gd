extends RefCounted

## Scene order breaks ties. Haulers count during travel, but only a builder
## already working at the site advances construction.
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const WorkSettingsScript = preload("res://scripts/world/work_settings.gd")


static func actor_of(actors: Array, building: String, kind: String, working_only := false) -> String:
	for colonist in actors:
		if colonist == null or not is_instance_valid(colonist):
			continue
		var node: Object = colonist as Object
		if str(node.get("work_kind")) != kind:
			continue
		if str(node.get("work_building_id")) != building:
			continue
		if working_only and not bool(node.call("is_working")):
			continue
		return str(node.get("stable_id"))
	return ""


static func status(colony: Object, actors: Array, building_id: String) -> String:
	if colony == null or str(colony.call("building_state", building_id)) == "":
		return "unknown"
	if bool(colony.call("is_complete", building_id)):
		return "complete"
	if not bool(colony.call("is_supplied", building_id)):
		if actor_of(actors, building_id, "haul") != "":
			return "materials in transit"
		if actor_of(actors, building_id, "haul_fetch") != "":
			return "fetching materials"
		return "waiting for materials"
	if actor_of(actors, building_id, "build", true) != "":
		return "building"
	if float(colony.call("construction_fraction", building_id)) > 0.0:
		return "paused"
	return "ready to build"


static func rows(colony: Object, actors: Array, sites: Array, living: Array, work_settings: Object) -> Array:
	var out: Array = []
	# Identity assignments persist after death. They are not available staff.
	var no_haulers := not living.is_empty()
	var no_builders := not living.is_empty()
	for id: String in living:
		no_haulers = no_haulers and not work_settings.is_enabled(id, WorkSettingsScript.JOB_HAULING)
		no_builders = no_builders and not work_settings.is_enabled(id, WorkSettingsScript.JOB_CONSTRUCTION)
		if not no_haulers and not no_builders:
			break
	for site_v in sites:
		var site: String = str(site_v)
		var record: Dictionary = colony.call("get_building", site)
		var type_id := str(record.get("type", ""))
		var state := status(colony, actors, site)
		var staffing := ""
		if state == "waiting for materials" and no_haulers:
			staffing = "hauling"
		elif state in ["ready to build", "paused"] and no_builders:
			staffing = "construction"
		out.append({
			"id": site,
			"type": type_id,
			"status": state,
			"unstaffed": staffing,
			"builder": actor_of(actors, site, "build", true),
			"supplied": bool(colony.call("is_supplied", site)),
			"progress": float(record.get("progress", 0.0)),
			"required": BuildingTypesScript.build_seconds(type_id),
			"fraction": float(colony.call("construction_fraction", site)),
		})
	return out
