extends SceneTree
const E=preload("res://scripts/world/exploration_state.gd")
var fail:=0
var checked:=0
func check(p:bool,tag:String):
	checked+=1
	if not p:
		fail+=1
		printerr("FAIL ",tag)
func _initialize():
	var s:=E.new()
	var all:Array=[]
	var ore={"ore_id":1,"remaining":4}
	for i in 1024:
		var pt:=Vector2i(i%32,i>>5)
		all.append(pt)
		s.mark_visible(pt,1,ore)
	check(s.remembered_ore_tiles()==all,"start")
	var expected:Array=all.duplicate()
	for i in 16:
		s.mark_visible(all[i],1,{"ore_id":0})
		expected.erase(all[i])
		var p:=Vector2i(i,34)
		s.mark_visible(p,1,ore)
		expected.append(p)
	var pending32:int=s.get("_ore_changes").size()
	# Do not read between 32 and 33. The 33rd write removes a middle row.
	s.mark_visible(all[500],1,{"ore_id":0})
	expected.erase(all[500])
	var pending33:int=s.get("_ore_changes").size()
	check(pending32==32,"32 changes remain incremental")
	check(pending33==0,"33rd change clears stale pending set before any read")
	check(s.remembered_ore_tiles()==expected,"33rd write immediately rebuilds exact sorted order")
	var xs:Array[int]=[]
	for n in 31:
		var pt:=Vector2i(40+n,32)
		s.mark_visible(pt,1,ore)
		var start:=Time.get_ticks_usec()
		var now:=s.remembered_ore_tiles()
		xs.append(Time.get_ticks_usec()-start)
		var copy:=expected.duplicate()
		copy.insert(copy.size()-16,pt)
		check(now==copy,"one insert y32 before row34")
		s.mark_visible(pt,1,{"ore_id":0})
		check(s.remembered_ore_tiles()==expected,"immediate remove")
	xs.sort()
	print("ORE_DELTA_ASSERT checks=",checked," fail=",fail," p32=",pending32," p33=",pending33," one_changed_median_us=",xs[15])
	quit(0 if fail==0 and checked==66 else 1)
