extends SceneTree

## Rendered desktop regression; use a disposable /tmp/uf-combat-hint-player.* XDG profile.
const Guard := preload("res://scripts/dev/finite_test_profile_guard.gd")
const MENU := "res://scenes/menus/main_menu/main_menu.tscn"
var attempts := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func ck(ok: bool, detail: String) -> bool:
	attempts += 1
	if not ok:
		failures += 1
		printerr("FAIL ", detail)
	return ok

func frames(n: int) -> void:
	for _i in n:
		await process_frame

func click_button(node: Node, name: String) -> bool:
	var button := node.find_child(name, true, false) as BaseButton
	if not ck(button != null and button.is_visible_in_tree(), "click live " + name):
		return false
	var point := button.get_global_rect().get_center()
	root.warp_mouse(point)
	await frames(10)
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = point
		ev.global_position = point
		ev.pressed = down
		root.push_input(ev, true)
		await frames(4)
	return true

func sample() -> void:
	TranslationServer.set_locale("en")
	change_scene_to_file(MENU)
	await frames(14)
	if not await click_button(current_scene, "ColoniesButton") or not await click_button(current_scene, "CreateColony"):
		return
	for _i in 160:
		if current_scene != null and current_scene.has_method("session_slot"):
			break
		await process_frame
	var world := current_scene
	if not ck(world != null and world.has_method("session_slot") and not world.load_failed(), "formal new colony successfully enters"):
		return
	var hud := world.get_node("HUD")
	if hud.guide_visible():
		hud.dismiss_guide()
	world.set_simulation_paused(true)
	world.select_colonist(0)
	var panel := hud.find_child("CombatToolbar", true, false) as Control
	var hint := hud.get("_combat_label") as Label
	for locale in ["en", "zh_CN", "zh_TW", "fr"]:
		TranslationServer.set_locale(locale)
		await frames(3)
		for pair in [["rally", "Rally all"], ["hold", "Hold position"], ["retreat", "Retreat"]]:
			if not await click_button(panel, "Combat_" + pair[0]):
				return
			ck(world.combat_pending() == pair[0], "real GUI click arms " + pair[0])
			print("PENDING ", locale, " ", pair[0], ": ", hint.text)
			ck(hint.text.contains(tr(pair[1])) and hint.text.contains("Échap" if locale == "fr" else "Esc"), "pending label identifies action and cancellation")
			var visible: Rect2 = root.get_visible_rect()
			var hint_box := hint.get_global_rect()
			ck(visible.encloses(hint_box) and hint_box.size.x >= hint.get_combined_minimum_size().x,
				"pending hint stays readable in 900x600")
			await escape()
			ck(world.combat_pending().is_empty() and world.is_simulation_paused(), "Escape cancels only the pending choice")
			var pause_menu: Node = world.get_node("PauseMenuController").pause_menu
			ck(not pause_menu.visible and not paused, "cancelling pending placement does not open the game pause menu")
			# Recover the old buggy popup so each action and locale is exercised independently.
			if pause_menu.visible:
				await escape()
	# Without a pending choice, the same key must still open and close the ordinary menu.
	var pause_menu: Node = world.get_node("PauseMenuController").pause_menu
	await escape()
	ck(pause_menu.visible and paused, "normal Escape still opens the pause menu")
	await escape()
	ck(not pause_menu.visible and not paused and world.is_simulation_paused(), "closing menu leaves explicit simulation pause intact")

func escape() -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_ESCAPE
	key.pressed = true
	root.push_input(key, true)
	var released := key.duplicate()
	released.pressed = false
	root.push_input(released, true)
	await frames(18)

func run() -> void:
	var home := Guard.exact_home("uf-combat-hint-player.")
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	if home.is_empty() or DisplayServer.get_name() not in ["X11", "Wayland"] \
			or OS.get_environment("UF_COMBAT_HINT_QA_USER_DIR") != app or not Guard.safe_tree(app) \
			or DirAccess.dir_exists_absolute("user://saves") or FileAccess.file_exists("user://saves"):
		printerr("COMBAT-HINT-PLAYER refuses non-disposable rendered profile")
		quit(2)
		return
	await sample()
	print("COMBAT-HINT-PLAYER %d/%d" % [attempts - failures, attempts])
	quit(1 if failures else 0)
