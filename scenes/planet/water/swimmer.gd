class_name Swimmer
extends RefCounted
## What water does to someone in it: they wade, slower and pushed by the current, then float and swim, on the sea's own waves
## (PlanetWater), carried where the water goes; they dive where they look. One of these per player, kept where its body moves (the server):
## update from its physics frame, then stroke or wade for its velocity (docs/WATER.md).

## How tall one is, how deep one's feet hang at rest (the chin just out), and the water one walks in: from the second depth on the ground is
## lost, under the third it is found again (m).
const TALL_M := 1.8
const FLOATS_M := 1.43
const SWIMS_FROM_M := 1.35
const STANDS_UNDER_M := 1.1
## Off the ground, one swims from this depth on, and until this one (m).
const FALLS_IN_M := 0.9
const OUT_M := 0.2
## The water's hold on a body: with the square of its speed (1/m), and with it (1/s).
const DRAG := 1.25
const CALM := 0.8
## The speed of a stroke (m/s), and of a hard one.
const SPEED := 1.4
const SPRINT := 2.2
## Looking down more than this (rad) at the surface is diving.
const DIVES_RAD := 0.4
## The lungs' lift, all of one under water (1: neither up nor down); it is spent over so many metres down, and what is left of it there:
## let go, one always comes back up.
const LUNGS := 1.16
const LUNGS_M := 6.0
## How little one who swims flat has to go down for the whole of that lift (m): they ride the short waves, one who treads water less.
const FLAT_M := 0.4
## What the arms add to that lift just under the surface, to keep the head out, unless one dives.
const ARMS := 0.3
const DEEP_LIFT := 1.04
## The share of a walk the water takes, at the depth one swims from.
const WADING_COST := 0.65
const WATER_KG_M3 := 1000.0

## The water over the feet (m), under 0 out of it, how it moves round them (world, m/s) and how much that changed since the last tick.
var depth := -INF
var water := Vector3.ZERO
var gains := Vector3.ZERO
var swims := false

var _watch := WaterWatch.new()


## Brings the water round [param body] up to date.
func update(body: CharacterBody3D, delta: float) -> void:
	_watch.update(body, delta)
	var was_in := depth > 0.0
	var before := water
	depth = _watch.depth
	water = Vector3.ZERO
	if depth > 0.0:
		var place := _watch.place
		var moves := Vector3(_watch.wave.y, _watch.wave.z, _watch.wave.w)
		moves *= exp(-maxf(depth - TALL_M, 0.0) * (place.sea.dies if place.sea != null else 0.0))
		water = _watch.of.frame.global_basis * (moves + place.current)
	gains = water - before if was_in and depth > 0.0 else Vector3.ZERO
	swims = in_it(swims, depth, body.is_on_floor())


## Out of the water at once: flown by hand, seated.
func leave() -> void:
	swims = false
	depth = -INF
	water = Vector3.ZERO
	gains = Vector3.ZERO
	_watch.forget()


## Whether the water under [param body], wherever it is above it, is deep enough to swim in.
static func is_over_water(body: Node3D) -> bool:
	var of := PlanetWater.of(body)
	var here := of.look(of.frame.to_local(body.global_position)) if of != null else null
	return here != null and here.depth > SWIMS_FROM_M


## Whether one swims, who did ([param swam]) or not, with [param deep] m of water over the feet, [param grounded] or not.
static func in_it(swam: bool, deep: float, grounded: bool) -> bool:
	if swam:
		return deep > OUT_M and not (grounded and deep < STANDS_UNDER_M)
	return deep > (SWIMS_FROM_M if grounded else FALLS_IN_M)


## Where one wants to go, 1 at most: the keys ([param move], and [param rise] up or down) as one [param look]s; along the water near its
## surface, unless one looks well down.
func wish(look: Basis, move: Vector2, rise: float, up: Vector3) -> Vector3:
	var to := look * Vector3(move.x, 0.0, move.y)
	if depth < FLOATS_M + 0.35 and to.dot(up) > -sin(DIVES_RAD) * maxf(to.length(), 1e-3):
		to = to.slide(up).normalized() * to.length()
	return (to + up * rise).limit_length(1.0)


## The velocity (world) one tick later of a swimmer at [param velocity] who strokes toward [param to] (wish) at [param speed] m/s in still
## water.
func stroke(velocity: Vector3, to: Vector3, speed: float, up: Vector3, gravity: float, delta: float) -> Vector3:
	var under := clampf(depth / TALL_M, 0.0, 1.0)
	var most := lerpf(LUNGS, DEEP_LIFT, smoothstep(TALL_M, TALL_M + LUNGS_M, depth)) - 1.0
	most += ARMS * (1.0 - smoothstep(TALL_M, TALL_M + 1.0, depth)) * clampf(1.0 + 4.0 * to.dot(up), 0.0, 1.0)
	var lift := clampf((depth - FLOATS_M) / lerpf(FLOATS_M, FLAT_M, minf(to.slide(up).length(), 1.0)), -1.0, most)
	var push := to * (DRAG * speed * speed + CALM * speed) * under + up * gravity * lift
	var past := velocity + gains * under + push * delta - water  # as heavy as the water, one is moved by all that moves it
	return water + past / (1.0 + (DRAG * past.length() + CALM) * under * delta)


## The speed over the ground (m/s) of someone on their feet in this water who asks for [param walk]: slower, and carried off by a current
## stronger than their soles hold.
func wade(walk: Vector3, up: Vector3, gravity: float, mass_kg: float) -> Vector3:
	if depth <= 0.0:
		return walk
	var out := walk * (1.0 - WADING_COST * clampf(depth / SWIMS_FROM_M, 0.0, 1.0))
	var along := water.slide(up)
	var hold := WindPush.hold_ms(0, WATER_KG_M3 * minf(depth / TALL_M, 1.0), gravity, mass_kg * clampf(1.0 - depth / FLOATS_M, 0.05, 1.0))
	return out + along * maxf(1.0 - hold / maxf(along.length(), 1e-3), 0.0)
