class_name WindPush
extends RefCounted
## What a storm's wind does to a body out in it: a walker leans, slows and slips, one in the air is carried off, a vehicle or a
## ship is held back or pushed by the air as it moves (VehicleResistance). One of these per body, kept where its physics runs (the
## server, or a body off the network), so that everyone sees the same push; the wind is the weather's (Planet.wind_world_at, its
## gusts included), less what the place keeps out of it (ShelterProbe, MineSite).
##
## Ordinary weather pushes nobody: the push comes in from CALM_MS to STORM_MS.
##
## Named simplifications: the wind presses on the middle of a body and turns nothing over; NPCs do not feel it.

## Under the first no push at all (m/s), the whole of it from the second on.
const CALM_MS := 14.0
const STORM_MS := 24.0
## Seconds between two looks at the weather and round the body: in a storm, and in calm air.
const EVERY_S := 0.25
const CALM_EVERY_S := 2.0
## How fast the wind felt follows the one read (m/s2): stepping out of a door is a blow, not a jump.
const FOLLOW_MS2 := 60.0
## Height (m) over a body's origin the shelter rays leave from.
const EYE_M := 1.5
## A walker's drag area (m2, Cd included) standing, crouched and prone (PlayerServer's stances), and the grip of the soles, as a
## share of the weight.
const DRAG_AREA_M2: Array[float] = [0.9, 0.45, 0.15]
const GRIP := 0.6
## The most a wind straight ahead takes off a walk, just before it carries the walker away.
const HEAD_WIND_COST := 0.5
## How fast one slips (m/s) for each m/s over the wind one can hold, and at most.
const SLIP := 0.1
const SLIP_MOST_MS := 4.0
## The most a gust accelerates someone off the ground (m/s2).
const CARRY_MOST_MS2 := 20.0

## The wind on the body now (world, m/s) and the air's density (kg/m3).
var wind := Vector3.ZERO
var density := 0.0

var _to := Vector3.ZERO
var _left_s := 0.0


## Bring the wind on [param body] up to date and give it. From a physics frame (the shelter's rays).
func update(body: Node3D, delta: float) -> Vector3:
	_left_s -= delta
	if _left_s <= 0.0:
		_look(body)
		_left_s = EVERY_S if _to != Vector3.ZERO else CALM_EVERY_S
	wind = wind.move_toward(_to, FOLLOW_MS2 * delta)
	return wind


func _look(body: Node3D) -> void:
	_to = Vector3.ZERO
	var planet := Planet.of(body)
	if planet == null or planet.planet_data == null or planet.planet_data.atmosphere_profile == null:
		return
	var at := body.global_position
	var blows := planet.wind_world_at(at)
	if blows.length() <= CALM_MS:
		return
	density = planet.planet_data.atmosphere_profile.air_density(planet.elevation_of(at))
	_to = felt(blows * let_in(body, (at - planet.global_position).normalized(), blows))


## The share (0..1) of the weather's wind [param blows] that reaches [param body], [param up] being the planet's.
static func let_in(body: Node3D, up: Vector3, blows: Vector3) -> float:
	var open_air := 1.0 - MineSite.underground_at(body.global_position)
	if open_air <= 0.0:
		return 0.0
	var shelter := ShelterProbe.probe(body, body.global_position + up * EYE_M, up, blows, Globals.MASK_OBSTACLE)
	return open_air * float(shelter["wind_factor"])


## The part of a wind [param blows] that pushes: none of an ordinary one, all of a storm's.
static func felt(blows: Vector3) -> Vector3:
	return blows * smoothstep(CALM_MS, STORM_MS, blows.length())


## The strongest wind (m/s) a walker of [param mass_kg] holds against in [param stance] without slipping.
static func hold_ms(stance: int, air_density: float, gravity: float, mass_kg: float) -> float:
	var area := DRAG_AREA_M2[clampi(stance, 0, DRAG_AREA_M2.size() - 1)]
	return sqrt(2.0 * GRIP * mass_kg * maxf(gravity, 0.0) / maxf(air_density * area, 1e-6))


## The speed over the ground (m/s) of someone who asks for [param walk] in a wind [param along] the ground, and holds against
## [param hold] m/s of it: slower into it, then slipping the way it blows.
static func on_foot(walk: Vector3, along: Vector3, hold: float) -> Vector3:
	var speed := along.length()
	if speed < 0.01:
		return walk
	var way := along / speed
	var strain := minf(speed * speed / maxf(hold * hold, 1e-6), 1.0)
	var into := maxf(-walk.normalized().dot(way), 0.0)
	return walk * (1.0 - HEAD_WIND_COST * strain * into) + way * minf(maxf(speed - hold, 0.0) * SLIP, SLIP_MOST_MS)


## What the wind [param along] the ground gives someone off it who moves at [param velocity] (m/s2, along the ground too).
static func in_the_air(velocity: Vector3, along: Vector3, up: Vector3, air_density: float, mass_kg: float) -> Vector3:
	if along.length_squared() < 1e-4:
		return Vector3.ZERO
	var past := along - velocity.slide(up)
	return (past * past.length() * 0.5 * air_density * DRAG_AREA_M2[0] / maxf(mass_kg, 1.0)).limit_length(CARRY_MOST_MS2)
