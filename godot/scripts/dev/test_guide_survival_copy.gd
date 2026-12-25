extends SceneTree

const Text := preload("res://scripts/ui/player_text.gd")
func _initialize() -> void:
	var ok := Text.GUIDE_STEPS.size() == 7 and Text.guide_action(2) == "mine" and Text.guide_action(4) == "blueprint" and Text.guide_action(5) == "build"
	TranslationServer.set_locale("en")
	ok = ok and Text.guide_detail(2).contains("food and wood") and Text.guide_detail(3).contains("1 is highest") and Text.guide_detail(4).contains("food bin, cookstove and beds") and Text.guide_detail(5).contains("order meals")
	print("UF_GUIDE_SURVIVAL_COPY ", ok)
	quit(0 if ok else 1)
