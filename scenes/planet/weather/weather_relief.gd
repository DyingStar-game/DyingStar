class_name WeatherRelief
extends RefCounted
## The weather the relief and the day make, laid over the weather service's (WeatherSampler fed with the
## service's systems): the local phenomena of the report « De l'atmosphère de Sandbox ».
##
## The service decides the weather; these are deduced from it. A devil stands where the wind the service
## gives is weak and its sky clear of a storm's dust; a wall runs with the wind the service gives where it
## falls, and does not when that wind holds it under the speed that lifts dust (`air_of`).
##
## - Plateau breeze: the air climbs the slopes toward the warm plateaus by day (most at BREEZE_PEAK_H) and
##   drains down them at night, weaker. Past the polar edge it drains all day (polar slope winds).
## - Lee gusts: in the westerlies, the wind tumbling down behind a massif blows harder, in gusts.
## - Permanent haze: the corundum dust the trades keep in the air between two altitudes.
## - Dust devils: whirls a few minutes long over sunlit ground in weak wind, low latitudes.
## - Dust walls: in the late afternoon and early evening the cold air of a plateau falls down its cliffs and runs out over the
##   basin as a front loaded with dust, thinning as it goes.
##
## Pure functions, as the rest of the weather: the same place, instant and systems give the same weather to
## every player. The relief comes in as plain numbers ([method apply]'s terrain) or a Callable, never a scene.
## Places are (longitude, latitude) in degrees; winds are Vector2(east, north) in m/s.

## Breeze: speed up a full slope at its afternoon peak (m/s), the hour of that peak, the share of it the
## night drainage reaches, and the slope (rise per metre along the ground) that gives it whole.
const BREEZE_M_S := 6.0
const BREEZE_PEAK_H := 15.0
const BREEZE_NIGHT_SHARE := 0.6
const SLOPE_FULL := 0.2
## Polar slope winds: speed down a full slope, m/s.
const KATABATIC_M_S := 15.0

## Lee gusts: the wind's gain behind a drop of LEE_FULL_M (the ground upwind stands that much higher), and
## how long a gust lasts (s).
const LEE_GAIN := 1.5
const LEE_FULL_M := 1500.0
const GUST_S := 20.0

## Haze: its share under the layer, in the westerlies and at the poles (1 in the layer, at low latitudes),
## and the height its edges fade over (m).
const HAZE_UNDER_SHARE := 0.35
const HAZE_WESTERLIES_SHARE := 0.5
const HAZE_POLAR_SHARE := 0.25
const HAZE_EDGE_M := 300.0
## Dry convection over a sunlit ground standing above the haze: the air's climb at the zenith, m/s.
const UPDRAFT_M_S := 3.0

## Dust devils: one may be born per cell of DEVIL_CELL_M (m) and DEVIL_LIFE_S (s), DEVIL_SHARE of them are.
## They need the sun (its height's sine from DEVIL_SUN[0], whole at [1]) and weak wind (whole under
## DEVIL_CALM_M_S[0], none past [1]). Radius, height (m) and wind (m/s): from the smallest to the largest.
const DEVIL_CELL_M := 1500.0
const DEVIL_LIFE_S := 300.0
const DEVIL_SHARE := 0.05
const DEVIL_SUN := [0.35, 0.7]
const DEVIL_CALM_M_S := [4.0, 7.0]
## Under a storm's dust the ground is not heated: whole under DEVIL_VEIL_TAU[0] of the service's dust, none
## past [1].
const DEVIL_VEIL_TAU := [1.0, 2.5]
const DEVIL_RADIUS_M := [5.0, 150.0]
const DEVIL_HEIGHT_M := [100.0, 2500.0]
const DEVIL_WIND_M_S := [10.0, 30.0]
const DEVIL_TAU := 1.5
## A devil's wind is felt out to this many radii.
const DEVIL_REACH := 4.0

