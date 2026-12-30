@tool
class_name WaterWeather
extends ClimateWeather
## The weather of a planet with water: over the service's pressure systems and winds (ClimateWeather), where the clouds
## are, of what kind, and where it rains, as a pure function of the place and of the shared clock ([method rule_at]). The
## server and every player work out the same answer from the same numbers, so nothing more travels on the network.
##
## - The climate's map, month by month ([member season]), sets how often it rains at a place: over a long time as much water
##   falls as the map says. The month is the planet's own, from where it is on its orbit ([method month_at]).
## - The service's systems lift or sink the air there: fronts and depressions gather clouds and wind them round, highs clear
##   the sky, a deep low over a warm sea is a hurricane with its eye.
## - Five sizes of patches ([member patches]), carried by the wind and renewed, say where exactly.
## - The air has been stirred for days by the belts' winds, the great eddies and the systems ([method _stirred]): the patches are
##   read where the air came from, so they are drawn out in the streaks, folds and spirals one sees from orbit.
## - At most one great cyclone at a time, rare, with a calm eye (Cyclone): its own wind, over all the rest.
##
## The clouds drawn (CloudSky) read the very same rule on the graphics card, scenes/planet/clouds/cloud_rule.glslinc: change
## both together (test/unit/test_water_weather.gd holds this one's numbers).
##
## Beside ClimateWeather's keys a sample carries "cloud_cover" (0..1), "cloud_kind" (0 flat .. 1 thunderhead), "cloud_ice"
## (high ice clouds, 0..1), "storm" (0..1), "wet" (how wet the ground is, 0..1), and "precipitation_mm_h" is the rain that
## really falls at that place, not the whole front's.

const Cyclone := preload("res://scenes/planet/weather/cyclone.gd")
## Size of the patches (m), how long each lives (s) and how much it weighs.
const PATCH_M := [8.0e6, 1.6e6, 2.6e5, 4.8e4, 1.1e4]
const PATCH_S := [432000.0, 50400.0, 12600.0, 2700.0, 900.0]
const PATCH_W := [0.62, 0.62, 0.38, 0.20, 0.12]
## The fine patches repeat every few tens of kilometres: turned each its own way, their squares never line up.
const TURN_A := Basis(Vector3(0.36, 0.48, -0.8), Vector3(-0.8, 0.60, 0.0), Vector3(0.48, 0.64, 0.60))
const TURN_B := Basis(Vector3(0.6, 0.0, 0.8), Vector3(0.64, 0.6, -0.48), Vector3(-0.48, 0.8, 0.36))
## The stirring: how many steps back it is followed in, after how many the smallest patches and the middling ones are read, how
## long the belts have carried the air (s), how far each of the great eddies' waves has (rad), and the turn at a system's heart (rad).
const STIRS := 10
const STIR_SOON := 3
const STIR_LATE := 6
const BELTS_S := 259200.0
const EDDIES_RAD := 0.05
const SYSTEM_TURN := 5.3
## The great eddies' stream is a sum of waves: how many, the longest and the shortest (m), and how fast their phases slide (rad/s).
const WAVES := 12
const WAVE_M := Vector2(5.2e6, 1.04e6)
const WAVE_SLIDE := 1.1e-5
const PATCH_SIDE := 64
const EYE_KM := 26.0
const SYSTEMS_MOST := 40
const SQRT_E := 1.6487212707
const DAY_S := 86400.0
## The rain (mm/day) under which the ground is a desert: its dust still flies, its devils still turn.
const DESERT_MM := Vector2(0.45, 1.1)
## Rain falling that long ago (s) still wets the ground, and for how much.
const WET_AGO_S := [0.0, 420.0, 900.0, 1800.0, 3000.0]
const WET_SHARE := [1.0, 0.9, 0.65, 0.4, 0.2]
## What [method call_weather] can bring: lift, how hard it pours, wind (m/s), width (m), what it is to WeatherSampler.
const CALLED := {
	&"clear": [-1.6, 0.0, 3.0, 420000.0, &"anticyclone"],
	&"cloudy": [0.45, 0.06, 5.0, 300000.0, &"depression"],
	&"breaks": [-0.06, 0.0, 6.0, 300000.0, &"depression"],
	&"rain": [0.5, 0.58, 8.0, 160000.0, &"rain_front"],
	&"thunder": [0.7, 0.85, 13.0, 17000.0, &"depression"],
	&"storm": [1.0, 1.0, 27.0, 160000.0, &"depression"],
}
## The same for the great cyclone: how far from its eye's middle one stands (km), in the wall or in the calm.
const CALLED_CYCLONE := {&"cyclone": 62.0, &"eye": 6.0}

