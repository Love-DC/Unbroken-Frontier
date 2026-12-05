class_name PlayerLocale
extends RefCounted

## Minimal language preference for the player-facing UI (Issue #32).
##
## It deliberately reuses the template's PlayerConfig file instead of adding a
## settings framework, and TranslationServer instead of a second translation
## pipeline. The CSV importer owns the actual translations.

const SECTION: String = "InterfaceSettings"
const KEY: String = "Language"
const EN: String = "en"
const ZH: String = "zh_CN"

const SECTION_ALIAS: String = "CustomSettings"


static func available() -> Array:
	return [EN, ZH]


## Menu labels go through the same CSV as the rest of the UI.
static func label(locale: String) -> String:
	if locale == ZH:
		return TranslationServer.translate("Simplified Chinese")
	return TranslationServer.translate("English")


static func system_locale() -> String:
	var locale: String = TranslationServer.get_locale()
	if locale.is_empty():
		locale = OS.get_locale()
	return ZH if locale.to_lower().begins_with("zh") else EN


## What the player has chosen, or a sensible system default when unset. Non-ZH
## systems fall back to English, which is the CSV's source language.
static func effective_locale() -> String:
	var saved: String = str(PlayerConfig.get_config(SECTION, KEY, ""))
	if saved == ZH or saved == EN:
		return saved
	return system_locale()


static func is_chinese() -> bool:
	return effective_locale() == ZH


static func has_saved_choice() -> bool:
	return PlayerConfig.has_section_key(SECTION, KEY) \
		or PlayerConfig.has_section_key(SECTION_ALIAS, KEY)


## Apply the preference at startup. Nothing writes a config here: a player who
## never opened Settings keeps the system fallback and no extra save file entry.
static func apply_startup() -> void:
	TranslationServer.set_locale(effective_locale())


## Called by the Game Options selector and by tests. Persists only an explicit
## player choice, then lets Godot notify every Control of the locale change.
static func set_locale(locale: String, persist: bool = true) -> void:
	var chosen: String = ZH if locale == ZH else EN
	if persist:
		PlayerConfig.set_config(SECTION, KEY, chosen)
	TranslationServer.set_locale(chosen)
