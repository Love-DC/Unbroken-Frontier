extends SceneTree
const Text := preload("res://scripts/ui/player_text.gd")
const LOCALES := {"en": "Resting on the ground", "zh_CN": "正在地面休息", "zh_TW": "正在地面休息", "fr": "Se repose au sol"}

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures := 0
	for locale: String in LOCALES:
		TranslationServer.set_locale(locale)
		var row := {"resting": true, "in_bed": false, "state": "resting"}
		if Text.job_label(row) != LOCALES[locale] or Text.roster_activity(row) != LOCALES[locale]:
			failures += 1
			print("ground rest missing: ", locale)
	TranslationServer.set_locale("en")
	for check: Array in [
		[{"resting": true, "in_bed": true, "state": "resting"}, "Resting in bed"],
		[{"resting": true}, "Resting"],
		[{"resting": true, "in_bed": null}, "Resting"],
		[{"going_to_bed": true, "in_bed": false}, "Going to bed"],
		[{"resting": true, "in_bed": false, "state": "dead"}, "Dead"]
	]:
		if Text.job_label(check[0]) != check[1]:
			failures += 1
			print("unexpected precedence: ", check)
	print("UF_REST_LOCATION_LABEL failures=", failures, " total=9")
	quit(0 if failures == 0 else 1)
