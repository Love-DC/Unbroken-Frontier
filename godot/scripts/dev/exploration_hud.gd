extends CanvasLayer

## Shared dev HUD: fog/vision stats, colony buildings/research and the selected
## colonist. Enabled with --uf-mvp-hud, or via bind() from the scene controller.
## Every stage since MVP-01 reuses this panel, so the title names the newest
## implemented stage instead of the stage that introduced the HUD.

@export var always_visible: bool = false

var _label: Label = null
var _controller: Object = null
var _enabled: bool = false


func _ready() -> void:
	_enabled = always_visible
	for arg in OS.get_cmdline_user_args():
		if arg == "--uf-mvp-hud":
			_enabled = true
	_label = Label.new()
	_label.position = Vector2(12, 12)
	_label.add_theme_color_override("font_color", Color(1, 1, 1))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_label.add_theme_constant_override("outline_size", 3)
	add_child(_label)
	visible = _enabled


func bind(controller: Object) -> void:
	_controller = controller


func set_panel_visible(value: bool) -> void:
	_enabled = value
	visible = value


func _process(_delta: float) -> void:
	if not _enabled or _label == null or _controller == null:
		return
	var fog_stats: Dictionary = _controller.call("get_fog_stats")
	var stream_stats: Dictionary = _controller.call("get_streamer_stats")
	var positions: Array = _controller.call("colonist_positions")
	var pos_text: String = ""
	for i in positions.size():
		var p: Vector2 = positions[i]
		pos_text += "C%d: (%d,%d)\n" % [i, int(p.x), int(p.y)]
	_label.text = (
		"Unbroken Frontier - SDD-01 Work + Plant Ecology\n"
		+ "Vision radius: %d tiles\n" % int(fog_stats.get("vision_radius", 8))
		+ "Explored: %d   Visible: %d   Newly revealed: %d\n" % [
			int(fog_stats.get("explored_tiles", 0)),
			int(fog_stats.get("visible_tiles", 0)),
			int(fog_stats.get("total_newly_revealed", 0)),
		]
		+ "Colonists: %d\n" % int(fog_stats.get("colonists", 0))
		+ pos_text
		+ "Camera chunk: %s   Active: %s   Pinned: %s\n" % [
			str(stream_stats.get("camera_chunk", "?")), str(stream_stats.get("active_chunks", 0)),
			str(stream_stats.get("pinned_chunks", 0)),
		]
		+ _ore_line()
		+ _colony_line()
		+ _build_sites_lines()
		+ _architect_lines()
		+ _work_lines()
		+ _cargo_lines()
		+ _ecology_lines()
		+ "FPS: %d\n" % Engine.get_frames_per_second()
	)


## MVP-03-B. One line per unfinished site: the bill as "have/need", so "0/2" and
## "2/2" are distinguishable at a glance, plus how far construction has come and
## whether the site is still waiting for a delivery.
func _build_sites_lines() -> String:
	if not _controller.has_method("haul_report"):
		return ""
	var report: Dictionary = _controller.call("haul_report")
	var rows: Array = report.get("rows", [])
	# The status is derived by the controller (building / paused / complete), so
	# the HUD never re-implements "is anybody working on this" from the details.
	var statuses: Dictionary = {}
	if _controller.has_method("construction_report"):
		for entry_v in (_controller.call("construction_report") as Array):
			var entry: Dictionary = entry_v as Dictionary
			statuses[str(entry.get("id", ""))] = str(entry.get("status", ""))
	for row_v in rows:
		var row: Dictionary = row_v as Dictionary
		row["status"] = statuses.get(str(row.get("id", "")), "")
	if rows.is_empty():
		return ""
	var text: String = "-- Build sites --\n"
	for row_v in rows:
		var row: Dictionary = row_v as Dictionary
		var bill: Dictionary = row.get("bill", {})
		var have: Dictionary = row.get("delivered", {})
		var parts: Array = []
		var keys: Array = bill.keys()
		keys.sort()
		for key in keys:
			parts.append("%s %d/%d" % [str(key), int(have.get(key, 0)), int(bill[key])])
		var status: String = str(row.get("status", ""))
		if status == "":
			status = "ready to build" if bool(row.get("supplied", false)) else "waiting for materials"
		text += "%s %s   %s   %d%%   %s\n" % [
			str(row.get("type", "")),
			str(row.get("id", "")),
			"  ".join(parts),
			int(round(float(row.get("construction", 0.0)) * 100.0)),
			status,
		]
	return text


