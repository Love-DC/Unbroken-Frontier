extends SceneTree

const Hud = preload("res://scripts/ui/player_hud.gd")

class Preview:
	extends RefCounted
	var valid := false
	var failure := ""
	var type_id := "wood_wall"
	func architect_status() -> Dictionary:
		return {"active": true, "state": "placing", "type_id": type_id,
			"status": ("blocked: " + failure) if not valid else "Placing"}
	func preview_report() -> Dictionary:
		return {"drawn": true, "valid": valid, "error": failure}

func _initialize() -> void:
	var hud := Hud.new()
	var view := Preview.new()
	hud.set("_controller", view)
	var passed := 0
	var checks := 0
	for language in ["en", "zh_CN"]:
		TranslationServer.set_locale(language)
		var blocked_hint := TranslationServer.translate("Cannot place here")
		var place_hint := TranslationServer.translate("Can place here - left click to place")
		var click_footer: String = TranslationServer.translate("LMB: place   RMB/Esc: back   %s: close") % "B"
		for case in [["wood_wall", "tile occupied"], ["deep_driller", "Requires research: Deep Drilling"], ["wood_wall", ""]]:
			view.type_id = case[0]
			view.failure = case[1]
			view.valid = view.failure.is_empty()
			var body: String = hud.call("_architect_text")
			var ok := body.contains(place_hint) and body.contains(click_footer) and not body.contains(blocked_hint)
			if not view.valid:
				ok = body.contains(blocked_hint) and body.contains(view.failure) and not body.contains(click_footer) and not body.contains(place_hint)
				ok = ok and body.contains(TranslationServer.translate("RMB/Esc: back   %s: close") % "B")
			passed += int(ok)
			checks += 1
			if not ok:
				printerr(language, " ", view.type_id, " ", view.failure, "\n", body)
	hud.free()
	print("PLACEMENT_FOOTER ", passed, "/", checks)
	quit(0 if passed == checks else 1)
