extends SceneTree
const Clock = preload("res://scripts/world/simulation_clock.gd")
const Colony = preload("res://scripts/world/colony_state.gd")
const Food = preload("res://scripts/world/food_config.gd")
const Rest = preload("res://scripts/world/rest_config.gd")
var failures:=0
var checks:=0
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:
		failures+=1
		printerr("FAIL ",label)
func initial()->Object:
	var c:=Colony.new()
	c.ensure_food_values(["A"])
	c.ensure_energy_values(["A"])
	c.ensure_health_values(["A"])
	return c
func _initialize()->void:
	ck(Clock.SECONDS_PER_COLONY_DAY == 600.0 and Clock.SECONDS_PER_COLONY_HOUR == 25.0, "600-second day and 25-second colony hour")
	for fps:int in [30,60,120]:
		for speed:int in [1,3]:
			var clock:=Clock.new()
			var c:=initial()
			var eat_at:float=-1.0
			var tired_at:float=-1.0
			var delta:=float(speed)/fps
			var frames:=int(round(600.0/delta))
			for frame in frames:
				var d:=clock.advance(delta)
				c.advance_survival_health("A",d,false)
				c.advance_food(d,["A"])
				c.advance_energy(d,[],["A"])
				if eat_at<0 and c.should_seek_food("A"): eat_at=clock.world_time
				if tired_at<0 and c.should_rest("A"): tired_at=clock.world_time
			ck(absf(clock.world_time-600.0)<0.001,"same raw world time")
			ck(absf(eat_at-525.0)<=delta+0.001 and absf(tired_at-500.0)<=delta+0.001,"colony-time seek and tired thresholds")
			ck(absf(c.food_value("A")-20.0)<0.001 and absf(c.energy_value("A")-10.0)<0.001,"one day awake, no meals")
			clock.set_paused(true)
			var prev_f:float=c.food_value("A")
			var prev_e:float=c.energy_value("A")
			var d:=clock.advance(10.0)
			c.advance_food(d,["A"])
			c.advance_energy(d,[],["A"])
			ck(d==0.0 and c.food_value("A")==prev_f and c.energy_value("A")==prev_e,"pause preserves needs")
			print("PHYS_RATE ",fps,"fps ",speed,"x day food=",prev_f," energy=",prev_e," seek=",eat_at," rest=",tired_at)
	for bed in [false,true]:
		var c:=initial()
		var dt:=0.1
		var t:=0.0
		while not c.should_rest("A") and t<601.0:
			c.advance_energy(dt,[],["A"])
			t+=dt
		var recovering:=0.0
		while not c.should_end_rest("A") and recovering<401.0:
			c.advance_energy(dt,["A"],["A"],["A"] if bed else [])
			recovering+=dt
		var target:=200.0 if bed else 300.0
		ck(absf(recovering-target)<0.3,"ordinary bed/ground recovery")
		print("PHYS_RECOVERY bed=",bed," seconds=",recovering)
	var c:=initial()
	var t:=0.0
	for frame in 8000:
		c.advance_survival_health("A",0.1,false)
		c.advance_food(0.1,["A"])
		t+=0.1
	ck(absf(c.health_value("A")-(100.0-50.0*25.0/600.0))<0.01,"starvation damage follows colony-day tuning")
	print("PHYS_STARVATION t=",t," food=",c.food_value("A")," health=",c.health_value("A"))
	print("UF_DAY_PHYSIOLOGY ",checks-failures,"/",checks)
	quit(0 if failures==0 and checks==28 else 1)