## Dust walls: one may fall per cell of WALL_CELL_M and evening, WALL_SHARE of them do, between WALL_FROM_H
## and WALL_FROM_H + WALL_SPREAD_H (local solar hours), from the steepest of WALL_TRIES places of the cell
## when it is at least WALL_MIN_SLOPE. It lives WALL_LIFE_S, rising over WALL_RISE_S. Speed (m/s), length
## along the front and height (m): from the smallest to the largest. The wall's depth is WALL_DEPTH_M, plus
## WALL_SPREAD of the way it has run; its dusty air trails behind the front over WALL_TAIL_DEPTHS depths.
const WALL_CELL_M := 30000.0
const WALL_SHARE := 0.6
const WALL_FROM_H := 16.5
const WALL_SPREAD_H := 1.5
const WALL_LIFE_S := 2400.0
const WALL_RISE_S := 180.0
## A wall is born small and grows over WALL_RISE_S; from WALL_SPENT_FROM of its life on it thins out.
const WALL_SPENT_FROM := 0.55
const WALL_TRIES := 6
const WALL_MIN_SLOPE := 0.08
const WALL_SPEED_M_S := [10.0, 18.0]
## The fastest a wall runs once the service's wind carries it, m/s.
const WALL_SPEED_MAX_M_S := 30.0
## The air of a storm is already mixed: a wall falls whole under WALL_VEIL_TAU[0] of the service's dust, not
## at all past [1].
const WALL_VEIL_TAU := [1.5, 4.0]
const WALL_LENGTH_M := [15000.0, 50000.0]
const WALL_HEIGHT_M := [500.0, 3000.0]
const WALL_DEPTH_M := 1500.0
const WALL_SPREAD := 0.05
## A whole wall's dust optical depth right behind its front (its tail thins out from there, WALL_TAIL_FALL).
## 8: about 500 m of visibility inside, as in many real
## haboobs, and 6.5 % of the clear light on flat ground with absorbing dust (DustLight.STORM_ALBEDO) -- dusk
## at noon. It was 3 (1.3 km, 35 %): a wall that swallowed the player hardly darkened the day (2026-11-28).
const WALL_TAU := 8.0
## A wall's dusty air trails behind its front, as the drawn one does (dust_wall_volume.gdshader tail_fall): its
## dust thins by e every WALL_TAIL_FALL wall depths, out to WALL_TAIL_DEPTHS depths behind the front, where the
## drawn box ends (WeatherPhenomena.WALL_DEEPER less its WALL_FRONT_MARGIN). Real haboobs carry kilometres of
## dust behind the gust front. Cut at the wall's own depth (1.5 km, thinning to nothing), a low sun shone in
## through its back and the inside was brighter than the approach (2026-11-28).
const WALL_TAIL_FALL := 0.9
const WALL_TAIL_DEPTHS := 5.15
## And as its dust thins the tail sinks, toward WALL_TAIL_CREST of the wall's height (the drawn one's
## tail_crest), its column the same: the settling dust lies lower and denser. Kept at the front's height, the
## tail's dust was spread over 3 km and a low sun shone through it (2026-11-28).
const WALL_TAIL_CREST := 0.22
## A wall's gust front, over a few hundred metres instead of a step at the line (the compass flipped from E
## 7 m/s to SW 7 m/s in one stride, 2026-11-25). Ahead of it, over WALL_LULL_M: the wind there drops by up to
## WALL_LULL (a lull) and the air is drawn toward the front at up to WALL_INFLOW_M_S (strength 1). At it, the
## wall's wind rises over WALL_RAMP_M to a gust WALL_GUST stronger than the wall's own, fading back over
## WALL_GUST_M, then thins out over the wall's depth as before. Its dust rises over WALL_DUST_RAMP_M.
const WALL_LULL_M := 250.0
const WALL_LULL := 0.5
const WALL_INFLOW_M_S := 1.5
const WALL_RAMP_M := 120.0
const WALL_GUST := 0.3
const WALL_GUST_M := 150.0
## The front as it is drawn (WeatherPhenomena.wall_front_m, dust_wall_volume.gdshader front_m): not the straight
## line through the wall's middle (lon, lat) but bowed back toward its two ends by WALL_BOW of half its length,
## and wandering ahead and back by WALL_WANDER wall depths (the short lobes, the long ones) in waves
## WALL_WANDER_M metres to the radian. The wind, the dust, the light, the sound and the alarm read the same
## front ([method front_lead_m]): along the straight line, the drawn wall swallowed a village up to 500 m (35 s)
## before its dust, its sound and its dark reached it (2026-11-28).
const WALL_BOW := 0.12
const WALL_WANDER := Vector2(0.3, 0.4)
const WALL_WANDER_M := Vector3(800.0, 1900.0, 4300.0)
## Its dust rises behind the front over WALL_DUST_RAMP_M, as the drawn wall's edge softens (its edge: 0.22 of the
## height, 330 m for a 1.5 km wall). Over WALL_RAMP_M (120 m, crossed in 8 s) the dark, the dust and the storm's
## sound came all at once (2026-11-28).
const WALL_DUST_RAMP_M := 300.0
## A wall's height now (wall_tall): at its birth WALL_BORN_TALL of its height, growing to the whole; thinning
## out, it sinks to WALL_SPENT_TALL of it (its dust spreads and settles). Over its top (the ground under the
## place plus that height) its wind and dust fade out within WALL_TOP_FADE_M (over_walls): a player flying
## high over a wall got its whole wind and dust (2026-11-25).
const WALL_BORN_TALL := 0.2
const WALL_SPENT_TALL := 0.45
const WALL_TOP_FADE_M := 200.0
## Cells around a place a wall may have run in from.
const WALL_REACH_CELLS := 2
## A line of sight through a wall (wall_ray): its dust is summed over this many points of the stretch inside
## the wall's volume (the tail's sinking top and its fade included: two points or so across the fade of a line
## kilometres long), and the face it leaves by is blended with any other the line reaches within
## WALL_EXIT_BLEND of that stretch further (a line through an edge does not switch faces at once).
const WALL_RAY_STEPS := 24
const WALL_EXIT_BLEND := 0.25
## A called-in wall (forced_wall) fades out over its last this many seconds instead of vanishing at once.
const FORCED_FADE_S := 30.0

const _SEED_DEVIL := 0x44455649
const _SEED_WALL := 0x57414C4C
const _SEED_GUST := 0x47555354

const NAME_BREEZE := &"plateau_breeze"
const NAME_KATABATIC := &"slope_wind"
const NAME_LEE := &"lee_gusts"
const NAME_HAZE := &"haze"
const NAME_DEVIL := &"dust_devil"
const NAME_WALL := &"dust_wall"


## Local solar time (hours) at a longitude, the star standing over [param substellar_lon_deg].
static func solar_hours(lon_deg: float, substellar_lon_deg: float) -> float:
	return fposmod((lon_deg - substellar_lon_deg) / 360.0 * 24.0 + 12.0, 24.0)


## True where the low-latitude phenomena live (the Hadley cell and one-cell worlds).
static func is_low_band(band: StringName) -> bool:
	return band == WeatherSampler.BAND_TRADES or band == WeatherSampler.BAND_CALM \
			or band == WeatherSampler.BAND_SINGLE_CELL


## The breeze of a slope ([param upslope]: the ground's rise per metre toward the east and the north), at
## [param hours] of local solar time.
static func breeze(upslope: Vector2, band: StringName, hours: float) -> Vector2:
	var steep := upslope.length()
	if steep < 1e-6:
		return Vector2.ZERO
	var along := upslope / steep * clampf(steep / SLOPE_FULL, 0.0, 1.0)
	if band == WeatherSampler.BAND_POLAR:
		return -along * KATABATIC_M_S
	var swing := cos((hours - BREEZE_PEAK_H) / 24.0 * TAU)
	return along * BREEZE_M_S * (swing if swing > 0.0 else swing * BREEZE_NIGHT_SHARE)


## How much harder the wind blows behind a drop of [param upwind_drop_m] at [param t]: 1 outside the
## westerlies or on open ground.
static func lee_gain(band: StringName, upwind_drop_m: float, t: float, seed: int) -> float:
	if band != WeatherSampler.BAND_WESTERLIES or upwind_drop_m <= 0.0:
		return 1.0
	var slot := floori(t / GUST_S)
	var a := WeatherHash.unit(WeatherHash.mix(seed + _SEED_GUST, slot, 0, 0))
	var b := WeatherHash.unit(WeatherHash.mix(seed + _SEED_GUST, slot + 1, 0, 0))
	var gust := lerpf(a, b, smoothstep(0.0, 1.0, t / GUST_S - slot))
	return 1.0 + LEE_GAIN * clampf(upwind_drop_m / LEE_FULL_M, 0.0, 1.0) * (0.6 + 0.4 * gust)


