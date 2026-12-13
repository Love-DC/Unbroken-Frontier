class_name ArchitectMode
extends RefCounted

## Player-facing build session: menu -> placing -> blueprint or instant prototype.
##
## This is the player-facing half of building placement. It owns no nodes and
## paints nothing: it answers "which type is selected, where would it land, is
## that spot legal, and what happens when the player clicks". The controller
## forwards input, the preview node paints `preview()`, and ColonyState decides
## legality and stores the result.
##
## Industrial 02C prototypes tagged free are completed immediately; ordinary
## types keep the blueprint/material/construction lifecycle. A refused click
## changes nothing: `commit()` calls ColonyState exactly
##      once and only after `preview()` reported the spot as legal. An illegal
##      spot reports why, and the player can keep moving the cursor.

const BuildingTypesScript = preload("res://scripts/world/building_types.gd")
const ArchitectMenuScript = preload("res://scripts/world/architect_menu.gd")
const PlayerTextScript = preload("res://scripts/ui/player_text.gd")

const STATE_CLOSED: String = "closed"
const STATE_MENU: String = "menu"
const STATE_PLACING: String = "placing"

## Set when the last commit succeeded, so callers (and tests) can read the id
## without having to scan the registry.
var last_placed_id: String = ""
## Human-readable reason for the most recent refusal; "" after a success.
var last_error: String = ""

var _state: String = STATE_CLOSED
var _category: String = "structure"
var _index: int = 0
var _type_id: String = ""
var _origin: Vector2i = Vector2i.ZERO
var _has_hover: bool = false
var _colony: Object = null


func _init() -> void:
	var categories: Array = ArchitectMenuScript.categories()
	_category = str(categories[0]) if not categories.is_empty() else ""


## The colony the session places into. A slot switch replaces the instance, and
## the session follows it rather than holding a stale one.
func set_colony(colony: Object) -> void:
	_colony = colony


func colony() -> Object:
	return _colony


## --- menu ------------------------------------------------------------------

func menu_open() -> bool:
	return _state == STATE_MENU


func placing() -> bool:
	return _state == STATE_PLACING


func active() -> bool:
	return _state != STATE_CLOSED


func state() -> String:
	return _state


## Opens the menu and keeps the previous category when it still has rows, so
## reopening after building a wall does not throw the player back to the top.
func open_menu() -> void:
	var categories: Array = ArchitectMenuScript.categories()
	if categories.is_empty():
		_state = STATE_CLOSED
		return
	if not categories.has(_category):
		_category = str(categories[0])
	_state = STATE_MENU
	_has_hover = false
	if _index < 0 or _index >= rows().size():
		_index = 0


## Fully closes the session. Clears the selected type so a later `placing()`
## cannot silently reuse it.
func close() -> void:
	_state = STATE_CLOSED
	_type_id = ""
	_has_hover = false
	last_error = ""


func toggle_menu() -> void:
	# A second B always closes, including from placing mode: the player asked for
	# the menu away, not for one more layer to escape from.
	if _state == STATE_CLOSED:
		open_menu()
	else:
		close()


func categories() -> Array:
	return ArchitectMenuScript.categories()


func category() -> String:
	return _category


func category_label() -> String:
	return ArchitectMenuScript.category_label(_category)


## Switches category (wrapping) and resets the row cursor to its first entry.
func cycle_category(step: int) -> String:
	var all: Array = ArchitectMenuScript.categories()
	if all.is_empty():
		return ""
	var at: int = all.find(_category)
	if at < 0:
		at = 0
	else:
		at = posmod(at + step, all.size())
	_category = str(all[at])
	_index = 0
	return _category


## Rows of the current category, in menu order.
func rows() -> Array:
	return ArchitectMenuScript.entries(_category)


func selected_index() -> int:
	return _index


## Moves the row cursor (wrapping) without leaving the menu.
func move_selection(step: int) -> void:
	var count: int = rows().size()
	if count <= 0:
		_index = 0
		return
	_index = posmod(_index + step, count)


## Jumps to a row by index (hotkey 1..9). Out-of-range is refused instead of
## clamped, so a key that has no row cannot silently select the last one.
func select_index(index: int) -> bool:
	if index < 0 or index >= rows().size():
		return false
	_index = index
	return true


## The row under the cursor, or {} when the category is empty.
func selected_row() -> Dictionary:
	var list: Array = rows()
	if list.is_empty():
		return {}
	if _index < 0 or _index >= list.size():
		return {}
	return list[_index] as Dictionary


