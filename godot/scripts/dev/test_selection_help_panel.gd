extends SceneTree

## Render only the actual F1 panel, not the world, input behavior, or full HUD suite.
const HUD := preload("res://scripts/ui/player_hud.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	TranslationServer.set_locale("en")
	var hud := HUD.new()
	root.add_child(hud)
	hud.toggle_help()
	await process_frame
	var panel := hud.get_node("HelpPanel") as PanelContainer
	var body := panel.get_node("Body") as Label
	var checks: Array[bool] = [
		panel.is_visible_in_tree() and body.text.contains("Click a colonist without Shift to return to single selection."),
		body.text.contains("Shift + right click visible open ground: queue a move for one selected colonist."),
	]
	TranslationServer.set_locale("zh_CN")
	await process_frame
	await process_frame
	checks.append(panel.is_visible_in_tree() and body.text.contains("不按 Shift 单击一名殖民者，即可回到单选"))
	checks.append(body.text.contains("按住 Shift 右键点击可见空地，将移动加入队列"))
	var passed := checks.count(true)
	print("UF_SELECTION_HELP passed=%d total=%d" % [passed, checks.size()])
	hud.queue_free()
	quit(0 if passed == 4 else 1)
