extends SceneTree

const Text := preload("res://scripts/ui/player_text.gd")
var passed := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool) -> void:
	if ok:
		passed += 1

func run() -> void:
	var old := TranslationServer.get_locale()
	for lang in ["en", "zh_CN"]:
		TranslationServer.set_locale(lang)
		var assigned := "Player order" if lang == "en" else "玩家指派"
		var walking := "on the way" if lang == "en" else "在路上"
		var manual := "Manual move" if lang == "en" else "手动移动"
		var stale := "construction disabled"
		check(Text.colonist_detail({"job": "chop", "state": "manual moving to work", "reason": stale}) == assigned + "  " + walking)
		check(Text.colonist_detail({"job": "chop", "state": "manual working", "progress": 0.5, "reason": stale}) == assigned + "  50%"
			and Text.colonist_detail({"job": "chop", "state": "manual working", "progress": 0.0}) == assigned + "  0%")
		check(Text.colonist_detail({"job": "build", "state": "manual working", "progress": 0.5}) == assigned)
		check(Text.colonist_detail({"job": "haul", "state": "manual moving to work"}) == assigned + "  " + walking)
		check(Text.colonist_detail({"job": "", "state": "manual moving", "reason": stale}) == walking + "  " + manual)
		check(Text.colonist_detail({"job": "chop", "state": "working", "progress": 0.5}) == "50%"
			and Text.colonist_detail({"job": "chop", "state": "working", "progress": 0.5, "reason": stale})
				== "50%  " + Text.reason_label(stale) and Text.reason_label(stale) != "")
		check(Text.colonist_detail({"job": "", "state": "manual moving", "combat": "retreat"}) == walking)
	TranslationServer.set_locale(old)
	print("UF_PLAYER_ORDER_DETAIL passed=%d total=14" % passed)
	quit(0 if passed == 14 else 1)
