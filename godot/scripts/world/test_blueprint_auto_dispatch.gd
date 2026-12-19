extends SceneTree

const State := preload("res://scripts/world/colony_state.gd")
const FLOOR := "wood_floor"
const LOG := "wood.log"
var passed := 0


func _check(ok: bool) -> void:
	if ok:
		passed += 1


func _initialize() -> void:
	var initial := State.new()
	var first := str(initial.place_blueprint(FLOOR, Vector2i.ZERO).get("id", ""))
	var second := str(initial.place_blueprint(FLOOR, Vector2i.RIGHT).get("id", ""))
	if first.is_empty() or second.is_empty():
		quit(2)
		return
	_check(initial.set_blueprint_auto_dispatch_paused(first, true)
		and initial.blueprint_auto_dispatch_paused(first) and not initial.blueprint_auto_dispatch_paused(second)
		and not initial.set_blueprint_auto_dispatch_paused(first, true))
	_check(initial.deliver_material(first, LOG, 1).get("ok", false)
		and initial.advance_construction(first, 0.5).get("ok", false)
		and initial.blueprint_auto_dispatch_paused(first))
	var copy := State.new()
	_check(copy.deserialize(initial.serialize()) and copy.blueprint_auto_dispatch_paused(first)
		and not copy.blueprint_auto_dispatch_paused(second) and copy.delivered_of(first) == {LOG: 1}
		and is_equal_approx(copy.construction_fraction(first), initial.construction_fraction(first)))
	_check(copy.set_blueprint_auto_dispatch_paused(first, false)
		and not copy.get_building(first).has("blueprint_auto_dispatch_paused"))
	_check(copy.set_blueprint_auto_dispatch_paused(first, true)
		and copy.advance_construction(first, 3.0).get("completed", false)
		and not copy.blueprint_auto_dispatch_paused(first)
		and not copy.set_blueprint_auto_dispatch_paused(first, true))
	var removed := initial.remove_building(first)
	var replacement := str(initial.place_blueprint(FLOOR, Vector2i.ZERO).get("id", ""))
	_check(removed and not replacement.is_empty() and replacement != first
		and not initial.blueprint_auto_dispatch_paused(replacement))
	print("UF_BLUEPRINT_AUTO_DISPATCH passed=%d/6" % passed)
	quit(0 if passed == 6 else 1)
