class_name HealthConfig
extends RefCounted

## MVP health values. Health changes only when a system reports an explicit
## damage event; this module does not invent environmental damage over time.
const MIN_HEALTH: float = 0.0
const MAX_HEALTH: float = 100.0
const INITIAL_HEALTH: float = 100.0
