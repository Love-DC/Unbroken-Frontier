extends SceneTree
const Rule := preload("res://scripts/rules/official_mod_save.gd")
const Flags := preload("res://scripts/rules/official_mods.gd")
func _initialize() -> void:
	var old := {"version":5,"official_mods":{"version":3,
		"enabled":{"uf.fog_of_war":true,"uf.corruption":true},
		"versions":{"uf.fog_of_war":1,"uf.corruption":1}}}
	var off := Rule.for_new_world({})
	var explicit_off := Rule.for_new_world({Flags.WOOD_BATCH:false})
	var old_read := Rule.from_world(old)
	var active := Rule.for_new_world({Flags.WOOD_BATCH:true})
	var active_read := Rule.from_world({"version":5,"official_mods":active.get("payload",{})})
	var check := [off.get("payload") == old.official_mods,
		off.get("payload") == explicit_off.get("payload"),
		old_read.get("ok",false) and not old_read.get("enabled",{}).has(Flags.WOOD_BATCH),
		active.get("ok",false) and active.get("payload",{}).get("enabled",{}).get(Flags.WOOD_BATCH,false),
		active_read.get("ok",false) and active_read.get("enabled",{}).get(Flags.WOOD_BATCH,false)]
	print("UF_BATCH_MOD_RULES ",check.count(true),"/",check.size())
	quit(0 if check.count(true)==check.size() else 1)