## The permanent haze's optical depth over a ground at [param height_m], the layer lying between
## [param base_m] and [param top_m] and worth [param tau] inside.
static func haze(band: StringName, height_m: float, base_m: float, top_m: float, tau: float) -> float:
	var share := 1.0 if is_low_band(band) else \
			(HAZE_WESTERLIES_SHARE if band == WeatherSampler.BAND_WESTERLIES else HAZE_POLAR_SHARE)
	var under := lerpf(HAZE_UNDER_SHARE, 1.0, smoothstep(base_m - HAZE_EDGE_M, base_m, height_m))
	return tau * share * under * (1.0 - smoothstep(top_m, top_m + HAZE_EDGE_M, height_m))


## The lattice cell holding a place, cells [param cell_m] across: (index along its row, row, cells in the row).
static func cell_of(lon_deg: float, lat_deg: float, cell_m: float, radius_m: float) -> Vector3i:
	var row := floori(deg_to_rad(lat_deg) * radius_m / cell_m)
	var count := _row_count(row, cell_m, radius_m)
	return Vector3i(posmod(floori((lon_deg + 180.0) / 360.0 * count), count), row, count)


static func _row_count(row: int, cell_m: float, radius_m: float) -> int:
	return maxi(1, roundi(TAU * radius_m * cos((row + 0.5) * cell_m / radius_m) / cell_m))


## The place at the share ([param fx], [param fy]) of a cell.
static func _cell_place(i: int, row: int, count: int, fx: float, fy: float, cell_m: float, radius_m: float) -> Vector2:
	return Vector2(-180.0 + (i + fx) / count * 360.0, rad_to_deg((row + fy) * cell_m / radius_m))


## Metres east and north from one place to another near it.
static func offset_m(from: Vector2, to: Vector2, radius_m: float) -> Vector2:
	return Vector2(deg_to_rad(wrapf(to.x - from.x, -180.0, 180.0)) * cos(deg_to_rad(from.y)), deg_to_rad(to.y - from.y)) * radius_m


## The place [param by] metres (east, north) from [param from].
static func moved(from: Vector2, by: Vector2, radius_m: float) -> Vector2:
	return Vector2(from.x + rad_to_deg(by.x / (radius_m * maxf(cos(deg_to_rad(from.y)), 0.01))),
			from.y + rad_to_deg(by.y / radius_m))


## The cells of a lattice within [param reach_m] of a place, as [i, row, count].
static func _cells_near(at: Vector2, reach_m: float, cell_m: float, radius_m: float) -> Array:
	var out := []
	var here := cell_of(at.x, at.y, cell_m, radius_m)
	var rows := ceili(reach_m / cell_m)
	for row in range(here.y - rows, here.y + rows + 1):
		if absf((row + 0.5) * cell_m / radius_m) >= PI / 2.0:
			continue
		var count := _row_count(row, cell_m, radius_m)
		var mid := floori((at.x + 180.0) / 360.0 * count)
		var span := mini(ceili(reach_m / cell_m) + 1, count / 2)
		for i in range(mid - span, mid + span + 1):
			out.append([posmod(i, count), row, count])
	return out


## How tall a wall stands now, metres: small at its birth, sinking as it thins out.
static func wall_tall(wall: Dictionary) -> float:
	return float(wall["height_m"]) * lerpf(WALL_BORN_TALL, 1.0, float(wall.get("grown", 1.0))) \
			* lerpf(1.0, WALL_SPENT_TALL, float(wall.get("spent", 0.0)))


## How tall a wall's dust stands [param behind] metres behind its front, metres over the ground: its height
## ([method wall_tall]) at the front, sinking along its tail toward WALL_TAIL_CREST of it as its dust thins.
static func wall_tall_at(wall: Dictionary, behind: float) -> float:
	return _tail_top(wall_tall(wall), float(wall["depth_m"]), behind)


static func _tail_top(tall: float, depth: float, behind: float) -> float:
	return tall * lerpf(WALL_TAIL_CREST, 1.0, exp(-maxf(behind, 0.0) / (WALL_TAIL_FALL * depth)))


## How far behind [param wall]'s front (as drawn: [method front_lead_m]) a place [param at] is, metres
## (negative: ahead of it).
static func wall_behind_m(wall: Dictionary, at: Vector2, radius_m: float) -> float:
	var d := offset_m(Vector2(wall["lon"], wall["lat"]), at, radius_m)
	var way := Vector2(wall["east"], wall["north"])
	return -d.dot(way) + front_lead_m(d.dot(Vector2(-way.y, way.x)), float(wall["length_m"]) * 0.5, float(wall["depth_m"]))


## How far ahead of the straight line through a wall's middle its front stands [param along_m] metres along it
## (toward (-north, east) of its way), metres (negative: behind); [param half_m] its half-length, [param depth_m]
## its depth. See WALL_BOW. Between -(WALL_BOW x half_m + WALL_WANDER sum x depth_m) and WALL_WANDER sum x depth_m.
static func front_lead_m(along_m: float, half_m: float, depth_m: float) -> float:
	var along := along_m / maxf(half_m, 1.0)
	return -WALL_BOW * half_m * along * along + depth_m * (WALL_WANDER.x * (0.6 * sin(along_m / WALL_WANDER_M.x + 1.3)
			+ 0.4 * sin(along_m / WALL_WANDER_M.y + 4.1)) + WALL_WANDER.y * sin(along_m / WALL_WANDER_M.z + 0.7))


## [param sample] (apply's, at the ground) for a place [param altitude_m] over the reference sphere: the walls'
## wind, lull and dust faded out over their top (WALL_TOP_FADE_M), as apply recorded them ("wall_*" keys).
## The sample itself when no wall reaches it or the place is under their top.
static func over_walls(sample: Dictionary, altitude_m: float) -> Dictionary:
	if not sample.has("wall_top_m"):
		return sample
	var f := under_walls(float(sample["wall_top_m"]), altitude_m)
	if f >= 1.0:
		return sample
	var out := sample.duplicate()
	var added := Vector2(float(sample["wall_east_m_s"]), float(sample["wall_north_m_s"]))
	var kept := float(sample["wall_kept"])
	var wind := Vector2(float(sample["wind_east_m_s"]), float(sample["wind_north_m_s"]))
	var background := (wind - added) / maxf(kept, 1e-3)
	wind = background * lerpf(1.0, kept, f) + added * f
	out["wind_east_m_s"] = wind.x
	out["wind_north_m_s"] = wind.y
	out["wind_speed_m_s"] = wind.length()
	out["wind_from_deg"] = WeatherSampler.wind_from_deg(wind.x, wind.y)
	var dust := maxf(float(sample["dust_tau"]) - float(sample["wall_dust_tau"]) * (1.0 - f), 0.0)
	out["dust_tau"] = dust
	out["visibility_m"] = 3.912 / (dust / WeatherSampler.DUST_LAYER_M) if dust > 1e-6 else WeatherSampler.NO_DUST_VISIBILITY_M
	if f <= 0.0 and out.has("phenomena"):
		var names := PackedStringArray(out["phenomena"])
		var at := names.find(String(NAME_WALL))
		if at >= 0:
			names.remove_at(at)
		out["phenomena"] = names
	return out


