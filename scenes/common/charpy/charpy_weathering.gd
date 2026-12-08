class_name CharpyWeathering
extends Node
## Charpy, layer 10 (weather): the one place where the weather wears what is left out in it, on the server
## (or a body off the network on a bench). A body that should weather calls expose(); every TICK_S -- slow
## on purpose, never at the physics rate: the weather changes over minutes -- each exposed body is asked
## the weather where it stands (Planet.weather_at: the climate, the storms, the dust walls), how sheltered it
## is (ShelterProbe: a roof, walls, a lee), and CharpySand turns that into wear. Whoever takes the body's
## blows takes it too (CharpyWatch.receiver: a Vehicle, or a prop's CharpyBody), by its
## charpy_weather(amount, from_side) method (amount 0..1 of worn out, from_side the body's frame) and its
## charpy_full_wear_s() (seconds a full storm takes to wear it out).
##
## Off a planet, in airless places, nothing wears.

## Seconds between two looks at the weather.
const TICK_S := 10.0
## Height (m) over a body's origin the shelter rays leave from.
const EYE_M := 1.5
const META := &"charpy_weathering"

var _bodies: Array[Node3D] = []
var _since: float = 0.0


## The scene tree's weathering, made (and added to the root) on first use.
static func of(tree: SceneTree) -> CharpyWeathering:
	var root := tree.root
	var found: Variant = root.get_meta(META) if root.has_meta(META) else null
	if found is CharpyWeathering and is_instance_valid(found):
		return found
	var made := CharpyWeathering.new()
	made.name = "CharpyWeathering"
	root.set_meta(META, made)
	root.add_child.call_deferred(made)
	return made


## Weather [param body] from now on. Twice changes nothing.
func expose(body: Node3D) -> void:
	if not _bodies.has(body):
		_bodies.append(body)


## Weather [param body] no more (it leaves the tree).
func unexpose(body: Node3D) -> void:
	_bodies.erase(body)


## Whether [param body] is weathered.
func is_exposed(body: Node3D) -> bool:
	return _bodies.has(body)


# The shelter rays need a physics frame (ShelterProbe.probe).
func _physics_process(delta: float) -> void:
	_since += delta
	if _since < TICK_S:
		return
	weather_all(_since)
	_since = 0.0


## Wear every exposed body by [param seconds] of the weather as it is now.
func weather_all(seconds: float) -> void:
	# Index by index from the end: a freed body cannot be handed to erase() (a typed array refuses it).
	for i in range(_bodies.size() - 1, -1, -1):
		var body: Variant = _bodies[i]
		if not is_instance_valid(body) or not (body as Node3D).is_inside_tree():
			_bodies.remove_at(i)
			continue
		weather_one(body as Node3D, seconds)


## Wear [param body] by [param seconds] of the weather where it stands. Returns the wear (0..1).
static func weather_one(body: Node3D, seconds: float) -> float:
	var planet: Planet = Planet.of(body)
	if planet == null:
		return 0.0
	var at := body.global_position
	var sample: Dictionary = planet.weather_at(at)
	if sample.is_empty():
		return 0.0
	var wind := planet.wind_world_at(at)
	var up := (at - planet.global_position).normalized()
	var shelter := ShelterProbe.probe(body, at + up * EYE_M, up, wind, Globals.MASK_OBSTACLE)
	var taker := CharpyWatch.receiver(body)
	if taker == null or not taker.has_method(&"charpy_weather"):
		return 0.0
	var full_s: float = taker.call(&"charpy_full_wear_s") if taker.has_method(&"charpy_full_wear_s") else 7200.0
	var wear := CharpySand.wear_per_s(wind.length(), float(sample.get("lift_threshold_m_s", 0.0)),
			float(shelter.get("wind_factor", 1.0)), full_s, float(sample.get("dust_tau", 0.0))) * seconds
	if wear > 0.0:
		taker.call(&"charpy_weather", wear, CharpySand.from_side(wind, body.global_basis))
	return wear
