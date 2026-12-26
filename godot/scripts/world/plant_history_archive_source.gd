class_name PlantHistoryArchiveSource
extends RefCounted

## Slot-scoped, page-backed history source. Views keep integer cursors; this
## object owns a bounded shared LRU of decoded pages for every chunk in a slot.
const MAX_CACHED_PAGES: int = 8
const TIME_EPSILON: float = 0.0001

var _slot_dir: String = ""
var _manifest: Dictionary = {"version": 3, "chunks": {}}
var _page_starts_by_chunk: Dictionary = {}
# Rebuilt atomically with the page index. Keep simulation times in doubles.
var _latest_applied: Dictionary = {}
var _latest_pending: Dictionary = {}
var _page_cache: Dictionary = {}
var _cache_order: Array[String] = []
var _generation: int = 0


func _init(slot_dir: String = "") -> void:
	_slot_dir = slot_dir


func configure(slot_dir: String, manifest: Dictionary) -> bool:
	_slot_dir = slot_dir
	return replace_manifest(manifest)


## Replacing a manifest is an in-place slot operation. Existing views detect
## the generation change and resume strictly after their last consumed event.
func replace_manifest(manifest: Dictionary) -> bool:
	var version_v: Variant = manifest.get("version", null)
	var chunks_v: Variant = manifest.get("chunks", null)
	if not (version_v is int or version_v is float) or int(version_v) != 3 \
			or not (chunks_v is Dictionary):
		return false
	var applied := {}
	var pending := {}
	var starts_by_chunk: Dictionary = {}
	for key_v in (chunks_v as Dictionary).keys():
		if not (key_v is String) or str(key_v) == "":
			return false
		var entry_v: Variant = (chunks_v as Dictionary).get(key_v, null)
		if not (entry_v is Dictionary):
			return false
		var pages_v: Variant = (entry_v as Dictionary).get("pages", null)
		var count_v: Variant = (entry_v as Dictionary).get("count", null)
		if not (pages_v is Array) or not (count_v is int or count_v is float):
			return false
		var starts: Array = []
		var offset: int = 0
		var latest_applied := -1.0
		var latest_pending := -1.0
		for page_v in pages_v as Array:
			if not (page_v is Dictionary):
				return false
			var descriptor: Dictionary = page_v as Dictionary
			var page_count_v: Variant = descriptor.get("count", null)
			if not (page_count_v is int or page_count_v is float):
				return false
			var page_count: int = int(page_count_v)
			if page_count <= 0 or page_count > 8192:
				return false
			latest_applied = maxf(latest_applied, float(descriptor.get("max_applied_time", -1.0)))
			latest_pending = maxf(latest_pending, float(descriptor.get("max_unapplied_time", -1.0)))
			starts.append(offset)
			offset += page_count
		if offset != int(count_v):
			return false
		starts_by_chunk[str(key_v)] = starts
		applied[key_v] = latest_applied
		pending[key_v] = latest_pending
	_latest_applied = applied
	_latest_pending = pending
	_manifest = manifest.duplicate(true)
	_page_starts_by_chunk = starts_by_chunk
	_page_cache.clear()
	_cache_order.clear()
	_generation += 1
	return true


func generation() -> int:
	return _generation


func manifest_snapshot() -> Dictionary:
	return _manifest.duplicate(true)


func event_count(chunk_key: String) -> int:
	var chunks: Dictionary = _manifest.get("chunks", {}) as Dictionary
	var entry_v: Variant = chunks.get(chunk_key, null)
	if not (entry_v is Dictionary):
		return 0
	return maxi(0, int((entry_v as Dictionary).get("count", 0)))


## Returns one archived event by its global chronological index. No page is
## retained by the caller; the decoded Array is shared through this source's LRU.
func event_at(chunk_key: String, event_index: int,
		checkpoint_time: float = -1.0) -> Dictionary:
	if event_index < 0 or event_index >= event_count(chunk_key):
		return {}
	var descriptor_index: int = _page_index_for_event(chunk_key, event_index)
	if descriptor_index < 0:
		return {}
	var descriptor: Dictionary = _page_descriptor(chunk_key, descriptor_index)
	var start: int = int((_page_starts_by_chunk.get(chunk_key, []) as Array)[descriptor_index])
	var events: Array = _load_page(str(descriptor.get("file", "")), int(descriptor.get("count", -1)))
	if events.is_empty():
		return {}
	var local_index: int = event_index - start
	if local_index < 0 or local_index >= events.size():
		return {}
	var event: Dictionary = (events[local_index] as Dictionary).duplicate(false)
	var event_time: float = float(event.get("time", -1.0))
	if checkpoint_time >= 0.0 and event_time <= checkpoint_time + TIME_EPSILON:
		event["projection_applied"] = true
	return event


func lower_bound_time(chunk_key: String, time: float) -> int:
	var count: int = event_count(chunk_key)
	var low: int = 0
	var high: int = count
	while low < high:
		var middle: int = (low + high) / 2
		var event: Dictionary = event_at(chunk_key, middle)
		if event.is_empty():
			return low
		if float(event.get("time", -1.0)) < time - TIME_EPSILON:
			low = middle + 1
		else:
			high = middle
	return low