## The mean wind's speed (m/s) in [param sample] (Planet.weather_at's) without the dust devils' own: what blows
## over the plain around a devil, kilometres wide, where the devil is a hundred metres across.
static func wind_without_devils(sample: Dictionary) -> float:
	var speed := float(sample.get("wind_mean_speed_m_s", sample.get("wind_speed_m_s", 0.0)))
	if not sample.has("devil_dust_tau"):
		return speed
	var wind := Vector2(float(sample.get("wind_mean_east_m_s", sample.get("wind_east_m_s", 0.0))),
			float(sample.get("wind_mean_north_m_s", sample.get("wind_north_m_s", 0.0))))
	return (wind - Vector2(float(sample["devil_east_m_s"]), float(sample["devil_north_m_s"]))).length()


## The share of the walls' wind and dust a place [param altitude_m] over the reference sphere still gets, their
## top at [param top_m]: all of it under the top, none WALL_TOP_FADE_M over it.
static func under_walls(top_m: float, altitude_m: float) -> float:
	return 1.0 - smoothstep(top_m, top_m + WALL_TOP_FADE_M, altitude_m)


## The walls' dust optical depth in [param sample] as Planet.weather_at hands it for a place [param altitude_m]
## over the reference sphere (over_walls applied): 0 where no wall reaches. What the light takes out of the
## sample's column to trace the walls along the sun's ray instead (DustLight.wall_light).
static func walls_dust_in(sample: Dictionary, altitude_m: float) -> float:
	if not sample.has("wall_top_m"):
		return 0.0
	return float(sample["wall_dust_tau"]) * under_walls(float(sample["wall_top_m"]), altitude_m)


## The dust devils alive at [param t] within [param range_m] of a place, each as {id, lon, lat, radius_m,
## height_m, wind_m_s, spin (+1 / -1), strength (0–1)}. [param air_of]: Callable(lon_deg, lat_deg) ->
## the service's weather there (WeatherSampler's keys). [param known] keeps the cells' hashes (the same
## numbers, drawn once: a cell's phase forever, its draw for a life): pass the same Dictionary again.
## [param ground_share]: Callable(lon_deg, lat_deg) -> how much of a devil's strength the ground there can
## drive (0..1: the planet's dust sea shades the basins, DustSea.devil_share); none: all of it.
static func devils_near(profile: ClimateProfile, at: Vector2, range_m: float, t: float, decl_deg: float,
		substellar_lon_deg: float, air_of: Callable, known: Dictionary = {}, ground_share: Callable = Callable()) -> Array:
	var out := []
	var r := profile.radius_m
	# How far the air may carry a devil that still stands (it needs a wind under DEVIL_CALM_M_S[1]), as an
	# angle at the centre (rad), doubled: the sun's height (the cosine of its zenith angle) changes by less
	# than that between where it was born and where it stands.
	var drift: float = 2.0 * DEVIL_CALM_M_S[1] * DEVIL_LIFE_S * 0.5 / maxf(r, 1.0)
	for cell: Array in _cells_near(at, range_m, DEVIL_CELL_M, r):
		# A cell's phase (-1: not drawn yet; a phase is never negative).
		var phase_key := Vector2i(cell[0], cell[1])
		var phase: float = known.get(phase_key, -1.0)
		if phase < 0.0:
			phase = WeatherHash.unit(WeatherHash.mix(profile.weather_seed + _SEED_DEVIL, cell[0], cell[1], -1)) * DEVIL_LIFE_S
			known[phase_key] = phase
		var slot := floori((t + phase) / DEVIL_LIFE_S)
		# A cell's draw for this life, kept as its hash, or -1 when no devil is born there then (-1 never draws
		# one: all its bits set, its unit is next to 1). 0: not drawn yet (a hash of 0 is only drawn again).
		var slot_key := Vector3i(cell[0], cell[1], slot)
		var h: int = known.get(slot_key, 0)
		if h == -1:
			continue
		if h == 0:
			h = WeatherHash.mix(profile.weather_seed + _SEED_DEVIL, cell[0], cell[1], slot)
			if WeatherHash.unit(h) >= DEVIL_SHARE:
				known[slot_key] = -1
				continue
			known[slot_key] = h
		# What can be told before asking the air (the costly part): a devil too young or too old to reach the
		# strength drawn (its other factors are at most 1), or born under a sun too low.
		var age := t + phase - slot * DEVIL_LIFE_S
		if sin(PI * age / DEVIL_LIFE_S) < 0.05:
			continue
		var draws := _draws(h, 4)
		var place := _cell_place(cell[0], cell[1], cell[2], draws[0], draws[1], DEVIL_CELL_M, r)
		if WeatherSampler.insolation_factor(place.y, WeatherSampler.hour_angle_rad(solar_hours(place.x,
				substellar_lon_deg)), decl_deg) + drift <= DEVIL_SUN[0]:
			continue
		var there: Dictionary = air_of.call(place.x, place.y)
		if not is_low_band(there["band"]):
			continue
		var air := Vector2(there["wind_east_m_s"], there["wind_north_m_s"])
		place = moved(place, air * (age - DEVIL_LIFE_S * 0.5), r)
		var sun := WeatherSampler.insolation_factor(place.y,
				WeatherSampler.hour_angle_rad(solar_hours(place.x, substellar_lon_deg)), decl_deg)
		var strength := sin(PI * age / DEVIL_LIFE_S) * smoothstep(DEVIL_SUN[0], DEVIL_SUN[1], sun) \
				* (1.0 - smoothstep(DEVIL_CALM_M_S[0], DEVIL_CALM_M_S[1], air.length())) \
				* (1.0 - smoothstep(DEVIL_VEIL_TAU[0], DEVIL_VEIL_TAU[1], float(there["dust_tau"])))
		if strength >= 0.05 and ground_share.is_valid():
			strength *= float(ground_share.call(place.x, place.y))
		if strength < 0.05 or offset_m(at, place, r).length() > range_m:
			continue
		var size: float = draws[2]
		var origin := moved(place, -air * age, r)
		out.append({"id": h, "lon": place.x, "lat": place.y, "strength": strength,
				"radius_m": lerpf(DEVIL_RADIUS_M[0], DEVIL_RADIUS_M[1], size * size),
				"height_m": lerpf(DEVIL_HEIGHT_M[0], DEVIL_HEIGHT_M[1], size * sqrt(size)),
				"wind_m_s": lerpf(DEVIL_WIND_M_S[0], DEVIL_WIND_M_S[1], size),
				"spin": 1.0 if draws[3] < 0.5 else -1.0,
				# What a networked devil is made of (natural_devil_data): its age, where it stood when born, the air
				# that carries it, and its strength without the rise and fall of its life.
				"age_s": age, "origin_lon": origin.x, "origin_lat": origin.y, "air_east": air.x, "air_north": air.y,
				"peak": strength / maxf(sin(PI * age / DEVIL_LIFE_S), 0.05)})
	return out