@export_group("Water weather")
## The climate's map: 12 months one under the other (January first), 360 x 180 each, north up, longitude -180 at the left. Red:
## the rain, sqrt(mm a day / 30); green: the share that falls as showers (0 steady rain .. 1 thunderstorms); blue: land.
@export var season: Texture2D
## The patches' noise: 64 x 64 x 64 in 8 x 8 squares, 4 fields, each a bell curve (value = z / 6 + 0.5), repeating.
@export var patches: Texture2D
## The month the planet is in when the star stands highest over its northern half (0 = January's middle .. 12): the season
## map's own convention.
@export_range(0.0, 12.0, 0.1) var north_summer_month := 6.6
## Whether the planet has its great cyclone now and then (Cyclone): one at most, rare, a thousand kilometres wide. Off: never one of
## its own; one can still be called in Nova.
@export var cyclones := true

var _season_px := PackedByteArray()
var _patch_px := PackedByteArray()
var _maps_mutex := Mutex.new()
var _called: Array = []
var _rule_kept: Rule = null
var _month_kept := Vector2(-1.0, 0.0)  # when it was worked out, the month
var _called_way := {}  # the cyclone called in (Cyclone.called), "name": the key it was called by
var _ways := {}  # the cyclones' ways: the number of the stretch of time -> Cyclone.track


## Everything the rule needs that is the same all over the planet at one instant.
class Rule:
	var t := 0.0
	var month := 0.0
	var sun_lon := 0.0
	var take_a: Array[Vector4] = []
	var take_b: Array[Vector4] = []
	var run: Array[Vector4] = []
	var wave: Array[Vector4] = []  # xyz: along it, radians on the unit sphere; w: its phase
	var at: Array[Vector4] = []
	var what: Array[Vector4] = []
	var storm: Cyclone.Storm = null  # the great cyclone, when there is one


## The maps as bytes, read once. False when the planet has none.
func maps_ready() -> bool:
	if not _patch_px.is_empty():
		return true
	if season == null or patches == null:
		return false
	_maps_mutex.lock()
	if _patch_px.is_empty():
		var s := season.get_image()
		var n := patches.get_image()
		for i: Image in [s, n]:
			if i.is_compressed():
				i.decompress()
			i.clear_mipmaps()
		s.convert(Image.FORMAT_RGBA8)
		n.convert(Image.FORMAT_RGBA8)
		_season_px = s.get_data()
		var side := PATCH_SIDE
		var atlas := n.get_data()
		var px := PackedByteArray()
		for z in side:
			for y in side:
				var from := ((z >> 3) * side + y) * n.get_width() * 4 + (z & 7) * side * 4
				px.append_array(atlas.slice(from, from + side * 4))
		_patch_px = px
	_maps_mutex.unlock()
	return true


## The season map and the patches as 3D textures' bytes (RGBA8): [360 x 180 x 12, 64 x 64 x 64].
func maps_bytes() -> Array:
	return [_season_px, _patch_px] if maps_ready() else []


## The month (0..12) [param planet] is in at [param t]: where the star is round it, the day it stands highest over the north
## being [member north_summer_month].
func month_at(planet: Planet, t: float) -> float:
	if planet == null or not planet.has_orbit():
		return north_summer_month
	if absf(_month_kept.x - t) < 60.0:
		return _month_kept.y
	var here := -planet.orbit_offset_at(t)
	var later := -planet.orbit_offset_at(t + 86400.0)
	# the axis leans towards -X in the frame of the orbit (Planet.spin_basis_at)
	var a := atan2(here.z, here.x)
	var turn := signf(angle_difference(a, atan2(later.z, later.x)))
	var month := fposmod(north_summer_month + 12.0 * angle_difference(PI, a) * turn / TAU, 12.0)
	_month_kept = Vector2(t, month)
	return month


