extends SceneTree

## HUD inspection instantiates the real player scene without running _ready.
## Count orphans before and after disposal, including nested lighting nodes.
const Player := preload("res://scenes/game/colony_world.tscn")


func _initialize() -> void:
	var baseline := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var failures := 0
	for mode in ["unattached", "adopted", "disposed", "reparented"]:
		var world := Player.instantiate()
		var owner := Node.new()
		var views := [world.get("_underground_view"), world.get("_frontier_view")]
		for view: Node in views:
			match mode:
				"adopted": world.add_child(view)
				"disposed": view.free()
				"reparented": owner.add_child(view)
		world.free()
		if mode == "reparented" and owner.get_child_count() != views.size():
			printerr("Destroyed another parent's view")
			failures += 1
		owner.free()
		var extra := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) - baseline)
		if extra != 0:
			printerr("Orphan count changed in ", mode, ": ", extra)
			failures += 1
			break
	print("SCENE DISPOSAL failures=", failures)
	quit(int(failures > 0))
