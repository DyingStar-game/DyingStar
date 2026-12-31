extends RefCounted
## The great cyclone of a planet with water (WaterWeather): at most one at a time, rare, a thousand kilometres wide, with a calm
## eye. Where it is and how strong follow from the planet's seed and the shared clock alone ([method track], [method state]): the
## server and every player find the same storm in the same place, and nothing about it travels on the network.
##
## It is born over a warm sea in the summer half of the planet, drifts west and towards the pole with the belts' winds, bends back
## east past the tropics, and starves over land and over cold water. What it does:
## - its wind ([method wind]): none in the eye, the strongest in the wall round it, less and less outwards;
## - its clouds and its rain: WaterWeather.rule_at reads [method sky]; the clouds' shaders read the twin, cloud_cyclone.glslinc
##   (change both together);
## - the trees it throws down ([method trial], [method hold]): each stands up to a wind of its own, so which ones are down follows
##   from the strongest wind the place has had so far. The forest's shader (foliage_cull.glsl, blown) and the server's colliders
##   (NovaRockCollision) hold it to the same number.
## Pure functions; loaded by path (no class_name).

const Hash := preload("res://scenes/planet/weather/weather_hash.gd")

## One storm at most in each stretch of this long (s), and how long it lives (s).
const EVERY_S := 1209600.0
const LIVES_S := 518400.0
## Its way is worked out by steps of this long (s).
const STEP_S := 7200.0
## The sustained wind in the wall of a full-grown one (m/s), and how far out it still blows (km).
const PEAK_M_S := 65.0
const BLOWS_KM := 1000.0
## The eye's radius, where the wind is strongest, how far its clouds go (km).
const EYE_KM := 30.0
const WALL_KM := 50.0
const REACH_KM := 860.0
## How much lower the air presses in the eye of a full-grown one (Pa).
const DROP_PA := 9500.0
## The wind goes in as it goes round: by this much (rad) outside the wall.
const INWARD := 0.36
## How tightly the arms are wound (rad for each e-fold of the distance), what share of it the small clouds are drawn out by (they live
## too short a time for more), and how fast the arms go round (rad/s).
const WOUND := 4.6
const SMALL := 0.45
const ARMS_TURN := 1.3e-4
## How long it takes to grow over a warm sea and to die over land (s).
const GROWS_S := 72000.0
const DIES_S := 130000.0
## The sustained wind (m/s) the weakest tree falls to, and how much more the strongest stands.
const HOLD_LEAST := 27.0
const HOLD_MORE := 56.0
## The trees it threw down lie that long (s), then the forest grows again over that long.
const LIE_S := 777600.0
const REGROW_S := 259200.0
## How far off the wind is looked at to tell how it changes from place to place (m), and how long before to tell how fast it rose (s).
const SLOPE_ARM_M := 2000.0
const RATE_OVER_S := 0.05
## One called in (WaterWeather.call_weather) comes up in this long (s).
const CALLED_S := 60.0


## The storm at one instant: the eye (unit vector), how strong (0..1), which way it turns (1: against the clock seen from above, the
## northern half), its arms' phase (rad), how fast it goes (m/s, the planet's axes).
class Storm:
	var eye := Vector3.ZERO
	var strength := 0.0
	var spin := 1.0
	var phase := 0.0
	var goes := Vector3.ZERO


## The way of the storm of the [param cycle]-th stretch: {born, step_s, eyes (a unit vector a step), strengths, spin}, {} when none is
## born. [param climate]: Callable(lon_deg, lat_deg) -> Vector3, WaterWeather.climate_at that season (z: land); [param belts]: the
## belts' wind, Callable(lat_deg) -> Vector2 (m/s); [param north_summer]: 1 at the height of the northern summer, -1 of the southern.
static func track(sky_seed: int, cycle: int, radius: float, climate: Callable, belts: Callable, north_summer: float) -> Dictionary:
	var born := (cycle + Hash.unit(Hash.mix(sky_seed, cycle, 0, 77)) * (1.0 - LIVES_S / EVERY_S)) * EVERY_S
	var first := {}
	for k in 64:
		var side := 1.0 if Hash.unit(Hash.mix(sky_seed, cycle, k, 78)) < 0.5 + 0.45 * north_summer else -1.0
		var lon := Hash.unit(Hash.mix(sky_seed, cycle, k, 79)) * 360.0 - 180.0
		var lat := side * lerpf(9.0, 17.0, Hash.unit(Hash.mix(sky_seed, cycle, k, 80)))
		var land := 0.0
		for off: Vector2 in [Vector2.ZERO, Vector2(3, 0), Vector2(-3, 0), Vector2(0, 3), Vector2(0, -3)]:
			land = maxf(land, (climate.call(lon + off.x, lat + off.y) as Vector3).z)
		if land > 0.1:
			continue
		var one := _way(born, lon, lat, side, radius, climate, belts, Hash.unit(Hash.mix(sky_seed, cycle, k, 81)) * TAU)
		if first.is_empty():
			first = one
		if one.lands:  # one that comes ashore at its strongest, when the season has one
			return one
	return first