## Weather called in at a place, for the view it is called from alone (Nova's keys, a test): one more system over the
## service's, read by everything as they are. [param kind]: a key of CALLED or of CALLED_CYCLONE; &"" sends it away.
func call_weather(kind: StringName, lon_deg: float, lat_deg: float) -> void:
	var made := []
	_called_way = {}
	if CALLED_CYCLONE.has(kind):
		var eye := WeatherRelief.moved(Vector2(lon_deg, lat_deg), Vector2(float(CALLED_CYCLONE[kind]) * 1000.0, 0.0), profile.radius_m)
		_called_way = Cyclone.called(now(), eye.x, eye.y)
		_called_way["name"] = kind
	if CALLED.has(kind):
		var c: Array = CALLED[kind]
		# under the strongest wind, a little off its middle
		var off := float(c[3]) * (0.75 if kind == &"storm" else 0.4 if kind == &"thunder" else 0.0) / profile.radius_m
		var at := WeatherRelief.moved(Vector2(lon_deg, lat_deg), Vector2(off * profile.radius_m, 0.0), profile.radius_m) \
				if off > 0.0 else Vector2(lon_deg, lat_deg)
		made.append({"id": "called", "name": str(kind), "kind": c[4], "lon": at.x, "lat": at.y, "sigma_m": float(c[3]),
			"intensity": 1.0, "pressure_anomaly_pa": -900.0 * float(c[0]), "wind_peak": float(c[2]), "dust_tau": 0.0,
			"precipitation_mm_h": 0.0, "humidity": 0.8, "called_lift": float(c[0]), "called_rain": float(c[1])})
	_called = made
	_rule_kept = null
	feed(_fed)


func called() -> StringName:
	return StringName(str(_called[0]["name"])) if not _called.is_empty() else StringName(_called_way.get("name", &""))


## The way of the great cyclone of these days (Cyclone.track), or of the one called in over this view; {} when there is none. The same
## for the server and for every player. Thread-safe.
func cyclone_way(planet: Planet, t: float) -> Dictionary:
	if not _called_way.is_empty():
		return _called_way
	if not cyclones or not maps_ready():
		return {}
	var cycle := floori(t / Cyclone.EVERY_S)
	_maps_mutex.lock()
	if not _ways.has(cycle):
		var kept := _month_kept
		var month := month_at(planet, (cycle + 0.5) * Cyclone.EVERY_S)
		_month_kept = kept
		_ways[cycle] = Cyclone.track(profile.weather_seed, cycle, profile.radius_m, climate_at.bind(month), belts,
				cos((month - north_summer_month) / 12.0 * TAU))
	var way: Dictionary = _ways[cycle]
	_maps_mutex.unlock()
	return way


## How the great cyclones have tried the trees at unit [param d] (Cyclone.trial): the one of these days, or the one before while what it
## threw down still lies. {}: no tree is down there. Thread-safe.
func trial_at(planet: Planet, d: Vector3, t: float) -> Dictionary:
	var best := {}
	for back: float in [0.0, Cyclone.EVERY_S]:
		var way := cyclone_way(planet, t - back)
		if way.is_empty() or (back > 0.0 and not _called_way.is_empty()):
			continue
		var got := Cyclone.trial(way, d, t, profile.radius_m)
		if not got.is_empty() and float(got.ago) < Cyclone.LIE_S + Cyclone.REGROW_S and float(got.top) > float(best.get("top", 0.0)):
			best = got
			best["way"] = way
	return best


func systems(planet: Planet) -> Array:
	var out := super.systems(planet)
	return out if _called.is_empty() else out + _called


