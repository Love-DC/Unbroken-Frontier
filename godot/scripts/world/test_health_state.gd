extends SceneTree

## Deterministic data and save contract checks for the first health slice.
const ColonyScript = preload("res://scripts/world/colony_state.gd")
const ColonistScript = preload("res://scripts/dev/colonist.gd")
const ControllerScript = preload("res://scripts/dev/colony_exploration.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")

var _checks: int = 0
var _failed: int = 0

func _initialize() -> void:
	var colony: Object = ColonyScript.new()
	_check("new colonists start healthy", colony.call("ensure_health_values", ["A", "B"]) == 2
		and float(colony.call("health_value", "A")) == 100.0)
	_check("damage is explicit and bounded", float(colony.call("apply_damage", "A", 35.0)) == 35.0
		and float(colony.call("health_value", "A")) == 65.0)
	_check("invalid damage is ignored", float(colony.call("apply_damage", "A", NAN)) == 0.0
		and float(colony.call("health_value", "A")) == 65.0)
	_check("unknown holders cannot receive damage", float(colony.call("apply_damage", "ghost", 1.0)) == 0.0)
	_check("zero health marks death", float(colony.call("apply_damage", "A", 1000.0)) == 65.0
		and not bool(colony.call("is_alive", "A"))
		and float(colony.call("health_value", "A")) == 0.0)
	_check("dead colonists cannot take repeated damage", float(colony.call("apply_damage", "A", 4.0)) == 0.0)
	colony.call("ensure_food_values", ["A", "B"])
	colony.call("ensure_energy_values", ["A", "B"])
	colony.call("set_food_value", "A", 40.0)
	colony.call("set_energy_value", "A", 40.0)
	colony.call("advance_food", 10.0, ["B"])
	colony.call("advance_energy", 10.0, [], ["B"])
	_check("dead colonist no longer consumes food or energy",
		float(colony.call("food_value", "A")) == 40.0
		and float(colony.call("energy_value", "A")) == 40.0)
	var survivor: Object = ColonyScript.new()
	survivor.call("ensure_health_values", ["C"])
	survivor.call("ensure_food_values", ["C"])
	survivor.call("set_food_value", "C", 0.0)
	_check("starvation causes damage", is_equal_approx(float(survivor.call("advance_survival_health", "C", 3600.0, false)), -8.0))
	_check("starvation never heals while resting", is_equal_approx(float(survivor.call("advance_survival_health", "C", 3600.0, true)), -8.0))
	survivor.call("set_food_value", "C", 100.0)
	_check("fed rest heals", is_equal_approx(float(survivor.call("advance_survival_health", "C", 3600.0, true)), 4.0))
	_check("paused step never changes health", float(survivor.call("advance_survival_health", "C", 0.0, true)) == 0.0)
	_check("dead cannot recover", float(colony.call("recover_health", "A", 100.0)) == 0.0)
	_test_batched_survival_health()
	var payload: Dictionary = colony.call("serialize")
	_check("health is persisted in schema 10", int(payload.get("schema_version", 0)) == 10
		and (payload.get("health", {}) as Dictionary).get("values", []) == [["A", 0.0], ["B", 100.0]])
	var restored: Object = ColonyScript.new()
	_check("health save roundtrip succeeds", bool(restored.call("deserialize", payload))
		and float(restored.call("health_value", "A")) == 0.0
		and not bool(restored.call("is_alive", "A")))
	_check("complete schema 8 health roster validates",
		str(restored.call("validate_health_holders", ["A", "B"])) == "")
	var truncated_health: Dictionary = payload.duplicate(true)
	truncated_health["health"]["values"] = [["A", 0.0]]
	var truncated_restore: Object = ColonyScript.new()
	var truncated_decoded: bool = bool(truncated_restore.call("deserialize", truncated_health))
	_check("schema 8 missing colonist health row blocks adoption",
		truncated_decoded
		and str(truncated_restore.call("validate_health_holders", ["A", "B"])).contains("missing colonist"))
	var legacy: Dictionary = payload.duplicate(true)
	legacy["schema_version"] = 7
	legacy.erase("health")
	legacy.erase("scanner_states")
	legacy.erase("frontier_threats")
	var migrated: Object = ColonyScript.new()
	var legacy_decoded: bool = bool(migrated.call("deserialize", legacy))
	_check("schema 7 migrates without health smuggling", legacy_decoded
		and str(migrated.call("validate_health_holders", ["A", "B"])) == ""
		and migrated.call("ensure_health_values", ["A", "B"]) == 2
		and float(migrated.call("health_value", "A")) == 100.0)
	var v8: Dictionary = payload.duplicate(true)
	v8["schema_version"] = 8
	v8.erase("scanner_states")
	v8.erase("frontier_threats")
	var migrated_v8: Object = ColonyScript.new()
	_check("v8 health migrates into underground schema without reviving dead",
		bool(migrated_v8.call("deserialize", v8))
		and not bool(migrated_v8.call("is_alive", "A"))
		and int(migrated_v8.call("deposit_count")) == 0)
	var malformed: Dictionary = payload.duplicate(true)
	malformed["health"] = {"values": [["A", -1.0], ["B", 100.0]]}
	var rejected: Object = ColonyScript.new()
	_check("out of range health is rejected", not bool(rejected.call("deserialize", malformed)))
	var missing: Dictionary = payload.duplicate(true)
	missing.erase("health")
	_check("schema 8 requires health ledger", not bool(rejected.call("deserialize", missing)))
	var fallen: Node2D = ColonistScript.new()
	fallen.call("command_move", Vector2(100.0, 0.0))
	fallen.call("set_incapacitated", true)
	fallen.call("command_move", Vector2(200.0, 0.0))
	fallen.call("simulate", 10.0)
	_check("incapacitated colonist cannot move", fallen.global_position == Vector2.ZERO)
	fallen.free()
	_check("controller health gate compiles", ControllerScript != null)
	var old_locale: String = TranslationServer.get_locale()
	TranslationServer.set_locale("zh_CN")
	_check("dead state is localized", PlayerTextScript.job_label({"state": "dead"}) == "死亡")
	TranslationServer.set_locale(old_locale)
	print("[HEALTH_STATE_RESULT] total=%d failed=%d ok=%s" % [_checks, _failed, str(_failed == 0)])
	quit(0 if _failed == 0 else 1)


