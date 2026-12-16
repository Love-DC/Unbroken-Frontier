extends SceneTree
const Text = preload("res://scripts/ui/player_text.gd")
const SCOUT := "Fog on, no trees in sight? Scout with a colonist; the camera alone reveals nothing."
const BUILD := "Haulers and builders work on their own once their jobs are switched on."
func _initialize() -> void:
	var passed := 0
	for lang in ["en", "zh_CN"]:
		TranslationServer.set_locale(lang)
		var detail := Text.guide_detail(5)
		var scout := TranslationServer.translate(SCOUT)
		var success := detail.contains(TranslationServer.translate(BUILD)) and detail.contains(scout)
		success = success and (lang == "en" or scout != SCOUT)
		success = success and Text.guide_action(5) == "build"
		passed += int(success)
		if not success: printerr(lang, " ", detail)
	print("FIRST_WOOD_GUIDE ", passed, "/2")
	quit(0 if passed == 2 else 1)