## Picks the row under the cursor and enters placing mode.
func choose_selected() -> Dictionary:
	var row: Dictionary = selected_row()
	if row.is_empty():
		return {"ok": false, "error": "no building in this category"}
	return choose_type(str(row.get("type_id", "")))


## Picks a type by id (hotkey or direct call) and enters placing mode.
func choose_type(type_id: String) -> Dictionary:
	if not BuildingTypesScript.is_placeable(type_id):
		last_error = "building type '%s' cannot be placed" % type_id
		return {"ok": false, "error": last_error}
	var row_category: String = BuildingTypesScript.category(type_id)
	if row_category != "":
		_category = row_category
	_state = STATE_PLACING
	_type_id = type_id
	_has_hover = false
	last_error = ""
	return {"ok": true, "type_id": type_id, "error": ""}


## Right-click during placement: back to the menu, type still known so the next
## click resumes where the player was.
func back_to_menu() -> void:
	if _state == STATE_PLACING:
		_state = STATE_MENU
		_has_hover = false
		last_error = ""


## --- placing ---------------------------------------------------------------

func type_id() -> String:
	return _type_id


func has_hover() -> bool:
	return _has_hover


func origin() -> Vector2i:
	return _origin


func set_origin(tile: Vector2i) -> void:
	_origin = tile
	_has_hover = true


## Footprint cells of the current origin, in the fixed row-major order.
func cells() -> Array:
	if _type_id == "":
		return []
	return BuildingTypesScript.footprint_cells(_type_id, _origin)


## What the preview needs, and what `commit()` will obey.
##
## `valid` is false whenever anything would refuse the click -- no session, no
## colony, an illegal overlap -- and `error` says which. A preview with no hover
## yet is reported as `valid=false` with a plain reason instead of pretending the
## cursor is at (0,0).
func preview() -> Dictionary:
	var result: Dictionary = {
		"active": _state == STATE_PLACING,
		"type_id": _type_id,
		"origin": _origin,
		"cells": cells(),
		"footprint": BuildingTypesScript.footprint(_type_id) if _type_id != "" else Vector2i.ZERO,
		"valid": false,
		"error": "",
	}
	if _state != STATE_PLACING:
		result["error"] = tr("no building selected")
		return result
	if not _has_hover:
		result["error"] = tr("move the cursor to choose a spot")
		return result
	if _colony == null:
		result["error"] = tr("no colony loaded")
		return result
	var gate: Dictionary = _colony.call("can_place", _type_id, _origin)
	result["valid"] = bool(gate.get("ok", false))
	result["error"] = str(gate.get("error", ""))
	return result


## Places the selected building at the current origin. MVP-02C industrial
## devices are temporary free prototypes and are completed immediately; all
## other types keep the regular blueprint/material/construction lifecycle.
##
## Refuses when the preview is invalid, and returns the same reason, so the HUD
## and the click path never disagree. On success the session stays in placing
## mode: chaining walls is the common case, and Esc / right-click ends it.
func commit() -> Dictionary:
	var view: Dictionary = preview()
	if not bool(view.get("valid", false)):
		last_error = str(view.get("error", "spot is not buildable"))
		return {"ok": false, "id": "", "error": last_error}
	var placed: Dictionary = _colony.call(
		"place_building" if BuildingTypesScript.is_prototype_free(_type_id) else "place_blueprint",
		_type_id, _origin)
	last_error = str(placed.get("error", ""))
	if bool(placed.get("ok", false)):
		last_placed_id = str(placed.get("id", ""))
		return {"ok": true, "id": last_placed_id, "error": ""}
	return {"ok": false, "id": "", "error": last_error}


## A one-line status for the HUD: what is selected, where, and why it cannot be
## built here. Empty when the session is closed.
func status_text() -> String:
	if _state == STATE_MENU:
		var row: Dictionary = selected_row()
		if row.is_empty():
			return tr("%s: (empty)") % category_label()
		return tr("%s > %s   [1..%d]  Tab: category  %s: close") % [
			category_label(), str(row.get("label", "")), rows().size(),
			PlayerTextScript._shortcut("open_architect", "B")]
	if _state != STATE_PLACING:
		return ""
	var view: Dictionary = preview()
	var head: String = tr("Placing %s at (%d,%d)") % [
		str(view.get("type_id", "")), _origin.x, _origin.y]
	if bool(view.get("valid", false)):
		return head + "   " + tr("[LMB: place  RMB/Esc: back]")
	return head + "   " + tr("blocked: %s") % str(view.get("error", ""))