## What a devil adds at a place: [wind (east, north), dust optical depth]. A whirl: the wind turns round
## the centre, strongest at the devil's radius.
static func devil_effect(devil: Dictionary, at: Vector2, radius_m: float) -> Array:
	var d := offset_m(Vector2(devil["lon"], devil["lat"]), at, radius_m)
	var core: float = devil["radius_m"]
	var away := d.length()
	if away > core * DEVIL_REACH or away < 0.01:
		return [Vector2.ZERO, DEVIL_TAU * float(devil["strength"]) if away < 0.01 else 0.0]
	var speed: float = float(devil["wind_m_s"]) * float(devil["strength"]) * (away / core if away < core else core / away)
	return [Vector2(-d.y, d.x) / away * speed * float(devil["spin"]),
			DEVIL_TAU * float(devil["strength"]) * (1.0 - smoothstep(core, core * 2.0, away))]


## The dust walls running at [param t] that may reach a place, each as {id, lon, lat (the middle of the
## front now), east, north (the way it runs, unit), speed_m_s, length_m, height_m, depth_m, strength,
## grown (0 at its birth, 1 once risen), spent (0 until it starts thinning out, 1 at its end)}.
## [param terrain_of]: Callable(lon_deg, lat_deg) -> {height_m, upslope: Vector2}. [param known] keeps
## each cell's draw and where its wall falls from, by cell and day: pass the same Dictionary again. [param air_of]:
## Callable(lon_deg, lat_deg) -> the service's weather there (WeatherSampler's keys).
static func walls_near(profile: ClimateProfile, at: Vector2, t: float, substellar_lon_deg: float,
		terrain_of: Callable, known: Dictionary, air_of: Callable, missing: Callable = Callable()) -> Array:
	var out := []
	var r := profile.radius_m
	var day_s := maxf(profile.rotation_period_s, 1.0)
	for cell: Array in _cells_near(at, WALL_CELL_M * WALL_REACH_CELLS, WALL_CELL_M, r):
		var mid := _cell_place(cell[0], cell[1], cell[2], 0.5, 0.5, WALL_CELL_M, r)
		if absf(mid.y) >= 60.0:
			continue  # past the polar edge the slopes drain all day (breeze)
		var hours := solar_hours(mid.x, substellar_lon_deg)
		var day := roundi((t - hours / 24.0 * day_s) / day_s)
		# The cell's draw for that day, kept: [hash, draws], or [] when no wall falls there that day.
		var draw_key := Vector3i(cell[0], cell[1], day)
		var drawn: Array
		if known.has(draw_key):
			drawn = known[draw_key]
		else:
			var drawn_hash := WeatherHash.mix(profile.weather_seed + _SEED_WALL, cell[0], cell[1], day)
			drawn = [drawn_hash, _draws(drawn_hash, 2 + WALL_TRIES * 2)] if WeatherHash.unit(drawn_hash) < WALL_SHARE else []
			known[draw_key] = drawn
		if drawn.is_empty():
			continue
		var h: int = drawn[0]
		var draws: PackedFloat64Array = drawn[1]
		var age := (hours - WALL_FROM_H - draws[0] * WALL_SPREAD_H) / 24.0 * day_s
		if age <= 0.0 or age >= WALL_LIFE_S:
			continue
		var key := [cell[0], cell[1], day]
		if not known.has(key):
			if missing.is_valid():
				# Its source worked out elsewhere ([param missing] (key, cell, draws) puts it in [param known]): the
				# wall is left out until then.
				missing.call(key, cell, draws)
				continue
			known[key] = _wall_source(cell, draws, terrain_of, r)
		var source: Array = known[key]
		if source.is_empty():
			continue
		var size: float = draws[1]
		var way: Vector2 = source[1]
		# The wind the service gives where the wall falls carries it or holds it back; held under the speed that
		# lifts dust, it raises none.
		var there: Dictionary = air_of.call(source[0].x, source[0].y)
		var speed := minf(lerpf(WALL_SPEED_M_S[0], WALL_SPEED_M_S[1], size)
				+ Vector2(there["wind_east_m_s"], there["wind_north_m_s"]).dot(way), WALL_SPEED_MAX_M_S)
		var clear := 1.0 - smoothstep(WALL_VEIL_TAU[0], WALL_VEIL_TAU[1], float(there["dust_tau"]))
		if speed < profile.v10_threshold_m_s or clear <= 0.0:
			continue
		var front := moved(source[0], way * speed * age, r)
		out.append({"id": h, "lon": front.x, "lat": front.y, "east": way.x, "north": way.y, "speed_m_s": speed,
				"length_m": lerpf(WALL_LENGTH_M[0], WALL_LENGTH_M[1], size),
				"height_m": lerpf(WALL_HEIGHT_M[0], WALL_HEIGHT_M[1], size),
				"depth_m": WALL_DEPTH_M + WALL_SPREAD * speed * age,
				"strength": smoothstep(0.0, WALL_RISE_S, age) * (1.0 - age / WALL_LIFE_S) * clear,
				"grown": smoothstep(0.0, WALL_RISE_S, age), "spent": smoothstep(WALL_SPENT_FROM, 1.0, age / WALL_LIFE_S),
				# What a networked wall is made of (natural_wall_data): its age and the share of dust its air lets it raise.
				"age_s": age, "clear": clear})
	return out


