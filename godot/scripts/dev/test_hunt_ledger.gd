extends SceneTree

const Chunk := preload("res://scripts/world/chunk_data.gd")
const Fauna := preload("res://scripts/world/fauna_ecology.gd")
const Species := preload("res://scripts/world/fauna_types.gd")
const Items := preload("res://scripts/world/item_types.gd")


func _initialize() -> void:
	var chunk := Chunk.new()
	chunk.fauna_next_update = 0.0
	var first := Vector2i(5, 6)
	var second := Vector2i(6, 6)
	var id_a := Fauna.animal_id(Species.HERBIVORE, first.x, first.y, 0, 1)
	var id_b := Fauna.animal_id(Species.HERBIVORE, second.x, second.y, 0, 2)
	chunk.fauna_animals = [
		{"id": id_a, "pos": [first.x, first.y], "species": Species.HERBIVORE, "age": 100.0},
		{"id": id_b, "pos": [second.x, second.y], "species": Species.HERBIVORE, "age": 100.0},
	]
	var stale := not bool(Fauna.harvest_wild_game(chunk, first, id_b).get("ok", false)) \
		and Fauna.count(chunk) == 2 and chunk.get_ground_item_count(first, Items.ID_FOOD_RAW_MEAT) == 0
	var hit: bool = bool(Fauna.harvest_wild_game(chunk, first, id_a).get("ok", false)) \
		and Fauna.animal_at(chunk, first).is_empty() and Fauna.animal_at(chunk, second).get("id", "") == id_b \
		and chunk.get_ground_item_count(first, Items.ID_FOOD_RAW_MEAT) == 1 and chunk.ecology_dirty
	var once := not bool(Fauna.harvest_wild_game(chunk, first, id_a).get("ok", false)) \
		and chunk.get_ground_item_count(first, Items.ID_FOOD_RAW_MEAT) == 1
	# A bad ground ledger refuses the transaction before touching the animal.
	chunk.item_stacks.append({"unexpected": true})
	var refused: bool = not bool(Fauna.harvest_wild_game(chunk, second, id_b).get("ok", false)) \
		and Fauna.animal_at(chunk, second).get("id", "") == id_b
	print("UF_HUNT_LEDGER stale=%d exact=%d once=%d refuse=%d" % [int(stale), int(hit), int(once), int(refused)])
	quit(0 if stale and hit and once and refused else 1)
