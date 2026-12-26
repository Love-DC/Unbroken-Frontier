extends Node2D
class_name Colonist

## Minimal placeholder colonist: selectable, movable, draws a visible marker.
## No AI, no needs, no pathfinding (per MVP-01 spec).
##
## MVP-02B adds exactly one work behaviour: a directly commanded mining cycle on
## an adjacent ore tile. There is no work queue, no priority and no automatic
## target selection. Progress is transient (not saved), so a restart during an
## unfinished cycle simply drops the progress without taking ore.

const TILE_SIZE: int = 16
const ExplorationScript = preload("res://scripts/world/exploration_state.gd")
const ColonistArtScript = preload("res://scripts/world/colonist_art.gd")

## Optional 4x2 atlas. Top row matches the four legacy actions. Bottom
## row has loaded idle, loaded strides A/B and seated rest. Painted figures
## occupy 85% of each cell, with their boots anchored at the same baseline.
@export var worker_atlas: Texture2D
const FRAME_REST := 7
const CARRY_OFFSET := 4

## The walk cycle is driven by the simulation delta handed to `simulate()`, so a
## paused world freezes the animation exactly like it freezes movement.
const WALK_FRAME_SECONDS: float = 0.16
## Keep the body centred just above the tile centre, with boots inside the tile.
const SPRITE_OFFSET := Vector2(0.0, -2.0)
const SELECTED_MODULATE := Color(1.22, 1.14, 1.02)
const IDLE_MODULATE := Color(1.0, 1.0, 1.0)

## One full mining cycle in seconds (product default 1.0, overridable per colonist
## and with --uf-mvp-work-time= for automated runs).
@export var move_speed: float = 96.0
@export var work_period: float = 1.0
## SDD-01 stable identity. A scene may author it explicitly; older scenes leave
## it empty and fall back to the node name, which is stable in a .tscn. The index
## in the colony controller's child array is never used as identity.
@export var colonist_id: String = ""

## Resolved identity, filled in _ready(). Never empty: if both the authored id
## and the node name are unusable, a deterministic placeholder is used so the
## colonist can still be reported instead of silently sharing id "".
var stable_id: String = ""
## Who created the current work target: "manual" (player command) or "auto"
## (work scheduler). The controller uses this to decide whether a finished or
## cancelled target must also free a reservation.
var work_source: String = ""
## Why the last automatic attempt for this colonist did not start work. Shown in
## the HUD; "" when there is nothing to report.
var auto_note: String = ""

var display_name: String = "Colonist"
var move_target: Vector2 = Vector2.ZERO
var has_move_target: bool = false
# Transient identity for player-facing commands that refer to a live walk.
var move_order_serial: int = 0
var selected: bool = false

## SDD-09 path following for direct move commands. Only `command_path()` sets
## these; mining/research keep their explicit approach-cell command so the
## existing work-cycle behaviour is unchanged.
var navigation_client: Object = null
var path_active: bool = false
var path_tiles: Array[Vector2i] = []
var path_index: int = 0
var path_goal_tile: Vector2i = Vector2i.ZERO
var path_goal_world: Vector2 = Vector2.ZERO
var path_failure: String = ""
var path_replans: int = 0
var path_budget: int = 4096
var _projected_walk: RefCounted
var _path_allowed_tile: Callable

## Mining command state (transient, deliberately not persisted).
var has_work_target: bool = false
## Controller-owned health gate. Dead colonists remain in the roster for save
## identity/history but cannot move or execute further work.
var incapacitated: bool = false
var downed: bool = false
var work_tile: Vector2i = Vector2i.ZERO
var work_progress: float = 0.0

## MVP-04B: the colonist is resting where it stands. This is deliberately NOT a
## work kind: a resting colonist owns no work target, no reservation and no work
## cycle, so the ordinary `work_cycle_finished` commit path can never be reached
## from resting and no resource can be produced by "resting at" a tile.
var is_resting: bool = false

