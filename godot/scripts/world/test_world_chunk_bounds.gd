extends SceneTree

## Real Walkability and NavigationService with deterministic generated terrain,
## no active streamer, no save and no menu. The barrier is a dynamic test input.
const Bounds := preload("res://scripts/world/world_chunk_bounds.gd")
const Walk := preload("res://scripts/world/walkability.gd")
const Nav := preload("res://scripts/world/navigation_service.gd")
const Coords := preload("res://scripts/world/chunk_coords.gd")
var checks := 0
var failures := 0


class ReadProbe extends RefCounted:
	var calls: int = 0

	func terrain_id_at(_tile: Vector2i) -> int:
		calls += 1
		return -1


func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _initialize() -> void:
	var low := Vector2i(-1, -1)
	var high := Vector2i.ZERO
	var rect := Bounds.finite(low, high)
	var box: Bounds.Finite = rect.bounds
	expect(rect.ok and box.contains_chunk(low) and not box.contains_chunk(high), "half-open chunk corners")
	expect(box.contains_tile(Vector2i(-32, -32)) and box.contains_tile(Vector2i(-1, -1)), "both negative edge tiles are valid")
	expect(not box.contains_tile(Vector2i(-33, -32)) and not box.contains_tile(Vector2i(-1, 0))
		and not box.contains_tile(Vector2i(0, -1)) and not box.contains_tile(Vector2i(-32, -33)), "outside all four faces rejected")
	expect(Coords.world_to_chunk(Vector2i(-1, -1)) == low and Coords.world_to_chunk(Vector2i(-33, -32)) == Vector2i(-2, -1), "negative chunk floor matches generator")
	expect(not Bounds.finite(low, Vector2i(-1, 0)).ok and not Bounds.finite(high, low).ok, "degenerate and inverted refused")
	expect(not Bounds.finite(Vector2i(-67108864, 0), Vector2i(1, 1)).ok
		and not Bounds.finite(Vector2i(0, 0), Vector2i(67108864, 1)).ok, "reject extents at int32 neighbour wrap")
	var extreme: Bounds.Finite = Bounds.finite(Vector2i(-67108863, -67108863), Vector2i(67108863, 67108863)).bounds
	expect(extreme.contains_tile(Vector2i(-2147483616, 2147483615))
		and not extreme.contains_tile(Vector2i(-2147483617, 2147483615)), "safe extreme arithmetic without overflow")

	var walk := Walk.new()
	walk.configure(null, null, null)
	var nav := Nav.new()
	nav.configure(walk)
	var start := Vector2i(-17, -1)
	var goal := Vector2i(-15, -1)
	var outside := Vector2i(-17, 0)
	expect(nav.find_path(start, outside).status == Nav.STATUS_OK, "default infinite world path crosses the proposed boundary")
	var generation := walk.generation
	walk.set_world_bounds(box)
	expect(walk.generation == generation + 1, "binding finite policy invalidates navigation cache")
	walk.set_world_bounds(box)
	expect(walk.generation == generation + 1, "rebinding same policy is a no-op")
	var path := nav.find_path(start, goal)
	expect(path.status == Nav.STATUS_OK and is_equal_approx(path.cost, 2.0), "A* follows the inner negative-coordinate edge")
	var contained: bool = not path.path.is_empty()
	for tile in path.path:
		contained = contained and box.contains_tile(tile)
	expect(contained, "every edge route tile stays inside")
	var blocked := nav.find_path(start, outside)
	expect(blocked.status == Nav.STATUS_TARGET_BLOCKED and blocked.reason == Walk.REASON_WORLD_BOUNDARY, "outside goal is known blocked, not unavailable")
	var invalid_start := nav.find_path(outside, goal)
	expect(invalid_start.status == Nav.STATUS_INVALID_START and invalid_start.reason == Walk.REASON_WORLD_BOUNDARY, "outside origin is invalid, not unavailable")

	for y in range(-32, 0):
		walk.set_dynamic_blocked(Vector2i(-16, y), true)
	var sealed := nav.find_path(start, goal)
	expect(sealed.status == Nav.STATUS_NO_PATH, "A* cannot detour outside finite world around a full-span barrier")
	expect(not walk.query_is_open(), "A* closes the query after reaching a sealed edge")
	walk.set_world_bounds(null)
	var detour := nav.find_path(start, goal)
	var used_outside := false
	for tile in detour.path:
		used_outside = used_outside or not box.contains_tile(tile)
	expect(detour.status == Nav.STATUS_OK and used_outside, "same real generated terrain can route around barrier with infinite policy")
	print("Bounds A*: edge cost=", path.cost, " sealed=", sealed.status, " infinite detour cost=", detour.cost)
	walk.set_world_bounds(box)
	var missing := ReadProbe.new()
	walk.set_terrain_provider(missing)
	expect(nav.find_path(start, outside).status == Nav.STATUS_TARGET_BLOCKED and missing.calls == 0, "outside goal touches no terrain provider")
	expect(nav.find_path(start, goal).status == Nav.STATUS_DATA_UNAVAILABLE and missing.calls == 1, "real missing interior data remains distinct")
	print("World bounds: %d/%d" % [checks - failures, checks])
	quit(0 if failures == 0 else 1)