## First index whose (time, sequence) key is strictly after the supplied key.
## Used when a save moves pending events into the new archive generation.
func upper_bound(chunk_key: String, time: float, sequence: int) -> int:
	var count: int = event_count(chunk_key)
	var low: int = 0
	var high: int = count
	while low < high:
		var middle: int = (low + high) / 2
		var event: Dictionary = event_at(chunk_key, middle)
		if event.is_empty():
			return low
		if _key_before(time, sequence, event):
			high = middle
		else:
			low = middle + 1
	return low


func has_unapplied_events(chunk_key: String, checkpoint_time: float) -> bool:
	var maximum := float(_latest_pending.get(chunk_key, -1.0))
	return maximum >= 0.0 and maximum > checkpoint_time + TIME_EPSILON


func has_applied_event_after(chunk_key: String, time: float,
		checkpoint_time: float) -> bool:
	if float(_latest_applied.get(chunk_key, -1.0)) > time + TIME_EPSILON:
		return true
	# Checkpoint overlays can make old pages applied without mutating the
	# immutable page file. Inspect only the first event after this time instead
	# of keeping an unbounded per-event index in memory.
	if checkpoint_time <= time + TIME_EPSILON:
		return false
	var index: int = lower_bound_time(chunk_key, time + TIME_EPSILON * 2.0)
	if index >= event_count(chunk_key):
		return false
	var next_event: Dictionary = event_at(chunk_key, index)
	return not next_event.is_empty() \
		and float(next_event.get("time", INF)) <= checkpoint_time + TIME_EPSILON

func cached_page_count() -> int:
	return _page_cache.size()


func is_page_cached(file_name: String) -> bool:
	return _page_cache.has(file_name)


func _chunk_descriptor(chunk_key: String) -> Dictionary:
	var chunks: Dictionary = _manifest.get("chunks", {}) as Dictionary
	var entry_v: Variant = chunks.get(chunk_key, null)
	return entry_v as Dictionary if entry_v is Dictionary else {}


func _page_descriptor(chunk_key: String, page_index: int) -> Dictionary:
	var entry: Dictionary = _chunk_descriptor(chunk_key)
	var pages: Array = entry.get("pages", []) as Array
	if page_index < 0 or page_index >= pages.size():
		return {}
	var value: Variant = pages[page_index]
	return value as Dictionary if value is Dictionary else {}


func _page_index_for_event(chunk_key: String, event_index: int) -> int:
	var starts: Array = _page_starts_by_chunk.get(chunk_key, []) as Array
	var low: int = 0
	var high: int = starts.size()
	while low < high:
		var middle: int = (low + high) / 2
		if int(starts[middle]) <= event_index:
			low = middle + 1
		else:
			high = middle
	var result: int = low - 1
	return result if result >= 0 else -1


func _load_page(file_name: String, expected_count: int) -> Array:
	if file_name == "" or expected_count <= 0:
		return []
	if _page_cache.has(file_name):
		_touch_page(file_name)
		return _page_cache[file_name] as Array
	var path: String = "%s/%s" % [_slot_dir.trim_suffix("/"), file_name]
	if not FileAccess.file_exists(path):
		return []
	var file: FileAccess = FileAccess.open_compressed(
		path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if file == null:
		return []
	var raw: Variant = file.get_var(false)
	var read_error: int = file.get_error()
	file.close()
	if read_error != OK or not (raw is Array):
		return []
	var events: Array = raw as Array
	if events.size() != expected_count:
		return []
	var previous: Dictionary = {}
	for event_v in events:
		if not (event_v is Dictionary):
			return []
		var event: Dictionary = event_v as Dictionary
		var time_v: Variant = event.get("time", null)
		var sequence_v: Variant = event.get("sequence", null)
		if not (time_v is int or time_v is float) \
				or not (sequence_v is int or sequence_v is float):
			return []
		var time: float = float(time_v)
		var sequence: int = int(sequence_v)
		if not is_finite(time) or time < 0.0 or sequence <= 0:
			return []
		if not previous.is_empty() and not event_before(previous, event):
			return []
		previous = event
	_page_cache[file_name] = events
	_cache_order.append(file_name)
	while _cache_order.size() > MAX_CACHED_PAGES:
		var evicted: String = _cache_order.pop_front()
		_page_cache.erase(evicted)
	return events


func _touch_page(file_name: String) -> void:
	_cache_order.erase(file_name)
	_cache_order.append(file_name)


# A relative tolerance grows with world age and can reverse distinct slices.
# Keep time tolerances at simulation boundaries, never in the sort order.
static func event_before(a: Dictionary, b: Dictionary) -> bool:
	return _key_before(float(a["time"]), int(a["sequence"]), b)


static func _key_before(time: float, sequence: int, event: Dictionary) -> bool:
	var event_time: float = float(event.get("time", 0.0))
	if time != event_time:
		return time < event_time
	return sequence < int(event.get("sequence", 0))
