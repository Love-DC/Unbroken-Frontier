extends SceneTree
const WorldPos = preload("res://scripts/world/exploration_state.gd")
const Terrain = preload("res://scripts/world/chunk_generator.gd")
const Text = preload("res://scripts/ui/player_text.gd")
const Items = preload("res://scripts/world/item_types.gd")
const ORIGIN := Vector2i(18,18)
const OUTLETS := [Vector2i(0,-1),Vector2i(1,-1),Vector2i(-1,0),Vector2i(-1,1),
	Vector2i(2,0),Vector2i(2,1),Vector2i(0,2),Vector2i(1,2)]
const RELEASE := Vector2i(1,2)
var failures:=0
var tests:=0
var world: Node
var colony: Object
func _initialize() -> void:
	run.call_deferred()
func ck(ok: bool, note: String) -> bool:
	tests+=1
	failures+=0 if ok else 1
	print(("PASS " if ok else "FAIL ")+note)
	return ok
func finish() -> void:
	print("DRILL_OUTLET_RESULT ",tests-failures,"/",tests)
	quit(1 if failures else 0)
func frames(n: int) -> void:
	for _i in n:
		await process_frame
func reserve() -> int:
	var n:=0
	for d: Dictionary in colony.underground_deposits():
		for c: Dictionary in d.cells:
			n+=int(c.remaining)
	return n
func stage(n: int) -> void:
	print("UF_DRILL_FINISH_STAGE ", n)
func reason() -> String:
	return str(world.work_report()[0].get("reason",""))
func output(item: String) -> int:
	var n:=0
	for off: Vector2i in OUTLETS:
		n+=int(world.ground_item_count(ORIGIN+off,item))
	return n