## The rule's numbers at [param t], for the star over [param sun_lon_deg] and under [param live] systems.
func rule(planet: Planet, t: float, sun_lon_deg: float, live: Array) -> Rule:
	var r := Rule.new()
	r.t = t
	r.month = month_at(planet, t)
	r.sun_lon = deg_to_rad(sun_lon_deg)
	for i in PATCH_M.size():
		var life: float = PATCH_S[i]
		var takes: Array[Vector4] = []
		var run := Vector4(0.0, 0.0, 1.0 / float(PATCH_M[i]), PATCH_W[i])
		for k in 2:
			var ph := t / life + 0.5 * k
			var cycle := floorf(ph)
			var u := ph - cycle
			var add := 0.37 * k + 0.21 * i
			takes.append(Vector4(fposmod(cycle * 0.7548777 + add, 1.0), fposmod(cycle * 0.5698403 + add, 1.0),
					fposmod(cycle * 0.4385793 + add, 1.0), sin(PI * u)))
			run[k] = (u - 0.5) * life
		r.take_a.append(takes[0])
		r.take_b.append(takes[1])
		r.run.append(run)
	r.wave = waves_at(t)
	var radius := profile.radius_m
	r.storm = Cyclone.state(cyclone_way(planet, t), t, radius)
	for s: Dictionary in live:
		if r.at.size() >= SYSTEMS_MOST:
			break
		var kind: StringName = s["kind"]
		if kind == WeatherSampler.KIND_DUST_STORM:
			continue
		var lat := float(s["lat"])
		var c := HEALPix.lonlat2vec(float(s["lon"]), lat)
		var sr := float(s["sigma_m"]) / radius
		var low := kind != WeatherSampler.KIND_ANTICYCLONE
		var f := float(s["intensity"])
		var turn := (1.0 if low else -1.0) * (1.0 if lat >= 0.0 else -1.0)
		var peak := float(s["wind_peak"]) * f
		var eye := 0.0
		var lift := f if low else -f
		if s.has("called_lift"):
			lift = float(s["called_lift"])
			eye = -float(s["called_rain"])
		elif low:
			eye = smoothstep(12.0, 24.0, peak) * smoothstep(4.0, 9.0, absf(lat)) * (1.0 - smoothstep(32.0, 40.0, absf(lat)))
		r.at.append(Vector4(c.x, c.y, c.z, 1.0 / (sr * sr)))
		r.what.append(Vector4(lift, -turn * SYSTEM_TURN * minf(f * 1.4, 1.0), peak * SQRT_E / sr * turn, eye))
	return r


## The great eddies' waves at [param t]: spread all round, their phases sliding slowly.
func waves_at(t: float) -> Array[Vector4]:
	var out: Array[Vector4] = []
	for j in WAVES:
		var y := 1.0 - 2.0 * (j + 0.5) / WAVES
		var a := 2.39996 * 5.0 * j + 0.7
		var side := sqrt(1.0 - y * y)
		var k := TAU * profile.radius_m / (WAVE_M.x * pow(WAVE_M.y / WAVE_M.x, float(j) / (WAVES - 1)))
		var slide := WAVE_SLIDE * (0.6 + 0.8 * fposmod(j * 0.618034, 1.0)) * (1.0 if j % 2 == 0 else -1.0)
		out.append(Vector4(side * cos(a) * k, y * k, side * sin(a) * k, fposmod(TAU * j * 0.7548777 + slide * t, TAU)))
	return out


## The rule's numbers now over [param planet], kept a second.
func rule_now(planet: Planet) -> Rule:
	var t := now()
	var kept := _rule_kept
	if kept != null and absf(kept.t - t) < 1.0:
		return kept
	kept = rule(planet, t, sun_over(planet).x, systems(planet))
	_rule_kept = kept
	return kept


static func _bell(z: float) -> float:
	return 0.5 * (1.0 + signf(z) * sqrt(1.0 - exp(-0.63662 * z * z)))


static func _bump(x: float, at: float, wide: float) -> float:
	var k := (x - at) / wide
	return exp(-k * k)


