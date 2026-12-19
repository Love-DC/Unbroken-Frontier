extends SceneTree

const Text := preload("res://scripts/ui/player_text.gd")
var passed := 0

func expect(job: String, state: String, expected: String, details := {}) -> void:
	var row := {"job": job, "state": state}
	row.merge(details)
	var ok := Text.job_label(row) == expected
	passed += int(ok)
	print("UF_FARM_TRAVEL_HUD %s" % ("PASS" if ok else "FAIL"))

func _initialize() -> void:
	TranslationServer.set_locale("en")
	expect("sow", "manual moving to work", "Going to plant berry bush")
	expect("sow", "manual working", "Planting berry bush")
	expect("sow_fetch", "moving to work", "Going to collect berries for planting")
	expect("sow_fetch", "working", "Collecting berries for planting")
	expect("eat", "moving to work", "Going to get a meal", {"food_item": "food.meal"})
	TranslationServer.set_locale("zh_CN")
	expect("sow", "moving to work", "前往播种浆果灌木")
	expect("sow_fetch", "moving to work", "前往取浆果用于播种")
	print("UF_FARM_TRAVEL_HUD_SUMMARY passed=%d total=7" % passed)
	quit(0 if passed == 7 else 1)
