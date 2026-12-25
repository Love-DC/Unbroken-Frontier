extends SceneTree

## Fixed supply projection and actual navigation comparison. Ledger reads are
## bounded by the verified single projection; faster implementations may read less.
const World := preload("res://scripts/dev/colony_exploration.gd")
const Actor := preload("res://scripts/dev/colonist.gd")
const Nav := preload("res://scripts/world/navigation_service.gd")
const B := preload("res://scripts/world/building_types.gd")
const WOOD := "7431c5ce515f90c0ff2521339cdbb2750a83b6628d54fac56ae6dd7515701151"
const ORE := "51eb0b8ff124c0a1caadd002bb4d1cba7aef616f4652284f92e459a1caeebea2"
const ROUTE := "2d7fc2f6c68b4a3a8d6e39bf1266b400b57db634a26505d5c42299c18d04febe"

class Ledger extends ColonyState:
	var listings := 0
	var reads := 0
	func storage_ids() -> Array:
		listings += 1
		return super.storage_ids()
	func storage_of(id: String) -> Dictionary:
		reads += 1
		return super.storage_of(id)

class Land extends RefCounted:
	var blocked := {}
	func begin_query() -> void: pass
	func end_query() -> void: pass
	func check(p: Vector2i) -> Dictionary:
		return {"available":true,"walkable":not blocked.has(p),"reason":"blocked fixture gate"}

func _initialize() -> void:
	var wood_ok := exercise(false)
	var ore_ok := exercise(true)
	quit(0 if wood_ok and ore_ok else 1)

func exercise(ore: bool) -> bool:
	var w := World.new()
	w.add_child(w._frontier_view)
	w.add_child(w._underground_view)
	var l := Ledger.new()
	w.colony=l
	w.work_settings=World.WorkSettingsScript.new()
	w.scheduler=World.WorkSchedulerScript.new()
	var land := Land.new()
	var a := Actor.new()
	a.stable_id="A"
	w.add_child(a)
	w.navigation=Nav.new()
	w.navigation.configure(land)
	var item := "ore.iron" if ore else "wood.log"
	var ids := ["A","B"] if ore else []
	var stores := []
	var benches := []
	for i in 12:
		stores.append(l.place_building(B.TYPE_MINERAL_DEPOT if ore else B.TYPE_WOOD_STORAGE,Vector2i(5*i,0)).id)
	for i in 8:
		benches.append(l.place_building(B.TYPE_IRON_SMELTER if ore else B.TYPE_WOOD_WORKSHOP,Vector2i(5*i,8)).id)
	for id: String in ids:
		w.work_settings.assign(id,w.work_settings.create_profile(id))
		w.work_settings.set_priority(id,w.work_settings.JOB_PRODUCTION,1)
	var candidates := PackedStringArray()
	var routes := PackedStringArray()
	var reads := 0
	var lists := 0
	var calls := 0
	var peak := 0
	var changed := 0
	for cycle in (25 if ore else 13):
		for i in 12:
			var was := l.storage_total(stores[i],item)
			if was>0: l.remove_storage(stores[i],item,was)
			l.add_storage(stores[i],item,(i*7+cycle*3+cycle*i)%(2+cycle%3 if ore else 5))
		for i in 8: l.set_production_enabled(benches[i],i<1+cycle%8,1)
		w._auto_assignments.clear()
		w._retrieve_orders.clear()
		if cycle%3>0: w._auto_assignments["c:auto"]={"storage":stores[cycle%12],"item":item,"reserved":1}
		if cycle%4>0: w._retrieve_orders["c:manual"]={"storage":stores[(cycle+1)%12],"item":item,"reserved":1}
		for id: String in ids:
			var held := l.carried_count(id)
			if held>0: l.remove_cargo(id,held)
		if ore:
			if cycle%4>0: l.add_cargo("A",item,1)
			if cycle%4>1: l.add_cargo("B",item,1)
			if cycle%5==2: l.add_cargo("A",item,1)
		for p in [0,1,7,13]:
			w._dispatch_passes=p
			l.reads=0
			l.listings=0
			var rows: Array=w._production_candidates(ids)
			candidates.append(JSON.stringify(rows))
			reads+=l.reads
			lists+=l.listings
			if not ore: continue
			var open_result := ""
			for gate in [false,true]:
				land.blocked.clear()
				for e in rows:
					if gate and e.has("alternate_fetch"): land.blocked[e.tile]=true
				var budget := {"calls":0,"limit":6}
				var ranked: Array=w.scheduler.rank_candidates(rows,{"production":1})
				var measured: Array=w._measure_candidates(a,"A",ranked,budget)
				var txt := JSON.stringify(measured)
				routes.append(str(budget.calls)+"|"+txt)
				calls+=budget.calls
				peak=maxi(peak,budget.calls)
				if not gate: open_result=txt
				elif open_result!=txt: changed+=1
	w.free()
	var h := "\n".join(candidates).sha256_text()
	var r := "\n".join(routes).sha256_text()
	print("SUPPLY_AB ",["ore" if ore else "wood",candidates.size(),h,lists,reads,routes.size(),r,calls,peak,changed])
	if ore:
		return candidates.size()==100 and h==ORE and lists==84 and reads<=2496 and routes.size()==200 and r==ROUTE and calls==634 and peak==6 and changed==28
	return candidates.size()==52 and h==WOOD and lists==52 and reads<=1612