## The belts' wind over a latitude (degrees): towards the east, towards the north (m/s).
static func belts(lat: float) -> Vector2:
	var a := absf(lat)
	return Vector2(9.0 * _bump(a, 48.0, 13.0) - 6.5 * _bump(a, 0.0, 20.0) - 3.0 * _bump(a, 80.0, 10.0),
			signf(lat) * (1.2 * _bump(a, 48.0, 12.0) - 1.5 * _bump(a, 12.0, 8.0)))


## Where the air over [param d] was: a while ago, longer ago, and when the stirring began.
func _stirred(d: Vector3, r: Rule) -> PackedVector3Array:
	var out := PackedVector3Array()
	var p := d
	var far := BELTS_S / (STIRS * profile.radius_m)
	for s in STIRS:
		var lat := rad_to_deg(asin(clampf(p.y, -1.0, 1.0)))
		var east := Vector3(p.z, 0.0, -p.x) / maxf(sqrt(p.x * p.x + p.z * p.z), 0.05)
		var b := belts(lat) * far
		var g := Vector3.ZERO
		for w in r.wave:
			var k := Vector3(w.x, w.y, w.z)
			g += k * (cos(k.dot(p) + w.w) / k.length())
		var strong := EDDIES_RAD / STIRS * (0.45 + 0.55 * smoothstep(8.0, 35.0, absf(lat)))
		p = (p - east * b.x - p.cross(east) * b.y - p.cross(g) * strong).normalized()
		for i in r.at.size():
			var c := r.at[i]
			var middle := Vector3(c.x, c.y, c.z)
			var x2 := (p - middle).length_squared() * c.w
			if x2 < 14.0:
				p = p.rotated(middle, r.what[i].y / STIRS * exp(-0.5 * x2))
		if s == STIR_SOON - 1 or s == STIR_LATE - 1:
			out.append(p)
	out.append(p)
	return out


## A field of the patches' noise at [param p] (periods), as a bell curve's z.
func _patch(p: Vector3, field: int) -> float:
	var x := fposmod(p.x, 1.0) * 64.0 - 0.5
	var y := fposmod(p.y, 1.0) * 64.0 - 0.5
	var z := fposmod(p.z, 1.0) * 64.0 - 0.5
	var ix := floori(x)
	var iy := floori(y)
	var iz := floori(z)
	var fx := x - ix
	var fy := y - iy
	var x0 := (ix & 63) * 4 + field
	var x1 := ((ix + 1) & 63) * 4 + field
	var y0 := (iy & 63) * 256
	var y1 := ((iy + 1) & 63) * 256
	var a := (iz & 63) * 16384
	var b := ((iz + 1) & 63) * 16384
	var px := _patch_px
	var low := lerpf(lerpf(px[a + y0 + x0], px[a + y0 + x1], fx), lerpf(px[a + y1 + x0], px[a + y1 + x1], fx), fy)
	var high := lerpf(lerpf(px[b + y0 + x0], px[b + y0 + x1], fx), lerpf(px[b + y1 + x0], px[b + y1 + x1], fx), fy)
	return lerpf(low, high, z - iz) / 255.0 * 6.0 - 3.0


## The climate of a place in [param month]: [rain mm/day, share of showers, land].
func climate_at(lon_deg: float, lat_deg: float, month: float) -> Vector3:
	if not maps_ready():
		return Vector3.ZERO
	var x := lon_deg + 179.5
	var y := clampf(89.5 - lat_deg, 0.0, 179.0)
	var ix := floori(x)
	var iy := mini(floori(y), 178)
	var m := floori(month)
	var out := Vector3.ZERO
	for k in 8:
		var w := ((x - ix) if k & 1 else 1.0 - (x - ix)) * ((y - iy) if k & 2 else 1.0 - (y - iy)) \
				* ((month - m) if k & 4 else 1.0 - (month - m))
		if w <= 0.0:
			continue
		var o := (posmod(m + (k >> 2), 12) * 180 + iy + ((k >> 1) & 1)) * 1440 + posmod(ix + (k & 1), 360) * 4
		out += Vector3(_season_px[o], _season_px[o + 1], _season_px[o + 2]) * (w / 255.0)
	return Vector3(out.x * out.x * 30.0, out.y, out.z)


