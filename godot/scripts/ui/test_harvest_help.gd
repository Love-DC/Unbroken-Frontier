extends SceneTree
const Text = preload("res://scripts/ui/player_text.gd")

func _initialize() -> void:
	var passed := 0
	for locale in ["en", "zh_CN"]:
		TranslationServer.set_locale(locale)
		var lines := Text.help_lines()
		var roster := TranslationServer.translate("%s: colonist roster and shared work identities") % Text._shortcut("toggle_colonist_roster", "P")
		var position := lines.find(roster)
		var ok := position >= 0 and position + 1 < lines.size()
		if ok:
			var guidance: String = lines[position + 1]
			ok = guidance.contains(TranslationServer.translate("Mark berry harvest")) and guidance.contains(TranslationServer.translate("Cancel berry harvest"))
		if ok:
			passed += 1
		else:
			printerr("Missing harvest route in help: ", locale)
	print("HARVEST_HELP ", passed, "/2")
	quit(0 if passed == 2 else 1)
