extends SceneTree

const Text := preload("res://scripts/ui/player_text.gd")
const LIMIT := "ranking incomplete: path call budget exhausted"
const ROUTES := "Not all work routes were checked."
var checked := 0
var failed := 0


func _initialize() -> void:
	verify.call_deferred()


func expect(ok: bool, label: String) -> void:
	checked += 1
	if not ok:
		failed += 1
	print("UF_RESIDENT_ROUTES ", "PASS " if ok else "FAIL ", label)


func verify() -> void:
	TranslationServer.set_locale("en")
	expect(Text.colonist_detail({"state": "idle", "ranking": LIMIT}) == ROUTES,
		"independent authority says routes were not fully checked")
	expect(Text.colonist_detail({"state": "idle", "ranking": LIMIT, "reason": "no work available"}) == ROUTES,
		"incomplete pass does not claim there is nothing to do")
	expect(Text.colonist_detail({"state": "idle", "reason": LIMIT}) == ROUTES,
		"same authority through the direct work note is user-readable")
	expect(Text.colonist_detail({"state": "idle", "ranking": LIMIT, "reason": "missing materials"})
		== "there are no materials yet", "definite missing materials still wins")
	expect(Text.colonist_detail({"state": "idle", "reason": "no work available"}) == "nothing to do right now",
		"normal no-work report still keeps its own meaning")
	for row in [
		{"state": "moving to work"}, {"state": "resting", "resting": true}, {"state": "dead"},
		{"state": "idle", "seeking_food": true}, {"state": "idle", "combat": "draft"},
		{"state": "manual moving"}, {"state": "manual working", "job": "mine", "manual": true},
	]:
		row["reason"] = LIMIT
		row["ranking"] = LIMIT
		var output := Text.colonist_detail(row)
		expect(not output.contains(ROUTES) and not output.contains(LIMIT),
			"no unrelated path note for %s" % [str(row)])
	TranslationServer.set_locale("zh_CN")
	expect(Text.colonist_detail({"state": "idle", "ranking": LIMIT}) == "尚未检查完所有工作路线。",
		"Chinese locale shows translated player feedback")
	print("UF_RESIDENT_ROUTES ", checked - failed, "/", checked)
	quit(0 if checked == 13 and failed == 0 else 1)
