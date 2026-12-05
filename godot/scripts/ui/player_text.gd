class_name PlayerText
extends RefCounted

## Everything the player HUD says, in one place and with no nodes in it.
##
## The dev panel prints what the code knows ("haul:building:1:deliver:Colonist0",
## "target_blocked: building", "M0 R0 H1 C1"). A player needs the same facts in
## the opposite order: what is this colonist doing, why did it stop, and what is
## this building waiting for. Keeping the translation in a class that renders
## nothing means the wording is testable without opening a window.

const BUILDING_NAMES: Dictionary = {
	"wood_wall": "Wood Wall",
	"wood_door": "Wood Door",
	"research_bench": "Research Bench",
}
const ITEM_NAMES: Dictionary = {
	"wood.log": "wood",
	"ore.iron": "iron ore",
	"ore.copper": "copper ore",
	"plant.material": "plant fibre",
}
const TECH_NAMES: Dictionary = {
	"deep_drilling": "Deep Drilling",
	"ground_penetrating_scanner": "Ground-Penetrating Scanner",
}

## Substrings that only ever belong to the developer panel. A player HUD is not
## allowed to contain any of them; the phase-3 test asserts exactly that instead
## of trusting a screenshot review.
const DIAGNOSTIC_MARKERS: Array = [
	"FPS", "Explored", "Visible:", "Path calls", "Claims", "Dispatch passes",
	"Ticks", "Pinned", "Camera chunk", "Newly revealed", "ore_remaining",
]


static func building_name(type_id: String) -> String:
	return str(BUILDING_NAMES.get(type_id, type_id))


static func item_name(item_type_id: String) -> String:
	return str(ITEM_NAMES.get(item_type_id, item_type_id))


static func tech_name(tech_id: String) -> String:
	return str(TECH_NAMES.get(tech_id, tech_id))


## One colonist, one sentence: what it is doing right now.
static func job_label(row: Dictionary) -> String:
	var job: String = str(row.get("job", ""))
	var state: String = str(row.get("state", ""))
	# `building` is the record id ("building:1"); the readable name comes from the
	# type, which the caller must resolve. Falls back to the id so a missing type
	# is visible instead of silently reading "Building".
	var type_id: String = str(row.get("building_type", ""))
	var building: String = building_name(type_id) if type_id != "" \
		else str(row.get("building", ""))
	match job:
		"mine":
			return "Mining ore"
		"chop":
			return "Felling a tree"
		"pickup":
			return "Collecting wood"
		"haul":
			return "Delivering to %s" % building if building != "" else "Delivering materials"
		"build":
			return "Building %s" % building if building != "" else "Building"
		"research":
			var tech: String = tech_name(str(row.get("tech", "")))
			return "Researching %s" % tech if tech != "" else "Researching"
	if state == "idle" or job == "":
		return "Idle"
	if state == "moving":
		return "Walking"
	return "Working"


## The second half of a colonist line: progress, or why nothing is happening.
##
## A build or a delivery already reports its progress on the site panel, and the
## number here is the colonist's own cycle, not the site's. Showing both put two
## different percentages side by side ("1%" in the card, "15%" on the site) for
## the same wall, so the card stays quiet for those two jobs.
static func colonist_detail(row: Dictionary) -> String:
	var state: String = str(row.get("state", ""))
	var job: String = str(row.get("job", ""))
	var parts: Array = []
	if state == "working" and job != "build" and job != "haul":
		parts.append("%d%%" % int(round(float(row.get("progress", 0.0)) * 100.0)))
	elif state == "moving":
		parts.append("on the way")
	var reason: String = reason_label(str(row.get("reason", "")))
	if reason != "":
		parts.append(reason)
	return "  ".join(parts)


## Work reasons are the controller's own diagnostics. Translate the ones a player
## can act on, and pass anything else through unchanged rather than inventing a
## comforting sentence for a failure nobody predicted.
static func reason_label(reason: String) -> String:
	if reason.strip_edges() == "":
		return ""
	var text: String = reason.to_lower()
	if text.contains("target_blocked") or text.contains("blocked by"):
		return "blocked - something is in the way"
	if text.contains("unreachable") or text.contains("no path"):
		return "no route to the target"
	if text.contains("not adjacent"):
		return "could not get close enough"
	if text.contains("no longer visible"):
		return "out of sight now"
	if text.contains("already complete") or text.contains("already finished"):
		return "someone else finished it"
	if text.contains("missing materials"):
		return "there are no materials yet"
	if text.contains("no longer needs"):
		return "the site does not need it any more"
	if text.contains("nothing to deliver"):
		return "nothing in hand to deliver"
	if text.contains("all jobs off"):
		return "every job is turned off"
	if text.contains("no target") or text.contains("no work available"):
		return "nothing to do right now"
	return reason


