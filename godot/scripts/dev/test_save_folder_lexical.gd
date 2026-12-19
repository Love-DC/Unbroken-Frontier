extends SceneTree

const Launch := preload("res://scripts/rules/world_launch.gd")


func _initialize() -> void:
	var cases := [
		["C:/Users/Player/App Data/saves/", "c:", "C:/Users/Player/App Data/saves"],
		["c:\\Users\\Player\\saves", "C:", "c:/Users/Player/saves"],
		["//host/share/saves", "C:", ""],
		["//?/C:/Users/Player/saves", "C:", ""],
		["Z:/saves", "C:", ""],
		["C:saves", "C:", ""],
		["C:/Users/../saves", "C:", ""],
		["C:/Users/saves:stream", "C:", ""],
		["C:/", "C:", ""],
		["C:/Users/saves", "", ""],
	]
	var passed := 0
	for entry in cases:
		if Launch._fixed_drive_folder(entry[0], entry[1]) == entry[2]:
			passed += 1
	print("UF_SAVE_FOLDER_LEXICAL passed=%d/10" % passed)
	quit(0 if passed == cases.size() else 1)
