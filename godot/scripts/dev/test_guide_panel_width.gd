extends SceneTree

const HUD = preload("res://scripts/ui/player_hud.gd")
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var h := HUD.new()
	root.add_child(h)
	await process_frame
	var checks := 0
	var failed := 0
	for locale in ["en", "zh_CN"]:
		TranslationServer.set_locale(locale)
		await process_frame
		for size in [Vector2i(900, 600), Vector2i(1280, 720)]:
			root.size = size
			await process_frame
			for step in [2, 3, 4, 5]:
				h.set("_guide_step", step)
				h.get("_guide_panel").show()
				h.call("_fill_guide")
				await process_frame
				var panel: Control = h.get("_guide_panel")
				var body: Control = panel.get_node("Body")
				checks += 1
				if locale == "zh_CN" and not (body as Label).text.contains("欢迎来到边疆"):
					failed += 1
					printerr("Simplified Chinese guide text missing")
				if not root.get_visible_rect().encloses(panel.get_global_rect()) or not panel.get_global_rect().encloses(body.get_global_rect()):
					failed += 1
					printerr("Guide exceeded viewport at ", size, " step ", step)
	print("UF_GUIDE_PANEL_WIDTH %d/%d" % [checks - failed, checks])
	quit(0 if failed == 0 and checks == 16 else 1)
