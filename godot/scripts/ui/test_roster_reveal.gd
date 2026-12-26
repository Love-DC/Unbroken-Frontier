extends SceneTree

const Hud = preload("res://scripts/ui/player_hud.gd")
var failed := 0

func _initialize() -> void:
	_run.call_deferred()

func _verify(value: bool, label: String) -> void:
	if not value:
		failed += 1
		printerr("FAIL: ", label)

func _run() -> void:
	var hud := Hud.new()
	var scroll := ScrollContainer.new()
	scroll.size = Vector2(560, 429)
	var rows := VBoxContainer.new()
	rows.custom_minimum_size = Vector2(500, 564)
	var target := Label.new()
	target.text = "Colonist"
	rows.add_child(target)
	scroll.add_child(rows)
	root.add_child(scroll)
	for i in 4:
		await process_frame
	var labels: Array[Label] = [target]
	hud.set("_roster_scroll", scroll)
	hud.set("_roster_rows", rows)
	hud.set("_roster_row_labels", labels)
	hud.set("_roster_open", true)
	hud.set("_roster_reveal_line", 0)
	target.position.y = 140.0
	hud.call("_apply_roster_reveal")
	_verify(scroll.scroll_vertical == 0, "already visible founder must not scroll harvest buttons away")
	scroll.scroll_vertical = 0
	await process_frame
	target.position.y = 470.0
	hud.call("_apply_roster_reveal")
	_verify(scroll.scroll_vertical == 135, "genuinely off-screen near-bottom row still reveals the footer")
	hud.free()
	scroll.queue_free()
	print("ROSTER_REVEAL ", 2-failed, "/2")
	quit(0 if failed == 0 else 1)
