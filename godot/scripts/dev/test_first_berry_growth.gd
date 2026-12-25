extends SceneTree

## Controlled isolated chunk: no growth setters, no ready plant, no UI or player save.
## A single ground berry is preloaded as test input, not produced by a fake harvest.
const Chunk := preload("res://scripts/world/chunk_data.gd")
const Ecology := preload("res://scripts/world/plant_ecology.gd")
const Plants := preload("res://scripts/world/plant_types.gd")
const Clock := preload("res://scripts/world/simulation_clock.gd")
const Items := preload("res://scripts/world/item_types.gd")
const PLOT := Vector2i(5,5)
const SOURCE := Vector2i(3,5)
var checks := 0
var errors := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, what: String) -> void:
	checks += 1
	print("UF_SOW_GROW %s %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		errors += 1


func _run() -> void:
	var world := Chunk.new(Vector2i.ZERO)
	var time := Clock.new()
	var berry := Items.ID_FOOD_BERRY
	var plot_idx := Ecology.cell_index(PLOT)
	world.set_tile(PLOT, Plants.TERRAIN_GRASS)
	world.set_tile(SOURCE, Plants.TERRAIN_GRASS)
	check(world.plant_type[plot_idx] == Plants.NONE and Ecology.can_sow_berry(world, PLOT), "empty suitable plot")
	var supplied := world.add_ground_items(SOURCE, berry, 1)
	var used := world.remove_ground_items(SOURCE, berry, 1)
	check(bool(supplied.get("ok", false)) and bool(used.get("ok", false))
		and world.get_ground_item_count(SOURCE, berry) == 0, "one real seed stack consumed in fixture")
	var sow := Ecology.sow_berry(world, PLOT, time.world_time)
	var starting := float(world.plant_biomass[plot_idx])
	check(bool(sow.get("ok", false)) and world.plant_type[plot_idx] == Plants.BERRY_BUSH
		and starting == Plants.seedling_biomass(Plants.BERRY_BUSH)
		and not Ecology.is_mature(world, plot_idx), "normal sow creates an immature seedling")
	time.set_paused(true)
	time.advance(20.0)
	Ecology.catch_up(world, time.world_time)
	check(time.world_time == 0.0 and float(world.plant_biomass[plot_idx]) == starting, "paused clock does not mature seedling")
	time.set_paused(false)
	var crossed := false
	while not Ecology.is_mature(world, plot_idx) and time.world_time < 180.0:
		time.advance(1.0)
		var growth := Ecology.catch_up(world, time.world_time)
		crossed = crossed or (growth.get("matured", []) as Array).has(plot_idx)
	var before_harvest := float(world.plant_biomass[plot_idx])
	check(crossed and Ecology.is_mature(world, plot_idx)
		and before_harvest >= Plants.mature_biomass(Plants.BERRY_BUSH) and time.world_time > 0.0,
		"ordinary simulation time and production catch-up crossed maturity")
	print("UF_SOW_GROW elapsed_sim_seconds=", time.world_time, " seedling_biomass=", starting, " mature_biomass=", before_harvest)
	var deposit := func(tile: Vector2i, count: int, item: String) -> Dictionary:
		return world.add_ground_items(tile, item, count)
	var harvest := Ecology.harvest(world, PLOT, 1.0, time.world_time, deposit)
	check(bool(harvest.get("ok", false)) and bool(harvest.get("items_committed", false))
		and world.get_ground_item_count(PLOT, berry) == 1
		and world.get_ground_item_count(SOURCE, berry) == 0
		and world.plant_type[plot_idx] == Plants.BERRY_BUSH
		and is_equal_approx(float(world.plant_biomass[plot_idx]), before_harvest - 1.0),
		"real harvest output wrote one berry and cut only one biomass")
	print("UF_SOW_GROW failures=", errors, " total=", checks)
	quit(0 if errors == 0 else 1)
