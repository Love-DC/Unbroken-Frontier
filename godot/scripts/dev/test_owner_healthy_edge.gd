extends SceneTree
const Stream=preload("res://scripts/world/chunk_streamer.gd")
const Gen=preload("res://scripts/world/chunk_generator.gd")
const Coords=preload("res://scripts/world/chunk_coords.gd")
func _initialize()->void:
	var s:=Stream.new()
	var home:=Gen.generate(Vector2i.ZERO)
	s._active[home.key]=home
	var early:=Gen.generate(Vector2i(-1,-1))
	early.plant_next_slice=100.0
	s._active[early.key]=early
	var later:=Gen.generate(Vector2i(1,0))
	var idx:=-1
	for i in 1024:
		if later.plant_type[i]!=0 and later.corruption[i]==0 and later.plant_biomass[i]>=2.0:
			idx=i;break
	if idx<0:quit(2);return
	var needs:=int(s._fauna_chunk_needs_history(home,10,10))
	var tile:=Coords.chunk_to_world_origin(later.coord)+Vector2i(idx%32,int(idx/32))
	var holder:=s._streamed_ecology_owner(later.key)
	var bite:=s._fauna_graze_at(tile,1.0,0.0,home)
	print("UF_HEALTHY_EDGE requires=",needs," target_resident=",holder!=null," real_bite=",bite," tile=",tile," event_count=",(holder.plant_history_events_in_time_order().size() if holder!=null else 0))
	var unchanged:bool=needs==1 and holder==null and not bite
	s.free();quit(0 if unchanged else 1)