static func _way(born: float, lon: float, lat: float, side: float, radius: float, climate: Callable, belts: Callable,
		sway: float) -> Dictionary:
	var eyes := PackedVector3Array()
	var strengths := PackedFloat32Array()
	var s := 0.12
	var ashore := 0.0
	var m := rad_to_deg(1.0) / radius
	for i in ceili(LIVES_S / STEP_S) + 1:
		eyes.append(_vec(lon, lat))
		strengths.append(s)
		var belt: Vector2 = belts.call(lat)
		var goes := Vector2(1.5 * belt.x - 1.6 + 0.9 * sin(sway + i * 0.23), side * (2.3 + 0.8 * sin(sway * 1.7 + i * 0.17)))
		var land := smoothstep(0.35, 0.65, (climate.call(lon, lat) as Vector3).z)
		var warm := (1.0 - smoothstep(24.0, 37.0, absf(lat))) * (1.0 - smoothstep(LIVES_S * 0.8, LIVES_S * 0.95, i * STEP_S))
		s = lerpf(s + (warm - s) * STEP_S / GROWS_S, s - s * STEP_S / DIES_S, land)
		if land > 0.5 and s > 0.75:
			ashore += STEP_S
		lon += goes.x * STEP_S * m / cos(deg_to_rad(lat))
		lat += goes.y * STEP_S * m
	strengths[strengths.size() - 1] = 0.0
	return {"born": born, "step_s": STEP_S, "eyes": eyes, "strengths": strengths, "spin": side, "lands": ashore >= 36000.0}


## A storm called in over (lon, lat) at [param t]: it comes up in CALLED_S and stays there.
static func called(t: float, lon: float, lat: float) -> Dictionary:
	var eye := _vec(lon, lat)
	return {"born": t, "step_s": CALLED_S, "eyes": PackedVector3Array([eye, eye]), "strengths": PackedFloat32Array([0.0, 1.0]),
			"spin": 1.0 if lat >= 0.0 else -1.0, "stays": true}


static func _vec(lon: float, lat: float) -> Vector3:
	var lo := deg_to_rad(lon)
	var la := deg_to_rad(lat)
	return Vector3(cos(la) * cos(lo), sin(la), -cos(la) * sin(lo))


## How long after its birth the storm of [param way] is at [param t] (s). A called one is never before its birth: the clock it was
## called at may have been set back since.
static func _age(way: Dictionary, t: float) -> float:
	return absf(t - float(way.born)) if way.has("stays") else t - float(way.born)


## The storm of [param way] at [param t], null when there is none.
static func state(way: Dictionary, t: float, radius: float) -> Storm:
	if way.is_empty():
		return null
	var eyes: PackedVector3Array = way.eyes
	var x := _age(way, t) / float(way.step_s)
	var last := eyes.size() - 1
	if way.has("stays"):
		x = minf(x, last)
	if x < 0.0 or x > last:
		return null
	var i := mini(floori(x), last - 1)
	var out := Storm.new()
	out.eye = eyes[i].lerp(eyes[i + 1], x - i).normalized()
	out.strength = lerpf(way.strengths[i], way.strengths[i + 1], x - i)
	out.spin = way.spin
	out.phase = fposmod(t * ARMS_TURN, TAU)
	out.goes = (eyes[i + 1] - eyes[i]) * (radius / float(way.step_s))
	return out if out.strength > 0.01 else null


## The share of its strongest wind [param km] from the eye's middle.
static func blows(km: float) -> float:
	var x := km / WALL_KM
	return x * x * x if x < 1.0 else pow(x, -0.55) * (1.0 - smoothstep(0.45, 1.0, km / BLOWS_KM))


