extends Control

## Game Options extension page (Issue #32).
##
## The template keeps this page deliberately empty for project settings. A
## language selector is the smallest useful addition: it writes one key through
## the existing PlayerConfig file and switches TranslationServer immediately.

const LocaleScript = preload("res://scripts/ui/player_locale.gd")

var _option: OptionButton = null


func _ready() -> void:
	LocaleScript.apply_startup()
	_option = get_node_or_null("VBoxContainer/LanguageControl") as OptionButton
	if _option == null:
		return
	_fill()
	if not _option.item_selected.is_connected(_on_language_selected):
		_option.item_selected.connect(_on_language_selected)


func _fill() -> void:
	if _option == null:
		return
	var locales: Array = LocaleScript.available()
	_option.clear()
	for locale_v in locales:
		_option.add_item(LocaleScript.label(str(locale_v)))
	var current: int = locales.find(LocaleScript.effective_locale())
	_option.select(maxi(current, 0))
	var title: Label = get_node_or_null("VBoxContainer/LanguageLabel") as Label
	if title != null:
		title.text = tr("Language")


func _on_language_selected(index: int) -> void:
	var locales: Array = LocaleScript.available()
	if index < 0 or index >= locales.size():
		return
	LocaleScript.set_locale(str(locales[index]))
	# The labels themselves are translated too, so the menu never mixes two
	# languages after the choice changes.
	_fill()
