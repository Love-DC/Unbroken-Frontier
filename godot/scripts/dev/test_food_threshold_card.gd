extends SceneTree

# This exercise verifies the selected card, not the hours-long survival loop.
# The pantry is a local UI fixture; food values are never written in the world.
const Guard = preload("res://scripts/dev/finite_test_profile_guard.gd")
const Text = preload("res://scripts/ui/player_text.gd")
const Food = preload("res://scripts/world/food_config.gd")
const Memory = preload("res://scripts/world/exploration_state.gd")
var passes := 0
var checks := 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var win := OS.get_name() == "Windows"
	var profile := Guard.windows_exact_home("uf-ci-food-threshold-card-", "UF_CI_FOOD_CARD_PROFILE") \
		if win else Guard.exact_home("uf-food-threshold-card.")
	var display := "Windows" if win else "X11"
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-food-threshold-card"]) \
			or DisplayServer.get_name() != display or profile == "" \
			or DirAccess.dir_exists_absolute("user://saves"):
		quit(2)
		return
	if change_scene_to_file("res://scenes/game/colony_world.tscn") != OK:
		quit(2)
		return
	for _i in 12:
		await process_frame
	var world := current_scene
	if world == null or not world.has_method("colonist_ids") \
			or not bool(world.call("start_new_world", "food_threshold_card")):
		quit(2)
		return
	for _i in 40:
		await process_frame
	world.call("select_colonist", 0)
	var hud := world.get_node("HUD")
	if bool(hud.call("guide_visible")):
		hud.call("dismiss_guide")
	var colony: Object = world.call("colony_object")
	var bin := ""
	for v in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)]:
		if world.call("tile_state", v) == Memory.VISIBLE:
			bin = str(world.call("place_building", "wood_food_bin", v).get("id", ""))
			if bin != "":
				break
	check(bin != "" and bool(colony.call("add_storage", bin, "food.meal", 1).get("ok", false)),
		"isolated visible pantry with a ready cooked meal")
	var id := str(world.call("selected_colonist_id"))
	check(float(colony.call("food_value", id)) > Food.SEEK_THRESHOLD and not bool(colony.call("should_seek_food", id)),
		"selected live fresh colonist not seeking")
	var label := hud.find_child("ColonistCard", true, false) as Label
	check(label != null and DisplayServer.window_get_size() == Vector2i(900, 600), "live 900 by 600 colonist card")
	if label == null:
		quit(1)
		return
	var formatter: Object = Text.new()
	for locale in ["en", "zh_CN"]:
		TranslationServer.set_locale(locale)
		for _i in 20:
			await process_frame
		await RenderingServer.frame_post_draw
		var phrase := "seeks food at %d%%" % int(Food.SEEK_THRESHOLD) if locale == "en" \
			else "降至 %d%% 开始找食" % int(Food.SEEK_THRESHOLD)
		var line := ""
		for v in label.text.split("\n"):
			if v.contains(phrase):
				line = v
		check(line != "" and label.visible, locale + " threshold visible on actual card")
		var font := label.get_theme_font("font")
		var px := label.get_theme_font_size("font_size")
		var card: Rect2 = hud.call("colonist_card_rect")
		var panel := root.get_visible_rect()
		check(line != "" and font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x < card.size.x \
			and panel.encloses(card) and card.has_area(), locale + " fits on one line and remains in viewport")
		if formatter.has_method("colonist_food_status"):
			check(formatter.call("colonist_food_status", {"state": "idle", "food": Food.SEEK_THRESHOLD + 0.01, "health": 100.0}).contains(phrase),
				locale + " 0.01 above threshold remains distinct")
			for model in [
				{"state": "idle", "food": Food.SEEK_THRESHOLD, "health": 100.0, "seeking_food": true},
				{"state": "manual moving to work", "food": 20.0, "health": 100.0, "job": "eat", "food_item": "food.meal"},
				{"state": "working", "food": 60.0, "health": 100.0, "job": "eat"},
				{"state": "dead", "food": 100.0, "health": 0.0}
			]:
				check(not formatter.call("colonist_food_status", model).contains(phrase), locale + " existing status not overridden " + str(model.state))
			check(Text.reason_label("stored food out of sight") != "" and Text.reason_label("no reachable known food") != ""
					and Text.reason_label("no food") != "", locale + " unchanged food troubleshooting status present")
		else:
			check(false, locale + " no threshold projection")
	print("UF_FOOD_THRESHOLD_CARD passed=", passes, " total=", checks)
	quit(0 if checks == 19 and passes == checks else 1)

func check(ok: bool, label: String) -> void:
	checks += 1
	if ok:
		passes += 1
	print("PASS " if ok else "FAIL ", label)
