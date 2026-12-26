extends RefCounted

## Format right-click offers only. Scene queries decide eligibility and
## revalidate actions on execution. Keep order and payloads stable for the HUD.
const ItemTypesScript := preload("res://scripts/world/item_types.gd")
const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const RecipeTypesScript = preload("res://scripts/world/recipe_types.gd")
const ColonyStateScript = preload("res://scripts/world/colony_state.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")

var plank_reserve := ""
var reserve_note := ""
var alternates: Array[String] = []
var personal_meal_active := false
var last_batch: Dictionary
var discard: Dictionary


func append_bill(actions: Array, notes: Array, building_id: String, colony: Object) -> void:
	var recipe: String = colony.production_recipe_of(building_id)
	var type_id := str(colony.get_building(building_id).type)
	var left: int = colony.production_remaining(building_id)
	var using_alternate := RecipeTypesScript.is_alternate_for(recipe, type_id)
	var reserve := bool(colony.meal_reserve(building_id))
	for alternate: String in alternates:
		actions.append({"id": "alternate_recipe:" + alternate, "building_id": building_id,
			"label": tr("%s: %d × %s to %d × %s") % [
				tr(RecipeTypesScript.alternative_name(alternate)),
				RecipeTypesScript.input_count(alternate),
				PlayerTextScript.item_name(RecipeTypesScript.input_item(alternate)),
				RecipeTypesScript.output_count(alternate),
				PlayerTextScript.item_name(RecipeTypesScript.output_item(alternate)),
			]})
		actions.append({"id": "alternate_recipe_4:" + alternate, "building_id": building_id,
			"label": tr("Queue 4 batches of %s") % tr(RecipeTypesScript.alternative_name(alternate))})
	if plank_reserve == "plank_reserve_start":
		actions.append({"id": plank_reserve, "building_id": building_id,
			"label": tr("Maintain a stock of at least four planks")})
	elif plank_reserve == "plank_reserve_stop":
		var current_target: int = colony.call("plank_reserve_target", building_id)
		for value: int in ColonyStateScript.PLANK_RESERVE_TARGETS:
			if value != current_target:
				actions.append({"id": "plank_reserve_change", "building_id": building_id,
					"old_target": current_target, "target_count": value,
					"label": tr("Change plank reserve target to %d") % value})
		notes.append(tr("Plank reserve target: %d") % current_target)
		actions.append({"id": plank_reserve, "building_id": building_id,
			"label": tr("Stop maintaining plank reserve")})
		if not reserve_note.is_empty():
			notes.append(reserve_note)
	if type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE and recipe == RecipeTypesScript.RECIPE_BERRY_MEAL:
		if not reserve:
			actions.append({"id": "production_reserve_two", "label": tr("Maintain two cooked meals"), "building_id": building_id})
	if type_id == BuildingTypesScript.TYPE_WOOD_COOKSTOVE and not personal_meal_active:
		if bool(colony.call("can_change_meal_reserve_recipe", building_id, RecipeTypesScript.RECIPE_MEAT_MEAL)):
			actions.append({"id": "production_reserve_meat", "label": tr("Maintain two cooked meals from meat"), "building_id": building_id})
		if reserve and recipe == RecipeTypesScript.RECIPE_MEAT_MEAL \
				and bool(colony.call("can_change_meal_reserve_recipe", building_id, RecipeTypesScript.RECIPE_BERRY_MEAL)):
			actions.append({"id": "production_stop_meat_reserve", "label": tr("Stop maintaining the meat meal reserve"), "building_id": building_id})
	if colony.production_enabled(building_id):
		actions.append({"id": "production_toggle",
			"label": "Pause production order", "intent": "pause", "building_id": building_id})
	else:
		actions.append({"id": "production_toggle",
			"label": tr("Resume plank reserve") if plank_reserve == "plank_reserve_stop" else \
				(tr("Resume meal reserve") if reserve else ("Resume batch" if left > 0 else "Produce continuously")),
			"intent": "resume_batch" if left > 0 else "continuous", "building_id": building_id})
	if not last_batch.is_empty():
		actions.append({"id": "finish_current_alternate", "offer": last_batch,
			"label": tr("Finish current batch, then stop")})
	if not discard.is_empty():
		actions.append({"id": "discard_paused_batch", "offer": discard,
			"label": tr("Discard paused batch and partial work")})
	if left > 0 and not using_alternate:
		actions.append({"id": "production_continuous", "label": "Produce continuously", "building_id": building_id, "limit": 0})
	for quantity in ([] if using_alternate else [1, 4]):
		var label: String = "Make 1 plank" if quantity == 1 else "Make 4 planks"
		match recipe:
			RecipeTypesScript.RECIPE_PLANK:
				pass
			RecipeTypesScript.RECIPE_BERRY_MEAL:
				label = "Cook 1 meal" if quantity == 1 else "Cook 4 meals"
			RecipeTypesScript.RECIPE_IRON_INGOT:
				label = "Smelt 1 iron ingot" if quantity == 1 else "Smelt 4 iron ingots"
			_:
				label = "%d × %s" % [quantity * RecipeTypesScript.output_count(recipe),
					PlayerTextScript.item_name(RecipeTypesScript.output_item(recipe))]
		actions.append({"id": "production_%d" % quantity, "label": label,
			"building_id": building_id, "limit": quantity})


func append_farm(actions: Array, paused: bool, harvest_paused: bool) -> void:
	var label := tr("Resume automatic planting on this square") if paused \
		else tr("Pause automatic planting on this square")
	actions.append({"id": "farm_pause_tile", "label": label, "offer": {"was_paused": paused}})
	var harvest_label := tr("Resume automatic harvest on this square") if harvest_paused \
		else tr("Pause automatic harvest on this square")
	actions.append({"id": "farm_pause_harvest_tile", "label": harvest_label,
		"offer": {"was_paused": harvest_paused}})


