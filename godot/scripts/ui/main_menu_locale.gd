extends Node

## Small Issue #32 helper: the shipped main menu reuses template buttons whose
## text was hard-coded in the scene. Translating those labels from the same CSV
## keeps the entry screen consistent with the HUD after a language switch.
## It changes text only; button names, signals and menu flow are untouched.

const LocaleScript = preload("res://scripts/ui/player_locale.gd")
const WorldSaveScript = preload("res://scripts/world/world_save.gd")
const SAVE_SLOT_ARG_PREFIX: String = "--uf-save-slot="

const LABELS: Dictionary = {
	"NewGameButton": "Enter Colony",
	"OptionsButton": "Settings",
	"CreditsButton": "Credits",
	"ExitButton": "Exit",
	"CancelButton": "Cancel",
	"ConfirmButton": "Confirm",
}


func _ready() -> void:
	LocaleScript.apply_startup()
	_apply()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_apply()


func _apply() -> void:
	var root: Node = get_parent()
	if root == null:
		return
	for node_name in LABELS.keys():
		var button: Button = _find_named(root, str(node_name)) as Button
		if button != null:
			var key: String = _entry_action_key() if str(node_name) == "NewGameButton" else str(LABELS[node_name])
			button.text = tr(key)


func _entry_action_key() -> String:
	var slot: String = "default"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(SAVE_SLOT_ARG_PREFIX):
			slot = str(arg.substr(SAVE_SLOT_ARG_PREFIX.length()))
			break
	return "Continue Colony" if bool(WorldSaveScript.new(slot).call("has_save_file")) else "Start Colony"


func _find_named(node: Node, node_name: String) -> Node:
	if node.name == node_name:
		return node
	for child in node.get_children():
		var found: Node = _find_named(child, node_name)
		if found != null:
			return found
	return null
