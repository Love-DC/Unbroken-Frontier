extends SceneTree
const S = preload("res://scripts/world/chunk_streamer.gd")
const D = preload("res://scripts/world/chunk_data.gd")
const I = preload("res://scripts/world/item_types.gd")
const B := I.ID_FOOD_BERRY
const W := I.ID_WOOD_LOG
var ok := 0
var fail := 0
func ck(value: bool, name_: String) -> void:
	if value: ok += 1
	else:
		fail += 1
		printerr("FAIL ", name_)
func _initialize() -> void:
	var s := S.new()
	var c := Vector2i(8,8)
	var l := Vector2i(7,8)
	var r := Vector2i(9,8)
	for y in range(-3,4):
		for x in range(-3,4):
			var d := D.new(Vector2i(x,y))
			var rec: Array[Dictionary]=[]
			for i in 128:
				rec.append({"cell_index":i,"count":1,"item_type_id":I.ID_WOOD_PLANK,"stack_id":"fixture-%d-%d-%d"%[x,y,i]})
			d.item_stacks = rec
			s._active[d.key] = d
	var d: D = s._active["0,0"]
	var id0: int = d.get_instance_id()
	ck(d.add_ground_items(r,B,3).ok and d.add_ground_items(l,B,2).ok,"place")
	var a = s.find_ground_stack(B,c)
	var b = s.find_ground_stack(B,c,3,[l])
	ck(a.tile==l and a.count==2 and b.tile==r and b.count==3,"deterministic nearest and exclusion")
	var admit := {l:false,r:true}
	var allow := func(tile): return admit.get(tile,false)
	ck(s.find_ground_stack(B,c,3,[],allow)==b,"live acceptance")
	admit[l]=true
	ck(s.find_ground_stack(B,c,3,[],allow)==a,"changed acceptance")
	var ready: Array[int]=[]
	var changed: Array[int]=[]
	for n in 31:
		var start := Time.get_ticks_usec()
		var warm := s.find_ground_stack(B,c)
		ready.append(Time.get_ticks_usec()-start)
		ck(warm==a,"warm result")
		d.remove_ground_items(l,B,2)
		start=Time.get_ticks_usec()
		var depleted:=s.find_ground_stack(B,c)
		changed.append(Time.get_ticks_usec()-start)
		ck(depleted==b and d.add_ground_items(l,B,2).ok,"deplete and restock")
	ready.sort();changed.sort()
	print("ISOLATED median_us steady=",ready[15]," changed=",changed[15]," ordered=",hash([a,b]))
	var cap:=d.capture_item_group(l,B)
	ck(d.remove_ground_items(l,B,2).ok and d.restore_item_group(l,B,cap).ok and s.find_ground_stack(B,c)==a,"rollback")
	var edge:=D.new(Vector2i(2,0))
	edge.add_ground_items(Vector2i.ZERO,W,1)
	s._active[edge.key]=edge
	ck(s.find_ground_stack(W,c,1).is_empty() and not s.find_ground_stack(W,c,2).is_empty(),"active radius")
	s._active.erase(edge.key)
	ck(s.find_ground_stack(W,c).is_empty(),"unload")
	var src:=D.new()
	src.add_ground_items(c,W,1)
	var dst:=D.new()
	dst.add_ground_items(r,B,1)
	s._active["0,0"]=src
	ck(not s.find_ground_stack(W,c).is_empty(),"prime after replacement")
	ck(src.deserialize(dst.serialize(),true,false) and s.find_ground_stack(W,c).is_empty() and s.find_ground_stack(B,c).tile==r,"same owner same-size reload")
	ck(src.add_ground_items(r,B,255).ok and s.find_ground_stack(B,c).count==255,"overflow canonical first")
	ck(src.remove_ground_items(r,B,2).ok and s.find_ground_stack(B,c).count==254,"repack")
	ck(s.find_ground_stack("unknown.invalid",c).is_empty(),"registry check")
	s.free()
	print("ISOLATED checks=",ok," fail=",fail)
	quit(int(fail!=0))
