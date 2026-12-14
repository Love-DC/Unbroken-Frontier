extends RefCounted

## Drive the same keyboard path as a player, including rows beyond digit 9.
static func choose(controller: Node, index: int, press_key: Callable) -> void:
	if index < 0:
		return
	if index < 9:
		await press_key.call(KEY_1 + index)
		return
	var status: Dictionary = controller.call("architect_status")
	var count: int = status.rows.size()
	if index >= count:
		return
	var down := posmod(index - int(status.selected_index), count)
	for step in mini(down, count - down):
		await press_key.call(KEY_DOWN if down <= count - down else KEY_UP)
	await press_key.call(KEY_ENTER)


static func find_row(controller: Node, type_id: String, press_key: Callable) -> int:
	var status: Dictionary = controller.call("architect_status")
	for category in status.get("categories", []):
		var rows: Array = status.get("rows", [])
		for i in rows.size():
			if rows[i].type_id == type_id:
				return i
		await press_key.call(KEY_TAB)
		status = controller.call("architect_status")
	return -1