## A wall called in rather than drawn from the hashes (ForcedDustWall: an admin's test wall), as
## [method walls_near] gives one, at [param t]: [param forced] is ForcedDustWall.data() — {id, origin_lon,
## origin_lat (the middle of its front at born_at), east, north (the way it runs, unit), speed_m_s, length_m,
## height_m, born_at, dies_at}; for a natural wall the server networked (natural_wall_data), age0 (its age when
## born: 0, where a called-in one is born already risen, WALL_RISE_S, to be seen at once) and clear (the share of
## dust its air let it raise). It fades out over its last FORCED_FADE_S. {} before its birth or after its end.
static func forced_wall(forced: Dictionary, t: float, radius_m: float) -> Dictionary:
	var run := t - float(forced["born_at"])
	var left := float(forced["dies_at"]) - t
	if run < 0.0 or left <= 0.0:
		return {}
	var age := float(forced.get("age0", WALL_RISE_S)) + run
	var way := Vector2(float(forced["east"]), float(forced["north"]))
	var speed := float(forced["speed_m_s"])
	var front := moved(Vector2(float(forced["origin_lon"]), float(forced["origin_lat"])), way * speed * run, radius_m)
	return {"id": int(forced["id"]), "lon": front.x, "lat": front.y, "east": way.x, "north": way.y, "speed_m_s": speed,
			"length_m": float(forced["length_m"]), "height_m": float(forced["height_m"]),
			"depth_m": WALL_DEPTH_M + WALL_SPREAD * speed * run,
			"strength": smoothstep(0.0, WALL_RISE_S, age) * maxf(1.0 - age / WALL_LIFE_S, 0.0)
					* float(forced.get("clear", 1.0)) * smoothstep(0.0, FORCED_FADE_S, left),
			"grown": smoothstep(0.0, WALL_RISE_S, age), "spent": smoothstep(WALL_SPENT_FROM, 1.0, age / WALL_LIFE_S)}


## A natural wall as [method walls_near] gives it at [param t], as the data of the networked prop the server makes
## of it (ForcedDustWall: the shape forced_wall reads): its front's middle when it was born, its way, speed and size,
## born_at and dies_at on the shared clock, age0 0 and its clear. Its speed is the one its air gave it then, held for
## its life: nothing moves on the wire, every machine runs it from these numbers. Pure.
static func natural_wall_data(wall: Dictionary, t: float, radius_m: float) -> Dictionary:
	var age := float(wall["age_s"])
	var way := Vector2(float(wall["east"]), float(wall["north"]))
	var speed := float(wall["speed_m_s"])
	var origin := moved(Vector2(float(wall["lon"]), float(wall["lat"])), -way * speed * age, radius_m)
	return {"id": int(wall["id"]), "origin_lon": origin.x, "origin_lat": origin.y, "east": way.x, "north": way.y,
		"speed_m_s": speed, "length_m": float(wall["length_m"]), "height_m": float(wall["height_m"]),
		"born_at": t - age, "dies_at": t - age + WALL_LIFE_S, "age0": 0.0, "clear": float(wall["clear"])}


## A dust devil as [method devils_near] gives it at [param t], as the data of the networked prop the server makes of
## it (DustDevilProp): where it stood when born and the air that carries it (held for its life, as a wall's speed),
## its size, spin and peak strength, born_at and dies_at on the shared clock. Pure.
static func natural_devil_data(devil: Dictionary, t: float) -> Dictionary:
	var age := float(devil["age_s"])
	return {"id": int(devil["id"]), "origin_lon": float(devil["origin_lon"]), "origin_lat": float(devil["origin_lat"]),
		"air_east": float(devil["air_east"]), "air_north": float(devil["air_north"]),
		"radius_m": float(devil["radius_m"]), "height_m": float(devil["height_m"]), "wind_m_s": float(devil["wind_m_s"]),
		"spin": float(devil["spin"]), "peak": float(devil["peak"]), "born_at": t - age, "dies_at": t - age + DEVIL_LIFE_S}


## A networked devil ([param data]: natural_devil_data's) as [method devils_near] gives one at [param t]: carried by
## its air from where it was born, rising and falling over its life. {} before its birth, after its end or while too
## weak to stand. Pure.
static func devil_from(data: Dictionary, t: float, radius_m: float) -> Dictionary:
	var age := t - float(data["born_at"])
	if age <= 0.0 or age >= DEVIL_LIFE_S:
		return {}
	var strength := sin(PI * age / DEVIL_LIFE_S) * float(data["peak"])
	if strength < 0.05:
		return {}
	var air := Vector2(float(data["air_east"]), float(data["air_north"]))
	var place := moved(Vector2(float(data["origin_lon"]), float(data["origin_lat"])), air * age, radius_m)
	return {"id": int(data["id"]), "lon": place.x, "lat": place.y, "strength": strength,
		"radius_m": float(data["radius_m"]), "height_m": float(data["height_m"]), "wind_m_s": float(data["wind_m_s"]),
		"spin": float(data["spin"])}


## Where a cell's wall falls from: [place, the way down (unit)] at the steepest of its tries, [] when
## none is steep enough.
static func _wall_source(cell: Array, draws: PackedFloat64Array, terrain_of: Callable, radius_m: float) -> Array:
	var best := []
	var steepest := WALL_MIN_SLOPE
	for k in WALL_TRIES:
		var place := _cell_place(cell[0], cell[1], cell[2], draws[2 + k * 2], draws[3 + k * 2], WALL_CELL_M, radius_m)
		var upslope: Vector2 = (terrain_of.call(place.x, place.y) as Dictionary).get("upslope", Vector2.ZERO)
		if upslope.length() >= steepest:
			steepest = upslope.length()
			best = [place, -upslope.normalized()]
	return best


