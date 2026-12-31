class_name WaterWatch
extends RefCounted
## The water round something that moves (a swimmer, an eye): where it is, looked at now and then, and its waves there at every tick.

## Seconds between two looks at the water: near it or in it, and far from any; and what is near (m over it).
const EVERY_S := 0.2
const FAR_EVERY_S := 1.0
const NEAR_M := 40.0
const HIGHEST_WAVE_M := 15.0

## Null where there is no water near.
var of: PlanetWater = null
var place: PlanetWater.Place = null
## The water over the point (m), under 0 out of it, and its wave there (PlanetWater.wave_at).
var depth := -INF
var wave := Vector4.ZERO

var _left_s := 0.0


## Brings the water at [param node]'s place up to date.
func update(node: Node3D, delta: float) -> void:
	_left_s -= delta
	if _left_s <= 0.0:
		_look(node)
	depth = -INF
	wave = Vector4.ZERO
	if place == null:
		return
	var at := of.frame.to_local(node.global_position)
	var over := place.level - at.length()
	if over > -HIGHEST_WAVE_M:
		wave = of.wave_at(place, at)
		depth = over + wave.x


## Whether [param node] is in the water, or about to be.
static func near(node: Node3D) -> bool:
	var water := PlanetWater.of(node)
	if water == null:
		return false
	var at := water.frame.to_local(node.global_position)
	var here := water.look(at)
	return here != null and at.length() - here.level < HIGHEST_WAVE_M


func forget() -> void:
	place = null
	depth = -INF
	wave = Vector4.ZERO
	_left_s = 0.0


func _look(node: Node3D) -> void:
	place = null
	_left_s = FAR_EVERY_S
	of = PlanetWater.of(node)
	if of == null:
		return
	var at := of.frame.to_local(node.global_position)
	var here := of.look(at)
	if here != null and at.length() - here.level < NEAR_M:
		place = here
		_left_s = EVERY_S
