extends RefCounted

## One synchronous dispatch pass. Cargo, sites and physical bills do not
## change during ranking. Only accepted jobs reduce uncovered quantities.
var _colony: Object
var _sites: Array = []
var _listed := false
var _bills := {}
var _incoming := {}
var _committed := {}
var _cargo := {}
var _carriers := {}
var _indexed := false


func _init(colony: Object, assignments: Dictionary, manual: Dictionary, exclude: String = "",
		hand_delivery: bool = false) -> void:
	_colony = colony
	for actor: String in assignments:
		var trip: Dictionary = assignments[actor]
		# A player carrying the goods can supersede an uncollected automatic
		# pickup. Its worker checks the remaining demand again before taking stock.
		if hand_delivery and int(trip.get("reserved", 0)) > 0 and not trip.has("fixed_blueprint_logs"):
			continue
		if actor != exclude and trip.has("delivery"):
			_committed[actor] = true
			include_delivery(trip.delivery)
	for actor: String in manual:
		if actor != exclude:
			_committed[actor] = true
			include_delivery(manual[actor])


func include_delivery(order: Dictionary) -> void:
	var site: String = order.building_id
	if not _incoming.has(site):
		_incoming[site] = {}
	var quantities: Dictionary = _incoming[site]
	quantities[order.item] = int(quantities.get(order.item, 0)) + int(order.count)


func sites() -> Array:
	if not _listed:
		_listed = true
		for site: String in _colony.building_ids():
			if not _colony.is_complete(site):
				_sites.append(site)
	return _sites


## Builders must see the physical bill, even while the last unit is en route.
func missing(site: String) -> Dictionary:
	if not _bills.has(site):
		_bills[site] = _colony.missing_materials(site)
	return _bills[site]


func uncovered(site: String, item: String) -> int:
	var due := int(missing(site).get(item, 0))
	return maxi(0, due - int(_incoming.get(site, {}).get(item, 0)))


func delivering(actor: String) -> bool:
	return _committed.has(actor)


func cargo(actor: String) -> Dictionary:
	if not _cargo.has(actor):
		_cargo[actor] = _colony.cargo_of(actor)
	return _cargo[actor]


## Preserve resident order for path ties. The actor list is fixed for this pass.
func carriers(ids: Array, item: String) -> Array:
	if not _indexed:
		_indexed = true
		for actor: String in ids:
			var held := cargo(actor)
			if held.is_empty():
				continue
			var material: String = held.item_type_id
			if not _carriers.has(material):
				_carriers[material] = []
			_carriers[material].append(actor)
	return _carriers.get(item, [])
