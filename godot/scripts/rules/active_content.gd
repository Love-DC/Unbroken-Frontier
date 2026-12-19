extends RefCounted

## The game runs one live colony. Swap whole arrays so definition caches can
## track identity. A synchronous save probe temporarily enters another scope
## and restores these exact references even if the decoder rejects the file.
static var plants: Array = []
static var fauna: Array = []
static var recipes: Array = []
static var buildings: Array = []
static var work_time_factor: float = 1.0
static var crops: Dictionary = {}
## Food consumers see resolved item profiles, independent of content origin.
static var food_profiles: Dictionary = {}
static var registered_items: Dictionary = {}


static func crop_names(entries: Array) -> Dictionary:
	var names := {}
	for entry in entries:
		if entry.has("harvest"):
			names[entry.harvest] = entry.name.strip_edges()
	return names


static func swap(content: Dictionary) -> Dictionary:
	var previous := {"plants": plants, "fauna": fauna, "recipes": recipes, "buildings": buildings,
		"work_time_factor": work_time_factor, "food_profiles": food_profiles, "registered_items": registered_items}
	fauna = content.get("fauna", [])
	plants = content.get("plants", [])
	crops = crop_names(plants)
	food_profiles = content.get("food_profiles", {})
	registered_items = content.get("registered_items", {})
	recipes = content.get("recipes", [])
	buildings = content.get("buildings", [])
	work_time_factor = content.get("work_time_factor", 1.0)
	return previous
