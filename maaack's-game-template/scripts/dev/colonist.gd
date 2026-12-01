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

## One full mining cycle in seconds (product default 1.0, overridable per colonist
## and with --uf-mvp-work-time= for automated runs).
@export var move_speed: float = 96.0
@export var work_period: float = 1.0
## Stable identity used by work settings. Scene authors should set this; the
## node name is a deterministic fallback for older scenes. It never depends on
## the colonist's index inside the scene's children.
@export var colonist_id: String = ""

var display_name: String = "Colonist"
var move_target: Vector2 = Vector2.ZERO
var has_move_target: bool = false
var selected: bool = false

## Mining command state (transient, deliberately not persisted).
var has_work_target: bool = false
var work_tile: Vector2i = Vector2i.ZERO
var work_progress: float = 0.0

## MVP-02C-A: what the current work target means. "" = no work, "mine" = the
## MVP-02B ore cycle, "research" = a bench cycle. The controller routes the
## completed cycle by this value, so one colonist still has exactly one target.
const WORK_NONE: String = ""
const WORK_MINE: String = "mine"
const WORK_RESEARCH: String = "research"
var work_kind: String = WORK_NONE
var work_building_id: String = ""
var work_tech: String = ""
## MVP-03: true only while the current mine cycle came from the autonomous
## work loop. Manual commands clear it, so the controller can release its claim
## without mistaking a player order for an auto order.
var auto_mining: bool = false
## Where the colonist must be standing for `work_kind == WORK_RESEARCH` to keep
## accumulating. Walking away pauses (progress is kept, not reset), which is the
## "leave the bench and the research pauses" rule from the spec.
var work_anchor: Vector2 = Vector2.ZERO
const RESEARCH_STATION_RADIUS: float = 24.0

signal work_cycle_finished(colonist: Node, tile: Vector2i)

var _marker: Polygon2D = null
var _ring: Line2D = null


func _ready() -> void:
	if colonist_id.is_empty():
		colonist_id = name
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--uf-mvp-speed="):
			move_speed = float(arg.substr(15))
		elif arg.begins_with("--uf-mvp-work-time="):
			work_period = maxf(0.05, float(arg.trim_prefix("--uf-mvp-work-time=")))
	_build_marker()
	update_marker()


func _build_marker() -> void:
	_marker = Polygon2D.new()
	var pts := PackedVector2Array()
	for i in 8:
		var a: float = TAU * float(i) / 8.0
		pts.append(Vector2(cos(a), sin(a)) * 11.0)
	_marker.polygon = pts
	_marker.color = Color(0.95, 0.55, 0.20, 1.0)
	add_child(_marker)

	_ring = Line2D.new()
	_ring.width = 2.0
	var ring_pts := PackedVector2Array()
	for i in 16:
		var a: float = TAU * float(i) / 16.0
		ring_pts.append(Vector2(cos(a), sin(a)) * 15.0)
	ring_pts.append(ring_pts[0])
	_ring.points = ring_pts
	_ring.visible = false
	add_child(_ring)


func update_marker() -> void:
	if _ring != null:
		_ring.visible = selected
		_ring.default_color = Color(1.0, 1.0, 1.0, 1.0) if selected else Color(0, 0, 0, 0)
	if _marker != null:
		_marker.color = Color(1.0, 0.85, 0.35) if selected else Color(0.95, 0.55, 0.20)


func set_selected(value: bool) -> void:
	selected = value
	update_marker()


func command_move(world_pos: Vector2) -> void:
	cancel_work()
	move_target = world_pos
	has_move_target = true


## Move to the adjacent approach cell and start mining `tile` on arrival.
## Approaching (not entering) the ore tile is decided by the controller, which
## owns the eight-neighbour choice.
func command_mine(tile: Vector2i, approach_pos: Vector2) -> void:
	work_tile = tile
	work_kind = WORK_MINE
	work_building_id = ""
	work_tech = ""
	work_anchor = approach_pos
	auto_mining = false
	has_work_target = true
	work_progress = 0.0
	move_target = approach_pos
	has_move_target = true


## Autonomous variant of command_mine(). It reuses the exact same movement and
## cycle machinery; the only difference is the origin flag the controller uses
## for claim bookkeeping.
func command_auto_mine(tile: Vector2i, approach_pos: Vector2) -> void:
	command_mine(tile, approach_pos)
	auto_mining = true


## Move to a research bench's interaction cell and accumulate research there.
## The bench id and tech travel with the command so a completed cycle can be
## re-validated against the current registry before it credits anything.
func command_research(bench_tile: Vector2i, approach_pos: Vector2, building_id: String, tech_id: String) -> void:
	work_tile = bench_tile
	work_kind = WORK_RESEARCH
	work_building_id = building_id
	work_tech = tech_id
	work_anchor = approach_pos
	auto_mining = false
	has_work_target = true
	work_progress = 0.0
	move_target = approach_pos
	has_move_target = true


## Drop the current command. An unfinished cycle never takes ore and never
## credits research; this is why nothing is applied here.
func cancel_work() -> void:
	has_work_target = false
	auto_mining = false
	work_progress = 0.0
	work_kind = WORK_NONE
	work_building_id = ""
	work_tech = ""
	work_anchor = Vector2.ZERO


func stop() -> void:
	has_move_target = false
	cancel_work()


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


func _process(delta: float) -> void:
	if has_move_target:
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
		if work_kind == WORK_RESEARCH and global_position.distance_to(work_anchor) > RESEARCH_STATION_RADIUS:
			return
		work_progress += delta
		while work_progress >= work_period:
			work_progress -= work_period
			work_cycle_finished.emit(self, work_tile)
			if not has_work_target:
				break


func world_tile() -> Vector2i:
	return Vector2i(int(floor(global_position.x / float(TILE_SIZE))), int(floor(global_position.y / float(TILE_SIZE))))


func stable_id() -> String:
	return colonist_id
