class_name ResearchTree
extends RefCounted

## MVP-02C-A research tree: exactly two nodes.
##
## The tree stays data-only. Prerequisite checks and unlock bookkeeping live in
## ColonyState; nothing here grants anything by itself.
##
## Required seconds are prototype values (see spec §3.1) and are meant to be
## rebalanced later. Tests override the colonist work period instead of these
## constants so the shipped numbers are never quietly tuned for a test.

const TECH_DEEP_DRILLING: String = "deep_drilling"
const TECH_SCANNER: String = "ground_penetrating_scanner"
const TECH_STOCK_PLANNING: String = "stock_planning"
const SHELTERED_BENCH_FACTOR: float = 1.25

const _NODES: Dictionary = {
	"deep_drilling": {
		"prereq": [],
		"seconds": 3.0,
		"display": "Deep Drilling",
	},
	"stock_planning": {
		"prereq": [],
		"seconds": 6.0,
		"display": "Stock Planning",
		"manual_only": true,
		"reward": "Maintain a stock of at least four planks",
	},
	"ground_penetrating_scanner": {
		"prereq": ["deep_drilling"],
		"seconds": 4.0,
		"display": "Ground-penetrating Scanner",
	},
}


static func is_known(tech_id: String) -> bool:
	return _NODES.has(tech_id)


## Sorted so prerequisite and UI lists are deterministic.
static func all_ids() -> Array:
	var ids: Array = _NODES.keys()
	ids.sort()
	return ids


static func is_manual_only(tech_id: String) -> bool:
	return bool(_NODES.get(tech_id, {}).get("manual_only", false))


static func reward_label(tech_id: String) -> String:
	return str(_NODES.get(tech_id, {}).get("reward", ""))


static func prereqs(tech_id: String) -> Array:
	if not _NODES.has(tech_id):
		return []
	var raw: Array = (_NODES[tech_id] as Dictionary).get("prereq", [])
	var result: Array = raw.duplicate()
	result.sort()
	return result


static func required_seconds(tech_id: String) -> float:
	if not _NODES.has(tech_id):
		return 0.0
	return float((_NODES[tech_id] as Dictionary).get("seconds", 0.0))


static func display_name(tech_id: String) -> String:
	if not _NODES.has(tech_id):
		return tech_id
	return str((_NODES[tech_id] as Dictionary).get("display", tech_id))


## True when every prerequisite is in `unlocked` (a Dictionary used as a set).
## Unknown techs are never available.
static func prereqs_met(tech_id: String, unlocked: Dictionary) -> bool:
	if not _NODES.has(tech_id):
		return false
	for pre in prereqs(tech_id):
		if not unlocked.has(str(pre)):
			return false
	return true
