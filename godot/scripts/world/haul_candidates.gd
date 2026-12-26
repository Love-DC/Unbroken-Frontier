extends RefCounted

## Scratch state for one dispatch pass. Blueprint, warehouse and stockpile
## candidates share physical exclusions, never a blanket item reservation.
const WorkSettingsScript := preload("res://scripts/world/work_settings.gd")
const ItemTypesScript := preload("res://scripts/world/item_types.gd")
const FoodConfigScript := preload("res://scripts/world/food_config.gd")
const MAX_HAUL_CANDIDATES := 8
const HAUL_SEARCH_CHUNK_RADIUS := 3

var out: Array = []
var reserved_tiles: Dictionary = {}
var reserved_carriers: Dictionary = {}
var player_busy: Dictionary = {}

var is_busy: Callable
var site_sources: Callable
var find_stack: Callable
var accepts_item: Callable
var has_carrier: Callable
var source_filter: Callable

var ids: Array
var colony: Object
var work_settings: Object
var scheduler: Object
var failures: Dictionary
var failure_limit: int


func _init(workers: Array, ledger: Object, settings: Object, claims: Object,
		failed_targets: Dictionary, max_failures: int) -> void:
	ids = workers
	colony = ledger
	work_settings = settings
	scheduler = claims
	failures = failed_targets
	failure_limit = max_failures


func protect_log(tile: Vector2i) -> void:
	var reserved: Array = reserved_tiles.get(ItemTypesScript.ID_WOOD_LOG, [])
	reserved.append(tile)
	reserved_tiles[ItemTypesScript.ID_WOOD_LOG] = reserved


## False stops the whole pass at exactly the old candidate cap boundaries.
func append_sites(sites: Array, rotation: int) -> bool:
	# Rotate before the candidate cap. Preserve that order through the
	# smaller path budget without changing claim keys or measured cost ties.
	for offset in sites.size():
		if out.size() >= MAX_HAUL_CANDIDATES:
			return false
		var site: String = sites[(rotation + offset) % sites.size()]
		if bool(colony.call("blueprint_auto_dispatch_paused", site)):
			continue
		var missing: Dictionary = colony.call("missing_materials", site)
		if missing.is_empty():
			continue
		var interact: Vector2i = colony.call("building_interact_tile", site)
		var item_ids: Array = missing.keys()
		item_ids.sort()
		for item_v in item_ids:
			var item: String = str(item_v)
			if _offer_carried_material(site, item, interact, int(missing[item]), offset):
				continue
			if not _offer_material_sources(site, item, interact, int(missing[item]), offset):
				return false
	return true


func _offer_carried_material(site: String, item: String, interact: Vector2i, need: int, offset: int) -> bool:
	# Cargo held by a worker with hauling off cannot supply this bill.
	var has_hauler := false
	for id_v in ids:
		var carrier: String = str(id_v)
		var cargo: Dictionary = colony.call("cargo_of", carrier)
		if cargo.is_empty() or str(cargo.get("item_type_id", "")) != item:
			continue
		var deliver_key: String = "haul:%s:deliver:%s" % [site, carrier]
		if int(failures.get(deliver_key, 0)) >= failure_limit:
			continue
		var delivery_owner := str(scheduler.call("owner_of", deliver_key))
		if player_busy.has(carrier) and delivery_owner != carrier:
			continue
		if delivery_owner != "":
			# A real in-flight delivery remains first in line.
			has_hauler = true
			reserved_carriers[carrier] = true
			continue
		# Stock can substitute for a backpack which the dispatcher
		# cannot use right now (rest, another order or hunger).
		if bool(is_busy.call(carrier)) or colony.should_seek_food(carrier):
			continue
		if work_settings.is_enabled(carrier, WorkSettingsScript.JOB_HAULING):
			has_hauler = true
		reserved_carriers[carrier] = true
		out.append({
			"key": deliver_key, "probe_key": "haul:%08d" % offset,
			"delivery": {"building_id": site, "item": item,
				"count": mini(need, int(cargo.count))},
			"job": WorkSettingsScript.JOB_HAULING,
			"work_kind": "haul",
			"tile": interact,
			"building": site,
			"item": item,
			"carrier": carrier,
		})
	return has_hauler


