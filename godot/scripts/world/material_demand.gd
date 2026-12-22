extends RefCounted

## Read-only for one synchronous production candidate or report pass.
var _colony: Object
var _assignments: Dictionary
var _manual: Dictionary
var _cargo := {}
var _carriers := {}
var _indexed := false


func _init(colony: Object, assignments: Dictionary, manual: Dictionary) -> void:
	_colony = colony
	_assignments = assignments
	_manual = manual


func delivering(actor: String) -> bool:
	return _manual.has(actor) or (_assignments.has(actor) and _assignments[actor].has("delivery"))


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
