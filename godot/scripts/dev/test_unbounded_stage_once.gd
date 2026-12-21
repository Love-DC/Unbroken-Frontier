extends SceneTree
## In-memory call-boundary regression. No scene, profile or WorldSave write.
const Controller = preload("res://scripts/dev/colony_exploration.gd")

class DirtyChunk:
	extends RefCounted
	var key: String
	func _init(chunk_key: String) -> void:
		key = chunk_key

class StreamerStub:
	extends RefCounted
	var rows: Array = []
	var legacy_stage_calls := 0
	func collect_modified_chunks() -> Array:
		return rows.duplicate()
	func stage_modified_chunks() -> Dictionary:
		legacy_stage_calls += 1
		return {}

class SessionStub:
	extends RefCounted
	var finite: Object = null
	var reject_one := false
	var stages := 0
	var writes := 0
	var accepted: Dictionary = {}
	var written: Array = []
	func world_extent_policy() -> Object:
		return finite
	func set_actor_locations(_locations: Dictionary) -> void:
		pass
	func stage_chunks(rows: Array) -> int:
		stages += 1
		var count := 0
		for row: Object in rows:
			if reject_one and row.key == "2,0":
				continue
			accepted[row.key] = row
			count += 1
		return count
	func save_world(_cam: Vector2i, _t: float, _ecs: Dictionary, rows: Array,
			_fog: Dictionary, _colony: Object, _work: Object) -> bool:
		writes += 1
		written = rows.duplicate()
		return true
	func last_save_error() -> String:
		return ""

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--uf-unbounded-stage-once"]):
		quit(2)
		return
	var node := Controller.new()
	var streamer := StreamerStub.new()
	var session := SessionStub.new()
	node.set("_streamer", streamer)
	node.set("_session", session)
	node.set("_session_slot", "uf_stage_once_in_memory")
	var first := DirtyChunk.new("1,0")
	var second := DirtyChunk.new("2,0")
	streamer.rows = [first, second]
	session.reject_one = true
	var failure: Dictionary = node.call("player_save", false)
	var refused := not bool(failure.ok) and failure.player_reason == "chunk_stage_failed" \
			and not str(failure.error).is_empty() and session.stages == 1 and session.writes == 0 \
			and streamer.rows == [first, second] and is_same(session.accepted.get("1,0"), first)
	session.reject_one = false
	var accepted: Dictionary = node.call("player_save", false)
	var retry := bool(accepted.ok) and session.stages == 2 and session.writes == 1 \
			and session.written.is_empty() and is_same(session.accepted.get("1,0"), first) \
			and is_same(session.accepted.get("2,0"), second)
	# Processing two objects with one key could otherwise make counters agree
	# while silently replacing unrelated data.
	streamer.rows = [first, DirtyChunk.new("1,0")]
	var twin: Dictionary = node.call("player_save", false)
	streamer.rows = [DirtyChunk.new("")]
	var missing: Dictionary = node.call("player_save", false)
	var invalid := not bool(twin.ok) and not bool(missing.ok) and session.stages == 2 and session.writes == 1
	streamer.rows = []
	var no_dirty: Dictionary = node.call("player_save", false)
	var empty := bool(no_dirty.ok) and session.stages == 2 and session.writes == 2
	session.finite = RefCounted.new()
	streamer.rows = [first, second]
	var finite_save: Dictionary = node.call("player_save", false)
	var finite := bool(finite_save.ok) and session.stages == 2 and session.writes == 3 \
			and session.written == [first, second]
	var legacy := streamer.legacy_stage_calls == 0
	print("UF_STAGE_ONCE refusal=%d retry=%d invalid=%d empty=%d finite=%d no_legacy=%d" % [
		int(refused), int(retry), int(invalid), int(empty), int(finite), int(legacy)])
	node.free()
	quit(0 if refused and retry and invalid and empty and finite and legacy else 1)
