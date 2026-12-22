extends SceneTree
const S=preload("res://scripts/world/chunk_streamer.gd")
const D=preload("res://scripts/world/chunk_data.gd")
const E=preload("res://scripts/world/exploration_state.gd")
const T=preload("res://scripts/world/tree_types.gd")
const TE=preload("res://scripts/world/tree_ecology.gd")
const FogRules=preload("res://scripts/mods/fog_of_war.gd")
const Ore=preload("res://scripts/world/surface_ore.gd")
class Slot extends RefCounted:
	var data: D
	func has_modified_chunk(k:String)->bool:return k==data.key
	func load_modified_chunk(_k:String)->Object:return data
var n:=0
var f:=0
func check(p:bool,label:String)->void:
	n+=1
	if not p:
		f+=1
		printerr("FAIL ",label)
func _initialize()->void:
	var s:=S.new()
	var d:=D.new(Vector2i.ZERO)
	s._active[d.key]=d
	var t:=Vector2i(1,0)
	d.tree_id[1]=T.TREE_FOREST
	d.tree_growth[1]=T.GROWTH_MATURE-1
	check(s.active_tree_tiles().is_empty(),"young not listed")
	TE.grow_to(d,4.0)
	check(s.active_tree_tiles()==[t],"real growth matured")
	check(s.chop_tree(t,5).ok and s.active_tree_tiles().is_empty() and d.get_ground_item_count(t,"wood.log")>0,"runtime chop and wood")
	var st:=E.new()
	check(d.set_surface_ore(t,Ore.ORE_IRON,1),"seed")
	st.mark_visible(t,1,s.get_surface_ore_at(t))
	check(st.remembered_ore_tiles()==[t],"visible ore")
	check(d.mine_one_unit(t).depleted and st.remembered_ore_tiles()==[t],"memory not omniscient")
	var off:=FogRules.create_visibility_provider(s,{FogRules.ID:false})
	st.bind_visibility_provider(off)
	check(st.remembered_ore_tiles().is_empty(),"official fog off sees actual depletion")
	check(d.set_surface_ore(t,Ore.ORE_IRON,3) and st.remembered_ore_tiles()==[t],"official provider sees new deposit without observation")
	check(d.mine_one_unit(t).ok and d.mine_one_unit(t).ok and d.mine_one_unit(t).depleted,"real deplete again")
	st.bind_visibility_provider(null)
	st.mark_visible(t,1,s.get_surface_ore_at(t))
	check(st.remembered_ore_tiles().is_empty(),"new observation clears stale evidence")
	var next:=Slot.new()
	next.data=D.new(Vector2i.ZERO)
	next.data.tree_id[2]=T.TREE_FOREST
	next.data.tree_growth[2]=T.GROWTH_MATURE
	check(s.rebind_disk_provider(next).restored_from_session==1 and s.active_tree_tiles()==[Vector2i(2,0)],"slot B data replaces old key")
	var bulk:=E.new()
	bulk.remembered_ore_tiles()
	var memory_before:int=OS.get_static_memory_usage()
	for i in 160:
		var cell:=Vector2i(i%32,i>>5)
		if not d.set_surface_ore(cell,Ore.ORE_IRON,1):
			printerr("FAIL seed bulk")
			f+=1
		bulk.mark_visible(cell,1,{"ore_id":d.get_surface_ore_id(cell),"remaining":d.get_surface_ore_remaining(cell)})
		if not d.mine_one_unit(cell).ok: f+=1
		bulk.mark_visible(cell,1,{"ore_id":d.get_surface_ore_id(cell),"remaining":d.get_surface_ore_remaining(cell)})
	var pending:int=bulk.get("_ore_changes").size() if "_ore_changes" in bulk else -1
	var before_read:int=OS.get_static_memory_usage()
	check(bulk.remembered_ore_tiles().is_empty(),"real 160 distinct operations + depletions")
	var after_read:int=OS.get_static_memory_usage()
	print("AUTH stream=real, checks=",n," fail=",f," pending=",pending," before/after_read_bytes=",before_read,",",after_read," delta=",before_read-after_read)
	s.free()
	quit(int(f>0))