## The sky over a place (unit direction from the planet's centre, its own frame) under the numbers [param r]:
## (cover 0..1, kind 0 flat .. 1 thunderhead, rain mm/h, high ice clouds 0..1). The twin of weather_rule (cloud_rule.glslinc),
## whose cover also says how far over a full sky it is, or how far from any cloud.
func rule_at(d: Vector3, r: Rule) -> Vector4:
	if not maps_ready():
		return Vector4.ZERO
	var lat := rad_to_deg(asin(clampf(d.y, -1.0, 1.0)))
	var lon := atan2(-d.z, d.x)
	var clim := climate_at(rad_to_deg(lon), lat, r.month)
	var showers := clim.y
	var land := clim.z
	var east := Vector3(-sin(lon), 0.0, -cos(lon))
	var north := d.cross(east)
	var belt := belts(lat)
	var band := east * belt.x + north * belt.y
	var wind := band
	var lift := 0.0
	var eye := 0.0
	var wall := 0.0
	var sure := 0.0
	for i in r.at.size():
		var s := r.at[i]
		var c := Vector3(s.x, s.y, s.z)
		var r2 := (d - c).length_squared()
		var x2 := r2 * s.w
		if x2 > 14.0:
			continue
		var w := r.what[i]
		var g := exp(-0.5 * x2)
		lift += w.x * g
		wind += c.cross(d) * (w.z * g)
		if w.w > 0.0:
			var km := sqrt(r2) * profile.radius_m * 0.001
			eye = maxf(eye, w.w * (1.0 - smoothstep(EYE_KM - 8.0, EYE_KM + 8.0, km)))
			var k := (km - 60.0) / 45.0
			var q := km / 240.0
			wall = maxf(wall, w.w * (exp(-k * k) + 0.8 * exp(-q * q)))
		elif w.w < 0.0:
			wall = maxf(wall, -w.w * g)
			sure = maxf(sure, -w.w * g)
	var gyre := Cyclone.sky(r.storm, d, profile.radius_m) if r.storm != null else []
	var tops := 1.0
	var shield := 0.0
	var came := d
	var small := Vector3.ZERO
	if not gyre.is_empty():
		wall = maxf(wall, gyre[0])
		eye = maxf(eye, gyre[1])
		shield = gyre[2]
		lift += 1.2 * float(gyre[0]) - 1.3 * float(gyre[3])
		showers = lerpf(showers, 1.0, gyre[0])
		tops = gyre[4]
		came = gyre[5]
		small = gyre[6] - came
	var was := _stirred(came, r)
	was[0] += small
	was[1] += small
	var from: Array[Vector3] = [was[2], was[2], was[1], TURN_A * was[0], TURN_B * was[0]]
	var z := 0.0
	var norm := 0.0
	var wide := Vector2.ZERO
	for i in PATCH_M.size():
		var v := band * 0.5 if i == 0 else wind
		var run := r.run[i]
		if i > 2:
			v = TURN_A * v if i == 3 else TURN_B * v
		var at := from[i] * (profile.radius_m * run.z)
		var ta := r.take_a[i]
		var tb := r.take_b[i]
		var s := ta.w * _patch(at - v * (run.x * run.z) + Vector3(ta.x, ta.y, ta.z), i & 3) \
				+ tb.w * _patch(at - v * (run.y * run.z) + Vector3(tb.x, tb.y, tb.z), i & 3)
		if i < 2:
			wide[i] = s
		z += run.w * s
		norm += run.w * run.w
	z = maxf(z / sqrt(norm) + 1.6 * wall, 1.9 * sure)
	var u := _bell(z)
	var day := 1.0 + showers * (land * 0.85 - 0.15) * cos(lon - r.sun_lon - 1.1780972)
	var hard := 1.0 + 2.2 * showers
	var often := maxf(clampf(clim.x / 24.0 / hard * exp(2.2 * lift - 0.1) * day, 0.0, 0.7), 0.75 * minf(wall * 1.4, 1.0))
	var cloudy := clampf(0.10 + 0.60 * clim.x / (clim.x + 2.2) + 0.12 * (1.0 - land) + 0.45 * lift, 0.03, 0.84)
	cloudy = maxf(cloudy, minf(often * 1.7, 0.92))
	var x := clampf((u - 1.0 + often) / maxf(often, 1e-4), 0.0, 1.0) * (1.0 - eye)
	var rain := 5.0 * hard * x * x * x * x * (1.0 + 2.0 * wall)
	var cover := maxf(clampf((u - 1.0 + cloudy) / (cloudy * 0.6), 0.0, 1.0), smoothstep(0.0, 0.12, x)) * (1.0 - eye)
	var kind := maxf((0.18 + 0.2 * showers) * (0.6 + 0.4 * cover), smoothstep(0.0, 0.5, x) * (0.55 + 0.45 * showers))
	kind = minf(kind, lerpf(0.2, 1.0, tops))
	# the high ice, drawn out in fibres by all the stirring
	var thin := was[2] * (profile.radius_m / float(PATCH_M[2]))
	var o := r.take_a[0]
	var fibres := 0.22 * _patch(thin * 0.7 + Vector3(o.x, o.y, o.z), 2) + 0.15 * _patch(thin * 2.3 + Vector3(o.y, o.z, o.x), 3) \
			+ 0.12 * _patch(TURN_A * thin * 6.1 + Vector3(o.z, o.x, o.y), 0)
	var ice := clampf(maxf(_bell(0.75 * wide.x + 0.66 * wide.y) * 1.5 - 0.72 + 0.7 * lift, shield) + fibres, 0.0, 1.0) * (1.0 - eye)
	return Vector4(cover, kind, rain, ice)