## What a wall does at a place: [wind added (east, north), dust optical depth, the share of the wind already
## there that is kept]. The dusty air lies behind the front, thickest right behind it, thinning toward the
## front's two ends; at the front a gust, and a lull ahead of it (see WALL_LULL_M).
static func wall_effect(wall: Dictionary, at: Vector2, radius_m: float) -> Array:
	var d := offset_m(Vector2(wall["lon"], wall["lat"]), at, radius_m)
	var way := Vector2(wall["east"], wall["north"])
	var half: float = float(wall["length_m"]) * 0.5
	var depth: float = float(wall["depth_m"])
	var signed_aside := d.dot(Vector2(-way.y, way.x))
	var behind := -d.dot(way) + front_lead_m(signed_aside, half, depth)
	var aside := absf(signed_aside)
	if behind < -WALL_LULL_M or behind > wall_reach_m(depth) or aside > half:
		return [Vector2.ZERO, 0.0, 1.0]
	var strength: float = float(wall["strength"]) * (1.0 - smoothstep(half * 0.8, half, aside))
	if behind < 0.0:
		# Ahead: the lull deepens toward the front, the inflow peaks halfway.
		var near := smoothstep(-WALL_LULL_M, 0.0, behind)
		var inflow := -way * WALL_INFLOW_M_S * strength * 4.0 * near * (1.0 - near)
		return [inflow, 0.0, 1.0 - WALL_LULL * strength * near]
	var ramp := smoothstep(0.0, WALL_RAMP_M, behind)
	var share := wall_share(float(wall["strength"]), half, depth, behind, aside)
	var blow := wall_share(float(wall["strength"]), half, depth, behind, aside, WALL_RAMP_M)
	var gust := 1.0 + WALL_GUST * exp(-behind / WALL_GUST_M)
	return [way * float(wall["speed_m_s"]) * blow * gust, WALL_TAU * share, 1.0 - WALL_LULL * strength * (1.0 - ramp)]


## The share of a wall's whole dust (WALL_TAU) [param behind] metres behind its front and [param aside] metres
## from its middle along it, the wall [param strength] strong, [param half] its half-length and [param depth]
## deep: thickest right behind the front once its dust has risen (WALL_DUST_RAMP_M), thinning along its tail
## (WALL_TAIL_FALL) to nothing at its end ([method wall_reach_m]) and toward its two ends; 0 outside. Its wind
## and dust ([method wall_effect]) and its light ([method wall_ray]) read the same.
## [param ramp_m]: how far behind the front it rises, the dust's (its wind rises over WALL_RAMP_M: a gust front).
static func wall_share(strength: float, half: float, depth: float, behind: float, aside: float,
		ramp_m: float = WALL_DUST_RAMP_M) -> float:
	if behind < 0.0 or behind > wall_reach_m(depth) or aside > half:
		return 0.0
	# The tail's exponential, lowered by what it still holds at its end so that it comes to nothing there
	# without a step, and raised back to 1 at the front.
	var end := exp(-WALL_TAIL_DEPTHS / WALL_TAIL_FALL)
	var tail := (exp(-behind / (WALL_TAIL_FALL * depth)) - end) / (1.0 - end)
	return strength * (1.0 - smoothstep(half * 0.8, half, aside)) * smoothstep(0.0, ramp_m, behind) * tail


## How far behind its front a wall [param depth_m] deep carries dust, m: the end of its tail.
static func wall_reach_m(depth_m: float) -> float:
	return depth_m * WALL_TAIL_DEPTHS


## A wall's dust along a line of sight from [param from] ((east, north) metres from the middle of its front,
## as [method offset_m] gives it, and the height over the ground) along the unit [param dir] (east, north, up).
## The dust stands evenly from the ground to the wall's top there ([method wall_tall_at]: sinking along the
## tail) and fades out over WALL_TOP_FADE_M over it, as [method over_walls] has it: its column is
## wall_effect's WALL_TAU x share whatever that height. The ground under the line is taken level, at the
## height [param from] stands over (a few kilometres of the eye: the light's affair).
## Returns Vector3(the optical depth along the line, the same measured across the face the line leaves the
## wall by, the length inside the wall's volume, m). The second is the depth of the slab the light coming
## along that line crosses (DustLight.total): straight up from deep inside a wide wall, the column over the
## eye; through a wall seen side on, about the first.
static func wall_ray(wall: Dictionary, from: Vector3, dir: Vector3) -> Vector3:
	var tall := wall_tall(wall)
	var strength := float(wall["strength"])
	if tall <= 0.0 or strength <= 0.0 or from.z >= tall + WALL_TOP_FADE_M:
		return Vector3.ZERO
	var way := Vector2(float(wall["east"]), float(wall["north"]))
	var side := Vector2(-way.y, way.x)
	var at := Vector2(from.x, from.y)
	var flat := Vector2(dir.x, dir.y)
	var half := float(wall["length_m"]) * 0.5
	var depth := float(wall["depth_m"])
	# The line as distances t along it: behind the straight line through the wall's middle b0 + b1 t, along it
	# s0 + s1 t, up z0 + z1 t. Inside the wall's box where all three are within it; the box behind that line is
	# widened by how far the front wanders ahead of it and back (front_lead_m), the dust read point by point.
	var b0 := -at.dot(way)
	var b1 := -flat.dot(way)
	var s0 := at.dot(side)
	var s1 := flat.dot(side)
	var wander := (WALL_WANDER.x + WALL_WANDER.y) * depth
	var by_behind := _within(b0, b1, -wander, wall_reach_m(depth) + WALL_BOW * half + wander)
	var by_side := _within(s0, s1, -half, half)
	var by_up := _within(from.z, dir.z, 0.0, tall + WALL_TOP_FADE_M)
	var enter := maxf(0.0, maxf(by_behind.x, maxf(by_side.x, by_up.x)))
	var leave := minf(by_behind.y, minf(by_side.y, by_up.y))
	if leave <= enter or is_inf(leave):
		return Vector3.ZERO
	var length := leave - enter
	var tau := _dust_along(Vector4(strength, half, depth, tall), PackedFloat64Array([b0, b1, s0, s1, from.z, dir.z]),
			enter, leave, WALL_RAY_STEPS)
	# The face it leaves by: the cosine between the line and that face's normal, blended (WALL_EXIT_BLEND) with
	# the faces it would reach a little further on.
	var blend := WALL_EXIT_BLEND * length + 1.0
	var weights := Vector3(maxf(1.0 - (by_behind.y - leave) / blend, 0.0), maxf(1.0 - (by_side.y - leave) / blend, 0.0),
			maxf(1.0 - (by_up.y - leave) / blend, 0.0))
	var across := (weights.x * absf(b1) + weights.y * absf(s1) + weights.z * absf(dir.z)) \
			/ maxf(weights.x + weights.y + weights.z, 1e-9)
	return Vector3(tau, tau * across, length)


