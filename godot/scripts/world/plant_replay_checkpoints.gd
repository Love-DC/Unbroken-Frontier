extends RefCounted

## Disposable, slot-local snapshots of recent 3x3 replay windows. A cache miss
## always leaves the complete event history available for an earlier reader.
const LIMIT := 4
const MAX_RAW_BYTES := 150000
const MAX_ENCODED_CHARS := 200000
var _views := {}
var _saved := {}


func register_view(key: String, view: Object, target: float) -> void:
	var encoded: Variant = _saved.get(key)
	if encoded is String:
		var state: Variant = _decode(encoded)
		if state != null:
			view.restore_checkpoint(state, target)
	_views.erase(key)
	_views[key] = weakref(view)
	while _views.size() > LIMIT:
		_views.erase(_views.keys()[0])


func collect(manifest: Dictionary) -> Dictionary:
	var result := {}
	for key in _views:
		var view: Object = _views[key].get_ref()
		if view == null:
			continue
		var state: Array = view.export_checkpoint(manifest)
		if state.is_empty():
			continue
		var raw := var_to_bytes(state)
		if raw.size() <= MAX_RAW_BYTES:
			var packed := raw.compress(FileAccess.COMPRESSION_DEFLATE)
			result[key] = digest(packed) + Marshalls.raw_to_base64(packed)
	# A save immediately after loading may have no active readers. The view
	# checks all archived counts and origins again before using any snapshot.
	for key in _saved:
		if result.size() >= LIMIT:
			break
		if not result.has(key):
			result[key] = _saved[key]
	return result


func commit(records: Dictionary) -> void:
	_saved = records


func reset(records: Variant) -> void:
	_views.clear()
	_saved = {}
	if records is Dictionary and records.size() <= LIMIT:
		for key in records:
			if key is String and records[key] is String and records[key].length() <= MAX_ENCODED_CHARS:
				_saved[key] = records[key]


static func _decode(encoded: String) -> Variant:
	if encoded.length() <= 64 or encoded.length() > MAX_ENCODED_CHARS:
		return null
	var packed := Marshalls.base64_to_raw(encoded.substr(64))
	if packed.is_empty() or digest(packed) != encoded.left(64):
		return null
	var raw := packed.decompress_dynamic(MAX_RAW_BYTES, FileAccess.COMPRESSION_DEFLATE)
	return bytes_to_var(raw) if not raw.is_empty() else null


static func digest(raw: PackedByteArray) -> String:
	var hash_ctx := HashingContext.new()
	hash_ctx.start(HashingContext.HASH_SHA256)
	hash_ctx.update(raw)
	return hash_ctx.finish().hex_encode()
