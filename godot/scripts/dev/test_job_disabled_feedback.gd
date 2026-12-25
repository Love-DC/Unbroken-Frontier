extends SceneTree

const Text := preload("res://scripts/ui/player_text.gd")

func _initialize() -> void:
	var failures := _failures()
	for message in failures:
		printerr(message)
	quit(0 if failures.is_empty() else 1)


static func _failures() -> PackedStringArray:
	var failures := PackedStringArray()
	var original_locale := TranslationServer.get_locale()
	for language in ["en", "zh_CN", "zh_TW", "fr"]:
		TranslationServer.set_locale(language)
		for job: String in WorkSettings.KNOWN_JOBS:
			var row := {"state": "idle", "reason": job + " disabled"}
			var expected := "%s · %s" % [Text.job_name(job), Text.priority_level(0)]
			if Text.colonist_detail(row) != expected:
				failures.append("%s: %s" % [language, job])
		for untouched in ["mod.example disabled", "production disabled temporarily", "disabled"]:
			if Text.reason_label(untouched) != untouched:
				failures.append("Changed unrelated diagnostic: " + untouched)
		var manual := {"state": "manual moving to work", "job": "produce", "reason": "production disabled"}
		var clean := manual.duplicate()
		clean.erase("reason")
		if Text.colonist_detail(manual) != Text.colonist_detail(clean):
			failures.append("Stale reason on a manual order")
	TranslationServer.set_locale(original_locale)
	return failures
