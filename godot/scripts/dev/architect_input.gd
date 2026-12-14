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