## MVP-02C-A: what the current work target means. "" = no work, "mine" = the
## MVP-02B ore cycle, "research" = a bench cycle. The controller routes the
## completed cycle by this value, so one colonist still has exactly one target.
const WORK_NONE: String = ""
const WORK_MINE: String = "mine"
const WORK_RESEARCH: String = "research"
## Issue #34-A: a chop cycle consumes one mature tree and deposits wood.log.
const WORK_CHOP: String = "chop"
## Issue #30: walk to a ground stack and transfer it. The transfer itself is the
## controller's atomic commit; this kind only means "arrive, then let the
## controller try".
const WORK_PICKUP: String = "pickup"
## MVP-03-B: walk a carried stack to a blueprint and let the controller deliver
## it. Like pickup, the kind only means "arrive, then let the controller try":
## the transfer itself is one atomic commit, never a per-frame trickle.
const WORK_HAUL: String = "haul"
## MVP-03-C: stand next to a supplied blueprint and let the controller advance
## its construction clock. The progress lives in ColonyState, so an interrupted
## build loses nothing: the site keeps whatever time it already earned.
const WORK_BUILD: String = "build"
## MVP-04A: walk to a real ground berry stack and let the controller commit the
## atomic item removal + food restore. Like pickup/haul, this kind only means
## "arrive, then let the controller try".
const WORK_EAT: String = "eat"
const WORK_FORAGE := "forage"
const WORK_RESCUE := "emergency_forage"
## MVP-05-A player-issued retrieval: walk to a storage building, take the
## requested units into cargo, then walk to a legal ground tile and drop them.
## Both commits stay in the controller; these kinds only mark arrival.
const WORK_RETRIEVE: String = "retrieve"
const WORK_RETRIEVE_DROP: String = "retrieve_drop"
## MVP-05-B: the two legs of a production order. `produce_fetch` walks to a
## storage building and lets the controller put the recipe input into cargo;
## `produce` stands at the workshop and lets it credit the recipe clock. Both
## carry the workshop id, so one claim key covers the whole trip.
const WORK_PRODUCE: String = "produce"
const WORK_HAUL_FETCH: String = "haul_fetch"
const WORK_PRODUCE_FETCH: String = "produce_fetch"
var work_kind: String = WORK_NONE
var work_building_id: String = ""
var work_tech: String = ""
## Where the colonist must be standing for `work_kind == WORK_RESEARCH` to keep
## accumulating. Walking away pauses (progress is kept, not reset), which is the
## "leave the bench and the research pauses" rule from the spec.
var work_anchor: Vector2 = Vector2.ZERO
const RESEARCH_STATION_RADIUS: float = 24.0

## Why the current work target was abandoned by this node itself (a path
## re-plan that could not be salvaged). The controller reads it through
## `take_abort_reason()` so the reservation release and the HUD line use the
## navigation failure instead of a generic "work target ended".
var work_abort_reason: String = ""

signal work_cycle_finished(colonist: Node, tile: Vector2i)

## Issue #30: what this colonist visibly carries. Display only -- the
## authoritative record is ColonyState's cargo ledger, and this is re-synced from
## it after every transfer and after a load. Nothing here is ever saved.
var cargo_type_id: String = ""
var cargo_count: int = 0

var _worker_light: ShaderMaterial
var _sprite: Sprite2D = null
var _ring: Line2D = null
var _cargo_dot: Sprite2D
static var _badge_texture: ImageTexture
var _walk_accum: float = 0.0
var _step_toggle: int = 0

const CARGO_COLORS: Dictionary = {
	"ore.iron": Color(0.62, 0.68, 0.78),
	"ore.copper": Color(0.85, 0.51, 0.24),
	"plant.material": Color(0.45, 0.78, 0.35),
}
const CARGO_FALLBACK_COLOR := Color(0.9, 0.9, 0.9)


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-mvp-speed="):
			move_speed = float(arg.substr(15))
		elif arg.begins_with("--uf-mvp-work-time="):
			work_period = maxf(0.05, float(arg.trim_prefix("--uf-mvp-work-time=")))
	stable_id = resolve_stable_id()
	_build_marker()
	update_marker()


## Authored id wins; otherwise the node name is the fallback. Both are stable
## across runs for a given scene, unlike a child index.
func resolve_stable_id() -> String:
	var authored: String = colonist_id.strip_edges()
	if authored != "":
		return authored
	var node_name: String = name.strip_edges()
	if node_name != "":
		return node_name
	return "colonist@%d" % get_instance_id()


func set_worker_light(light: ShaderMaterial) -> void:
	_worker_light = light
	if _sprite != null and worker_atlas != null:
		_sprite.material = light