func run() -> void:
	TranslationServer.set_locale("en")
	change_scene_to_file("res://scenes/game/colony_world.tscn")
	await frames(12)
	world=current_scene
	TranslationServer.set_locale("en")
	world.set_process(false)
	world.start_new_world("drill_outlet")
	var deadline:=Time.get_ticks_msec()+45000
	while not world.chunk_active(Vector2i.ZERO) and Time.get_ticks_msec()<deadline:
		await process_frame
	if not ck(world.chunk_active(Vector2i.ZERO),"real generated chunk available"):
		finish()
		return
	colony=world.colony_object()
	var chunk: Object=world.chunk_data(Vector2i.ZERO)
	for x in range(9,26):
		for y in range(9,26):
			var t:=Vector2i(x,y)
			chunk.set_tile(t,Terrain.TERRAIN_GRASS)
			world.debug_set_tree(t,0,0)
			world.debug_set_surface_ore(t,0,0)
	for tech: String in ["deep_drilling","ground_penetrating_scanner"]:
		colony.add_research_seconds(tech,10000.0)
	var drill: Dictionary=world.place_building("deep_driller",ORIGIN)
	var gen: Dictionary=world.place_building("basic_generator",ORIGIN+Vector2i(-2,0))
	var scanner: Dictionary=world.place_building("underground_scanner",Vector2i(12,12))
	if not ck(drill.ok and gen.ok and scanner.ok,"actual industrial buildings placed "+str([drill,gen,scanner])):
		finish()
		return
	var id:=str(drill.id)
	var key := "industrial:" + id
	var worker: Node=world.colonist_node(0)
	var worker_id := str(worker.stable_id)
	stage(1)
	var at: Vector2i=colony.building_interact_tile(id)
	world.teleport_colonist(0,WorldPos.tile_center_world(at))
	world.fog.refresh_visible()
	world.select_colonist(0)
	if not ck(world._industrial_powered(id) and world.command_selected_industrial(id).ok,"real powered drill and operation assignment"):
		finish()
		return
	world._apply_industrial_cycle(worker,at)
	ck(colony.underground_target(ORIGIN).is_empty() and reserve()==0,"powered drill without known ore cannot extract; "+reason())
	ck(Text.reason_label(reason()).contains("No discovered ore remains in range"),"no ore receives only the scan/relocate action")
	ck(not worker.has_work_target and str(world.scheduler.owner_of(key)).is_empty(),
		"no discovered target ends this worker's drill operation and frees its exact claim")
	stage(2)
	for _i in 32:
		if not colony.underground_target(ORIGIN).is_empty():
			break
		colony.discover_underground(str(scanner.id))
	var target: Dictionary=colony.underground_target(ORIGIN)
	if not ck(not target.is_empty() and int(target.remaining)>0,"actual scanned in-range reserve"):
		finish()
		return
	if not ck(world.command_selected_industrial(id).ok and str(world.scheduler.owner_of(key)) == worker_id,
		"the same worker can be ordered back after a real discovery"):
		finish()
		return
	stage(3)
	var item:=Items.ore_item_id(int(target.ore_id))
	var r:=reserve()
	var n:=output(item)
	for off: Vector2i in OUTLETS:
		world.debug_block_tile(ORIGIN+off)
	world._apply_industrial_cycle(worker,at)
	ck(world._industrial_powered(id) and reserve()==r and output(item)==n and worker.has_work_target and str(world.scheduler.owner_of(key))==worker_id,"blocked outlet preserves reserve and output; "+reason())
	ck(Text.reason_label(reason()).contains("Clear a tile beside the drill"),"known ore with output refused names the action")
	world.debug_reset_dynamic_blocks()
	for off: Vector2i in OUTLETS:
		if off!=RELEASE:
			world.debug_block_tile(ORIGIN+off)
	world._apply_industrial_cycle(worker,at)
	ck(reserve()==r-1 and output(item)==n+1 and int(world.ground_item_count(ORIGIN+RELEASE,item))==1,"single free tile emits exactly one unit and debits one; "+reason())
	ck(reason().is_empty(),"successful next cycle clears the previous diagnostic")
	stage(4)
	colony.set_industrial_power_disabled(id,true)
	world._apply_industrial_cycle(worker,at)
	ck(not world._industrial_powered(id) and not colony.underground_target(ORIGIN).is_empty() and reserve()==r-1 and output(item)==n+1
		and worker.has_work_target and str(world.scheduler.owner_of(key))==worker_id,
		"loss of actual power prevents output without debiting known ore; "+reason())
	ck(reason().is_empty(),"lack of power does not classify an outlet attempt")
	colony.set_industrial_power_disabled(id,false)
	stage(5)
	# Consume the local discovery through the real drill writer, not ledger edits.
	world.debug_reset_dynamic_blocks()
	var debited := 0
	var expected: Dictionary = {}
	for _i in 48:
		var next: Dictionary = colony.underground_target(ORIGIN)
		if next.is_empty():
			break
		var next_item := Items.ore_item_id(int(next.ore_id))
		var before := output(next_item)
		var before_reserve := reserve()
		world._apply_industrial_cycle(worker,at)
		if reserve() != before_reserve - 1 or output(next_item) != before + 1:
			break
		debited += 1
		expected[next_item] = output(next_item)
	if not ck(debited > 0 and colony.underground_target(ORIGIN).is_empty()
		and worker.has_work_target and str(world.scheduler.owner_of(key))==worker_id,
		"real cycles debit and emit each remaining local ore unit before the exhaustion cycle"):
		finish()
		return
	stage(6)
	world._apply_industrial_cycle(worker,at)
	var intact := true
	for expected_item: String in expected:
		intact = intact and output(expected_item) == int(expected[expected_item])
	ck(intact and reserve()==r-1-debited and not worker.has_work_target
		and str(world.scheduler.owner_of(key)).is_empty(),
		"last output survives and only the matching operator claim ends")
	# Physical traversal after the finished operation uses the ordinary move path.
	var walk_goal := at + Vector2i(0,1)
	var walk_ok: bool = world.command_selected_move(WorldPos.tile_center_world(walk_goal))
	if walk_ok:
		for _i in 100:
			if worker.world_tile() == walk_goal:
				break
			worker.simulate(0.05)
	ck(walk_ok and worker.world_tile() == walk_goal and str(world.scheduler.owner_of(key)).is_empty(),
		"the released worker really takes and reaches a new ordinary move")
	stage(7)
	finish()
