extends SceneTree

# Controlled work-target lifecycle regression using real actors and scheduler.
# The route is a fixture; this test does not assert pathfinding or mouse input.
const World = preload("res://scripts/dev/colony_exploration.gd")
const Actor = preload("res://scripts/dev/colonist.gd")
const Scheduler = preload("res://scripts/world/work_scheduler.gd")
const Jobs = preload("res://scripts/world/work_settings.gd")
const Ledger = preload("res://scripts/world/colony_state.gd")
var passed := 0
var total := 0

func ck(ok: bool, label: String) -> void:
	total += 1
	passed += int(ok)
	if not ok:
		printerr("FAIL ", label)

func _initialize() -> void:
	check_release()
	check_completion()
	print("WORK_TARGET_LIFECYCLE ", passed, "/", total)
	quit(0 if passed == total and total == 18 else 1)

func prepare_world() -> Node:
	var w := World.new()
	w.add_child(w._frontier_view)
	w.add_child(w._underground_view)
	w.scheduler = Scheduler.new()
	return w

func check_release() -> void:
	var w := prepare_world()
	var sc: Object = w.scheduler
	var a := Actor.new()
	var b := Actor.new()
	a.stable_id = "A"
	b.stable_id = "B"
	w.add_child(a)
	w.add_child(b)
	var g := Vector2i(3,0)
	var s := {"key":"produce:bench","job":Jobs.JOB_PRODUCTION,"tile":g,"building":"bench",
		"work_kind":"produce_fetch","ground_pickup":"pickup:3,0","item":"wood.log","count":1,
		"plan":{"ok":true,"goal":g,"path":[Vector2i.ZERO,Vector2i.RIGHT,g]}}
	ck(w._assign_work(a,"A",s) and a.has_move_target and a.has_work_target and sc.owner_of(s.ground_pickup)=="A","started route and claim")
	w._fail_work_target(a,"fixture",false)
	ck(not a.has_move_target and not a.has_work_target and not a.path_active and a.path_tiles.is_empty(),"automatic failure stops old route")
	ck(not w._auto_assignments.has("A") and sc.owner_of(s.key)=="" and sc.owner_of(s.ground_pickup)=="","automatic failure releases owner")
	ck(w._assign_work(b,"B",s) and sc.owner_of(s.ground_pickup)=="B","B takes released source")
	ck(not w._assign_work(a,"A",s) and sc.owner_of(s.key)=="B","A cannot take B's trip")
	var k := "retrieve:sample"
	var tgt := Vector2i(0,3)
	ck(w._claim_manual("A",k) and a.command_work_path([Vector2i.ZERO,tgt],Vector2(8,56),tgt,"retrieve",tgt,"","",32,"manual"),"manual route starts")
	w._fail_work_target(a,"manual fixture",false)
	ck(not a.has_move_target and not a.has_work_target and not a.path_active,"manual failure stops route")
	ck(not w._manual_claims.has("A") and sc.owner_of(k)=="","manual failure releases claim")
	ck(sc.owner_of(s.key)=="B" and sc.owner_of(s.ground_pickup)=="B","B's distinct trip intact")
	ck(sc.claim(k,"B"),"B takes manual source")
	w._fail_work_target(a,"repeat",false)
	ck(sc.owner_of(k)=="B" and sc.owner_of(s.ground_pickup)=="B","repeated failure cannot release B")
	w.free()

func issue(w: Node, a: Node, key: String, tile: Vector2i, site: String) -> bool:
	return w._claim_manual("A",key) and a.command_work_path([Vector2i.ZERO,tile],
		Vector2(16*tile.x+8,16*tile.y+8),tile,"build",tile,site,"",32,"manual")

func check_completion() -> void:
	var w := prepare_world()
	w.colony = Ledger.new()
	var a := Actor.new()
	a.stable_id = "A"
	a.work_period = 0.25
	w.add_child(a)
	var old := Vector2i(9,9)
	var cur := Vector2i(1,0)
	var old_site: String = w.colony.place_blueprint("wood_wall",old).id
	var site: String = w.colony.place_blueprint("wood_wall",cur).id
	var bill: Dictionary = w.colony.missing_materials(site)
	for item in bill:
		w.colony.deliver_material(site,item,bill[item])
	var key := "build:"+site
	ck(issue(w,a,"build:"+old_site,old,old_site),"old target accepted")
	ck(issue(w,a,key,cur,site) and a.has_work_target and a.work_tile==cur and w.scheduler.owner_of(key)=="A","new target accepted")
	for event in 2:
		w._on_work_cycle_finished(a,old)
		ck(a.has_work_target and a.work_tile==cur and w.scheduler.owner_of(key)=="A" and float(w.colony.get_building(site).progress)==0.0,"different old target callback preserves current work")
	ck(issue(w,a,key,cur,site),"current work remains issuable")
	a.global_position = Vector2(24,8)
	ck(w.colony.is_supplied(site),"current wall supplied")
	var before := float(w.colony.get_building(site).progress)
	w._on_work_cycle_finished(a,cur)
	ck(float(w.colony.get_building(site).progress)-before==0.25 and w.scheduler.owner_of(key)=="A","legitimate callback credits exactly one cycle")
	w.free()
