extends SceneTree
const World := preload("res://scripts/dev/colony_exploration.gd")
const Ledger := preload("res://scripts/world/colony_state.gd")
const Scheduler := preload("res://scripts/world/work_scheduler.gd")
const Buildings := preload("res://scripts/world/building_types.gd")
const Items := preload("res://scripts/world/item_types.gd")

class Actor extends Node:
	var stable_id: String
	func cancel_work() -> void:
		pass

func _initialize() -> void:
	var w := World.new()
	w.add_child(w._frontier_view)
	w.add_child(w._underground_view)
	var l := Ledger.new()
	var sc := Scheduler.new()
	var s: String = l.place_building(Buildings.TYPE_WOOD_STORAGE, Vector2i.ZERO).id
	var item: String = Items.ID_WOOD_LOG
	var a := Actor.new()
	var b := Actor.new()
	a.stable_id = "A"
	b.stable_id = "B"
	w.colony = l
	w.scheduler = sc
	l.add_storage(s,item,2)
	for id: String in ["A", "B"]:
		var k := "produce:"+id
		sc.claim(k,id)
		w._auto_assignments[id] = {"key":k,"storage":s,"item":item,"reserved":1}
	l.remove_storage(s,item,1)
	var reject := not w._take_stock(a,s,item,1,"produce",true)
	var untouched := l.storage_total(s,item) == 1 and l.carried_count("A") == 0
	var held := sc.owner_of("produce:B") == "B" and sc.owner_of("produce:A").is_empty()
	var take := w._take_stock(b,s,item,1,"produce",true)
	var conserved := l.storage_total(s,item) == 0 and l.carried_count("B") == 1 and l.carried_count("A") == 0
	print("ARRIVAL ", [reject,untouched,held,take,conserved])
	a.free()
	b.free()
	w.free()
	quit(0 if reject and untouched and held and take and conserved else 1)
