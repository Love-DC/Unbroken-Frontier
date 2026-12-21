@tool
extends PopupWindowPanel

@export var options_menu_scene : PackedScene
## Path to a main menu scene.
## Will use ProjectSettings paths if left empty.
@export_file("*.tscn") var main_menu_scene_path : String

@onready var restart_confirmation = %RestartConfirmation
@onready var main_menu_confirmation = %MainMenuConfirmation
@onready var exit_confirmation = %ExitConfirmation
@onready var options_button = %OptionsButton
@onready var main_menu_button = %MainMenuButton
@onready var save_return_button: Button = %SaveReturnButton
@onready var save_return_status: Label = %SaveReturnStatus
@onready var exit_button = %ExitButton
## If Maaack's Scene Loader is installed, then it will be used to change scenes.
@onready var scene_loader_node = get_tree().root.get_node_or_null(^"SceneLoader")

var open_window : Node
var restarting : bool = false
var _saving_to_menu := false

# Colony HUD is on canvas layer 10; keep this modal and its backdrop above it.
const PAUSE_MODAL_MIN_LAYER := 20


func _add_parent_instance_coroutine() -> void:
	await super._add_parent_instance_coroutine()
	if _parent_instance is CanvasLayer:
		_parent_instance.layer = maxi(_parent_instance.layer, PAUSE_MODAL_MIN_LAYER)


func get_main_menu_scene_path() -> String:
	return MaaacksGameTemplate.get_main_menu_path(main_menu_scene_path)

func close_window() -> void:
	if open_window != null:
		if open_window.has_method(&"close"):
			open_window.close()
		else:
			open_window.hide()
		open_window = null

func _load_scene(scene_path: String) -> void:
	_scene_tree.paused = false
	if scene_loader_node:
		scene_loader_node.load_scene(scene_path)
	else:
		get_tree().change_scene_to_file(scene_path)

func _show_window(window : Control) -> void:
	window.show()
	open_window = window
	await window.hidden
	open_window = null

func _load_and_show_menu(scene : PackedScene) -> void:
	var window_instance : Control = scene.instantiate()
	window_instance.visible = false
	add_sibling.call_deferred(window_instance)
	await _show_window(window_instance)
	window_instance.queue_free()

func _handle_cancel_input() -> void:
	if open_window != null:
		return
	super._handle_cancel_input()

func _refresh_exit_button() -> void:
	exit_button.visible = !OS.has_feature("web")

func _refresh_options_button() -> void:
	options_button.visible = options_menu_scene != null

func _refresh_main_menu_button() -> void:
	main_menu_button.visible = !get_main_menu_scene_path().is_empty()

func _refresh_save_return() -> void:
	if Engine.is_editor_hint():
		return
	var world := get_tree().current_scene
	save_return_button.visible = is_instance_valid(world) and world.has_method("player_save") \
		and not get_main_menu_scene_path().is_empty()


func _ready() -> void:
	super._ready()
	_refresh_save_return()
	_refresh_exit_button()
	_refresh_options_button()
	_refresh_main_menu_button()
	restart_confirmation.confirmed.connect(_on_restart_confirmation_confirmed)
	restart_confirmation.closed.connect(_on_restart_confirmation_closed)
	main_menu_confirmation.confirmed.connect(_on_main_menu_confirmation_confirmed)
	exit_confirmation.confirmed.connect(_on_exit_confirmation_confirmed)

## The template centers this Control relative to its parent. The colony scene
## reparents this popup under a CanvasLayer, which has no Control rect, and the
## base class returns as soon as the deferred reparent re-enters the tree, when
## the layout still holds the pre-reparent rect. Let one frame settle, then
## reapply the center preset against the CanvasLayer's viewport rect.
func _popup_open_coroutine() -> void:
	save_return_status.hide()
	await super._popup_open_coroutine()
	await get_tree().process_frame
	if is_inside_tree():
		_refresh_save_return()
		set_anchors_and_offsets_preset(Control.PRESET_CENTER)

func _on_restart_button_pressed() -> void:
	_show_window(restart_confirmation)

func _on_options_button_pressed() -> void:
	_load_and_show_menu(options_menu_scene)

func _on_main_menu_button_pressed() -> void:
	_show_window(main_menu_confirmation)


func _on_save_return_button_pressed() -> void:
	if _saving_to_menu or not is_visible_in_tree():
		return
	var world := get_tree().current_scene
	var target := get_main_menu_scene_path()
	if not is_instance_valid(world) or not world.has_method("player_save") or target.is_empty():
		return
	_saving_to_menu = true
	save_return_button.disabled = true
	save_return_status.hide()
	# Reuse the same synchronous atomic save as F5. Only a confirmed commit
	# permits the scene transition; a refusal leaves the popup and world open.
	var result: Dictionary = world.call("player_save", false)
	if bool(result.get("ok", false)):
		_load_scene(target)
		return
	_saving_to_menu = false
	save_return_button.disabled = false
	save_return_status.text = save_return_failure_message(str(result.get("player_reason", "")))
	save_return_status.show()


func save_return_failure_message(reason: String) -> String:
	match reason:
		"chunk_stage_failed":
			return tr("Could not prepare modified chunks to save. Your colony is still open. Try saving again.")
		"resident_locations_unavailable":
			return tr("Could not restore resident locations. Your colony is still open. Reload before saving.")
		"resident_locations_pending":
			return tr("Resident locations are still loading. Resume, then try saving again.")
		_:
			return tr("Could not save. Your colony is still open.")

func _on_exit_button_pressed() -> void:
	_show_window(exit_confirmation)

func _on_restart_confirmation_confirmed() -> void:
	restarting = true

func _on_restart_confirmation_closed() -> void:
	if restarting:
		await draw
		get_tree().reload_current_scene()

func _on_main_menu_confirmation_confirmed():
	_load_scene(get_main_menu_scene_path())

func _on_exit_confirmation_confirmed():
	get_tree().quit()
