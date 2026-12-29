class_name SeaState
extends RefCounted
## One state of the sea: the wind that raises it, the open water it has, and the waves and the shore they make (SeaWaves, SeaShore).
##
## The same on every machine, so that what floats on the server floats on the waves each player sees: read at the middle of a stretch of
## a few kilometres (CELL_NSIDE), for a moment of the shared clock (SLOT_S), and rounded (WIND_STEP, TURNS, FETCH_STEP), so that a
## player who comes late in it finds the state the others have.
##
## Named simplification: two players a few metres apart on both sides of a stretch's edge may see two seas.

const CELL_NSIDE := 2048
const SLOT_S := 20.0
## A moment's state is asked this long before it begins (s): it is ready when it does.
const AHEAD_S := 6.0
const WIND_STEP := 1.0
const TURNS := 32
const FETCH_STEP := 1.6
const LEAST_FETCH_M := 1000.0
## The open water (m) past which the sea is the open one.
const OPEN_M := 0.5 * SeaNearPatch.OPEN_FAR_M

var wind := 0.0
var dir := Vector3.ZERO
var anchor := Vector3.ZERO
var fetch := 0.0
var waves := SeaWaves.new()
var shore := SeaShore.new()
## The foam's threshold (SeaWaves.foam_jacobian), -1 for none.
var foam := -1.0

static var _open := {}  # by planet and stretch: its open water (m)
static var _mutex := Mutex.new()


## The moment the clock [param t] is about to be in, and when it begins.
static func slot_of(t: float) -> int:
	return floori((t + AHEAD_S) / SLOT_S)


static func begins(slot: int) -> float:
	return slot * SLOT_S


## The stretch of sea under the planet-frame point [param at], and its middle (unit).
static func cell_of(at: Vector3) -> int:
	return HEALPix.vec2pix_nest(CELL_NSIDE, at.normalized())


static func middle_of(cell: int) -> Vector3:
	return HEALPix.pix2vec_nest(CELL_NSIDE, cell).normalized()


## The wind [param blows] (planet frame, m/s) at [param up], rounded: its way along the ground, and its speed as the length.
static func rounded(blows: Vector3, up: Vector3) -> Vector3:
	var axes := Planet.local_axes(up)
	var east: Vector3 = axes[0]
	var north: Vector3 = axes[1]
	var along := Vector2(blows.dot(east), blows.dot(north))
	var turn := roundf(along.angle() / TAU * TURNS) * TAU / TURNS
	return (east * cos(turn) + north * sin(turn)) * maxf(roundf(along.length() / WIND_STEP) * WIND_STEP, 0.5)


## The mean wind over the stretch [param cell] of [param planet]'s sea now (planet frame, m/s): the weather's, a gust raising
## no other sea, or
## Nova's own (body/sea_wind_mps); rounded.
static func wind_of(planet: Planet, cell: int) -> Vector3:
	var data := planet.planet_data
	var up := middle_of(cell)
	var blows := planet.global_basis.inverse() * planet.wind_world_at(planet.to_global(up * (data.radius + data.sea_level())), true)
	var wind := rounded(blows, SeaWaves.anchor_for(up))  # the waves' own frame: two stretches side by side under one wind are one sea
	var forced := float(data.nova_relief.resolve(1, "body/sea_wind_mps")) if data.nova_relief != null else -1.0
	return wind if forced < 0.0 else wind.normalized() * maxf(forced, 0.01)


## The open water of the stretch [param cell] (m), over [param most] at most, in steps. It reads the relief far around: a worker's, kept.
static func fetch_of(data: PlanetData, cell: int, most: float) -> float:
	var key := [data.planet_name, cell]
	_mutex.lock()
	var open: float = _open.get(key, -1.0)
	_mutex.unlock()
	if open < 0.0:
		open = _open_water(data, cell)
		_mutex.lock()
		_open[key] = open
		_mutex.unlock()
	if open >= OPEN_M:
		return most
	return minf(LEAST_FETCH_M * pow(FETCH_STEP, roundf(log(maxf(open, LEAST_FETCH_M) / LEAST_FETCH_M) / log(FETCH_STEP))), most)


## Whether fetch_of answers at once for [param cell].
static func knows(data: PlanetData, cell: int) -> bool:
	_mutex.lock()
	var known := _open.has([data.planet_name, cell])
	_mutex.unlock()
	return known


## The widest seen from its middle and from four points around it: the middle of a stretch of coast may be inland.
static func _open_water(data: PlanetData, cell: int) -> float:
	var sea := data.sea_level()
	var middle := middle_of(cell)
	var off := 0.3 * HEALPix.pixel_side_length(CELL_NSIDE, data.radius)
	var axes := Planet.local_axes(middle)
	var wide := maxi(data.export_nside >> 2, 1)
	var best := 0.0
	for k: Vector2 in [Vector2.ZERO, Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		var from := (middle * (data.radius + sea) + ((axes[0] as Vector3) * k.x + (axes[1] as Vector3) * k.y) * off).normalized() \
				* (data.radius + sea)
		best = maxf(best, SeaNearPatch.open_water(from, func(d: Vector3, r: float) -> bool:
			var h := data._base_height_for_direction(d, -1, -1, Vector2i(-1, -1), null, data.export_nside if r < 12000.0 else wide)
			return is_nan(h) or h < sea))
		if best >= OPEN_M:
			break
	return best


## Makes the waves and the shore, from [param how]: "technique" (none: the displaced waves alone matter, as on a server), "quality", "chop",
## "shore", "irregular", "foam". A worker's.
func make(data: PlanetData, how: Dictionary) -> void:
	waves.configure(how.get("technique", SeaWaves.SHEET), how.quality, wind, dir, anchor, fetch, how.chop, 1)
	shore.irregular = how.irregular
	shore.beach_k = data.shore_constants() if data.shore_on() else PackedFloat64Array()
	shore.configure(waves, how.shore)
	if how.foam:
		foam = waves.foam_jacobian()


func same_as(other: SeaState) -> bool:
	return other != null and wind == other.wind and dir == other.dir and anchor == other.anchor and fetch == other.fetch