## Build site status, as a player reads it.
static func site_status(status: String) -> String:
	match status:
		"waiting for materials":
			return "Waiting for materials"
		"ready to build":
			return "Ready to build"
		"building":
			return "Under construction"
		"paused":
			return "Paused"
		"complete":
			return "Finished"
	return status


## "Wood Wall   2/2 wood   25%   Paused" - the line under the site's name.
static func site_detail(row: Dictionary) -> String:
	var parts: Array = []
	var bill: Dictionary = row.get("bill", {})
	var have: Dictionary = row.get("delivered", {})
	var keys: Array = bill.keys()
	keys.sort()
	for key in keys:
		parts.append("%d/%d %s" % [int(have.get(key, 0)), int(bill[key]),
			item_name(str(key))])
	parts.append("%d%%" % int(round(float(row.get("construction", 0.0)) * 100.0)))
	parts.append(site_status(str(row.get("status", ""))))
	return "   ".join(parts)


## "On the ground here: 3 wood" - what a right click at the cursor would pick up.
##
## A stack on the ground has no sprite yet, so without this line a player who has
## just felled a tree has nothing to click: the only evidence was a developer
## readout. Empty when the tile holds nothing, which keeps the line off screen.
static func ground_line(items: Array) -> String:
	var parts: Array = []
	for item_v in items:
		var item: Dictionary = item_v as Dictionary
		var count: int = int(item.get("count", 0))
		if count <= 0:
			continue
		var name: String = item_name(str(item.get("item_type_id", "")))
		parts.append("%d %s" % [count, name])
	if parts.is_empty():
		return ""
	return "On the ground here: " + ", ".join(parts)


static func research_line(summary: Dictionary) -> String:
	var available: Array = summary.get("available", [])
	var unlocked: Array = summary.get("unlocked", [])
	var progress: Dictionary = summary.get("progress", {})
	var parts: Array = []
	for tech_v in available:
		var tech: String = str(tech_v)
		var current: float = _fraction_of(progress.get(tech, 0.0))
		parts.append("%s %d%%" % [tech_name(tech), int(round(current * 100.0))])
	var text: String = "Research: "
	if not parts.is_empty():
		text += ", ".join(parts)
	elif unlocked.is_empty():
		text += "nothing available"
	else:
		text += "all known"
	if not unlocked.is_empty():
		var names: Array = []
		for tech_v in unlocked:
			names.append(tech_name(str(tech_v)))
		text += "   known: " + ", ".join(names)
	return text


## research_summary() stores a per-tech record, not a bare number. Accept both so
## a caller that only has the fraction is not forced to build the whole block.
static func _fraction_of(value: Variant) -> float:
	if value is Dictionary:
		return float((value as Dictionary).get("fraction", 0.0))
	if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
		return float(value)
	return 0.0


static func colony_line(summary: Dictionary) -> String:
	var colonists: int = int(summary.get("colonists", 0))
	var buildings: int = int(summary.get("buildings", 0))
	return "%d colonist%s   %d building%s" % [
		colonists, "" if colonists == 1 else "s",
		buildings, "" if buildings == 1 else "s"]


## The first-entry guide. Short on purpose: five lines a player can read while
## the world is already running behind the panel.
static func guide_lines() -> Array:
	return [
		"Your colonists work on their own. You set what they are allowed to do.",
		"Right-click a tree, ore or pile to order it by hand. LMB selects a colonist.",
		"Press B to open the Architect menu: pick a building, then click to place it.",
		"Buildings need materials. Colonists carry them once Hauling is switched on.",
		"Once the materials arrive, builders finish the job on their own.",
		"F5 saves the colony. The next launch continues from that save.",
	]


## The help panel, reachable at any time with F1.
static func help_lines() -> Array:
	return [
		"LMB            select a colonist",
		"RMB            order work at the tile under the cursor",
		"B              Architect menu (pick a building, then click to place)",
		"X              demolish the building under the cursor",
		"R              research the next node at the bench under the cursor",
		"0-4            mining priority for the selected colonist (0 = off)",
		"Shift+0-4      research priority",
		"H              toggle hauling",
		"C              toggle construction",
		"F              centre the camera on the selected colonist",
		"WASD / drag    move the camera, wheel zooms",
		"F5 / F9        save the colony / reload it",
		"F1             show or hide this help",
	]


## True when a block of text carries no developer-only numbers. Used by the
## phase-3 test, and cheap enough to run on every frame of it.
static func is_player_facing(text: String) -> bool:
	for marker in DIAGNOSTIC_MARKERS:
		if text.contains(str(marker)):
			return false
	return true