## How much of a thunderstorm the sky [param w] (rule_at's) is, 0..1.
static func storm_of(w: Vector4) -> float:
	return smoothstep(0.55, 0.85, w.y) * smoothstep(1.5, 7.0, w.z)


## How wet the ground is at a place now (0 dry .. 1 streaming): the rain of the last hour, the last minutes most. The rule run
## at earlier times under today's systems, so the answer is the same for everyone.
func wet_at(planet: Planet, d: Vector3) -> float:
	var t := now()
	var live := systems(planet)
	var sun := sun_over(planet).x
	var wet := 0.0
	for i in WET_AGO_S.size():
		var ago: float = WET_AGO_S[i]
		var w := rule_at(d, rule(planet, t - ago, sun + ago / DAY_S * 360.0, live))
		wet = maxf(wet, float(WET_SHARE[i]) * smoothstep(0.05, 2.0, w.z))
	return wet


## How far a place is a desert (0..1): where the wind still lifts dust.
func desert_at(lon_deg: float, lat_deg: float, month: float) -> float:
	var clim := climate_at(lon_deg, lat_deg, month)
	return (1.0 - smoothstep(DESERT_MM.x, DESERT_MM.y, clim.x)) * smoothstep(0.5, 0.9, clim.z)


func sample_at(lon_deg: float, lat_deg: float, altitude_m: float, decl_deg: float, substellar_lon_deg: float,
		live: Array, field: Array = [], t: float = 0.0) -> Dictionary:
	var out := super.sample_at(lon_deg, lat_deg, altitude_m, decl_deg, substellar_lon_deg, live, field, t)
	if not maps_ready():
		return out
	var r := _rule_kept
	if r == null or absf(r.t - now()) >= 1.0:
		return out if r == null else _with_water(out, lon_deg, lat_deg, r)
	return _with_water(out, lon_deg, lat_deg, r)