func _build_marker() -> void:
	_sprite = Sprite2D.new()
	if worker_atlas != null:
		_sprite.texture = worker_atlas
		_sprite.material = _worker_light
		_sprite.vframes = 2
		_sprite.position = SPRITE_OFFSET
		_sprite.scale = Vector2.ONE * (16.0 / (worker_atlas.get_height() * 0.5 * 0.85))
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	else:
		_sprite.texture = ColonistArtScript.build_atlas()
		_sprite.offset = SPRITE_OFFSET
	_sprite.hframes = ColonistArtScript.FRAMES
	_sync_pose()
	add_child(_sprite)

	_ring = Line2D.new()
	_ring.width = 2.0
	var ring_pts := PackedVector2Array()
	for i in 16:
		var a: float = TAU * float(i) / 16.0
		ring_pts.append(Vector2(cos(a), sin(a)) * 15.0)
	ring_pts.append(ring_pts[0])
	_ring.points = ring_pts
	# The ring circles the body, not the tile centre: the boots reach below it.
	_ring.position = SPRITE_OFFSET
	_ring.visible = false
	add_child(_ring)

	# Carried-stack badge: a small square above the figure's head. A player must
	# be able to tell at a glance whether a colonist is hauling something, without
	# opening any panel. Hidden while the colonist carries nothing.
	# One shared texture above all worker sprites keeps interleaved cargo and
	# border primitives from splitting the character batch for every hauler.
	if _badge_texture == null:
		var badge := Image.create_empty(9, 8, false, Image.FORMAT_RGBA8)
		badge.fill(Color(.14, .14, .14))
		badge.fill_rect(Rect2i(1, 1, 7, 6), Color.WHITE)
		_badge_texture = ImageTexture.create_from_image(badge)
	_cargo_dot = Sprite2D.new()
	_cargo_dot.texture = _badge_texture
	_cargo_dot.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_cargo_dot.position = Vector2(0, -16.5)
	_cargo_dot.z_index = 2
	_cargo_dot.visible = false
	add_child(_cargo_dot)
	set_cargo_visual(cargo_type_id, cargo_count)


## Mirror the colony ledger onto this node. `count <= 0` clears the badge, so a
## finished drop never leaves a stale square floating above the colonist.
func set_cargo_visual(item_type_id: String, count: int, icon: Texture2D = null) -> void:
	cargo_type_id = item_type_id if count > 0 else ""
	cargo_count = maxi(0, count)
	if _cargo_dot == null:
		return
	if _cargo_dot.visible != is_carrying():
		_sync_pose()
	_cargo_dot.visible = cargo_count > 0
	_cargo_dot.texture = icon if icon != null else _badge_texture
	_cargo_dot.self_modulate = Color.WHITE if icon != null else CARGO_COLORS.get(cargo_type_id, CARGO_FALLBACK_COLOR)


func is_carrying() -> bool:
	return cargo_count > 0


func update_marker() -> void:
	if _ring != null:
		_ring.visible = selected
		_ring.default_color = Color(1.0, 1.0, 1.0, 1.0) if selected else Color(0, 0, 0, 0)
	if _sprite != null:
		# The figure keeps its own palette; selection brightens it and the ring
		# does the rest. Recolouring the tunic would break the one colour that
		# identifies a colonist at a glance.
		_sprite.modulate = SELECTED_MODULATE if selected else IDLE_MODULATE


func set_selected(value: bool) -> void:
	selected = value
	update_marker()


## Low-level direct move. Kept for compatibility and for test teleports; the
## player's right-click command goes through command_path() instead.
func command_move(world_pos: Vector2) -> void:
	if incapacitated:
		return
	cancel_work()
	_clear_path()
	work_source = "manual"
	move_target = world_pos
	has_move_target = true
	move_order_serial += 1


## Follow a finite world-tile path produced by the shared navigation service.
## `final_pos` keeps the exact pixel the player clicked once the last tile is
## reached, so old move assertions on final position still hold.
func command_path(tiles: Array, final_pos: Vector2, goal_tile: Vector2i, budget: int = 4096,
		allowed_tile: Callable = Callable(), projected_walk: RefCounted = null) -> bool:
	if incapacitated:
		return false
	if tiles.is_empty():
		path_failure = "empty path"
		has_move_target = false
		return false
	cancel_work()
	_clear_path()
	work_source = "manual"
	path_tiles.clear()
	for tile in tiles:
		if tile is Vector2i:
			path_tiles.append(tile as Vector2i)
	if path_tiles.is_empty():
		path_failure = "path has no Vector2i tiles"
		return false
	path_goal_tile = goal_tile
	path_goal_world = final_pos
	_path_allowed_tile = allowed_tile
	_projected_walk = projected_walk
	path_budget = maxi(1, budget)
	path_active = true
	path_index = 0
	path_failure = ""
	path_replans = 0
	has_move_target = true
	if path_tiles.size() > 1:
		path_index = 1
		move_target = ExplorationScript.tile_center_world(path_tiles[1])
	else:
		move_target = final_pos
	move_order_serial += 1
	return true