## MVP-03-A. The Architect menu, drawn as text rows: the category, one line per
## buildable type with its bill, and the live placement status (including why a
## spot is refused). Nothing here is hidden while the session is closed, so the
## player can always see what B does.
func _architect_lines() -> String:
	if not _controller.has_method("architect_status"):
		return ""
	var status: Dictionary = _controller.call("architect_status")
	var text: String = "-- Architect (B) --\n"
	if str(status.get("state", "closed")) == "closed":
		return text + "Menu closed. Press B to choose a building.\n"
	var tabs: Array = []
	for category_id in status.get("categories", []):
		var id: String = str(category_id)
		tabs.append("[%s]" % id if id == str(status.get("category", "")) else id)
	text += "  ".join(tabs) + "\n"
	var rows: Array = status.get("rows", [])
	var selected: int = int(status.get("selected_index", 0))
	for i in rows.size():
		var row: Dictionary = rows[i] as Dictionary
		var marker: String = ">" if i == selected else " "
		text += "%s %d. %s   %s\n" % [
			marker, i + 1, str(row.get("label", "")), str(row.get("cost", ""))]
	text += "   [Tab: category  Enter: choose  Esc: close]\n"
	# status_text() already starts with what it is describing ("Placing ..." or
	# "Structure > ..."), so the HUD adds no prefix of its own.
	text += str(status.get("status", "")) + "\n"
	return text


## MVP-02B. Only the controller's visibility-gated query is used, so hovering a
## hidden tile shows nothing at all (not "0 ore", which would itself be data).
func _ore_line() -> String:
	var info: Dictionary = _controller.call("hover_ore_info")
	if info.is_empty():
		return "Ore under cursor: -\n"
	var ore_name: String = "iron" if int(info.get("ore_id", 0)) == 1 else "copper"
	var text: String = "Ore under cursor: %s x%d" % [ore_name, int(info.get("remaining", 0))]
	if int(info.get("ground_count", 0)) > 0:
		var pile_name: String = "iron" if int(info.get("ground_id", 0)) == 1 else "copper"
		text += "   pile: %s x%d" % [pile_name, int(info.get("ground_count", 0))]
	return text + "\n"


## MVP-02C-A. Buildings and research are prototype-only: placement is instant and
## free, and the unlocked devices cannot be built until 02C-B/C/D land.
func _colony_line() -> String:
	if not _controller.has_method("building_count"):
		return ""
	var summary: Dictionary = _controller.call("research_summary")
	var unlocked: Array = summary.get("unlocked", [])
	var available: Array = summary.get("available", [])
	var progress: Dictionary = summary.get("progress", {})
	var text: String = "Buildings: %d   Research unlocked: %d/%d\n" % [
		int(_controller.call("building_count")), unlocked.size(), progress.size()
	]
	var active: String = ""
	if not available.is_empty():
		active = str(available[0])
	elif not unlocked.is_empty():
		active = str(unlocked[unlocked.size() - 1])
	if active != "":
		var entry: Dictionary = progress.get(active, {})
		text += "Research: %s %d%%%s%s\n" % [
			active,
			int(round(float(entry.get("fraction", 0.0)) * 100.0)),
			" (done)" if bool(entry.get("unlocked", false)) else "",
			"   [prototype: free build]" if unlocked.is_empty() else "",
		]
	return text


## Issue #21 plant layer. Everything shown here goes through the controller, so a
## tile that is not currently visible reports nothing at all instead of "bare
## ground" -- the fog must not leak the plant state of a hidden chunk.
func _ecology_lines() -> String:
	if not _controller.has_method("ecology_report"):
		return ""
	var info: Dictionary = _controller.call("hover_plant_info")
	var cursor: String = "Plant under cursor: -"
	if bool(info.get("available", false)):
		if bool(info.get("corrupted", false)):
			cursor = "Plant under cursor: corrupted ground (no vegetation)"
		elif int(info.get("species", 0)) == 0:
			cursor = "Plant under cursor: bare ground"
		else:
			cursor = "Plant under cursor: %s %d/%d%s%s" % [
				str(info.get("name", "?")),
				int(round(float(info.get("biomass", 0.0)))),
				int(round(float(info.get("max_biomass", 0.0)))),
				" mature" if bool(info.get("mature", false)) else " young",
				"" if bool(info.get("roots", false)) else " no roots",
			]
	var report: Dictionary = _controller.call("ecology_report")
	var last: Dictionary = report.get("last_tick", {}) as Dictionary
	return (
		"-- Ecology --\n"
		+ cursor + "\n"
		+ "Ticks: %d   Grown: %d   Seedlings: %d   Corruption cleared: %d\n" % [
			int(report.get("ticks", 0)), int(report.get("grown_total", 0)),
			int(report.get("spreads_total", 0)), int(report.get("corruption_cleared_total", 0)),
		]
		+ "Last tick: %d chunks   %d grown   %d new   backlog %d\n" % [
			int(last.get("chunks", 0)), int(last.get("grown", 0)),
			int(last.get("spreads", 0)), int(last.get("backlog", 0)),
		]
	)