## A wall's dust optical depth over the stretch [param from_t] to [param to_t] of a line, at [param steps] even
## points: [param shape] is (strength, half-length, depth, height at the front) as [method wall_share] and the
## tail's top ([method wall_tall_at]) take them, [param line] (behind, its rate, aside, its rate, height, its
## rate) along the line. At each point the column there (WALL_TAU x share) spread under its top, the column
## under the faded top holding half its fade's worth more air than the top's height.
static func _dust_along(shape: Vector4, line: PackedFloat64Array, from_t: float, to_t: float, steps: int) -> float:
	if to_t <= from_t:
		return 0.0
	var step := (to_t - from_t) / steps
	var sum := 0.0
	for k in steps:
		var t := from_t + (k + 0.5) * step
		var aside := line[2] + line[3] * t
		var behind := line[0] + line[1] * t + front_lead_m(aside, shape.y, shape.z)
		var top := _tail_top(shape.w, shape.z, behind)
		sum += wall_share(shape.x, shape.y, shape.z, behind, absf(aside)) \
				* under_walls(top, line[4] + line[5] * t) / (top + WALL_TOP_FADE_M * 0.5)
	return WALL_TAU * sum * step


## Where v0 + v1 t lies between [param lo] and [param hi]: Vector2(from t, to t), empty (from > to) when it never
## does, endless both ways when it always does.
static func _within(v0: float, v1: float, lo: float, hi: float) -> Vector2:
	if absf(v1) < 1e-9:
		return Vector2(-INF, INF) if v0 >= lo and v0 <= hi else Vector2(INF, -INF)
	var a := (lo - v0) / v1
	var b := (hi - v0) / v1
	return Vector2(minf(a, b), maxf(a, b))


## [param count] numbers in [0, 1) drawn after the hash [param h].
static func _draws(h: int, count: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(count)
	for k in count:
		h = WeatherHash.splitmix(h)
		out[k] = WeatherHash.unit(h)
	return out


## [param sample] (WeatherSampler's keys, at one place) with the local weather laid over it: the wind,
## its speed and direction, the dust and the visibility again, and "haze_tau", "updraft_m_s" and
## "phenomena" (the names of what is felt there). [param terrain]: {height_m, upslope: Vector2,
## upwind_drop_m}. [param haze_layer]: (base, top, optical depth). The input is not written to.
static func apply(sample: Dictionary, profile: ClimateProfile, terrain: Dictionary, devils: Array, walls: Array,
		haze_layer: Vector3, t: float) -> Dictionary:
	var out := sample.duplicate()
	var band: StringName = sample["band"]
	var at := Vector2(sample["lon_deg"], sample["lat_deg"])
	var hours: float = sample["local_solar_hours"]
	var height: float = terrain.get("height_m", 0.0)
	var names := PackedStringArray()
	var gain := lee_gain(band, float(terrain.get("upwind_drop_m", 0.0)), t, profile.weather_seed)
	var slope := breeze(terrain.get("upslope", Vector2.ZERO), band, hours)
	var wind := Vector2(sample["wind_east_m_s"], sample["wind_north_m_s"]) * gain + slope
	if gain > 1.05:
		names.append(NAME_LEE)
	if slope.length() > 0.5:
		names.append(NAME_KATABATIC if band == WeatherSampler.BAND_POLAR else NAME_BREEZE)
	var veil := haze(band, height, haze_layer.x, haze_layer.y, haze_layer.z)
	var dust: float = float(sample["dust_tau"]) + veil
	if veil > 0.05:
		names.append(NAME_HAZE)
	var added := Vector2.ZERO
	var kept := 1.0  # the share of the wind there a wall's lull leaves
	var wall_added := Vector2.ZERO
	var wall_dust := 0.0
	var wall_top := -INF
	var devil_added := Vector2.ZERO
	var devil_dust := 0.0
	for group: Array in [[devils, devil_effect, NAME_DEVIL], [walls, wall_effect, NAME_WALL]]:
		for one: Dictionary in group[0]:
			var effect: Array = (group[1] as Callable).call(one, at, profile.radius_m)
			added += effect[0]
			dust += effect[1]
			if group[2] == NAME_DEVIL:
				devil_added += effect[0]
				devil_dust += effect[1]
			if effect.size() > 2:
				kept *= float(effect[2])
				if float(effect[2]) < 1.0 or float(effect[1]) > 0.0:
					wall_added += effect[0]
					wall_dust += effect[1]
					wall_top = maxf(wall_top, height + wall_tall_at(one, wall_behind_m(one, at, profile.radius_m)))
			if float(effect[1]) > 0.05 and not names.has(group[2]):
				names.append(group[2])
	wind = wind * kept + added
	if wall_top > -INF:
		# What the walls did here, for over_walls (a place over their top gets none of it).
		out["wall_east_m_s"] = wall_added.x
		out["wall_north_m_s"] = wall_added.y
		out["wall_kept"] = kept
		out["wall_dust_tau"] = wall_dust
		out["wall_top_m"] = wall_top
	if devil_added != Vector2.ZERO or devil_dust > 0.0:
		# What the devils did here, a hundred metres across: not the wind of the plain around (wind_without_devils).
		out["devil_east_m_s"] = devil_added.x
		out["devil_north_m_s"] = devil_added.y
		out["devil_dust_tau"] = devil_dust
	var speed := minf(wind.length(), float(sample.get("wind_most_m_s", profile.wind_scale_max_ms)))  # a great cyclone has its own ceiling
	if wind.length() > speed:
		wind = wind.normalized() * speed
	out["wind_east_m_s"] = wind.x
	out["wind_north_m_s"] = wind.y
	out["wind_speed_m_s"] = speed
	out["wind_from_deg"] = WeatherSampler.wind_from_deg(wind.x, wind.y)
	out["dust_tau"] = dust
	out["visibility_m"] = 3.912 / (dust / WeatherSampler.DUST_LAYER_M) if dust > 1e-6 else WeatherSampler.NO_DUST_VISIBILITY_M
	out["haze_tau"] = veil
	var sun := WeatherSampler.insolation_factor(at.y, WeatherSampler.hour_angle_rad(hours), float(sample["declination_deg"]))
	out["updraft_m_s"] = UPDRAFT_M_S * sun if is_low_band(band) and height >= haze_layer.y else 0.0
	out["phenomena"] = names
	return out
