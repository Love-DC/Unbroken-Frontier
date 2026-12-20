extends SceneTree

## Verify the real F1 help overlay and modal input priority, not world movement.
const HUD := preload("res://scripts/ui/player_hud.gd")

func _initialize() -> void:
	run.call_deferred()

func press_f1() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_F1
		key.pressed = pressed
		root.push_input(key, true)
		await process_frame

func run() -> void:
	root.size = Vector2i(900, 600)
	TranslationServer.set_locale("en")
	var hud := HUD.new()
	root.add_child(hud)
	await press_f1()
	await process_frame
	var panel := hud.get_node("HelpPanel") as PanelContainer
	var body := panel.get_node("Body") as Label
	var checks: Array[bool] = [
		panel.is_visible_in_tree() and body.text.contains("Click a colonist without Shift to return to single selection."),
		body.text.contains("Shift + right click visible walkable open ground: queue moves for one or more selected colonists."),
	]
	TranslationServer.set_locale("zh_CN")
	await process_frame
	await process_frame
	checks.append(panel.is_visible_in_tree() and body.text.contains("不按 Shift 单击一名殖民者，即可回到单选"))
	checks.append(body.text.contains("按住 Shift 右键点击可见且可通行的空地，为选中的一名或多名殖民者追加移动路点"))
	await press_f1()
	checks.append(not panel.is_visible_in_tree())
	hud.open_context_menu({"target": {}, "actions": [], "notes": ["out of sight"]})
	await press_f1()
	checks.append(hud.context_menu_open() and not panel.is_visible_in_tree())
	var passed := checks.count(true)
	print("UF_SELECTION_HELP passed=%d total=%d" % [passed, checks.size()])
	hud.queue_free()
	quit(0 if passed == 6 else 1)