## Move to the adjacent approach cell and start mining `tile` on arrival.
## Approaching (not entering) the ore tile is decided by the controller, which
## owns the eight-neighbour choice.
func command_mine(tile: Vector2i, approach_pos: Vector2) -> void:
	if incapacitated:
		return
	_clear_path()
	work_tile = tile
	work_kind = WORK_MINE
	work_building_id = ""
	work_tech = ""
	work_anchor = approach_pos
	has_work_target = true
	work_progress = 0.0
	work_source = "manual"
	move_target = approach_pos
	has_move_target = true


## Move to a research bench's interaction cell and accumulate research there.
## The bench id and tech travel with the command so a completed cycle can be
## re-validated against the current registry before it credits anything.
func command_research(bench_tile: Vector2i, approach_pos: Vector2, building_id: String, tech_id: String) -> void:
	if incapacitated:
		return
	_clear_path()
	work_tile = bench_tile
	work_kind = WORK_RESEARCH
	work_building_id = building_id
	work_tech = tech_id
	work_anchor = approach_pos
	has_work_target = true
	work_progress = 0.0
	work_source = "manual"
	move_target = approach_pos
	has_move_target = true


## Work command that walks a real A* path instead of the straight interpolation
## above. Manual commands and the automatic scheduler both use this entry point,
## so a work order can never "approach" through water or a building.
##
## `tiles` is the path to the interaction cell; `final_pos` is that cell's centre
## and also the anchor the research pause rule checks. Nothing is credited by
## this call: the finished cycle still goes through the controller's validation.
func command_work_path(tiles: Array, final_pos: Vector2, goal_tile: Vector2i, kind: String,
		work_tile_in: Vector2i, building_id: String, tech_id: String,
		budget: int = 4096, source: String = "manual") -> bool:
	if incapacitated:
		return false
	if tiles.is_empty():
		path_failure = "empty work path"
		return false
	if kind != WORK_MINE and kind != WORK_RESEARCH and kind != WORK_CHOP \
			and kind != WORK_PICKUP and kind != WORK_HAUL and kind != WORK_BUILD \
			and kind != WORK_FORAGE and kind != WORK_RESCUE \
			and kind != WORK_EAT and kind != WORK_RETRIEVE \
			and kind != WORK_RETRIEVE_DROP and kind != WORK_PRODUCE \
			and kind != WORK_PRODUCE_FETCH and kind != WORK_HAUL_FETCH \
			and kind != "scan" and kind != "drill" and kind != "attack" and kind != "sow" and kind != "sow_fetch" \
			and kind != "store_carried_food" and kind != "repair_wall" and kind != "hunt" and kind != "feed_downed":
		path_failure = "unknown work kind '%s'" % kind
		return false
	cancel_work()
	_clear_path()
	path_tiles.clear()
	for tile in tiles:
		if tile is Vector2i:
			path_tiles.append(tile as Vector2i)
	if path_tiles.is_empty():
		path_failure = "work path has no Vector2i tiles"
		return false
	work_tile = work_tile_in
	work_kind = kind
	work_building_id = building_id
	work_tech = tech_id
	work_anchor = final_pos
	has_work_target = true
	work_progress = 0.0
	work_source = source
	path_goal_tile = goal_tile
	path_goal_world = final_pos
	path_budget = maxi(1, budget)
	path_active = true
	path_index = 0
	path_failure = ""
	path_replans = 0
	has_move_target = true
	if path_tiles.size() > 1:
		path_index = 1
		move_target = ExplorationScript.tile_center_world(path_tiles[1])
	else:
		# Already standing on the interaction cell: no walking, the work cycle
		# starts on the next simulation frame.
		move_target = final_pos
		if global_position.distance_to(final_pos) <= 1.0:
			global_position = final_pos
			has_move_target = false
			_clear_path()
	return true


