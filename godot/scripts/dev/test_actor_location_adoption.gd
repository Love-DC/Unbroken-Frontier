extends SceneTree

const Adoption = preload("res://scripts/world/actor_location_adoption.gd")
const Coords = preload("res://scripts/world/chunk_coords.gd")
const HOME_A := Vector2i(0, 1)
const HOME_B := Vector2i(3, 1)
const FRONT_A := Vector2i(96, -65)
const FRONT_B := Vector2i(-65, 64)
const DEFAULTS := {"A": HOME_A, "B": HOME_B}
var active: Dictionary = {}
var blocked: Dictionary = {}
var checks := 0
var failures := 0
var walked_unloaded := false
var finite := false

func _initialize() -> void:
	run.call_deferred()

func ck(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", label)

func allowed(tile: Vector2i) -> bool:
	return not finite or absi(tile.x) <= 32 and absi(tile.y) <= 32

func is_active(chunk: Vector2i) -> bool:
	return active.get(chunk, false)

func walkable(tile: Vector2i) -> bool:
	if not is_active(Coords.world_to_chunk(tile)):
		walked_unloaded = true
	return not blocked.get(tile, false)

func poll(p: RefCounted, slot: String = "A-slot", epoch: int = 7, fallback: bool = false) -> Dictionary:
	return p.poll(slot, epoch, is_active, walkable, fallback)

func run() -> void:
	var p := Adoption.new()
	var encoded := Adoption.encode("A-slot", {"A": FRONT_A, "B": FRONT_B})
	var json: Variant = JSON.parse_string(JSON.stringify(encoded))
	var a_chunk: Vector2i = Coords.world_to_chunk(FRONT_A)
	var b_chunk: Vector2i = Coords.world_to_chunk(FRONT_B)
	p.begin("A-slot", 7, null, DEFAULTS, allowed)
	ck(poll(p).status == "legacy" and p.requested_chunks().is_empty(), "old saves retain untreated template placement")
	p.begin("B-slot", 7, json, DEFAULTS, allowed)
	ck(poll(p, "B-slot").status == "ignored" and p.requested_chunks().is_empty(), "copied section from another slot is ignored")
	p.begin("A-slot", 7, {"version": 8, "slot": "A-slot", "tiles": {}}, DEFAULTS, allowed)
	ck(poll(p).status == "ignored", "unknown section version untouched")
	p.begin("A-slot", 7, json, DEFAULTS, allowed)
	ck(poll(p, "A-slot", 6).status == "stale", "same-slot old generation cannot apply")
	ck(poll(p, "B-slot", 7).status == "stale", "stale caller cannot apply this adoption")
	ck(a_chunk in p.requested_chunks() and b_chunk in p.requested_chunks(), "pins cover both actual destination chunks, including negative floor coordinates")
	ck(poll(p).status == "waiting" and not walked_unloaded, "no walkability probe or landing before either chunk resident")
	active[a_chunk] = true
	ck(poll(p).status == "waiting", "a partial target set never applies")
	ck(a_chunk in p.requested_chunks(), "already inspected target remains pinned while waiting")
	active.erase(a_chunk)
	active[b_chunk] = true
	ck(poll(p).status == "waiting", "earlier inspected target must still be ready")
	active[a_chunk] = true
	var ready := poll(p)
	ck(ready.status == "ready" and ready.get("tiles") == {"A": FRONT_A, "B": FRONT_B}, "JSON round trip restores both exact cell centers")
	active.erase(a_chunk)
	ck(poll(p).status == "waiting", "ready result revalidation catches a lost chunk")
	active[a_chunk] = true
	ck(poll(p).status == "ready", "ready again only after chunk resumes")
	ck(not p.acknowledge("B-slot", 7) and p.acknowledge("A-slot", 7), "only active transaction consumes placement")
	ck(poll(p).status == "applied" and p.requested_chunks().is_empty(), "application is one-shot; controller takes ownership of standing pins")
	blocked[FRONT_A] = true
	p.begin("A-slot", 7, json, DEFAULTS, allowed)
	ck(poll(p).status == "waiting" and Vector2i.ZERO in p.requested_chunks(), "blocked saved target requests safe home chunk")
	active[Vector2i.ZERO] = true
	ready = poll(p)
	ck(ready.status == "ready" and ready.tiles == {"A": HOME_A, "B": FRONT_B}, "blocked actor falls back independently")
	ck(not walked_unloaded, "never called walkability on a cold chunk")
	blocked[HOME_A] = true
	p.begin("A-slot", 7, json, DEFAULTS, allowed)
	ready = poll(p)
	ck(ready.status == "ready" and ready.tiles["A"] == HOME_A + Vector2i.DOWN, "blocked template tile searches bounded home alternatives")
	blocked.clear()
	p.begin("A-slot", 7, Adoption.encode("A-slot", {"A": FRONT_A, "B": FRONT_A}), DEFAULTS, allowed)
	ready = poll(p)
	ck(ready.status == "ready" and ready.tiles == {"A": FRONT_A, "B": FRONT_A}, "legitimately co-located colonists stay together")
	p.begin("A-slot", 7, {"version": 1, "slot":"A-slot", "tiles":{"A":[15.25, 3], "B":[2147483648,0], "other":[96,-65]}}, DEFAULTS, allowed)
	ready = poll(p)
	ck(ready.status == "ready" and ready.tiles == DEFAULTS, "bad coordinates and stranger ID cannot move the roster")
	finite = true
	p.begin("A-slot", 7, json, DEFAULTS, allowed)
	ck(not (a_chunk in p.requested_chunks()) and not (b_chunk in p.requested_chunks()), "out-of-world target never requests a stream")
	ck(poll(p).get("tiles") == DEFAULTS, "out-of-world targets use safe bounded defaults")
	finite = false
	active.erase(a_chunk)
	active.erase(b_chunk)
	p.begin("A-slot", 7, json, DEFAULTS, allowed)
	ck(poll(p, "A-slot", 7, true).get("tiles") == DEFAULTS, "on planner timeout all cold preferences fall back to active home")
	for offset: Vector2i in Adoption.ADJACENT:
		active[Coords.world_to_chunk(HOME_A + offset)] = true
		blocked[HOME_A + offset] = true
	blocked[FRONT_A] = true
	active[a_chunk] = true
	p.begin("A-slot", 7, json, DEFAULTS, allowed)
	var failed := poll(p, "A-slot", 7, true)
	ck(failed.status == "failed" and not failed.has("tiles"), "all landing cells blocked never returns partial or unsafe placement")
	print("ACTOR-LOCATION-ADOPTION %d/%d" % [checks - failures, checks])
	quit(1 if failures else 0)
