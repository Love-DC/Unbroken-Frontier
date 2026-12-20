extends SceneTree

const Text := preload("res://scripts/ui/player_text.gd")
const Recipes := preload("res://scripts/world/recipe_types.gd")
const HINT := "Mark berries for harvest and store them in a food bin."
const LABELS := {"en": HINT, "zh_CN": "标记采收浆果，再把浆果存进食物箱。", "zh_TW": "標記採收漿果，再把漿果存進食物箱。", "fr": "Marquez les baies à récolter, puis stockez-les dans un bac alimentaire."}

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var oven := {
		"kind": "building", "visible": true, "type": "wood_cookstove", "state": "complete",
		"production": {
			"recipe": Recipes.RECIPE_BERRY_MEAL, "status": "waiting for input",
			"complete": true, "enabled": true, "remaining": 1,
			"input_item": Recipes.input_item(Recipes.RECIPE_BERRY_MEAL),
			"input_count": Recipes.input_count(Recipes.RECIPE_BERRY_MEAL),
			"input_stored": 0
		}
	}
	var failures := 0
	for locale: String in LABELS:
		TranslationServer.set_locale(locale)
		var translated: String = LABELS[locale]
		if not Text.inspection_lines(oven).contains(translated):
			failures += 1
			print("missing localized hint: ", locale)
	TranslationServer.set_locale("en")
	for changes: Dictionary in [
		{"status": "fetching input"}, {"status": "waiting for worker"}, {"enabled": false},
		{"recipe": "not_the_berry_recipe"}, {"input_stored": oven.production.input_count},
		{"reserve": {"count": 4, "target": 4}}
	]:
		var other := oven.duplicate(true)
		other.production.merge(changes, true)
		if Text.inspection_lines(other).contains(HINT):
			failures += 1
			print("unexpected hint: ", changes)
	var personal := oven.duplicate(true)
	personal["personal_cook"] = "Colonist0"
	if Text.inspection_lines(personal).contains(HINT):
		failures += 1
		print("personal cooking showed shared hint")
	var hidden := oven.duplicate(true)
	hidden.visible = false
	if Text.inspection_lines(hidden).contains(HINT):
		failures += 1
		print("hidden stove leaked a hint")
	print("UF_COOK_BERRY_INPUT_HINT failures=", failures, " total=12")
	quit(0 if failures == 0 else 1)