## Drop the current command. An unfinished cycle never takes ore and never
## credits research; this is why nothing is applied here.
##
## MVP-04B: this is also the single interruption path for rest. Every direct and
## scheduled command already starts with cancel_work(), so a player order, a new
## work target and an eat assignment all end rest in one place instead of each
## input branch remembering to clear a flag.
func cancel_work() -> void:
	has_work_target = false
	work_progress = 0.0
	work_kind = WORK_NONE
	work_building_id = ""
	work_tech = ""
	work_anchor = Vector2.ZERO
	work_source = ""
	work_abort_reason = ""
	stop_rest()


## Start resting in place. The colonist does not move, does not path and does not
## acquire a world target: rest is a personal activity.
func start_rest() -> void:
	has_move_target = false
	_clear_path()
	cancel_work()
	is_resting = true
	_sync_pose()


## Leave rest without starting anything. The ordinary scheduler is what decides
## the next job, on its own cadence.
func stop_rest() -> void:
	if is_resting:
		is_resting = false
		_sync_pose()


## Consume the reason recorded by the last `_abort_work`. Reading it clears it,
## so one abort cannot be reported twice by the controller.
func take_abort_reason() -> String:
	var reason: String = work_abort_reason
	work_abort_reason = ""
	return reason


## A path that cannot be re-planned means the colonist can no longer reach the
## target it was ordered to work on. Keeping `has_work_target` alive here would
## let `simulate()` keep crediting a cycle (and a mining commit) from wherever
## the colonist happens to stand, so the target is dropped instead.
func _abort_work(reason: String) -> void:
	path_failure = reason
	has_move_target = false
	path_active = false
	if has_work_target:
		cancel_work()
		work_abort_reason = reason


func stop() -> void:
	has_move_target = false
	_clear_path()
	cancel_work()


func _clear_path() -> void:
	_projected_walk = null
	_path_allowed_tile = Callable()
	path_active = false
	path_tiles.clear()
	path_index = 0
	path_goal_tile = Vector2i.ZERO
	path_goal_world = Vector2.ZERO
	path_failure = ""
	path_replans = 0


func is_working() -> bool:
	return has_work_target and not has_move_target


func work_progress_fraction() -> float:
	if work_period <= 0.0:
		return 1.0
	return clampf(work_progress / work_period, 0.0, 1.0)


func set_work_period(value: float) -> void:
	work_period = maxf(0.05, value)


func set_move_speed(value: float) -> void:
	move_speed = maxf(1.0, value)


## Advance this colonist by the world's simulation delta. There is
## deliberately no `_process(delta)` here: the controller ticks the shared
## SimulationClock once per frame and passes its delta to every colonist, so
## movement and work cycles cannot use a different time source.
func simulate(delta: float) -> void:
	if incapacitated:
		return
	# A paused/invalid frame must be a true no-op. In particular the snap-to-target
	# branch below must not run with delta == 0: a colonist less than one pixel
	# from its approach cell would otherwise reach it and drop the command while
	# the world clock is frozen.
	if not is_finite(delta) or delta <= 0.0:
		return
	var start_x: float = global_position.x
	if has_move_target:
		if path_active:
			_advance_path(delta)
		else:
			var to_target: Vector2 = move_target - global_position
			var dist: float = to_target.length()
			if dist <= 1.0:
				global_position = move_target
				has_move_target = false
			else:
				var step: float = minf(move_speed * delta, dist)
				global_position += to_target.normalized() * step
	# Work only starts once the approach position was reached.
	if has_work_target and not has_move_target:
		# Walking away from the bench pauses research instead of crediting it to
		# an empty room. The progress stays, so coming back continues where it
		# stopped.
		if (work_kind == WORK_RESEARCH or work_kind == WORK_BUILD
				or work_kind == WORK_PRODUCE or work_kind in ["scan", "drill", "repair_wall"]) \
				and global_position.distance_to(work_anchor) > RESEARCH_STATION_RADIUS:
			return
		var cycle_seconds: float = work_period
		# Prototype industrial pacing; ordinary work keeps its existing period.
		if work_kind == "scan":
			cycle_seconds = 12.0
		elif work_kind == "drill":
			cycle_seconds = 4.0
		elif work_kind == "attack":
			cycle_seconds = 1.0
		work_progress += delta
		while work_progress >= cycle_seconds:
			work_progress -= cycle_seconds
			work_cycle_finished.emit(self, work_tile)
			if not has_work_target:
				break
			if work_kind in ["scan", "drill", "attack"]:
				work_progress = 0.0
				break
	_update_animation(delta, global_position.x - start_x)