func append_dispatch(actions: Array, notes: Array, dispatch: Dictionary) -> void:
	if not dispatch.is_empty():
		actions.append({"id": "toggle_blueprint_auto_dispatch", "offer": dispatch,
			"label": tr("Resume new automatic jobs here") if bool(dispatch.paused) \
				else tr("Pause new automatic jobs here")})
		if bool(dispatch.paused):
			notes.append(tr("New automatic jobs paused. Existing and manual jobs can finish."))


func append_storage(actions: Array, notes: Array, building_id: String, colony: Object, type_id: String, wood: bool) -> void:
	if type_id == BuildingTypesScript.TYPE_WOOD_FOOD_BIN:
		var paused := bool(colony.call("pantry_intake_paused", building_id))
		actions.append({"id": "pantry_resume_intake" if paused else "pantry_pause_intake",
			"label": tr("Resume food intake here") if paused else tr("Pause food intake here"),
			"building_id": building_id})
		if paused:
			notes.append(tr("Food intake paused. Existing food can still be taken."))
		else:
			var meals_only := bool(colony.call("pantry_meals_only", building_id))
			actions.append({"id": "pantry_mixed" if meals_only else "pantry_meals_only",
				"label": tr("Allow automatic berries and meals") if meals_only else tr("Only haul cooked meals here"),
				"building_id": building_id})
			if meals_only:
				notes.append(tr("Mixed pantry needed to auto-store berries. Existing food can still be used."))
	if wood:
		var intake := str(colony.call("wood_intake_mode", building_id))
		var labels := {"both": "Accept logs and planks", "logs": "Accept only logs", "planks": "Accept only planks"}
		notes.append(tr("Wood intake: %s. Existing stock stays.") % tr(str(labels[intake])))
		for mode: String in ["both", "logs", "planks"]:
			if mode != intake:
				actions.append({"id": "wood_intake_" + mode, "label": str(labels[mode]),
					"building_id": building_id, "previous_intake": intake, "intake": mode})


func append_switches(actions: Array, building: Dictionary, building_id: String) -> void:
	if BuildingTypesScript.is_power_isolator(str(building.get("type", ""))):
		var open := bool(building.get("power_disabled", false))
		actions.append({"id": "circuit_close" if open else "circuit_open",
			"label": tr("Connect this circuit") if open else tr("Disconnect this circuit"),
			"building_id": building_id})
	if BuildingTypesScript.power_demand(str(building.get("type", ""))) > 0:
		var priority := bool(building.get("power_priority", false))
		actions.append({"id": "power_priority_normal" if priority else "power_priority_high",
			"label": tr("Use normal power priority") if priority else tr("Prioritize power to this device"),
			"building_id": building_id, "enabled": not priority})
	if BuildingTypesScript.can_switch_generator(str(building.get("type", ""))):
		var generator_off := bool(building.get("power_disabled", false))
		actions.append({"id": "industrial_power_on" if generator_off else "industrial_power_off",
			"label": tr("Start generator") if generator_off else tr("Stop generator"),
			"building_id": building_id})
	var device_type := str(building.get("type", ""))
	if BuildingTypesScript.can_switch_power_consumer(device_type):
		var switched_off := bool(building.get("power_disabled", false))
		actions.append({"id": "industrial_power_on" if switched_off else "industrial_power_off",
			"label": "Restore device power" if switched_off else "Switch device power off", "building_id": building_id})


func append_industry(actions: Array, notes: Array, actor_id: String, building: Dictionary,
		building_id: String, once: Dictionary, power: Dictionary, can_scan: bool) -> void:
	var off := bool(building.get("power_disabled", false))
	if not once.is_empty():
		actions.append({"id": "industrial_drill_once", "offer": once, "label": tr("Extract one load of ore")})
	if not bool(power.get("powered", false)):
		var power_note := PlayerTextScript.power_line(power)
		if not power_note.is_empty():
			notes.append(power_note)
	if not off and actor_id != "":
		actions.append({"id": "industrial_operate", "label": "Operate scanner" if str(building.get("type")) == "underground_scanner" else "Operate drill", "building_id": building_id})
		if can_scan:
			for item: String in [ItemTypesScript.ID_IRON_ORE, ItemTypesScript.ID_COPPER_ORE]:
				actions.append({"id": "industrial_scan_once:" + item, "building_id": building_id,
					"label": tr("Scan once for %s") % PlayerTextScript.item_name(item)})
	elif not off:
		notes.append("no colonist selected")


func append_demolition(actions: Array, notes: Array, building_id: String,
		blueprint: bool, refund: Dictionary, occupied: bool) -> void:
	var demolition_label := tr("Demolish completed building (no materials returned)")
	if blueprint:
		demolition_label = tr("Cancel blueprint (no delivered materials)") if refund.is_empty() \
			else tr("Cancel blueprint (return delivered materials)")
		if refund.size() == 1:
			var material_id := str(refund.keys()[0])
			demolition_label = tr("Cancel blueprint (return %d × %s)") % [
				int(refund[material_id]), PlayerTextScript.item_name(material_id)]
	# Stock is authoritative; an empty storage can still be demolished.
	if occupied:
		notes.append(PlayerTextScript.feedback("Empty this storage before demolishing it"))
	else:
		var demolition := {"id": "demolish", "label": demolition_label, "building_id": building_id}
		if blueprint:
			demolition["refund_offer"] = refund
		actions.append(demolition)