## SDD-01 work panel. Every row starts with the stable colonist id, so what the
## player reads matches the save file and the reservation table instead of a
## scene array position. "M1 R0" means mining priority 1, research off.
func _work_lines() -> String:
	if not _controller.has_method("work_report"):
		return ""
	var rows: Array = _controller.call("work_report")
	if rows.is_empty():
		return ""
	var text: String = "-- Work (1 highest, 4 lowest, 0 off) --\n"
	for row_v in rows:
		var row: Dictionary = row_v as Dictionary
		var target: String = ""
		var tile: Vector2i = row.get("target", Vector2i.ZERO)
		if str(row.get("job", "")) == "mine":
			target = " mine (%d,%d)" % [tile.x, tile.y]
		elif str(row.get("job", "")) == "research":
			target = " research %s" % str(row.get("tech", ""))
		elif str(row.get("job", "")) == "pickup":
			target = " pick up (%d,%d)" % [tile.x, tile.y]
		elif str(row.get("job", "")) == "haul":
			target = " haul to %s" % str(row.get("building", ""))
		elif str(row.get("job", "")) == "build":
			target = " build %s" % str(row.get("building", ""))
		var line: String = "  %s  M%d R%d H%d C%d  %s%s" % [
			str(row.get("id", "?")),
			int(row.get("mining", 0)), int(row.get("research", 0)),
			int(row.get("hauling", 0)), int(row.get("construction", 0)),
			str(row.get("state", "idle")), target,
		]
		if str(row.get("state", "")) == "working":
			line += "  %d%%" % int(round(float(row.get("progress", 0.0)) * 100.0))
		var reason: String = str(row.get("reason", ""))
		if reason != "":
			line += "  [%s]" % reason
		# Issue #18: a partial order is shown next to the assignment that came out
		# of it, so "working" and "this ranking was not complete" can both be true.
		var ranking: String = str(row.get("ranking", ""))
		if ranking != "":
			line += "  [%s]" % ranking
		text += line + "\n"
	text += "Keys: 0-4 mining, Shift+0-4 research, H hauling, C construction (1 highest, 4 lowest, 0 off)\n"
	var stats: Dictionary = _controller.call("work_dispatch_stats") if _controller.has_method("work_dispatch_stats") else {}
	if not stats.is_empty():
		text += "Claims: %d   Dispatch passes: %d   Path calls: %d/%d\n" % [
			int(stats.get("claims", 0)), int(stats.get("passes", 0)),
			int(stats.get("path_calls", 0)), int(stats.get("path_budget", 0)),
		]
		if int(stats.get("ranking_incomplete", 0)) > 0:
			# The flag is per colonist and survives the assignment; the number of
			# candidates left unmeasured belongs to the pass that hit the budget,
			# so it is reported from the dispatch stats, not guessed here.
			text += "Ranking: %d incomplete\n" % int(stats.get("ranking_incomplete", 0))
	return text


## Issue #30 carrying feedback. One line per colonist, plus what the hovered tile
## holds and how to interact with it. The badge above a colonist shows *that* it
## carries something; this shows *what* and *how much*.
func _cargo_lines() -> String:
	if not _controller.has_method("cargo_report"):
		return ""
	var rows: Array = _controller.call("cargo_report")
	var text: String = "-- Carry (prototype, one stack each) --\n"
	for row_v in rows:
		var row: Dictionary = row_v as Dictionary
		var count: int = int(row.get("count", 0))
		if count <= 0:
			text += "  %s  empty\n" % str(row.get("colonist_id", "?"))
		else:
			text += "  %s  %s x%d  %s\n" % [
				str(row.get("colonist_id", "?")),
				str(row.get("item_type_id", "")), count,
				str(row.get("cargo_id", "")),
			]
	var hover: Vector2i = _controller.call("hover_tile")
	if bool(_controller.call("has_ground_items", hover)):
		var type_id: String = str(_controller.call("pickup_item_type_at", hover))
		var total: int = 0
		for stack_v in (_controller.call("ground_items_at", hover).get("items", []) as Array):
			if str((stack_v as Dictionary).get("item_type_id", "")) == type_id:
				total += int((stack_v as Dictionary).get("count", 0))
		text += "On ground here: %s x%d   RMB pick up   G drop carried\n" % [type_id, total]
	else:
		text += "On ground here: -   RMB pick up   G drop carried\n"
	return text