## What [param storm] adds to the wind at unit [param d] (m/s, the planet's axes, along the ground).
static func wind(storm: Storm, d: Vector3, radius: float) -> Vector3:
	var km := storm.eye.distance_to(d) * radius * 0.001
	if km > BLOWS_KM or km < 0.01:
		return Vector3.ZERO
	var share := blows(km)
	var turning := storm.eye.cross(d).normalized() * storm.spin
	var into := (storm.eye - d * d.dot(storm.eye)).normalized() * (INWARD * smoothstep(0.6, 1.3, km / WALL_KM))
	return (turning + into).normalized() * (PEAK_M_S * storm.strength * share) + storm.goes * share


## What is left there of the wind there was: none in the eye.
static func lets_through(storm: Storm, d: Vector3, radius: float) -> float:
	var km := storm.eye.distance_to(d) * radius * 0.001
	return 1.0 - smoothstep(0.3, 0.8, storm.strength) * (1.0 - smoothstep(EYE_KM, WALL_KM * 2.0, km))


## The storm's sky at unit [param d], cloud_cyclone.glslinc's twin: [how hard it pours there 0..1, its eye, its high ice, how much it
## clears the sky between its arms, how high its towers may go 0..1, where the air came from, where its small clouds did]. [] far from it.
static func sky(storm: Storm, d: Vector3, radius: float) -> Array:
	var km := storm.eye.distance_to(d) * radius * 0.001
	if km >= REACH_KM:
		return []
	var r := km / REACH_KM
	var s := storm.strength
	var wound := WOUND * (log((r + 0.03) / 1.03) + 0.49 * (1.0 - r * r))
	var c := storm.eye
	var away := d - c
	var east := Vector3(c.z, 0.0, -c.x).normalized()
	var turn := atan2(away.dot(c.cross(east)), away.dot(east)) * storm.spin + wound
	var slow := storm.phase
	var arms := smoothstep(0.12, 0.88, 0.5 + 0.5 * cos(2.0 * turn - slow + 1.1 * sin(turn - slow + 2.1) + 0.5 * sin(3.0 * turn - slow))) \
			* (0.80 + 0.20 * sin(turn - slow))
	var k := (km - EYE_KM - 16.0) / 16.0
	var deep := maxf(maxf(exp(-k * k), (0.66 + 0.16 * arms) * (1.0 - smoothstep(0.13, 0.42, r))),
			0.60 * arms * smoothstep(0.1, 0.25, r) * (1.0 - smoothstep(0.45, 1.0, r)))
	var clear := 0.7 * (1.0 - arms) * smoothstep(0.28, 0.5, r) * (1.0 - smoothstep(0.6, 1.0, r))
	var formed := smoothstep(0.35, 0.65, s)
	return [deep * s, formed * (1.0 - smoothstep(EYE_KM - 6.0, EYE_KM + 5.0, km)), s * (1.0 - smoothstep(0.30, 0.95, r)), clear * s,
			lerpf(1.0, smoothstep(EYE_KM - 2.0, EYE_KM + 18.0, km), formed), d.rotated(c, storm.spin * wound),
			d.rotated(c, storm.spin * wound * SMALL)]


## The strongest sustained wind (m/s) [param way]'s storm has blown at unit [param d] up to [param t], and how long ago (s): what the
## trees there had to stand. (0, 0): nothing yet.
static func strongest(way: Dictionary, d: Vector3, t: float, radius: float) -> Vector2:
	var out := Vector2.ZERO
	if way.is_empty():
		return out
	var eyes: PackedVector3Array = way.eyes
	var step := float(way.step_s)
	var age := _age(way, t)
	var reach := BLOWS_KM * 1200.0 / radius
	for i in eyes.size() - 1:
		var over := age - i * step
		if over <= 0.0:
			break
		var a := eyes[i]
		if a.distance_to(d) > reach:
			continue
		var u := minf(over / step, 1.0)
		var s0: float = way.strengths[i]
		var s1 := lerpf(s0, way.strengths[i + 1], u)
		# the nearest it came on that stretch and the farthest it was: the wall went by when it is between them
		var ab := a.lerp(eyes[i + 1], u) - a
		var near := clampf((d - a).dot(ab) / ab.length_squared(), 0.0, 1.0) if ab.length_squared() > 1e-14 else float(s1 > s0)
		var least := d.distance_to(a + ab * near)
		var most := maxf(d.distance_to(a), d.distance_to(a + ab))
		var hard := PEAK_M_S * blows(clampf(WALL_KM, least * radius * 0.001, most * radius * 0.001)) * lerpf(s0, s1, near)
		if hard >= out.x:
			out = Vector2(hard, over - near * u * step)
	return out