func set_incapacitated(value: bool) -> void:
	incapacitated = value
	if value:
		stop()


## Living downed colonists remain valid characters and rest in place; only
## the ordinary movement/work commands and animation tick are frozen.
func set_downed(value: bool) -> void:
	if value == downed:
		return
	downed = value
	set_incapacitated(value)
	if value:
		start_rest()
	else:
		stop_rest()
	_sync_pose()


## Facing and pose are display only: they never feed back into movement, work or
## the save. Four frames plus a horizontal flip are enough to read "walking",
## "working" and "idle" at 16 px, which is what the first hour of play needs.
func _update_animation(delta: float, dx: float) -> void:
	if _sprite == null:
		return
	if absf(dx) > 0.001:
		_sprite.flip_h = dx < 0.0
	if has_move_target:
		_walk_accum += delta
		if _walk_accum >= WALK_FRAME_SECONDS:
			_walk_accum -= WALK_FRAME_SECONDS
			_step_toggle = 1 - _step_toggle
	else:
		_walk_accum = 0.0
	_sync_pose()


func _sync_pose() -> void:
	if _sprite == null:
		return
	_sprite.rotation = PI * 0.5 if downed else 0.0
	if downed:
		_sprite.frame = ColonistArtScript.FRAME_IDLE
		return
	var frame := ColonistArtScript.FRAME_IDLE
	if has_move_target:
		frame = ColonistArtScript.FRAME_STEP_A if _step_toggle == 0 else ColonistArtScript.FRAME_STEP_B
	if worker_atlas != null and is_resting:
		frame = FRAME_REST
	elif worker_atlas != null and is_carrying():
		# Resolve cargo before work: work + 4 would alias the seated pose.
		frame += CARRY_OFFSET
	elif has_work_target and not has_move_target:
		frame = ColonistArtScript.FRAME_WORK
	_sprite.frame = frame


## Read-only projection for the HUD/verification path.
func visual_state() -> Dictionary:
	return {
		"has_sprite": _sprite != null,
		"frame": int(_sprite.frame) if _sprite != null else -1,
		"frames": _sprite.hframes * _sprite.vframes if _sprite != null else 0,
		"facing_left": bool(_sprite.flip_h) if _sprite != null else false,
		"placeholder_polygon": false,
		"downed_pose": _sprite != null and is_equal_approx(_sprite.rotation, PI * 0.5),
		"figure_pixels": Vector2i(ColonistArtScript.FRAME_W, ColonistArtScript.FRAME_H),
		# MVP-04B: a screenshot review must be able to tell "resting in place"
		# from "standing idle with nothing to do".
		"resting": is_resting,
	}


func _advance_path(delta: float) -> void:
	if path_tiles.is_empty() or path_index >= path_tiles.size():
		_finish_path()
		return
	var here: Vector2i = world_tile()
	var waypoint: Vector2i = path_tiles[path_index]
	if _path_allowed_tile.is_valid() and (not _explore_step_visible(here, waypoint)
			or not _step_is_traversable(here, waypoint)):
		# Do not turn a constrained movement into an ordinary reroute.
		_abort_work("exploration path interrupted")
		_path_allowed_tile = Callable()
		if is_instance_valid(navigation_client) and navigation_client.has_method("report_interrupted_exploration"):
			navigation_client.call("report_interrupted_exploration", self)
		return
	if navigation_client != null and not _step_is_traversable(here, waypoint):
		# The world changed after A* planned this edge (building, dynamic block or
		# missing data). Re-plan from the current tile; on failure stop safely.
		# Never let the ordinary (unrestricted) re-planner bypass the safety
		# filter. Release the job and let food dispatch plan a fresh safe route.
		if work_kind == WORK_RESCUE:
			_abort_work("unsafe berry route")
			return
		if _projected_walk != null:
			var projected: Dictionary = _projected_walk.call("replan", here, waypoint, path_goal_tile, path_budget)
			# Leave the old edge and destination pending when data is not
			# available. The same motion tick checks that edge again once ready.
			if str(projected.get("status", "")) != "data_unavailable":
				_apply_replan(projected)
			return # Validate the newly selected edge on the next simulation step.
		if not _replan_path():
			return

	var to_target: Vector2 = move_target - global_position
	var dist: float = to_target.length()
	var step: float = minf(move_speed * delta, dist)
	if dist > 0.0001:
		global_position += to_target.normalized() * step
	if dist <= step + 0.0001:
		path_index += 1
		if path_index >= path_tiles.size():
			_finish_path()
		else:
			move_target = ExplorationScript.tile_center_world(path_tiles[path_index])


