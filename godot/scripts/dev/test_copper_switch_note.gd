extends SceneTree

const HUD := preload("res://scripts/ui/player_hud.gd")
const NOTE := "Switch to copper: discard iron batch (finished ingots stay)."


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	root.size = Vector2i(900, 600)
	var hud := HUD.new()
	root.add_child(hud)
	await process_frame
	var target := {"kind": "building", "type": BuildingTypes.TYPE_IRON_SMELTER, "id": "building:1"}
	var discard := {"id": "discard_paused_batch", "label": "Discard paused batch and partial work",
		"offer": {"id": "building:1", "recipe": RecipeTypes.RECIPE_IRON_INGOT, "remaining": 4, "progress": 3.0}}
	var payload := {"target": target, "actions": [discard], "notes": []}
	hud.open_context_menu(payload)
	var offered := hud.context_menu_notes().has(NOTE)
	var rendered := false
	for row in hud.get("_context_rows").get_children():
		if row is Label and row.text == TranslationServer.translate(NOTE):
			rendered = true
	hud.close_context_menu()
	payload["actions"] = [{"id": "production_toggle", "label": "Pause production order"}]
	hud.open_context_menu(payload)
	var absent_when_running := not hud.context_menu_notes().has(NOTE)
	hud.close_context_menu()
	discard.offer.recipe = RecipeTypes.RECIPE_COPPER_INGOT
	payload["actions"] = [discard]
	hud.open_context_menu(payload)
	var absent_for_copper := not hud.context_menu_notes().has(NOTE)
	var ok := offered and rendered and absent_when_running and absent_for_copper
	print("UF_COPPER_SWITCH_NOTE ", [offered, rendered, absent_when_running, absent_for_copper])
	quit(0 if ok else 1)