## How the wind has tried the trees round unit [param d] by [param t]: {} when it has not, else {top (the strongest sustained wind so
## far, m/s), slope (how that changes from place to place, m/s a metre, the planet's axes), rate (how fast it rose as it was reached,
## m/s a second), ago (how long since then, s; 0: it still rises)}. A tree that stands up to h went down ago + (top - h) / rate ago.
static func trial(way: Dictionary, d: Vector3, t: float, radius: float) -> Dictionary:
	var got := strongest(way, d, t, radius)
	if got.x <= 0.0:
		return {}
	var east := Vector3(d.z, 0.0, -d.x).normalized()
	var slope := Vector3.ZERO
	for axis: Vector3 in [east, d.cross(east)]:
		slope += axis * ((strongest(way, (d + axis * (SLOPE_ARM_M / radius)).normalized(), t, radius).x - got.x) / SLOPE_ARM_M)
	var before := strongest(way, d, t - got.y - RATE_OVER_S, radius).x
	return {"top": got.x, "slope": slope, "rate": maxf((got.x - before) / RATE_OVER_S, 1e-5), "ago": got.y}


## The strongest wind so far and how long since it was reached, [param since] s after [param asked] (a [method trial]) and [param off]
## metres from there; [param most]: the strongest it will ever be. Between two trials every fall goes on evenly.
static func tried(asked: Dictionary, since: float, off: Vector3, most: float) -> Vector2:
	var top: float = asked.top
	var ago := float(asked.ago) + since
	if float(asked.ago) < 0.01:  # it still rises, up to there
		top = minf(top + float(asked.rate) * since, maxf(top, most))
		ago -= (top - float(asked.top)) / float(asked.rate)
	return Vector2(top + (asked.slope as Vector3).dot(off), ago)


## Which way the trees fall at unit [param d]: {first, last (unit vectors: the first ones', the last ones'), most (the strongest wind it
## will ever blow there, m/s)}. From the storm's whole way, past and to come: a tree that is down does not turn as the storm goes on.
static func falls(way: Dictionary, d: Vector3, radius: float) -> Dictionary:
	var eyes: PackedVector3Array = way.eyes
	var first := Vector3.ZERO
	var last := Vector3.ZERO
	var most := 0.0
	for i in eyes.size() * 4 - 3:
		@warning_ignore("integer_division")
		var k := mini(i / 4, eyes.size() - 2)
		var u := i / 4.0 - k
		var c := eyes[k].lerp(eyes[k + 1], u).normalized()
		var km := c.distance_to(d) * radius * 0.001
		if km > BLOWS_KM:
			continue
		var hard: float = PEAK_M_S * blows(km) * lerpf(way.strengths[k], way.strengths[k + 1], u)
		var to := c.cross(d).normalized() * float(way.spin)
		if hard > HOLD_LEAST * 0.8 and first == Vector3.ZERO:
			first = to
		if hard > most:
			most = hard
			last = to
	return {"first": first if first != Vector3.ZERO else last, "last": last, "most": most}


## A number drawn from a plant's own axes, the same whatever block it lies in (foliage_cull.glsl, laid_key and rand: the same bits).
static func _drawn(xx: float, zz: float, salt: int) -> float:
	var held := PackedFloat32Array([xx + 8.0, zz + 8.0])  # as the card rounds them
	var key := (int(held[0] * 4096.0) ^ ((int(held[1] * 4096.0) << 13) & 0xFFFFFFFF)) ^ salt
	var x := (key * 747796405 + 2891336453) & 0xFFFFFFFF
	x = ((((x >> ((x >> 28) + 4)) ^ x) & 0xFFFFFFFF) * 277803737) & 0xFFFFFFFF
	return float((x >> 22) ^ x) / 4294967295.0


## The sustained wind (m/s) the tree laid with [param axes] stands up to (foliage_cull.glsl, blown: the same number).
static func hold(axes: Basis) -> float:
	return HOLD_LEAST + HOLD_MORE * _drawn(axes.x.x, axes.z.z, 0x51ED270B)
