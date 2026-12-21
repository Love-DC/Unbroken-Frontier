extends RefCounted

## Short-lived view for a single read-only planning pass or report. Never retain
## it across assignments, inventory changes, a frame boundary or a save.
var _colony: Object
var _orders: Array
var _excluding: String
var _claims: Dictionary = {}
var _automatic_seeds: Dictionary = {}
var _contents: Dictionary = {}
var _sources: Dictionary = {}
var _stored: Dictionary = {}
var _available: Dictionary = {}
var _indexed := false


func _init(colony: Object, orders: Array, excluding: String = "") -> void:
	_colony = colony
	_orders = orders
	_excluding = excluding


func _read(storage: String) -> Dictionary:
	if not _contents.has(storage):
		_contents[storage] = _colony.storage_of(storage)
	return _contents[storage]


func stored(storage: String, item: String) -> int:
	return int(_read(storage).get(item, 0))


func free_units(storage: String, item: String) -> int:
	# Fold only active fetch legs. Ground claims have no warehouse identity.
	if not _orders.is_empty():
		for orders: Dictionary in _orders:
			for actor: String in orders:
				if actor == _excluding:
					continue
				var trip: Dictionary = orders[actor]
				if trip.has("seed_storage"):
					var seed: String = trip.seed_storage
					_automatic_seeds[seed] = int(_automatic_seeds.get(seed, 0)) + 1
				var count := int(trip.get("reserved", 0))
				var source := str(trip.get("storage", ""))
				if count <= 0 or source.is_empty():
					continue
				if not _claims.has(source):
					_claims[source] = {}
				var held: Dictionary = _claims[source]
				held[trip.item] = int(held.get(trip.item, 0)) + count
		_orders = []
	return maxi(0, stored(storage, item) - int(_claims.get(storage, {}).get(item, 0)))


## Automatic sowing yields to a named cook even after departure. Only
## competing automatic sowers count those trips. Arrival rechecks stock.
func seed_available(storage: String, item: String) -> bool:
	var free := free_units(storage, item)
	return free > int(_automatic_seeds.get(storage, 0))


func _index() -> void:
	if _indexed:
		return
	_indexed = true
	# ColonyState returns stable sorted IDs. Physical totals include all
	# inventory, but an unfinished building cannot offer a fetch.
	for storage: String in _colony.storage_ids():
		var ready: bool = _colony.is_complete(storage)
		var items := _read(storage)
		for item: String in items:
			var count := int(items[item])
			_stored[item] = int(_stored.get(item, 0)) + count
			if not ready or count <= 0:
				continue
			if not _sources.has(item):
				_sources[item] = []
			_sources[item].append(storage)
			_available[item] = int(_available.get(item, 0)) + free_units(storage, item)


func sources(item: String) -> Array:
	_index()
	return _sources.get(item, [])


func total(item: String) -> int:
	_index()
	return int(_stored.get(item, 0))


func available(item: String) -> int:
	_index()
	return int(_available.get(item, 0))