func _offer_material_sources(site: String, item: String, interact: Vector2i, need: int, offset: int) -> bool:
	# Ground and stored alternatives share the same site/item claim.
	# Only one worker can set off, even when two crates are accessible.
	var pickup_key: String = "haul:%s:pickup:%s" % [site, item]
	if int(failures.get(pickup_key, 0)) >= failure_limit:
		return true
	var claimed: bool = str(scheduler.call("owner_of", pickup_key)) != ""
	var sources: Array = [] if claimed else site_sources.call(interact, item)
	for source: Dictionary in sources:
		if out.size() >= MAX_HAUL_CANDIDATES:
			break
		out.append({
			"key": pickup_key, "probe_key": "haul:%08d" % offset, "job": WorkSettingsScript.JOB_HAULING,
			"work_kind": "haul_fetch", "building": site, "item": item,
			"storage": source.storage, "tile": source.tile, "destination": interact,
			"count": mini(need, ItemTypesScript.CARRY_CAPACITY),
			"needs_empty_cargo": true,
		})
	var reserved_for_item: Array = reserved_tiles.get(item, []) as Array
	var center: Vector2i = interact
	var stack: Dictionary = find_stack.call(
		item, center, HAUL_SEARCH_CHUNK_RADIUS, reserved_for_item)
	if stack.is_empty():
		return true
	var stack_tile: Vector2i = stack.get("tile", interact) as Vector2i
	if not reserved_tiles.has(item):
		reserved_tiles[item] = []
	reserved_for_item = reserved_tiles[item] as Array
	if not reserved_for_item.has(stack_tile):
		reserved_for_item.append(stack_tile)
	if claimed:
		return true
	if out.size() >= MAX_HAUL_CANDIDATES:
		return false
	out.append({
		"key": pickup_key, "probe_key": "haul:%08d" % offset,
		"job": WorkSettingsScript.JOB_HAULING,
		"work_kind": "pickup",
		"tile": stack.get("tile", interact),
		"building": site,
		"item": item,
		"count": mini(need, ItemTypesScript.CARRY_CAPACITY),
		"blueprint_destination": interact,
		"blueprint_ground_exclusions": reserved_tiles,
		"needs_empty_cargo": true,
	})
	return true


func append_storage() -> bool:
	# MVP-05-A storage deposits. Capacity is checked again at the commit, so a
	# candidate here is only "worth walking to", never a reservation of space.
	if not colony.has_method("storage_ids"):
		return false
	# Storage receives all surplus resources. Only the exact ground stacks and
	# carriers already selected by blueprint work above are protected from a
	# competing deposit candidate; unrelated same-type items stay available.
	for storage_v in colony.call("storage_ids"):
		if out.size() >= MAX_HAUL_CANDIDATES:
			return false
		var storage: String = str(storage_v)
		if not bool(colony.call("is_complete", storage)) \
				or not bool(colony.call("is_storage_building", storage)):
			continue
		var storage_free: int = colony.call("storage_remaining", storage)
		if storage_free <= 0:
			continue
		var interact: Vector2i = colony.call("building_interact_tile", storage)
		for item_v in (colony.call("storage_accepted_items", storage) as Array):
			var item: String = str(item_v)
			if not accepts_item.call(storage, item, storage_free):
				continue
			_offer_storage_deliveries(storage, item, interact)
			_offer_storage_pickup(storage, item, interact)
	return true


func _offer_storage_deliveries(storage: String, item: String, interact: Vector2i) -> void:
	for id_v in ids:
		var carrier: String = str(id_v)
		var cargo: Dictionary = colony.call("cargo_of", carrier)
		if cargo.is_empty() or str(cargo.get("item_type_id", "")) != item:
			continue
		if reserved_carriers.has(carrier):
			continue
		var key: String = "haulstore:%s:deliver:%s" % [storage, carrier]
		if int(failures.get(key, 0)) >= failure_limit:
			continue
		if str(scheduler.call("owner_of", key)) != "":
			continue
		out.append({
			"key": key,
			"job": WorkSettingsScript.JOB_HAULING,
			"work_kind": "haul",
			"tile": interact,
			"building": storage,
			"item": item,
			"carrier": carrier,
		})


func _offer_storage_pickup(storage: String, item: String, interact: Vector2i) -> void:
	var pickup_key: String = "haulstore:%s:pickup:%s" % [storage, item]
	if int(failures.get(pickup_key, 0)) >= failure_limit:
		return
	if str(scheduler.call("owner_of", pickup_key)) != "":
		return
	if has_carrier.call(ids, item):
		return
	var excluded_tiles: Array = reserved_tiles.get(item, []) as Array
	var source_gate: Callable = source_filter.call(item)
	var stack: Dictionary = find_stack.call(item,
		interact, HAUL_SEARCH_CHUNK_RADIUS, excluded_tiles, source_gate)
	if stack.is_empty():
		return
	var offer := {
		"key": pickup_key,
		"job": WorkSettingsScript.JOB_HAULING,
		"work_kind": "pickup",
		"tile": stack.get("tile", interact),
		"building": storage,
		"item": item,
		"needs_empty_cargo": true,
	}
	if FoodConfigScript.restore_for(item) > 0.0:
		offer["food_pantry_destination"] = interact
	out.append(offer)
