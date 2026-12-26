class_name PlayerText
extends RefCounted

const Health := preload("res://scripts/world/health_config.gd")

## Everything the player HUD says, in one place and with no nodes in it.
##
## The dev panel prints what the code knows ("haul:building:1:deliver:Colonist0",
## "target_blocked: building", "M0 R0 H1 C1"). A player needs the same facts in
## the opposite order: what is this colonist doing, why did it stop, and what is
## this building waiting for. Keeping the translation in a class that renders
## nothing means the wording is testable without opening a window.
##
## Issue #32: every player-facing string goes through the project CSV pipeline.
## Static helpers use TranslationServer directly because Godot forbids calling
## the instance-only tr() from a static function.

const FoodConfigScript := preload("res://scripts/world/food_config.gd")
const HealthConfigScript := preload("res://scripts/world/health_config.gd")
const TreeTypesScript := preload("res://scripts/world/tree_types.gd")

const BUILDING_NAMES: Dictionary = {
	"wood_bed": "Wood Bed",
	"wood_chair": "Wood Chair",
	"wood_table": "Wood Table",
	"wood_cookstove": "Cooking Stove",
	"wood_food_bin": "Food Bin",
	"wood_wall": "Wood Wall",
	"woven_fence": "Woven Fence",
	"reinforced_wall": "Reinforced Wall",
	"wood_floor": "Wood Floor",
	"wood_roof": "Wood Roof",
	"wood_door": "Wood Door",
	"reinforced_door": "Iron-banded Door",
	"research_bench": "Research Bench",
	"wood_storage": "Wood Storage",
	"wood_storehouse": "Wood Storehouse",
	"wood_workshop": "Wood Workshop",
	"copper_sawbench": "Copper Sawbench",
	"basic_generator": "Basic Generator",
	"power_conduit": "Power Conduit",
	"copper_isolator": "Copper Circuit Isolator",
	"copper_work_lamp": "Copper Work Lamp",
	"underground_scanner": "Underground Scanner",
	"deep_driller": "Deep Driller",
	"mineral_depot": "Mineral Depot",
	"iron_smelter": "Iron Smelter",
	"reinforced_storehouse": "Reinforced Storehouse",
}
const Items := preload("res://scripts/world/item_types.gd")
const OreKinds := preload("res://scripts/world/surface_ore.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const WorldContent := preload("res://scripts/rules/active_content.gd")

const MATERIAL_USE_DISPLAY_LIMIT := 3

static var _material_recipes: Array
static var _material_buildings: Array
static var _material_production_sites := {}
static var _material_construction_sites := {}
static var _material_catalog_checked := false
## The five ordinary work categories, in the order the identity editor cycles
## them with J. Only these take priorities: eating, resting and health are needs,
## not jobs (SDD-01 §3.5).
const JOB_ORDER: Array = ["mining", "research", "chopping", "hauling", "construction",
	"production", "foraging"]
const TECH_NAMES: Dictionary = {
	"deep_drilling": "Deep Drilling",
	"stock_planning": "Stock Planning",
	"ground_penetrating_scanner": "Ground-Penetrating Scanner",
}


## Substrings that only ever belong to the developer panel. A player HUD is not
## allowed to contain any of them; the phase-3 test asserts exactly that instead
## of trusting a screenshot review.
const DIAGNOSTIC_MARKERS: Array = [
	"FPS", "Explored", "Visible:", "Path calls", "Claims", "Dispatch passes",
	"Ticks", "Pinned", "Camera chunk", "Newly revealed", "ore_remaining",
]

## Lightweight, real-action-driven guide. `action` is the controller event that
## advances the step; nothing here advances on a timer or on panel opening.
const GUIDE_STEPS: Array = [
	{"id": "select", "action": "select", "title": "Select a colonist",
		"detail": "Left click a colonist to select them."},
	{"id": "move", "action": "move", "title": "Look around and move",
		"detail": "WASD / arrow keys pan, the wheel zooms. Right click open ground to move the selected colonist."},
	{"id": "mine", "action": "mine", "title": "Mine visible ore",
		"detail": "Right-click ripe berries or a mature tree to open its menu. Choose Mark for harvest or assign chopping. Mine visible ore or skip this step."},
	{"id": "priority", "action": "priority", "title": "Set work priorities",
		"detail": "0-4 sets mining priority, Shift+0-4 research. H and C toggle hauling and construction for the selected colonist."},
	{"id": "blueprint", "action": "blueprint", "title": "Place a blueprint",
		"detail": "Click Build or press B. Choose a building, then left-click a valid tile. The panel explains blocked spots."},
	{"id": "build", "action": "build", "title": "Watch the materials arrive",
		"detail": "Enable hauling, construction and production in Work. Store berries, then right-click the cookstove to order meals. Colonists eat and rest by themselves."},
	{"id": "research", "action": "research", "title": "Research at a bench",
		"detail": "With a finished bench under the cursor, press R to start the next available research."},
]


## The single translation lookup. Keep all keys in unbroken_frontier.csv.
static func _t(key: String) -> String:
	return TranslationServer.translate(key)

## Read the current keyboard bindings from InputMap. The same helper feeds both
## the help panel and contextual hints, so a remapped key is never advertised as
## its old default. Non-keyboard bindings remain visible in the Controls screen.
static func _shortcut(action_name: StringName, fallback: String) -> String:
	if not InputMap.has_action(action_name):
		return fallback
	var labels: Array[String] = []
	for event_v in InputMap.action_get_events(action_name):
		var event: InputEvent = event_v as InputEvent
		if not (event is InputEventKey):
			continue
		var label: String = _key_label(event)
		if not label.is_empty() and not labels.has(label):
			labels.append(label)
	return " / ".join(PackedStringArray(labels)) if not labels.is_empty() else _t("Unbound")


## Format a key without consulting DisplayServer. This matters because the same
## player-text helpers run in headless regression jobs where keyboard layout
## conversion is not supported by the display server.
static func _key_label(event: InputEventKey) -> String:
	var keycode: Key = event.get_keycode_with_modifiers()
	if event.keycode == KEY_NONE:
		keycode = event.get_physical_keycode_with_modifiers()
	if keycode == KEY_NONE:
		return ""
	return OS.get_keycode_string(keycode)


static func _digit_range_hint(first: int, last: int) -> String:
	var defaults_match: bool = true
	for digit in range(first, last + 1):
		var action_name := StringName("digit_%d" % digit)
		var expected_keycode: int = KEY_0 + digit
		var has_default_number: bool = false
		for event_v in InputMap.action_get_events(action_name):
			if not (event_v is InputEventKey):
				continue
			var key_event: InputEventKey = event_v as InputEventKey
			if key_event.keycode == expected_keycode or key_event.physical_keycode == expected_keycode:
				has_default_number = true
				break
		defaults_match = defaults_match and has_default_number
	if defaults_match:
		return str(first) if first == last else "%d-%d" % [first, last]
	var labels: Array[String] = []
	for digit in range(first, last + 1):
		labels.append(_shortcut(StringName("digit_%d" % digit), str(digit)))
	return " / ".join(PackedStringArray(labels))


static func _camera_pan_hint() -> String:
	return "%s / %s / %s / %s / arrow keys" % [
		_shortcut("move_forward", "W"),
		_shortcut("move_left", "A"),
		_shortcut("move_backward", "S"),
		_shortcut("move_right", "D"),
	]


static func building_name(type_id: String) -> String:
	var name := BuildingTypes.workshop_name(type_id)
	if name != "":
		return name
	return _t(str(BUILDING_NAMES.get(type_id, type_id)))


static func item_name(item_type_id: String) -> String:
	var name := Items.display_key(item_type_id)
	return _t(name) if Items.is_builtin(item_type_id) else name


static func tech_name(tech_id: String) -> String:
	return _t(str(TECH_NAMES.get(tech_id, tech_id)))


## One colonist, one sentence: what it is doing right now.
static func job_label(row: Dictionary) -> String:
	if str(row.get("state", "")) == "dead":
		return _t("Dead")
	if str(row.get("state", "")) == "incapacitated":
		return _t("Downed: cannot work")
	# MVP-04B: resting outranks everything else. It is a personal activity, not a
	# job, so it must not be described by the work target it does not have.
	if bool(row.get("resting", false)):
		var in_bed: Variant = row.get("in_bed")
		if in_bed is bool:
			return _t("Resting in bed") if in_bed else _t("Resting on the ground")
		return _t("Resting")
	if bool(row.get("going_to_bed", false)):
		return _t("Going to bed")
	# A stationary tactical order is intentional, not idle. Use the same
	# translated mode names as the combat toolbar, including in the roster.
	var combat: String = str(row.get("combat", ""))
	if combat in ["rally", "hold", "retreat"]:
		return _t("Combat: %s") % _t(combat)
	var job: String = str(row.get("job", ""))
	var state: String = str(row.get("state", ""))
	# `building` is the record id ("building:1"); the readable name comes from the
	# type, which the caller must resolve. Falls back to the id so a missing type
	# is visible instead of silently reading "Building".
	var type_id: String = str(row.get("building_type", ""))
	var building: String = building_name(type_id) if type_id != "" \
		else str(row.get("building", ""))
	var en_route := state in ["moving to work", "manual moving to work", "moving", "manual moving"]
	match job:
		"sow_fetch":
			return _t("Going to collect berries for planting") if en_route else _t("Collecting berries for planting")
		"sow":
			return _t("Going to plant berry bush") if en_route else _t("Planting berry bush")
		"attack":
			return _t("Attacking monster")
		"scan":
			return _t("Scanning underground")
		"drill":
			return _t("Deep drilling")
		"eat":
			# A meal assignment starts while the colonist is still walking.
			# The live work report combines the movement and work states.
			var food := str(row.get("food_item", ""))
			if bool(row.get("dining", false)):
				if Items.is_valid_id(food):
					return _t("Going to eat at table: %s" if en_route else "Eating at table: %s") % item_name(food)
				return _t("Going to eat at table") if en_route else _t("Eating at table")
			if food not in ["", Items.ID_FOOD_MEAL, Items.ID_FOOD_BERRY]:
				return _t("Going to eat %s" if en_route else "Eating %s") % item_name(food)
			var meal := food == Items.ID_FOOD_MEAL
			if en_route:
				return _t("Going to get a meal") if meal else _t("Going to get berries")
			return _t("Eating meal") if meal else _t("Eating berries")
		"mine":
			return _t("Mining ore")
		"forage":
			if not str(row.get("harvest_name", "")).is_empty():
				return "%s · %s" % [_t("Plant"), row.harvest_name]
			return _t("Harvesting berries")
		"emergency_forage":
			return _t("Foraging for a meal")
		"repair_wall":
			return _t("Going to repair wall") if en_route else _t("Repairing wall")
		"feed_downed":
			return _t("Going to feed a downed resident") if en_route else _t("Feeding a downed resident")
		"hunt":
			return _t("Hunting")
		"chop":
			return _t("Felling a tree")
		"pickup":
			return _t("Collecting wood")
		"haul_fetch":
			return _t("Fetching materials for %s") % building
		"haul":
			return _t("Delivering to %s") % building if building != "" else _t("Delivering materials")
		"retrieve":
			return _t("Taking from %s") % building if building != "" else _t("Taking from storage")
		"retrieve_drop":
			return _t("Placing retrieved items")
		"build":
			return _t("Building %s") % building if building != "" else _t("Building")
		"produce_fetch":
			# Two production legs share the "production" job id, so the card has
			# to read the leg from `job` (work_report exposes work_kind there).
			# "Walking" would hide that the trip is to fetch the workshop input.
			return _t("Fetching input for %s") % building if building != "" \
				else _t("Fetching production input")
		"produce":
			if type_id == "wood_cookstove":
				return _t("Cooking meal")
			return _t("Crafting at %s") % building if building != "" \
				else _t("Crafting at the workshop")
		"research":
			var tech: String = tech_name(str(row.get("tech", "")))
			return _t("Researching %s") % tech if tech != "" else _t("Researching")
	# Direct player movement has no work job, but it is still movement.
	# Handle it before the empty-job fallback so the HUD does not call it Idle.
	if state == "moving" or state == "manual moving":
		return _t("Walking")
	if state == "idle" or job == "":
		return _t("Idle")
	return _t("Working")


static func colonist_food_status(row: Dictionary) -> String:
	var food := float(row.get("food", FoodConfigScript.INITIAL_FOOD))
	var shown := int(round(food))
	var threshold := FoodConfigScript.SEEK_THRESHOLD
	var state := str(row.get("state", ""))
	if food > threshold and float(row.get("health", 0.0)) > 0.0 and not state.is_empty() \
			and state not in ["dead", "incapacitated"] and str(row.get("combat", "")) == "" \
			and not bool(row.get("seeking_food", false)) \
			and str(row.get("job", "")) not in ["eat", "emergency_forage"]:
		# Keep the displayed integer from falling on the threshold before the
		# real value crosses it. This is a trigger, not a route or timing promise.
		shown = maxi(shown, int(floor(threshold)) + 1)
		return _t("Food %d%% · seeks food at %d%%") % [shown, int(threshold)]
	if float(row.get("health", 0.0)) > 0.0 and state != "dead":
		if food <= FoodConfigScript.WARNING_THRESHOLD:
			return _t("Food %d%% · very hungry") % shown
		shown = maxi(shown, int(FoodConfigScript.WARNING_THRESHOLD) + 1)
	return _t("Food %d%%") % shown


## Same actual actor work-state used by the selected card and work roster.
static func is_player_work_order(row: Dictionary) -> bool:
	return str(row.get("job", "")) != "" and str(row.get("state", "")) in ["manual moving to work", "manual working"]


static func roster_activity(row: Dictionary) -> String:
	var activity := job_label(row)
	return "%s · %s" % [_t("Player order"), activity] if is_player_work_order(row) else activity


## The second half of a colonist line: progress, or why nothing is happening.
##
## A build or a delivery already reports its progress on the site panel, and the
## number here is the colonist's own cycle, not the site's. Showing both put two
## different percentages side by side ("1%" in the card, "15%" on the site) for
## the same wall, so the card stays quiet for those two jobs.
static func colonist_detail(row: Dictionary) -> String:
	var state: String = str(row.get("state", ""))
	if state == "incapacitated":
		return _t("Too hungry to recover") if float(row.get("food", 100.0)) <= Health.RECOVERY_MIN_FOOD \
			else _t("Recovering while fed and resting")
	# Tactical movement has no routine work progress or work failure reason.
	if str(row.get("combat", "")) in ["rally", "hold", "retreat"] and state != "dead":
		return _t("on the way") if state in ["moving", "manual moving"] else ""
	var job: String = str(row.get("job", ""))
	var parts: Array = []
	var manual_job := is_player_work_order(row)
	if manual_job:
		parts.append(_t("Player order"))
	# A resting colonist has no work cycle to report. Printing its 0% would
	# describe a job that is not running, which is exactly the misleading
	# progress the rest slice is required to avoid.
	if not bool(row.get("resting", false)):
		if state in ["working", "manual working"] and job != "build" and job != "haul":
			parts.append(_t("Work progress %d%%") % int(round(float(row.get("progress", 0.0)) * 100.0)))
		elif state in ["moving", "manual moving"] or (manual_job and state == "manual moving to work"):
			parts.append(_t("on the way"))
	# During a player order, suppress any previous automatic work
	# diagnostic (for example, "construction disabled") while the manual order
	# is active, otherwise stale work state leaks into the current order.
	if state != "manual moving" and not manual_job:
		const RANKING_LIMIT := "ranking incomplete: path call budget exhausted"
		var raw_reason := str(row.get("reason", ""))
		var ranking_limited := raw_reason == RANKING_LIMIT or str(row.get("ranking", "")) == RANKING_LIMIT
		if ranking_limited and state == "idle" and not bool(row.get("resting", false)) \
				and not bool(row.get("seeking_food", false)) and str(row.get("combat", "")).is_empty() \
				and raw_reason in ["", RANKING_LIMIT, "no work available"]:
			parts.append(_t("Not all work routes were checked."))
		elif raw_reason != RANKING_LIMIT:
			var reason := reason_label(raw_reason)
			if not reason.is_empty():
				parts.append(reason)
	if state == "manual moving":
		var manual_label: String = reason_label("manual move")
		if not parts.has(manual_label):
			parts.append(manual_label)
	return "  ".join(parts)


## Work reasons are the controller's own diagnostics. Translate the ones a player
## can act on, and pass anything else through unchanged rather than inventing a
## comforting sentence for a failure nobody predicted.
static func reason_label(reason: String) -> String:
	if reason.strip_edges() == "":
		return ""
	var text: String = reason.to_lower()
	if text.begins_with("finished ") and text.contains(" building:"):
		return _t("Completed %s") % building_name(reason.get_slice(" ", 1))
	if text.begins_with("stored ") and text.contains(" in building:"):
		return _t("Stocked %d %s") % [int(text.get_slice(" ", 1)), item_name(text.get_slice(" ", 2))]
	if text.begins_with("delivered ") and text.contains(" to building:"):
		return _t("Delivered %d %s") % [int(text.get_slice(" ", 1)), item_name(text.get_slice(" ", 2))]
	if text.contains("tree felled"):
		return _t("Tree felled")
	if text.contains("berry eaten") or text.contains("ate berries"):
		return _t("ate berries")
	if text == "drill output blocked":
		return _t("Last drill output was blocked. Clear a tile beside the drill.")
	if text == "drill no discovered ore":
		return _t("No discovered ore remains in range. Scan or relocate the drill.")
	if text == "stored food out of sight":
		return _t("Stored food is out of sight. Scout toward a pantry.")
	if text.contains("emergency foraging off"):
		return _t("No food reachable. Emergency foraging is off.")
	if text.contains("unsafe berry route"):
		return _t("No safe route to berries")
	if text.contains("berry harvest failed"):
		return _t("Cannot place harvested berries")
	if text.contains("no reachable known food"):
		return _t("no reachable known food")
	if text == "no storage capacity left":
		return _t("The destination storage is full. Free space or add storage.")
	if text == "drop failed: colonist carries nothing":
		return _t("Nothing carried to drop.")
	if text == "the workshop order was paused":
		return _t("the workshop order is paused")
	if text == "looking for food":
		return _t("Looking for food")
	if text == "named_seed_source_changed":
		return _t("The seed pile changed. Reopen the farm menu to try again.")
	if text.contains("berry stack is empty") or text.contains("berry target is invalid") \
			or text.contains("berry stack out of sight") or text.contains("not close enough to berries"):
		return _t("berry target was lost")
	if text.contains("manual move"):
		return _t("Manual move")
	if text.contains("target_blocked") or text.contains("blocked by"):
		return _t("blocked - something is in the way")
	if text.contains("unreachable") or text.contains("no path"):
		return _t("no route to the target")
	if text.contains("not adjacent"):
		return _t("could not get close enough")
	if text.contains("no longer visible"):
		return _t("out of sight now")
	if text.contains("ore depleted"):
		return _t("ore depleted")
	if text.contains("already complete") or text.contains("already finished"):
		return _t("someone else finished it")
	if text.contains("missing materials"):
		return _t("there are no materials yet")
	if text.contains("no longer needs"):
		return _t("the site does not need it any more")
	if text.contains("nothing to deliver"):
		return _t("nothing in hand to deliver")
	if reason.ends_with(" disabled"):
		var job := reason.trim_suffix(" disabled")
		if job in WorkSettings.KNOWN_JOBS:
			return "%s · %s" % [job_name(job), priority_level(0)]
	if text.contains("all jobs off"):
		return _t("every job is turned off")
	if text.contains("no target") or text.contains("no work available"):
		return _t("nothing to do right now")
	return reason


## Build site status, as a player reads it.
static func site_status(status: String) -> String:
	match status:
		"fetching materials":
			return _t("Fetching from storage")
		"materials in transit":
			return _t("Materials in transit")
		"waiting for materials":
			return _t("Waiting for materials")
		"ready to build":
			return _t("Ready to build")
		"building":
			return _t("Under construction")
		"paused":
			return _t("Paused")
		"complete":
			return _t("Finished")
	return status


## "Wood Wall   2/2 wood   25%   Paused" - the line under the site's name.
static func site_detail(row: Dictionary) -> String:
	var parts: Array = []
	var bill: Dictionary = row.get("bill", {})
	var have: Dictionary = row.get("delivered", {})
	var keys: Array = bill.keys()
	keys.sort()
	for key in keys:
		parts.append(_t("%d/%d %s") % [int(have.get(key, 0)), int(bill[key]),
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
		parts.append(_t("%d %s") % [count, name])
	if parts.is_empty():
		return ""
	return _t("On the ground here: %s") % ", ".join(parts)


static func research_line(summary: Dictionary) -> String:
	var available: Array = summary.get("available", [])
	var unlocked: Array = summary.get("unlocked", [])
	var progress: Dictionary = summary.get("progress", {})
	var parts: Array = []
	for tech_v in available:
		var tech: String = str(tech_v)
		var current: float = _fraction_of(progress.get(tech, 0.0))
		parts.append(_t("%s %d%%") % [tech_name(tech), int(round(current * 100.0))])
	var text: String = _t("Research:") + " "
	if not parts.is_empty():
		text += ", ".join(parts)
	elif unlocked.is_empty():
		text += _t("nothing available")
	else:
		text += _t("all known")
	if not unlocked.is_empty():
		var names: Array = []
		for tech_v in unlocked:
			names.append(tech_name(str(tech_v)))
		text += "   " + _t("known: %s") % ", ".join(names)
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
	var c_word: String = _t("colonist") if colonists == 1 else _t("colonists")
	var b_word: String = _t("building") if buildings == 1 else _t("buildings")
	return _t("%d %s   %d %s") % [colonists, c_word, buildings, b_word]


## The first-entry guide: short, and each line is tied to a real player action.
static func guide_lines() -> Array:
	var lines: Array = []
	for step in GUIDE_STEPS:
		lines.append(_t(str((step as Dictionary).get("title", ""))))
	return lines


static func guide_title(index: int) -> String:
	if index < 0 or index >= GUIDE_STEPS.size():
		return ""
	return _t(str((GUIDE_STEPS[index] as Dictionary).get("title", "")))


static func guide_detail(index: int) -> String:
	if index < 0 or index >= GUIDE_STEPS.size():
		return ""
	match index:
		0:
			return "\n".join([
				_t("Select a colonist, or choose %s for your first meal:") % _t("Start playing"),
				_t("1. %s → %s (if shown)") % [_t("Colonists / Work"), _t("Harvest and Field Orders")],
				_t("   %s, then tap ripe berries.") % _t("Mark berry harvest"),
				"2. %s → %s: %s + %s" % [_t("Build"), _t("Function"), _t("Food Bin"), _t("Cooking Stove")],
				_t("3. Select the finished stove: %s → %s") % [_t("Target actions"), _t("Cook 4 meals")],
				"%s → %s" % [_t("Game menu"), _t("Save and return to main menu")],
			])
		1:
			return _t("%s: pan; wheel: zoom. Right-click visible ground to move, or choose Explore toward here when offered.") % _camera_pan_hint()
		3:
			var digits: String = _digit_range_hint(0, 4)
			return _t("In Work: 0 is off, 1 is highest. %s mining; Shift+%s research. %s toggles hauling; %s toggles construction.") % [
				digits, digits, _shortcut("toggle_selected_hauling", "H"),
				_shortcut("toggle_selected_construction", "C")]
		4:
			return _t("Click Build or press %s. For survival, start with a food bin, cookstove and beds. Left-click a valid tile.") % _shortcut("open_architect", "B")
		6:
			return _t("With a finished bench under the cursor, press %s to start the next available research.") % _shortcut("start_research", "R")
	return _t(str((GUIDE_STEPS[index] as Dictionary).get("detail", "")))


static func guide_action(index: int) -> String:
	if index < 0 or index >= GUIDE_STEPS.size():
		return ""
	return str((GUIDE_STEPS[index] as Dictionary).get("action", ""))


## The help panel, reachable at any time with F1. Every line matches an input
## branch in ColonyExploration._unhandled_input(); in particular, right-clicking
## a tree is NOT a chop command.
static func help_lines() -> Array:
	var digits: String = _digit_range_hint(1, 9)
	var priorities: String = _digit_range_hint(0, 4)
	return [
		_t("Left click: select one or inspect; drag: select a group. Click a colonist without Shift to return to single selection."),
		_t("RMB: open context actions on objects; right click open ground to move"),
		_t("Ctrl+%s: save control group; Ctrl+Shift+%s: recall") % [digits, digits],
		_t("%s: Architect menu - %s pick, Tab category, Enter choose") % [
			_shortcut("open_architect", "B"), digits],
		_t("Shift + right click visible walkable open ground: queue moves for one or more selected colonists."),
		_t("%s: demolish the building under the cursor") % _shortcut("demolish_building", "X"),
		_t("%s: next research at the bench under the cursor") % _shortcut("start_research", "R"),
		_t("%s: mining priority; Shift+%s: research priority") % [priorities, priorities],
		_t("%s / %s: toggle hauling / construction for the selected colonist") % [
			_shortcut("toggle_selected_hauling", "H"),
			_shortcut("toggle_selected_construction", "C")],
		_t("%s: colonist roster and shared work identities") % _shortcut("toggle_colonist_roster", "P"),
		_t("%s: drop the carried stack at the colonist's tile") % _shortcut("drop_carried_stack", "G"),
		_t("%s: focus the selected colonist once") % _shortcut("focus_selected_colonist", "F"),
		_t("%s: stop selected walking orders") % _shortcut("stop_selected_walks", "Backspace"),
		_t("%s: select the next visible colonist on screen") % _shortcut("select_next_visible_colonist", "F2"),
		_t("%s: pan up; %s: pan left; %s: pan down; %s: pan right; arrow keys also pan; middle drag pans; wheel zooms") % [
			_shortcut("move_forward", "W"), _shortcut("move_left", "A"),
			_shortcut("move_backward", "S"), _shortcut("move_right", "D")],
		_t("%s: save / %s: reload the current slot") % [
			_shortcut("save_world", "F5"), _shortcut("load_world", "F9")],
		_t("Bottom right: Pause / Resume; 1x, 2x, 3x speed"),
		_t("Esc: open the pause menu"),
		_t("%s: show or hide this help") % _shortcut("toggle_controls_help", "F1"),
		_t("Enter in help: reopen the first-entry guide"),
	]


## Contextual mouse hint, built from the controller's visibility gates. The
## caller supplies only booleans already checked through those gates, so a fogged
## tile can never leak a resource, pile, tree or building into this line.
static func context_hint(ctx: Dictionary) -> String:
	if bool(ctx.get("placing", false)):
		return _t("Placing: left click place, right click / Esc back, %s close") % _shortcut("open_architect", "B")
	if bool(ctx.get("architect_menu", false)):
		var last := clampi(int(ctx.get("architect_rows", 9)), 1, 9)
		return _t("Architect menu: %s pick, Tab category, Enter choose, %s/Esc close") % [
			_digit_range_hint(1, last) + " / ↑↓", _shortcut("open_architect", "B")]
	var selected: bool = bool(ctx.get("selected", false))
	if not selected:
		# Building facts do not depend on a colonist: X demolishes with nothing
		# selected, and an unfinished or exhausted bench must not advertise R.
		if bool(ctx.get("bench", false)):
			return _bench_hint(ctx, false)
		if bool(ctx.get("building", false)):
			return _t("%s demolishes the building under the cursor") % _shortcut("demolish_building", "X")
		return _t("No colonist selected - left click one first")
	if bool(ctx.get("ore", false)):
		return _t("Right click visible ore, then choose Mine")
	if bool(ctx.get("ground", false)):
		return _t("Right click the pile, then choose Pick up")
	if bool(ctx.get("bench", false)):
		return _bench_hint(ctx, true)
	if bool(ctx.get("building", false)):
		return _t("%s demolishes the building under the cursor") % _shortcut("demolish_building", "X")
	if bool(ctx.get("tree", false)):
		# This hint also appears over saplings; only mature trees offer chop orders.
		return _t("Assign chopping from a mature tree's menu (mouse: right-click), or let workers chop automatically.")
	if bool(ctx.get("walkable", false)):
		return _t("Right click open ground to move the selected colonist")
	return _t("%s build   %s save   %s help") % [_shortcut("open_architect", "B"), _shortcut("save_world", "F5"), _shortcut("toggle_controls_help", "F1")]


## A bench hint describes what command_selected_research() will really accept:
## it refuses an unfinished bench, and once every node is unlocked there is no
## next research to start. Both facts come from the controller, after its
## VISIBLE gate, never from a guess here.
static func _bench_hint(ctx: Dictionary, selected: bool) -> String:
	if not bool(ctx.get("bench_complete", false)):
		return _t("Bench under construction: wait until it is finished before research; %s demolishes") % _shortcut("demolish_building", "X")
	if not bool(ctx.get("research_available", false)):
		return _t("Finished bench: all research is done; %s demolishes") % _shortcut("demolish_building", "X")
	if not selected:
		return _t("Finished bench: select a colonist, then %s starts research; %s demolishes") % [_shortcut("start_research", "R"), _shortcut("demolish_building", "X")]
	return _t("Finished bench: %s starts the next research; %s demolishes") % [_shortcut("start_research", "R"), _shortcut("demolish_building", "X")]


## UX-01 inspection panel. The controller supplies a read-only projection; this
## function only names facts. A fogged target stops before any live detail is
## formatted, so an unexplored cell can never name its ore, pile or building.
static func reserve_order_title(row: Dictionary) -> String:
	return _t("Two-meal reserve") if bool(row.get("enabled", false)) else _t("Reserve paused")


static func reserve_order_count(info: Dictionary) -> String:
	var goal: int = int(info.get("target", 0))
	if bool(info.get("met", false)):
		return _t("Reserve target met: %d meals") % goal
	var counted: int = int(info.get("count", -1))
	if counted >= 0:
		return _t("Counted meals: %d/%d") % [counted, goal]
	return _t(str(info.get("block", "")))


static func production_state_text(row: Dictionary) -> String:
	var state := _production_phase(row)
	var left := int(row.get("remaining", 0))
	if left <= 0:
		return state
	if not bool(row.get("enabled", false)):
		state = _t("Batch paused")
	# A finite order counts recipe cycles; the player orders output items.
	var output_per_cycle := maxi(1, int(row.get("output_count", 1)))
	return _t("%s · %d left") % [state, left * output_per_cycle]


static func personal_meal_text(row: Dictionary) -> String:
	var meal: Dictionary = row.get("personal_meal", {})
	if meal.is_empty():
		return ""
	var name := str(meal.get("name", ""))
	if str(meal.get("status", "")).is_empty():
		return _t("%s has a personal cooking order here") % name
	return _t("Personal meal: %s · %s") % [name, _production_phase(meal)]


static func _production_phase(row: Dictionary) -> String:
	# The report's derived status is authoritative. Reading `input_stored`
	# here would call a fetched log "waiting" after it left the crate but before
	# the colonist reached the bench.
	var status: String = str(row.get("status", ""))
	match status:
		"not finished", "order off", "no recipe", "fetching input", \
		"carrying input", "waiting for worker", "Workshop needs power":
			return _t(status)
		"working":
			return _t("working %.1f/%.1fs") % [float(row.get("progress", 0.0)),
				float(row.get("seconds", 0.0))]
		"waiting for input":
			return waiting_input_text(row)
	# Older callers may hand us a row without `status`; keep the derived answer
	# conservative instead of inventing a new state ledger here.
	if not bool(row.get("complete", false)):
		return _t("not finished")
	if not bool(row.get("enabled", false)):
		return _t("order off")
	if str(row.get("fetching", "")) != "":
		return _t("fetching input")
	if str(row.get("carrier", "")) != "":
		return _t("carrying input")
	if int(row.get("input_stored", 0)) < maxi(1, int(row.get("input_count", 1))):
		return waiting_input_text(row)
	return _t("working %.1f/%.1fs") % [float(row.get("progress", 0.0)),
		float(row.get("seconds", 0.0))]


## Issue #114: when a workshop really is waiting for input, name both the stock
## on hand and the units one batch needs. The numbers belong to this state only:
## a batch that is paused, fetching or carrying keeps its own wording and must
## not be re-labelled as "waiting for X" just because its crate is empty.
static func waiting_input_text(row: Dictionary) -> String:
	var item: String = item_name(str(row.get("input_item", "")))
	var stored: int = int(row.get("input_stored", 0))
	var needed: int = maxi(1, int(row.get("input_count", 1)))
	var free: int = int(row.get("input_free", -1))
	if stored >= needed and free >= 0 and free < needed:
		return _t("waiting for %s: %d in storage, %d unreserved") % [item, stored, free]
	return _t("waiting for %s: %d in storage, %d needed per batch") % [
		item, stored, needed]


## Issue #113: colony-wide food totals from the storage_report snapshot.
##
## Only finished storages count. A blueprint is not a warehouse and ground
## piles or carried loads are not in a warehouse ledger, so neither can inflate
## the number. The caller passes the complete rows from storage_report(); an
## empty but finished warehouse is a real zero, and no warehouse at all makes
## this return "" so the HUD shows no food line in that case.
##
## The categories are kept separate (prepared meals vs berries) instead of a
## single "food" number: a player deciding whether to cook must know which one
## the colony actually has. Per-building detail in the HUD is not replaced by
## this summary.
static func stored_food_summary(storage_rows: Array) -> String:
	var meals: int = 0
	var berries: int = 0
	var warehouse_count: int = 0
	for row_v in storage_rows:
		var row: Dictionary = row_v as Dictionary
		if not bool(row.get("complete", false)):
			continue
		warehouse_count += 1
		var items: Dictionary = row.get("items", {}) as Dictionary
		meals += int(items.get("food.meal", 0))
		berries += int(items.get("food.berry", 0))
	# A finished but empty warehouse still reads zero; only the absence of any
	# finished warehouse hides the line.
	if warehouse_count <= 0:
		return ""
	return _t("Food in storage: %d meals   %d berries") % [meals, berries]


## Local storage is not a global stockpile: show only the selected building.
static func storage_contents(row: Dictionary) -> String:
	var contents := storage_item_amounts(row.get("items", {}))
	return _t("Empty storage") if contents.is_empty() else _t("Stored: %s") % contents


static func storage_item_amounts(items: Dictionary, separator: String = ", ") -> String:
	var keys: Array = items.keys()
	keys.sort()
	var parts := PackedStringArray()
	for key in keys:
		var count: int = int(items[key])
		if count > 0:
			parts.append(_t("%d %s") % [count, item_name(str(key))])
	return separator.join(parts)


## The meal/berry line keeps the established zero-count kitchen cue.
## Other items are shown once in the same registered-container snapshot.
static func storage_overview_lines(storage_rows: Array) -> Array[String]:
	var lines: Array[String] = []
	var food_line := stored_food_summary(storage_rows)
	if not food_line.is_empty():
		lines.append(food_line)
	var other_items: Dictionary = {}
	for row: Dictionary in storage_rows:
		if not bool(row.get("complete", false)):
			continue
		for item: String in row.get("items", {}):
			if item in ["food.meal", "food.berry"]:
				continue
			other_items[item] = int(other_items.get(item, 0)) + int(row.items[item])
	var contents := storage_item_amounts(other_items)
	if not contents.is_empty():
		lines.append(_t("Other items stored in registered containers: %s") % contents)
	return lines


static func production_recipe_line(row: Dictionary) -> String:
	var input: String = str(row.get("input_item", ""))
	var output: String = str(row.get("output_item", ""))
	if input == "" or output == "":
		return ""
	return _t("Recipe: %d %s -> %d %s") % [int(row.get("input_count", 0)), item_name(input), int(row.get("output_count", 0)), item_name(output)]


static func _recovery_hint(target: Dictionary) -> String:
	var health := float(target.get("health", HealthConfigScript.MAX_HEALTH))
	if health <= HealthConfigScript.MIN_HEALTH or health >= HealthConfigScript.MAX_HEALTH:
		return ""
	var fed := float(target["food"]) > HealthConfigScript.RECOVERY_MIN_FOOD
	var resting := bool(target["resting"])
	var threshold := int(HealthConfigScript.RECOVERY_MIN_FOOD)
	if not fed and not resting:
		return _t("Recovery needs rest and food above %d%%.") % threshold
	if not fed:
		return _t("Recovery needs food above %d%%.") % threshold
	if not resting:
		return _t("Recovery needs rest.")
	return _t("Rest and food needs for recovery are met.")


## Cache reference IDs, not localized labels or current availability. Refresh
## only when the active recipe/building arrays are swapped, not each HUD frame.
static func _refresh_material_uses() -> void:
	if (_material_catalog_checked and is_same(_material_recipes, WorldContent.recipes)
			and is_same(_material_buildings, WorldContent.buildings)):
		return
	_material_catalog_checked = true
	_material_recipes = WorldContent.recipes
	_material_buildings = WorldContent.buildings
	_material_production_sites = {}
	_material_construction_sites = {}
	for recipe_id: String in Recipes.all_ids():
		var station := Recipes.building_of(recipe_id)
		if Buildings.is_placeable(station):
			_index_material_uses(_material_production_sites, Recipes.input_of(recipe_id), station)
	for building_id: String in Buildings.placeable_types():
		_index_material_uses(_material_construction_sites, Buildings.build_materials(building_id), building_id)


static func _index_material_uses(index: Dictionary, bill: Dictionary, type_id: String) -> void:
	for item: String in bill:
		var sites: Array = index.get(item, [])
		if sites.size() < MATERIAL_USE_DISPLAY_LIMIT and not sites.has(type_id):
			sites.append(type_id)
			index[item] = sites


static func _material_use_labels(sites: Array) -> String:
	var names: PackedStringArray = []
	for type_id: String in sites:
		names.append(building_name(type_id))
	return ", ".join(names)


static func _material_use_lines(item: String) -> Array[String]:
	_refresh_material_uses()
	var result: Array[String] = []
	var production: Array = _material_production_sites.get(item, [])
	var construction: Array = _material_construction_sites.get(item, [])
	if not production.is_empty():
		result.append(_t("Production uses include: %s") % _material_use_labels(production))
	if not construction.is_empty():
		result.append(_t("Construction uses include: %s") % _material_use_labels(construction))
	if result.is_empty() and item == Items.ID_COPPER_ORE:
		result.append(_t("No recipe or building uses copper ore in this world."))
	return result


## A mixed pile already lists its contents. Do not imply every item has the
## same uses or fill the inspection card with an unbounded combined list.
static func _single_pile_material(items: Array) -> String:
	var material := ""
	for item: Dictionary in items:
		var id: String = item.get("item_type_id", "")
		if id.is_empty() or int(item.get("count", 0)) <= 0:
			continue
		if material != "" and id != material:
			return ""
		material = id
	return material


static func inspection_lines(target: Dictionary) -> String:
	var kind: String = str(target.get("kind", "tile"))
	var tile: Vector2i = target.get("tile", Vector2i.ZERO)
	var actor: String = str(target.get("actor_id", ""))
	var lines: Array = [
		_t("Inspect: %s") % inspect_kind(kind),
		_t("Command actor: %s") % (actor if actor != "" else _t("none")),
		_t("Tile: %d,%d") % [tile.x, tile.y],
	]
	if bool(target.get("managed_blueprint", false)):
		lines.append(_t("Blueprint"))
		lines.append(_t("Resume new automatic jobs here") if target.get("blueprint_dispatch_paused", false) \
			else _t("Pause new automatic jobs here"))
		lines.append(_t("Not currently visible - no live details"))
		return "\n".join(lines)
	if bool(target.get("managed_farm", false)):
		lines.append(_t("Resume automatic planting on this square") if target.get("sow_paused", false) \
			else _t("Pause automatic planting on this square"))
		lines.append(_t("Resume automatic harvest on this square") if target.get("harvest_paused", false) \
			else _t("Pause automatic harvest on this square"))
		lines.append(_t("Harvest mark kept. Bring a colonist back to see this tile.") \
			if bool(target.get("hidden_harvest_mark", false)) else _t("Not currently visible - no live details"))
		return "\n".join(lines)
	if not bool(target.get("visible", false)) and not target.get("managed_workshop", false) \
			and not target.get("managed_storage", false):
		lines.append(_t("Harvest mark kept. Bring a colonist back to see this tile.") \
			if bool(target.get("hidden_harvest_mark", false)) else _t("Not currently visible - no live details"))
		return "\n".join(lines)
	match kind:
		"colonist":
			lines.append(_t("Colonist: %s") % str(target.get("id", "")))
			if target.has("health"):
				lines.append(_t("Health %d%%") % int(round(float(target["health"]))))
			if bool(target.get("off_duty", false)):
				lines.append(_t("Not taking new automatic work"))
			var recovery := _recovery_hint(target)
			if recovery != "":
				if bool(target.get("can_reenable_emergency_forage", false)):
					recovery = _t("Rest + food >%d%%. Forage: Work → Y.") % int(HealthConfigScript.RECOVERY_MIN_FOOD)
				lines.append(recovery)
		"monster":
			lines.append(_t("Health: %d") % int(target.get("hp", 0)))
		"building":
			lines.append(_t("Building: %s") % building_name(str(target.get("type", ""))))
			if target.has("hp"):
				lines.append(_t("Durability: %d/%d") % [int(target["hp"]), int(target["max_hp"])])
				if target.get("exposed", false):
					lines.append(_t("Exposed frontier"))
			var power: Dictionary = target.get("power", {}) as Dictionary
			if not power.is_empty():
				lines.append(power_line(power))
			var row: Dictionary = {
				"bill": target.get("bill", {}),
				"delivered": target.get("delivered", {}),
				"construction": float(target.get("construction", 0.0)),
				"status": str(target.get("status", "")),
			}
			if str(target.get("state", "")) == "complete":
				var complete_label := "Finished"
				if str(target.get("type", "")) == "wood_bed":
					complete_label = "Bed built: auto rest, roof optional"
				var sleeper := str(target.get("bed_sleeper", ""))
				lines.append(_t(complete_label) if sleeper.is_empty() else _t("Resting here: %s") % sleeper)
				if target.has("bed_preference_name"):
					var preferred := str(target.get("bed_preference_name", ""))
					lines.append(_t("Preferred bed: %s") % preferred if not preferred.is_empty() else _t("Preferred bed: unassigned"))
				if target.has("bed_shelter_bonus"):
					lines.append(_t("Sheltered bed: %d percent faster energy recovery") % int(target["bed_shelter_bonus"]))
					if target.has("bed_floor_bonus"):
						lines.append(_t("Fully floored room: %d percent additional energy recovery") % int(target["bed_floor_bonus"]))
					else:
						lines.append(_t("%s → %s: +%d%% recovery when fully floored") % [_t("Build"), building_name(Buildings.TYPE_WOOD_FLOOR),
							roundi((RestConfig.FLOORED_SHELTERED_BED_RESTORE_MULTIPLIER - 1.0) * 100.0)])
				elif str(target.get("type", "")) == Buildings.TYPE_WOOD_BED and bool(target.get("visible", false)):
					# Inspection already gets the live room snapshot. No extra room scan.
					var bed_room: Dictionary = target.get("room", {})
					if not bed_room.is_empty():
						if not bool(bed_room.get("enclosed", false)):
							lines.append(_t("No bed shelter bonus: finish the walls or doors around a small room"))
						else:
							var missing := int(bed_room.get("area", 0)) - int(bed_room.get("roof_count", 0))
							if missing > 0:
								lines.append(_t("No bed shelter bonus: uncovered room squares: %d") % missing)
				if target.has("bench_research"):
					var research: Array = target["bench_research"]
					if research.is_empty():
						lines.append(_t("No research assigned to this bench"))
					for study: Dictionary in research:
						var activity := "Assigned here: %s — %s (%d%%)"
						match str(study.get("stage", "")):
							"working":
								activity = "Researching here: %s — %s (%d%%)"
							"moving":
								activity = "Heading here to research: %s — %s (%d%%)"
						lines.append(_t(activity) % [str(study.get("name", "")),
							tech_name(str(study.get("tech", ""))), int(study.get("percent", 0))])
				if str(target.get("type", "")) == Buildings.TYPE_DEEP_DRILLER:
					var next_ore := str(target.get("drill_target_item", ""))
					if bool(target.get("drill_out_of_ore", false)):
						lines.append(_t("No discovered ore remains in range. Scan or relocate the drill."))
					elif not next_ore.is_empty():
						lines.append(_t("Next ore: %s") % item_name(next_ore))
				var storage: Dictionary = target.get("storage", {})
				if not storage.is_empty():
					lines.append(_t("%d/%d stored  %d free") % [int(storage.get("stored", 0)), int(storage.get("capacity", 0)), int(storage.get("free", 0))])
					lines.append(storage_contents(storage))
				var production: Dictionary = target.get("production", {})
				if not production.is_empty():
					var recipe: String = production_recipe_line(production)
					if recipe != "":
						lines.append(recipe)
					var production_state := production_state_text(production)
					# Unlimited orders carry no remaining count; name the mode
					# in the inspector without changing the compact colony summary.
					var reserve: Dictionary = production.get("reserve", {})
					var output_reserve: Dictionary = production.get("output_reserve", {})
					var personal_cook := str(target.get("personal_cook", ""))
					var personal_status := personal_meal_text(production)
					if not personal_status.is_empty():
						lines.append(personal_status)
						lines.append(_t("Shared order: %s") % production_state)
					elif not personal_cook.is_empty():
						lines.append(_t("%s has a personal cooking order here") % personal_cook)
					elif not reserve.is_empty():
						var reserve_title := reserve_order_title(production)
						if bool(production.get("enabled", false)) and int(reserve.get("count", -1)) >= 0:
							reserve_title += " · " + production_state
						lines.append(_t("Production: %s") % reserve_title)
						lines.append(reserve_order_count(reserve))
						lines.append(_t("Counts meals in storage, carried by living colonists, and next to this stove"))
					elif str(output_reserve.get("item", "")) == Items.ID_WOOD_PLANK:
						lines.append(_t("Plank reserve target: %d") % int(output_reserve.get("target", 0)))
						lines.append(_t("Production: %s") % production_state)
					else:
						if bool(production.get("complete", false)) and bool(production.get("enabled", false)) and int(production.get("remaining", -1)) == 0:
							production_state = _t("Continuous order · %s") % production_state
						lines.append(_t("Production: %s") % production_state)
					var progress := float(production.get("progress", 0.0))
					var seconds := float(production.get("seconds", 0.0))
					if personal_cook.is_empty() and bool(production.get("complete", false)) \
							and not bool(production.get("enabled", false)) and progress > 0.0 and seconds > 0.0:
						lines.append(_t("Work kept for next output: %.1f / %.1f s") % [progress, seconds])
					var stocked: int = int(production.get("input_stored", 0))
					var required: int = int(production.get("input_count", 0))
					var material: String = str(production.get("input_item", ""))
					if (str(production.get("status", "")) == "waiting for worker"
						and bool(production.get("enabled", false)) and material != ""
						and required > 0 and stocked >= required):
						lines.append(_t("In storage: %d × %s") % [stocked, item_name(material)])
					if production.get("status", "") == "waiting for input" \
							and production.get("input_wait_reason", "") == "off_duty_carrier":
						lines.append(_t("A resident not taking new automatic jobs is carrying the required material."))
					var loose_input := int(target.get("production_visible_loose_input", 0))
					if str(production.get("status", "")) == "waiting for input" and loose_input > 0 and material != "":
						lines.append(_t("Nearby on the ground: %d × %s (route not checked)") % [loose_input, item_name(material)])
						lines.append(_t("Store the materials in a suitable warehouse, or have a production worker pick them up."))
					var reserve_needs_meals := reserve.is_empty() or (int(reserve.get("count", -1)) >= 0
						and not bool(reserve.get("met", false)) and str(reserve.get("block", "")).is_empty())
					if reserve_needs_meals and personal_cook.is_empty() \
							and str(production.get("status", "")) == "waiting for input" and bool(production.get("enabled", false)) \
							and str(production.get("recipe", "")) == Recipes.RECIPE_BERRY_MEAL \
							and required > 0 and stocked < required:
						lines.append(_t("Mark berries for harvest and store them in a food bin."))
					if bool(target.get("production_staffing_needed", false)):
						lines.append(_t("Enable production in Colonists / Work"))
					if personal_cook.is_empty():
						lines.append(_t("Right click to change the production order"))
			else:
				lines.append(_t("Blueprint"))
				lines.append(site_detail(row))
				if str(target.get("state", "")) == "blueprint" and row.status == "waiting for materials":
					lines.append(_t("Right-click to check delivery options."))
		"item":
			var items: Array = target.get("items", [])
			lines.append(ground_line(items))
			var material := _single_pile_material(items)
			if material != "":
				var restore := FoodConfigScript.restore_for(material)
				if restore > 0.0:
					var points := str(int(restore)) if restore == floor(restore) else String.num(restore)
					lines.append(_t("Satiation restored per unit: %s") % points)
				lines.append_array(_material_use_lines(material))
		"ore":
			var ore_id := int(target.get("ore_id", 0))
			var ore_name := _t("Copper vein") if ore_id == OreKinds.ORE_COPPER else _t("Iron vein")
			var remaining := int(target.get("remaining", 0))
			lines.append(_t("%s   %d left") % [ore_name, remaining])
			var material := Items.ore_item_id(ore_id)
			if remaining > 0 and material != "":
				lines.append_array(_material_use_lines(material))
		"tree":
			var growth := int(target.get("growth", 0))
			lines.append(_t("Tree   growth %d") % growth)
			lines.append(_t("Not mature enough to fell for logs.") if growth < TreeTypesScript.GROWTH_MATURE else _t("Mature tree"))
		"plant":
			if target.has("berry_mature"):
				lines.append(_t("Berries: ready to harvest" if bool(target["berry_mature"]) else "Berries: still growing"))
			elif target.has("plant_name"):
				lines.append("%s   G → %s" % [target.plant_name, item_name(target.harvest_item)])
			else:
				lines.append(_t("Plant life"))
		_:
			lines.append(_t("Ground: %s") % str(target.get("terrain_kind", "normal")))
			if bool(target.get("walkable", false)):
				lines.append(_t("Open ground"))
	var intake: Dictionary = target.get("stockpile_intake", {})
	match str(intake.get("state", "")):
		"blocked":
			lines.append(_t("Stockpile: tile blocked"))
		"incompatible":
			lines.append(_t("Stockpile: incompatible items on this tile"))
		"full":
			lines.append(_t("Stockpile: full (%s)") % item_name(str(intake.item)))
		"open":
			var room_left := int(intake.room)
			var item := str(intake.item)
			lines.append(_t("Stockpile: %d units of one accepted type (e.g. logs or raw meat)") % room_left if item.is_empty()
				else _t("Stockpile: room for %d × %s only") % [room_left, item_name(item)])
	var underground: Dictionary = target.get("underground", {})
	if not underground.is_empty():
		var item := Items.ore_item_id(int(underground.get("ore_id", 0)))
		if not item.is_empty():
			lines.append(_t("Underground deposit: %s (%d left in this tile)") % [
				item_name(item), int(underground.get("remaining", 0))])
	if target.has("animal_name"):
		var name := str(target["animal_name"])
		if target.has("animal_mature"):
			var mature := bool(target.animal_mature)
			var observation := bool(target.get("animal_observation_only", false))
			var status := _t("Adult") if mature else _t("Juvenile: too young to hunt")
			if observation:
				status = _t("Adult: observation only") if mature else _t("Juvenile: observation only")
			lines.append(_t("Animal: %s (%s)") % [name, status])
		else:
			lines.append(_t("Animal: %s") % name)
		var hunt_drop: Dictionary = target.get("animal_hunt_drop", {})
		if not hunt_drop.is_empty():
			lines.append(_t("Hunt yield: %s × %d") % [item_name(str(hunt_drop.item)), int(hunt_drop.count)])
		if target.has("animal_hunger"):
			var hunger_key := "Animal hunger: %d/100"
			if bool(target.get("animal_starving", false)):
				hunger_key = "Animal hunger: %d/100 (severe)"
			lines.append(_t(hunger_key) % int(target.animal_hunger))
		if bool(target.get("animal_breeding", false)):
			lines.append(_t("Breeding cycle active"))
	var room: Dictionary = target.get("room", {})
	if bool(room.get("enclosed", false)):
		var roles: Dictionary = {"empty": "Empty room", "mixed": "Mixed-use room",
			"bedroom": "Bedroom", "kitchen": "Kitchen", "storage": "Storeroom", "dining": "Dining room", "general": "General room"}
		lines.append(_t("Enclosed: %s (%d tiles)") % [_t(str(roles.get(str(room.get("role", "")), "General room"))), int(room.get("area", 0))])
		var floor_count := int(room.get("floor_count", 0))
		var area := int(room.get("area", 0))
		var doors := int(room.get("doors", -1))
		if int(room.get("beds", 0)) > 0 and doors == 0:
			lines.append(_t("Floor: %d/%d; no door. Build one.") % [floor_count, area])
		else:
			lines.append(_t("Floored: %d/%d; doors: %d") % [floor_count, area, maxi(doors, 0)])
		lines.append(_t("Roofed: %d/%d") % [int(room.get("roof_count", 0)), int(room.get("area", 0))])
		if bool(room.get("sheltered", false)):
			lines.append(_t("Sheltered room"))
	elif room.get("reason", "") == "open_or_large":
		lines.append(_t("Open space or room too large"))
	return "\n".join(lines)


static func power_line(power: Dictionary) -> String:
	if bool(power.get("switched_off", false)):
		return _t("Device power switched off")
	var supply: int = int(power.get("supply", 0))
	var demand: int = int(power.get("demand", 0))
	if supply > 0:
		return _t("Generator output: %d (no fuel)   Network load: %d") % [
			supply, int(power.get("component_demand", 0))]
	if demand > 0:
		if not bool(power.get("connected", false)):
			return _t("Power: disconnected")
		if bool(power.get("powered", false)):
			return _t("Power: powered (%d/%d)") % [demand, int(power.get("component_supply", 0))]
		if bool(power.get("shed_by_priority", false)):
			return _t("Power: reserved for priority devices")
		return _t("Power: insufficient (%d/%d)") % [int(power.get("component_demand", demand)), int(power.get("component_supply", 0))]
	if bool(power.get("conduit", false)):
		return _t("Power conduit: %d supply / %d load") % [
			int(power.get("component_supply", 0)), int(power.get("component_demand", 0))]
	return ""


static func inspect_kind(kind: String) -> String:
	match kind:
		"monster":
			return _t("Corruption monster")
		"colonist":
			return _t("Colonist")
		"building":
			return _t("Inspect building kind")
		"item":
			return _t("Ground items")
		"ore":
			return _t("Ore")
		"tree":
			return _t("Tree")
		"plant":
			return _t("Plant")
		_:
			return _t("Tile")


## Short reason lines under the context menu. No invented action is shown; these
## explain why a real one was withheld.
static func context_note(reason: String) -> String:
	var raw: String = reason.strip_edges()
	if raw == "":
		return ""
	var lower: String = raw.to_lower()
	if lower.contains("no colonist selected"):
		return _t("Select a colonist first")
	if lower.contains("out of sight"):
		return _t("Not currently visible")
	if lower.contains("no route") or lower.contains("no path"):
		return _t("There is no route to that target")
	if lower.contains("no direct action"):
		return _t("No direct action here")
	if lower.contains("chopping work"):
		return _t("Trees are felled automatically by the chopping work")
	return feedback(raw)


## Player-facing feedback for a refused action. Exact keys are translated; a
## formatted refusal is mapped to a known short explanation instead of dumping a
## developer string into the HUD.
static func feedback(reason: String) -> String:
	var raw: String = reason.strip_edges()
	if raw == "":
		return ""
	var lower: String = raw.to_lower()
	if lower.contains("no colonist selected"):
		return _t("Select a colonist first")
	if lower.contains("no research bench under the cursor"):
		return _t("No research bench under the cursor")
	if lower.contains("no building under the cursor") or lower.contains("unknown building"):
		return _t("No building under the cursor")
	if lower.contains("not a research bench"):
		return _t("That is not a research bench")
	if lower.contains("not finished"):
		return _t("That bench is not finished yet")
	if lower.contains("no research available") or lower.contains("research target"):
		return _t("No research is available right now")
	if lower.contains("unreachable") or lower.contains("no path"):
		return _t("There is no route to that target")
	if lower.contains("already ordered"):
		return _t("Another colonist is already doing that")
	if lower.contains("cannot demolish") or lower.contains("demolition"):
		return _t("That building cannot be demolished")
	return _t(raw)


## True when a block of text carries no developer-only numbers. Used by the
## phase-3 test, and cheap enough to run on every frame of it.
static func is_player_facing(text: String) -> bool:
	for marker in DIAGNOSTIC_MARKERS:
		if text.contains(str(marker)):
			return false
	return true


# ------------------------------------------------- shared work identities (#52)

## Player-facing text for a refused identity action. The settings layer reports
## developer diagnostics ("work identity name is invalid"); the roster must never
## print those, so every case maps to a sentence and anything unrecognised gets a
## neutral one instead of the raw string.
static func identity_error(reason: String) -> String:
	var raw: String = reason.strip_edges()
	if raw == "":
		return ""
	var lower: String = raw.to_lower()
	if lower.contains("name is invalid"):
		return _t("Identity name cannot be empty or span several lines")
	if lower.contains("too many work identities"):
		return _t("There are too many work identities")
	if lower.contains("still has") and lower.contains("member"):
		return _t("Move its colonists to another identity first")
	if lower.contains("last work identity cannot be deleted"):
		return _t("The last work identity cannot be deleted")
	if lower.contains("unknown work identity") or lower.contains("no work identity"):
		return _t("That work identity no longer exists")
	if lower.contains("priority") or lower.contains("job"):
		return _t("That priority level is not available")
	return _t("That work identity change was not applied")

## Readable name of a work category. The five ids are scheduling data; a player
## reads "hauling", not "hauling" in English and 搬运 in Chinese.
static func job_name(job: String) -> String:
	return _t(job)


## 0 is not a level, it is "off"; 1..4 are spoken as ranks rather than numbers so
## the UI never looks like it disagrees with the scheduling order.
static func priority_level(value: int) -> String:
	match value:
		0:
			return _t("off")
		1:
			return _t("highest")
		2:
			return _t("high")
		3:
			return _t("low")
		_:
			return _t("lowest")


## "Builder: mining highest (2 colonists)". The member count is the whole point
## of the line: the player pressed a key while one colonist was selected, and the
## change landed on a shared identity.
static func priority_feedback(identity: String, job: String, value: int,
		members: int) -> String:
	return _t("%s: %s %s (%d colonists)") % [identity, job, priority_level(value), members]


## One line of policy: "mining highest, hauling low" or "all off".
static func policy_line(policy: Dictionary) -> String:
	var jobs: Array = policy.keys()
	jobs.sort()
	var parts: Array = []
	for job in jobs:
		var value: int = int(policy[job])
		if value <= 0:
			continue
		parts.append("%s %s" % [job_name(str(job)), priority_level(value)])
	if parts.is_empty():
		return _t("all off")
	return ", ".join(parts)


## Roster row: "[1] * Colonist0   Builder   Mining ore". The bracket index is the
## shortest key that reaches the row, the second cell says where the arrows are
## standing (">"), the third whether the colonist is ticked ("*").
static func roster_row(index: int, colonist_id: String, identity: String,
		activity: String, chosen: bool, cursor: bool = false) -> String:
	var mark: String = "*" if chosen else " "
	var here: String = ">" if cursor else " "
	return _t("[%d]%s%s %s   %s   %s") % [
		index + 1, here, mark, colonist_id, identity, activity]


## Identity row: "[2] Builder  -  2 members  -  mining highest, hauling low".
static func identity_row(index: int, display_name: String, members: int,
		policy: Dictionary, chosen: bool) -> String:
	var mark: String = ">" if chosen else " "
	var count: String = _t("%d members") % members if members > 0 else _t("no members")
	return _t("[%d]%s %s   %s   %s") % [index + 1, mark, display_name, count,
		"\n  " + policy_line(policy)]
