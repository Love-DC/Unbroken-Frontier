extends SceneTree
const Text = preload("res://scripts/ui/player_text.gd")
const TreeRules = preload("res://scripts/world/tree_types.gd")
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var home := OS.get_environment("XDG_DATA_HOME") if OS.get_name() != "Windows" else OS.get_environment("APPDATA")
	if not home.get_file().begins_with("uf-tree-readiness-"):
		quit(2)
		return
	var failures := 0
	for item in [
		["en", TreeRules.GROWTH_MATURE - 1, true, "Not mature enough to fell for logs."],
		["en", TreeRules.GROWTH_MATURE, true, "Mature tree"],
		["zh_CN", TreeRules.GROWTH_MATURE - 1, true, "这棵树尚未成熟，不能砍取原木。"],
		["zh_CN", TreeRules.GROWTH_MATURE, true, "成熟树木"],
		["en", TreeRules.GROWTH_MATURE, false, "Not currently visible - no live details"],
	]:
		TranslationServer.set_locale(item[0])
		var lines: String = Text.inspection_lines({"kind": "tree", "growth": item[1], "visible": item[2]})
		var ok: bool = lines.contains(item[3])
		if not item[2]:
			ok = ok and not lines.contains("Mature") and not lines.contains("growth")
		if not ok:
			failures += 1
	print("UF_TREE_READINESS passed=%d total=5" % (5 - failures))
	quit(0 if failures == 0 else 1)
