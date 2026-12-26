extends "res://scripts/dev/first_meal_trial.gd"

## Run twice in the same isolated user directory, once with --uf-check=fresh,
## then with --uf-check=reload. The second run must be a new Godot process.
const Save = preload("res://scripts/world/world_save.gd")
const Food = preload("res://scripts/world/food_config.gd")

var failures := 0
var checks := 0


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var reload := args.has("--uf-check=reload")
	if reload == args.has("--uf-check=fresh") or not args.has("--uf-save-slot=" + SLOT) \
			or Save.new(SLOT).has_save_file() != reload:
		push_error("Require isolated trial slot: fresh with no file, then reload with saved file")
		quit(2)
		return
	var world: Node = World.instantiate()
	# Change scene order: stable identities, not child indices, control arrival.
	var actors := world.get_node("Colonists")
	actors.move_child(actors.get_node("Colonist1"), 0)
	if not _open(world):
		push_error("Trial did not open")
		quit(2)
		return
	world.process_mode = Node.PROCESS_MODE_DISABLED
	var ledger: Object = world.colony_object()
	_check("reordered", world.colonist_ids().front() == "Colonist1")
	_check("other founder unchanged", ledger.food_value("Colonist1") == Food.INITIAL_FOOD)
	_check("new-game jobs preserved", world.get_work_priority("Colonist0", "construction") > 0 and world.get_work_priority("Colonist1", "foraging") > 0)
	_check("normal speed", world.player_simulation_speed() == 1.0 and world.simulation_scale == 1.0)
	_check("initial energy", ledger.energy_value("Colonist0") == 100.0 and ledger.energy_value("Colonist1") == 100.0)
	if reload:
		_check("adopt saved state", world.session_autoload_result.get("ok", false))
		_check("no reseed on reload", ledger.food_value("Colonist0") == 55.0)
	else:
		_check("fresh", world.session_autoload_result.is_empty())
		_check("arriving hungry", ledger.food_value("Colonist0") == 30.0 and not ledger.should_seek_food("Colonist0"))
		# Controlled ledger action only. Do not claim a completed in-world meal.
		_check("fixture changed before save", ledger.eat_food("Colonist0", Food.FOOD_ITEM_ID) and ledger.food_value("Colonist0") == 55.0)
		_check("player save", world.player_save().get("ok", false))
		_check("F9 load", world.player_load().get("ok", false) and world.colony_object().food_value("Colonist0") == 55.0)
	print("[FIRST_MEAL_TRIAL] reload=%s checks=%d failed=%d" % [reload, checks, failures])
	quit(1 if failures else 0)


func _check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)