func _with_water(out: Dictionary, lon_deg: float, lat_deg: float, r: Rule) -> Dictionary:
	var w := rule_at(HEALPix.lonlat2vec(lon_deg, lat_deg), r)
	var storm := storm_of(w)
	out["cloud_cover"] = w.x
	out["cloud_kind"] = w.y
	out["cloud_ice"] = w.w
	out["precipitation_mm_h"] = w.z
	out["storm"] = storm
	out["humidity"] = clampf(maxf(float(out.get("humidity", 0.0)), 0.45 + 0.35 * w.x + 0.2 * smoothstep(0.0, 1.0, w.z)), 0.0, 1.0)
	# the cold air a storm pours out, along the wind there is
	var gust := 1.0 + 0.6 * storm
	for key: String in ["wind_east_m_s", "wind_north_m_s", "wind_speed_m_s"]:
		out[key] = float(out[key]) * gust
	if r.storm != null:
		_with_cyclone(out, lon_deg, lat_deg, r.storm)
	var dry := desert_at(lon_deg, lat_deg, r.month) * (1.0 - smoothstep(0.02, 0.3, w.z))
	out["dust_tau"] = float(out.get("dust_tau", 0.0)) * dry
	out["lift_threshold_m_s"] = profile.v10_threshold_m_s / dry if dry > 0.05 else 1000.0
	if w.z > 0.05:
		out["visibility_m"] = minf(float(out.get("visibility_m", 1.0e6)), 3.912 / (1.15e-4 * pow(w.z, 0.67)))
	return out


## The great cyclone's own wind there, over the sampler's ceiling ("wind_most_m_s" is its own), its pressure, and where it is:
## "cyclone_km" from its eye's middle, "cyclone_to_deg" the way to it (0: north, clockwise).
func _with_cyclone(out: Dictionary, lon_deg: float, lat_deg: float, storm: Cyclone.Storm) -> void:
	var d := HEALPix.lonlat2vec(lon_deg, lat_deg)
	var axes := WeatherSampler.local_axes(lon_deg, lat_deg)
	var to := storm.eye - d
	var km := 2.0 * asin(minf(to.length() * 0.5, 1.0)) * profile.radius_m * 0.001
	out["cyclone_km"] = km
	out["cyclone_to_deg"] = fposmod(rad_to_deg(atan2(to.dot(axes[0]), to.dot(axes[1]))), 360.0)
	if km > Cyclone.BLOWS_KM:
		return
	var blown := Cyclone.wind(storm, d, profile.radius_m)
	var still := Cyclone.lets_through(storm, d, profile.radius_m)
	var wind := Vector2(out["wind_east_m_s"], out["wind_north_m_s"]) * still + Vector2(blown.dot(axes[0]), blown.dot(axes[1]))
	out["wind_east_m_s"] = wind.x
	out["wind_north_m_s"] = wind.y
	out["wind_speed_m_s"] = wind.length()
	out["wind_from_deg"] = WeatherSampler.wind_from_deg(wind.x, wind.y)
	out["wind_most_m_s"] = maxf(profile.wind_scale_max_ms, Cyclone.PEAK_M_S * storm.strength * (1.0 + WeatherLocal.GUST_SWING))
	var drop := Cyclone.DROP_PA * storm.strength * exp(-km / 110.0)
	out["pressure_pa"] = float(out["pressure_pa"]) - drop
	out["pressure_anomaly_pa"] = float(out["pressure_anomaly_pa"]) - drop


func _regional(planet: Planet, local_dir: Vector3) -> Dictionary:
	if profile != null and maps_ready():
		rule_now(planet)
	return super._regional(planet, local_dir)


## Dust devils and dust walls: over the deserts only.
func computed_devils(lonlat: Vector2, range_m: float, t: float, sun: Vector2, live: Array, field: Array = [],
		ground_share: Callable = Callable()) -> Array:
	if desert_at(lonlat.x, lonlat.y, _month_kept.y) < 0.5:
		return []
	return super.computed_devils(lonlat, range_m, t, sun, live, field, ground_share)


func computed_walls_at(planet: Planet, lonlat: Vector2, t: float, hours_ahead: float = 0.0, wait: bool = true) -> Array:
	if desert_at(lonlat.x, lonlat.y, _month_kept.y) < 0.5:
		return []
	return super.computed_walls_at(planet, lonlat, t, hours_ahead, wait)