## At 75 food, the first two hours heal 8 HP, the next four do neither,
## and another half-hour at zero food costs 4 HP. Match the controller's
## order: advance SURVIVAL health, then drain food for living actors.
func _test_batched_survival_health() -> void:
	var batched: Object = _new_injured_survivor(3.0)
	var split: Object = _new_injured_survivor(3.0)
	var whole_change: float = _survival_step(batched, 6.5 * 3600.0)
	var split_change: float = _survival_step(split, 2.0 * 3600.0)
	split_change += _survival_step(split, 4.0 * 3600.0)
	split_change += _survival_step(split, 0.5 * 3600.0)
	_check("fed rest then starvation matches split steps without false death",
		is_equal_approx(float(batched.call("health_value", "C")), 7.0)
		and is_equal_approx(float(split.call("health_value", "C")), 7.0)
		and is_equal_approx(whole_change, 4.0) and is_equal_approx(whole_change, split_change)
		and bool(batched.call("is_alive", "C")))
	var nearly_full: Object = _new_injured_survivor(99.0)
	_check("rest recovery caps before later starvation",
		is_equal_approx(_survival_step(nearly_full, 6.5 * 3600.0), -3.0)
		and is_equal_approx(float(nearly_full.call("health_value", "C")), 96.0))
	var doomed: Object = _new_injured_survivor(3.0)
	_check("long enough starvation still reports actual death and net HP loss",
		is_equal_approx(_survival_step(doomed, 8.0 * 3600.0), -3.0)
		and not bool(doomed.call("is_alive", "C"))
		and float(doomed.call("health_value", "C")) == 0.0)


func _new_injured_survivor(health: float) -> Object:
	var colony: Object = ColonyScript.new()
	colony.call("ensure_health_values", ["C"])
	colony.call("ensure_food_values", ["C"])
	colony.call("set_food_value", "C", 75.0)
	colony.call("apply_damage", "C", 100.0 - health)
	return colony


func _survival_step(colony: Object, seconds: float) -> float:
	var change: float = float(colony.call("advance_survival_health", "C", seconds, true))
	if bool(colony.call("is_alive", "C")):
		colony.call("advance_food", seconds, ["C"])
	return change


func _check(name: String, passed: bool) -> void:
	_checks += 1
	if not passed:
		_failed += 1
	print("[%s] %s" % ["PASS" if passed else "FAIL", name])