## Re-validates the edge that is about to be walked. A diagonal edge needs both
## orthogonal neighbours beside it to stay passable, mirroring A*'s no-corner-cut
## rule; otherwise a late building or dynamic block could be cut through even
## though the planned path was legal. Orthogonal edges keep the same two lookups
## as before.
func _step_is_traversable(here: Vector2i, waypoint: Vector2i) -> bool:
	if not _tile_allows_step(here) or not _tile_allows_step(waypoint):
		return false
	if here.x == waypoint.x or here.y == waypoint.y:
		return true
	return _tile_allows_step(Vector2i(waypoint.x, here.y)) \
		and _tile_allows_step(Vector2i(here.x, waypoint.y))


## `available` is checked separately from `walkable`: unknown dynamic data must
## not be silently treated as passable.
func _tile_allows_step(tile: Vector2i) -> bool:
	if work_kind == WORK_RESCUE:
		if navigation_client == null:
			return false
		var safe: bool
		if work_source == "manual":
			safe = bool(navigation_client.call("safe_forage_cell", tile, world_tile(), true))
		else:
			safe = bool(navigation_client.call("safe_forage_cell", tile, world_tile()))
		if not safe:
			return false
	if navigation_client == null:
		return true
	if navigation_client.has_method("tile_walkability"):
		var result: Dictionary = navigation_client.call("tile_walkability", tile)
		return bool(result.get("available", false)) and bool(result.get("walkable", false))
	return bool(navigation_client.call("is_tile_walkable", tile))


func _finish_path() -> void:
	global_position = path_goal_world
	has_move_target = false
	_clear_path()


func _explore_step_visible(here: Vector2i, next_tile: Vector2i) -> bool:
	if not bool(_path_allowed_tile.call(here)) or not bool(_path_allowed_tile.call(next_tile)):
		return false
	if here.x != next_tile.x and here.y != next_tile.y:
		return bool(_path_allowed_tile.call(Vector2i(here.x, next_tile.y))) \
			and bool(_path_allowed_tile.call(Vector2i(next_tile.x, here.y)))
	return true


func _replan_path() -> bool:
	if navigation_client == null or not navigation_client.has_method("find_path"):
		_abort_failed_replan("navigation service unavailable")
		return false
	return _apply_replan(navigation_client.call("find_path", world_tile(), path_goal_tile, path_budget))


func _apply_replan(result: Dictionary) -> bool:
	if not bool(result.get("ok", false)):
		_abort_failed_replan("%s: %s" % [str(result.get("status", "unknown")), str(result.get("reason", ""))])
		return false
	var replanned: Array = result.get("path", [])
	if replanned.is_empty():
		_abort_failed_replan("replan returned an empty path")
		return false
	path_tiles.clear()
	for tile in replanned:
		if tile is Vector2i:
			path_tiles.append(tile as Vector2i)
	path_index = 0
	path_replans += 1
	path_failure = ""
	path_active = true
	has_move_target = true
	if path_tiles.size() > 1:
		path_index = 1
		move_target = ExplorationScript.tile_center_world(path_tiles[1])
	else:
		move_target = path_goal_world
	return true


## Only a personal walk has no work order whose existing abort message can help.
func _abort_failed_replan(reason: String) -> void:
	var ordinary_walk := path_active and not has_work_target and work_source == "manual"
	_abort_work(reason)
	if ordinary_walk and is_instance_valid(navigation_client) and navigation_client.has_method("report_interrupted_selected_walk"):
		navigation_client.call("report_interrupted_selected_walk", self)


func world_tile() -> Vector2i:
	return Vector2i(int(floor(global_position.x / float(TILE_SIZE))), int(floor(global_position.y / float(TILE_SIZE))))
