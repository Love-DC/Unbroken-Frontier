extends RefCounted

## One synchronous workshop callback. Persisted progress stays on the ledger,
## or on the personal meal order. Never retain this object across ticks.
const Recipes := preload("res://scripts/world/recipe_types.gd")
const Colony := preload("res://scripts/world/colony_state.gd")

var _ledger: Object
var _workshop: String
var _worker: String
var _trip: Dictionary
var _personal: bool
var _ready_to_commit := false
var _advanced := false
var _need: int
var recipe: String
var cargo: Dictionary
var output_item: String
var output_count: int
var error := ""
var charge := true
var final_batch := false


func _init(ledger: Object, workshop: String, worker: String, trip: Dictionary) -> void:
	_ledger = ledger
	_workshop = workshop
	_worker = worker
	_trip = trip
	_personal = trip.get("selected_meal", false)
	recipe = ledger.production_recipe_of(workshop)
	var item := Recipes.input_item(recipe)
	_need = Recipes.input_count(recipe)
	output_item = Recipes.output_item(recipe)
	output_count = Recipes.output_count(recipe)
	if item.is_empty() or _need <= 0 or output_item.is_empty() or output_count <= 0:
		error = "the workshop has no usable recipe"
		return
	cargo = ledger.cargo_of(worker)
	if cargo.get("item_type_id", "") != item or int(cargo.get("count", 0)) < _need:
		error = "the workshop input is not being carried"
		return
	var marked := str(trip.get("marked_input_recipe", ""))
	if not marked.is_empty() and marked != recipe:
		error = "marked workshop recipe changed"
		charge = false


func valid() -> bool:
	return error.is_empty()


## False with no error means that the assignment is still in progress.
func advance(seconds: float) -> bool:
	if _advanced or not valid():
		return false
	_advanced = true
	if _personal:
		var required: float = _ledger.production_seconds(_workshop)
		if required <= 0.0 or not is_finite(seconds) or seconds < 0.0:
			error = "invalid selected meal duration"
			charge = false
			return false
		_trip["selected_meal_progress"] = float(_trip.get("selected_meal_progress", 0.0)) + seconds
		_ready_to_commit = _trip.selected_meal_progress + Colony.PROGRESS_EPSILON >= required
	else:
		var step: Dictionary = _ledger.advance_production(_workshop, seconds)
		if not step.get("ok", false):
			error = "production cannot advance: " + str(step.get("error", ""))
			return false
		_ready_to_commit = step.completed
	return _ready_to_commit


## Ground writes are all-or-nothing. Keep the original cargo identity until
## output has landed, then restore only that item group on a refused debit.
func commit(ground: Object, tile: Vector2i, fault := "") -> bool:
	if not _ready_to_commit:
		return false
	_ready_to_commit = false
	var before: Dictionary = ground.capture_ground_items_at(tile, output_item) if ground != null else {}
	if not before.get("ok", false):
		error = "the workshop output could not be placed: ground unavailable"
		return false
	var write := {"ok": false, "reason": "injected output write failure"}
	if fault != "produce_output":
		write = ground.add_ground_items_at(tile, output_item, output_count)
	if not write.get("ok", false):
		error = "the workshop output could not be placed: " + str(write.get("reason", ""))
		return false
	var debit: Dictionary = {} if fault == "produce_input" else _ledger.remove_cargo(_worker, _need)
	if not debit.get("ok", false):
		var undo: Dictionary = ground.restore_ground_items_at(tile, output_item, before)
		if not undo.get("ok", false):
			push_error("Workshop output rollback failed")
		error = "cannot release the workshop input"
		return false
	var last := _personal or int(_ledger.production_remaining(_workshop)) == 1
	var completed := _personal or bool(_ledger.complete_production(_workshop))
	final_batch = completed and last
	return true
