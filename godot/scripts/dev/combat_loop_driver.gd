extends Node

## Exercise actual tactical orders on real colonists and navigation.
const Exploration = preload("res://scripts/world/exploration_state.gd")
const Text = preload("res://scripts/ui/player_text.gd")
var checks: int = 0
var failures: int = 0

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	for i in range(4):
		await get_tree().process_frame
	var ctrl: Node = get_parent()
	_check("new world", bool(ctrl.call("start_new_world", "combat_loop")))
	for i in range(240):
		if bool(ctrl.call("chunk_active", Vector2i.ZERO)):
			break
		await get_tree().process_frame
	ctrl.set_process(false)
	var ids: Array = ctrl.call("colonist_ids")
	if ids.size() < 2:
		_check("two colonists", false)
		_finish()
		return
	ctrl.call("select_colonist", 0)
	var worker: Node2D = get_node("../Colonists/Colonist0")
	var here: Vector2i = worker.call("world_tile")
	var colony: Object = ctrl.call("colony_object")
	var chosen: Vector2i = here
	for offset in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
		if ctrl.call("is_tile_walkable", here + offset) and ctrl.call("monster_is_visible", here + offset):
			chosen = here + offset
			break
	_check("hold command", int(ctrl.call("issue_combat_position", "hold", here)) == 1)
	_check("hold blocks normal work", ctrl.call("combat_mode", str(ids[0])) == "hold" and bool(ctrl.call("_is_busy", str(ids[0]))))
	_check("hold is not shown as idle", Text.job_label(_work_row(ctrl, str(ids[0]))) == _combat_label("hold"))
	_check("stationary guard has no stale work detail", Text.colonist_detail({"state": "idle", "combat": "hold", "reason": "no work available"}) == "")
	ctrl.call("release_combat_orders")
	_check("resume clears tactical order", ctrl.call("combat_mode", str(ids[0])) == "")
	_check("resume restores ordinary activity label", Text.job_label(_work_row(ctrl, str(ids[0]))) != _combat_label("hold"))
	_check("rally issues group movement", int(ctrl.call("issue_combat_position", "rally", here)) == 2)
	_check("both colonists rally", ctrl.call("combat_mode", str(ids[0])) == "rally" and ctrl.call("combat_mode", str(ids[1])) == "rally")
	for id in ids:
		_check("rally activity: " + str(id), Text.job_label(_work_row(ctrl, str(id))) == _combat_label("rally"))
	_check("retreat movement detail", Text.colonist_detail({"state": "manual moving", "combat": "retreat", "reason": "no work available"}) == TranslationServer.translate("on the way"))
	_check("dead label takes priority", Text.job_label({"state": "dead", "combat": "hold"}) == TranslationServer.translate("Dead"))
	ctrl.call("release_combat_orders")
	if chosen != here:
		var row: Dictionary = {"id": "corrupt:0,0", "rx": 0, "ry": 0, "x": chosen.x, "y": chosen.y, "hp": 48}
		_check("controlled monster encounter", bool(colony.call("introduce_monster", row)))
		_check("attack order accepted", bool(ctrl.call("command_selected_attack", "corrupt:0,0")))
		_check("attack interrupts work", str(worker.get("work_kind")) == "attack" and ctrl.call("combat_mode", str(ids[0])) == "attack")
		_check("retreat cancels attack", int(ctrl.call("issue_combat_position", "retreat", here)) == 1 and str(worker.get("work_kind")) != "attack")
		ctrl.call("debug_step_colonists", 1.0)
		ctrl.call("_tick_combat_orders")
		_check("retreat arrival resumes work", ctrl.call("combat_mode", str(ids[0])) == "")
	else:
		_check("adjacent combat tile", false)
	ctrl.call("release_combat_orders")
	_finish()

func _work_row(ctrl: Node, id: String) -> Dictionary:
	for row in ctrl.call("work_report"):
		if str(row.get("id", "")) == id:
			return row
	return {}

func _combat_label(mode: String) -> String:
	return TranslationServer.translate("Combat: %s") % TranslationServer.translate(mode)

func _check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("[COMBAT_CHECK] %s=%s" % [label, str(ok)])

func _finish() -> void:
	print("[COMBAT_RESULT] checks=%d failures=%d" % [checks, failures])
	get_tree().quit(0 if failures == 0 else 1)
