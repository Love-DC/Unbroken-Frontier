extends RefCounted

## For filesystem-writing tests only. No default-profile fallback. Require a
## canonical /tmp profile plus Godot's exact XDG-derived (not overridden) path.
static func exact_home(prefix: String) -> String:
	var home := OS.get_environment("XDG_DATA_HOME")
	if not home.is_absolute_path() or home != home.simplify_path() or home.get_base_dir() != "/tmp":
		return ""
	var name := home.get_file()
	var suffix := name.trim_prefix(prefix)
	if not name.begins_with(prefix) or suffix.length() < 6 or not suffix.is_valid_identifier() and not ("p_" + suffix).is_valid_identifier():
		return ""
	var app := ProjectSettings.globalize_path("user://").trim_suffix("/")
	if app != home.path_join("godot/app_userdata/Unbroken Frontier") or not no_links(app):
		return ""
	return home


static func no_links(path: String) -> bool:
	if not path.is_absolute_path() or path != path.simplify_path():
		return false
	var parent := "/"
	for leaf in path.split("/", false):
		var dir := DirAccess.open(parent)
		if dir == null or dir.is_link(leaf):
			return false
		parent = parent.path_join(leaf)
	return true


static func safe_tree(path: String) -> bool:
	if not no_links(path):
		return false
	var dir := DirAccess.open(path)
	if dir == null:
		return false
	dir.include_hidden = true
	if dir.list_dir_begin() != OK:
		return false
	var leaf := dir.get_next()
	while not leaf.is_empty():
		if dir.is_link(leaf) or (dir.current_is_dir() and not safe_tree(path.path_join(leaf))):
			dir.list_dir_end()
			return false
		leaf = dir.get_next()
	dir.list_dir_end()
	return true


## Windows evidence is opt-in to a new CI-created APPDATA, never the user profile.
static func windows_exact_home(prefix: String, profile_variable: String) -> String:
	if OS.get_name() != "Windows":
		return ""
	var home := OS.get_environment("APPDATA").replace("\\", "/").trim_suffix("/")
	var requested := OS.get_environment(profile_variable).replace("\\", "/").trim_suffix("/")
	var app := ProjectSettings.globalize_path("user://").replace("\\", "/").trim_suffix("/")
	var leaf := home.get_file()
	var suffix := leaf.trim_prefix(prefix)
	if not home.is_absolute_path() or home != home.simplify_path() \
			or home.to_lower() != requested.to_lower() or not leaf.begins_with(prefix) \
			or suffix.length() != 32 or not suffix.is_valid_hex_number(false) \
			or app.to_lower() != home.path_join("Godot/app_userdata/Unbroken Frontier").to_lower():
		return ""
	return home
