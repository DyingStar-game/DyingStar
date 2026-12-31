class_name WeatherSky
extends RefCounted
## The dust the wind blows off the ground around the eye: a layer near the ground, ray-marched by
## aerial_perspective.gdshader (dust_layer.gdshaderinc), dense at the ground and thinning upward, in
## streaks stretched along the wind that stream past. Client side, owned by AtmosphereRenderer.
##
## Everything it knows of the weather comes through Planet.weather_at / wind_world_at (WeatherSource):
## the wind and the ground's lift threshold give the dust lifted (DustLift), the dust's optical depth
## (a storm, none with UniformWeather) adds to it. Swap the planet's weather source and the layer
## follows, nothing to change here.

## How often the weather is read, seconds.
const REFRESH_S: float = 0.5
## How often the dust walls' light is traced (DustLight.wall_light), seconds: a front at 10-30 m/s moves the
## sun's share by a few percent between two readings, which the renderer's glide (DustLight.STORM_EASE_S) smooths.
const WALL_REFRESH_S: float = 0.25
## The near layer's density: the visibility (m) a full blow (twice the ground's lift threshold) brings
## the plains down to — Koschmieder, β = 3.912 / V — and how the density rises to it with the lift.
const BLOW_VISIBILITY_FULL_M: float = 400.0
const BLOW_POWER: float = 1.5
## A storm's dust_tau is spread over this column (m) from the ground: its extinction near the eye.
const STORM_COLUMN_M: float = 1000.0
## Under this (1/m: 1 % of veil over 10 km) a density gliding to its target is on it.
const DENSITY_LANDED: float = 1e-6
## What the blown dust reflects at most (its brightest channel), and the colour it takes when the
## ground under the observer has none to give (a pale ochre, the corundum plains).
const BLOW_ALBEDO_MAX: float = 0.92
## A powder is paler than its rock (grinding scatters more light, and the fine grains hide the colour of
## the coarse ones): the dust keeps this share of its rock's colour, the rest a pale grey of the same top.
## At full colour, a dark green-grey corundum gave a saturated green dust: a green glow toward the sun at
## the horizon and cyan devils (2026-11-25).
const BLOW_SATURATION: float = 0.4
const BLOW_FALLBACK_COLOUR: Color = Color(0.86, 0.74, 0.56)
## The near layer belongs to an eye on or near the ground: none under it (god mode through the
## terrain drew the whole screen dust-grey), whole from the ground up, gone past NEAR_LAYER_GONE_M
## over it (a wrong ground under a fast flight laid it round the eye in EVA).
const NEAR_LAYER_FULL_M: float = 80.0
const NEAR_LAYER_GONE_M: float = 300.0
## The near layer's e-folding height over the ground (m) and how far it is marched (m). 6 m over 300 m
## read as nothing at all (2026-10-09); 25 m thick and 1 km long, it veils the far relief and the
## horizon the way a blowing day does. Within the ground grid (DustGround.half_m).
const NEAR_LAYER_HEIGHT_M: float = 25.0
const NEAR_LAYER_RANGE_M: float = 1000.0
## The far dust (dust_layer.gdshaderinc dust_far): a layer lying on the real ground out to FAR_RANGE_M
## (m, plus the eye's height), FAR_HEIGHT_M thick, of FAR_SHARE of the near layer's density whatever the
## eye's height, in banks FAR_NOISE_SCALE (m) across. It sets the relief in planes (the far plains and
## valleys sink into the dust, the slopes rise out of it) and lies on the land seen from above (EVA).
## Its ground: a coarse wide grid, FAR_CELL_M cells (24 km across), rebuilt every FAR_REBUILD_M, built
## within FAR_BUDGET_MS a frame. FAR_SHARE 0 = no far dust.
const FAR_RANGE_M: float = 6000.0
const FAR_SHARE: float = 0.6
## Over the ground (m), the far dust fades out from DUST_FADE_FROM_M and is gone at DUST_CEILING_M, where
## nothing of the wind's dust is read, laid or drawn any more. Seen from above, a 60 m layer veils the land
## by a few percent; it still cost its ground grids (rebuilt all the time under a moving eye) and a march
## over the whole screen 6 km plus the eye's height long: 200 fps in EVA (2026-10-13).
const DUST_FADE_FROM_M: float = 3000.0
const DUST_CEILING_M: float = 10000.0
const FAR_HEIGHT_M: float = 60.0
const FAR_NOISE_SCALE: float = 20000.0
const FAR_CELL_M: float = 192.0
const FAR_REBUILD_M: float = 1500.0
const FAR_BUDGET_MS: float = 1.0
## Seconds a ground reader (native sampler frames) is kept at most (_reader).
const READER_LIFE_S: float = 1.0
## How much brighter the dust glows in a lamp's beam than its density alone gives (dust_lamp_gain): an
## IMAGE choice, not physics: at the plains' visibility (km) a real beam is barely seen, only the ground
## it lights. 1 = physical (the first look, liked: the gusts streaming through the beam, 2026-10-10).
const LAMP_GAIN: float = 1.0
## Seated in a vehicle, the march starts this far out (m): the cab stays clear, its windows show the
## dust outside.
const CAB_CLEAR_M: float = 8.0
## The fine gusts travel this much faster than the air (the coarse ones ride it).
const FINE_GUST_SPEED: float = 1.37
## The noise's period (m, the shader's dust_noise_scale), the fine gusts' share of it, the streaks'
## stretch along the wind, how fast their direction follows the wind (1/s), and how far the camera
## goes (m) before the noise's anchor is laid again under it.
const DUST_NOISE_SCALE: float = 110.0
const FINE_SCALE: float = 0.413
const DUST_STRETCH: float = 3.5
const WIND_DIR_RATE: float = 0.3
const ANCHOR_RESET_M: float = 4000.0
## The noise texture: texels a side, and cells across one period (a feature ≈ period / cells).
const NOISE_TEXELS: int = 128
const NOISE_CELLS: float = 14.0

var _last_read_at: float = -INF
var _walls_read_at: float = -INF
## The dust's colour at the eye (the lamps' beams, and the layer before its grids are laid): the ground's
## under the eye, read every REFRESH_S and glided to every frame (ColourGlide). Along the rays the layer
## takes the colour of the ground under each point, from the grids (DustGround.colour_texture).
var _dust_colour_target: Color = BLOW_FALLBACK_COLOUR
var _dust_colour: ColourGlide = ColourGlide.new()
## The layers' densities (1/m), glided every frame to what the weather was last read to give (REFRESH_S), like the
## storm's light: laid at once, the haze switched on and off in half-second steps in flight. The far dust leaves the
## dust devils out: a hundred metres of whirl at the eye powdered the whole plain, 6 km out (2026-12-23).
var _dust_density: float = 0.0
var _dust_target: float = 0.0
var _far_weather: float = 0.0
var _far_target: float = 0.0
## The far dust's density as drawn, before the eye's height: it follows the weather's over FAR_EASE_S, and goes to 0 while
## the far grid is not under the eye (far_ground_cover).
var _far_density: float = 0.0
const FAR_EASE_S: float = 0.8
var _dust_wind: Vector3 = Vector3.ZERO
var _dust_sent: bool = false
## The eye's height over the ground at the last frame (m): over DUST_CEILING_M the weather is not even read.
var _eye_height_m: float = 0.0
var _scroll: Vector3 = Vector3.ZERO
var _scroll_fine: Vector3 = Vector3.ZERO
var _wind_dir: Vector3 = Vector3.ZERO
var _anchor: Vector3 = Vector3.ZERO
var _anchor_set: bool = false
var _noise: Texture3D = null
## The gusts' noise, one for every layer of the run (_shared_noise): its layers made by a worker task
## (_noise_task, writing _noise_layers), the texture made of them on the main thread once they are.
static var _shared_noise: Texture3D = null
static var _noise_task := -1
static var _noise_layers: Array = []
## The real ground around the camera the layer lies on (DustGround), the far dust's coarse wide one,
## and the planet they were laid on.
var _ground: DustGround = DustGround.new()
var _far_ground: DustGround = DustGround.new(FAR_CELL_M, FAR_REBUILD_M)
var _ground_planet: int = 0
## Each grid's ground reader (CaveGround: the terrain's native sampler, bit-identical to
## crack_aware_surface_dist): a GDScript query cost ~320 µs in a village, so the two grids laid at
## arrival took ~8 ms a frame for a minute (2026-11-23), and the eye's own query a third of a ms every
## frame. Renewed for each build and every READER_LIFE_S (_reader).
var _readers: Dictionary = {}  # DustGround or &"eye" -> [CaveGround (null: the plain query), made at (ms)]
## The far dust's banks drifting with the wind, wrapped to FAR_NOISE_SCALE.
var _far_scroll: Vector3 = Vector3.ZERO
## client.ini debug_no_dust_layer: the layer off (its cost and its look).
var _no_dust_layer: bool = ClientConfig.get_bool("debug_no_dust_layer", false)
## The forest round the eye holds its ground (its share of the dust not lifted): no dust blows from under trees.
const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
## client.ini `debug_storm_tau=<optical depth>`: a storm's dust at the eye whatever the weather (-1: the
## weather's), to look at the world in a storm on a stack whose weather is calm. This client only: the server's
## weather, the alarms and the forces are untouched.
var _debug_storm_tau: float = ClientConfig.get_float("debug_storm_tau", -1.0)
## The mean wind of that storm (m/s): the one blowing on preprod's 2-km storm of 2026-12-01.
const DEBUG_STORM_WIND_M_S := 30.0
var _debug_storm_said: bool = false


## Read the weather at [param observer_world_pos] on [param planet] (every REFRESH_S) and set the
## layer's density, colour and start on [param renderer].
func update(renderer: AtmosphereRenderer, planet: Planet, observer_world_pos: Vector3) -> void:
	var now: float = Time.get_ticks_msec() * 0.001
	if now - _walls_read_at >= WALL_REFRESH_S:
		_walls_read_at = now
		renderer.set_walls(walls_light(renderer, planet, observer_world_pos, _eye_height_m)
				if _eye_height_m <= DUST_CEILING_M else DustLight.NO_WALLS)
	if now - _last_read_at < REFRESH_S:
		return
	if _eye_height_m > DUST_CEILING_M:
		# Kilometres over any wall's top and a storm's column (STORM_COLUMN_M): no dust over the eye. Left at its
		# last reading, the light stayed dimmed in flight.
		renderer.set_storm(0.0, Vector3.ONE)
		return
	_last_read_at = now
	var sample: Dictionary = planet.weather_at(observer_world_pos)
	if _debug_storm_tau >= 0.0:
		sample = sample.duplicate()
		sample["dust_tau"] = _debug_storm_tau
		# A storm blows: the sand it lifts is most of what closes the horizon (2 km on preprod, 30 m/s).
		sample["wind_mean_speed_m_s"] = maxf(float(sample.get("wind_mean_speed_m_s", 0.0)), DEBUG_STORM_WIND_M_S)
		if not _debug_storm_said:
			_debug_storm_said = true
			print("[WeatherSky] !! debug_storm_tau=%s -- a storm drawn at the eye, not the weather's." % _debug_storm_tau)
	# The MEAN wind lifts the layer, not the gust at the eye: a gust is a few hundred metres across, and
	# taken for the whole layer (1 km near, 6 km far) it swelled and shrank the band of dust on the
	# horizon every ~20 s while the wind hovered at the lift threshold (2026-11-25). The gusts show in
	# the streaks that stream past (the noise), not in the layer's density.
	var wind_mean: float = float(sample.get("wind_mean_speed_m_s", sample.get("wind_speed_m_s", 0.0)))
	var bare: float = 0.0 if _no_dust_layer else 1.0 - FoliageField.forest
	var storm: float = 0.0 if _no_dust_layer else renderer.dust_sea.storm_tau(sample)
	_dust_target = _density_of(wind_mean, sample, bare, storm)
	_far_target = _dust_target
	if sample.has("devil_dust_tau"):
		_far_target = _density_of(WeatherRelief.wind_without_devils(sample), sample, bare,
				storm - float(sample["devil_dust_tau"]))
	_dust_wind = planet.wind_world_at(observer_world_pos)
	var ground_dir: Vector3 = planet.local_dir_of(observer_world_pos)
	_dust_colour_target = GroundLook.colour_at(planet.planet_data, ground_dir, BLOW_FALLBACK_COLOUR) \
			if not ground_dir.is_zero_approx() else BLOW_FALLBACK_COLOUR
	# The storm's dust over the eye dims the sun and becomes the ambient (AtmosphereRenderer.set_storm), its
	# diffuse light in the hue of the dust drawn round the eye. Less the dust walls' part: they are traced
	# through their volumes instead (walls_light), and counted in both they would dim the light twice.
	var walls_in: float = WeatherRelief.walls_dust_in(sample, planet.elevation_of(observer_world_pos))
	renderer.set_storm(maxf(renderer.dust_sea.storm_light_tau(sample) - walls_in, 0.0),
			dust_hue(blow_albedo_of(_dust_colour_target)))
	# Inside a building the masks keep the room clear; seated, the march starts past the cab.
	var boxed: bool = renderer.weather_masks != null and renderer.weather_masks.inside(observer_world_pos)
	var seated: bool = is_instance_valid(renderer.player) and is_instance_valid(renderer.player.get("_seat_node"))
	renderer.set_dust_param(&"dust_start", CAB_CLEAR_M if seated and not boxed else 0.0)
	renderer.set_dust_param(&"dust_height", NEAR_LAYER_HEIGHT_M)
	renderer.set_dust_param(&"dust_range", NEAR_LAYER_RANGE_M)
	renderer.set_dust_param(&"dust_far_height", FAR_HEIGHT_M)
	renderer.set_dust_param(&"dust_lamp_gain", LAMP_GAIN)
	renderer.set_dust_param(&"dust_far_noise_scale", FAR_NOISE_SCALE)


## A layer's density under a mean wind of [param wind_ms] in [param sample], over a ground whose share [param bare]
## no forest holds, with [param storm] optical depths of a storm's dust.
static func _density_of(wind_ms: float, sample: Dictionary, bare: float, storm: float) -> float:
	return density_for(DustLift.ground_lift(wind_ms, float(sample.get("lift_threshold_m_s", 0.0))) * bare, storm)


## [param density] (1/m) after [param delta] more seconds gliding to [param target], laid on it once there: a layer
## the wind left costs nothing again.
static func glide_density(density: float, target: float, delta: float) -> float:
	var next: float = DustLight.glide_tau(density, target, delta)
	return target if absf(next - target) < DENSITY_LANDED else next


## The light the dust walls near [param observer_world_pos] leave (DustLight.wall_light), the eye
## [param eye_height_m] over the ground: the walls the weather runs there (ClimateWeather.walls_near, the
## called-in ones at the server's time) traced along the sun's ray and over the sky. NO_WALLS without the local
## weather or a sun.
static func walls_light(renderer: AtmosphereRenderer, planet: Planet, observer_world_pos: Vector3,
		eye_height_m: float) -> Vector4:
	var weather := planet.current_weather_source() as ClimateWeather
	if weather == null or not weather.local_enabled or weather.profile == null or planet.planet_data == null \
			or not is_instance_valid(renderer.sun):
		return DustLight.NO_WALLS
	var dir: Vector3 = planet.local_dir_of(observer_world_pos)
	if dir.is_zero_approx():
		return DustLight.NO_WALLS
	var lonlat: Vector2 = HEALPix.vec2lonlat(dir)
	var walls: Array = weather.walls_near(planet, lonlat)
	if walls.is_empty():
		return DustLight.NO_WALLS
	# The sun in the eye's east, north and up: the frame the walls' offsets are in (WeatherRelief.offset_m).
	var axes: Array = Planet.local_axes(dir)
	var star: Vector3 = planet.global_basis.orthonormalized().inverse() * renderer.sun.star_direction
	var sun := Vector3(star.dot(axes[0]), star.dot(axes[1]), star.dot(dir))
	return DustLight.wall_light(walls, lonlat, maxf(eye_height_m, 0.0), sun.normalized(), weather.profile.radius_m)


## Every frame: carry the noise with the wind, keep its frame the planet's, and hand the layer the
## camera's height, the local up and the light. The offset is the camera's position in the planet's
## frame plus the air's travel, wrapped in double precision so the float32 shader never sees more than
## a noise period.
func animate_dust(renderer: AtmosphereRenderer, planet: Planet, camera: Camera3D, delta: float) -> void:
	# One ground query a frame: the eye's height over the drawn ground decides the cut-off, the layer's
	# height and where the ground grids are laid (1.7 m while the planet has no ground data).
	var tok: int = ClientPerf.scope_begin()  # dust:eye, dust:grids, dust:params on the [CPerf+] line
	var dir: Vector3 = Vector3.ZERO
	var surface: float = 0.0
	var height: float = 1.7
	if camera != null and planet.planet_data != null:
		dir = planet.local_dir_of(camera.global_position)
		if not dir.is_zero_approx():
			surface = float(_reader(&"eye", planet.planet_data, false).call(dir))
			height = camera.global_position.distance_to(planet.global_position) - surface
	if camera != null:
		_eye_height_m = height
	ClientPerf.scope_end("dust:eye", tok)
	var reached: bool = camera != null and _eye_height_m <= DUST_CEILING_M
	# Over the ceiling the weather is not read: coming back down, the dust rises from nothing.
	_dust_density = glide_density(_dust_density, _dust_target, delta) if reached else 0.0
	_far_weather = glide_density(_far_weather, _far_target, delta) if reached else 0.0
	if maxf(_dust_density, _far_weather) <= 0.0:
		if _dust_sent:
			renderer.set_dust_param(&"dust_density", 0.0)
			renderer.set_dust_param(&"dust_far_density", 0.0)
			_dust_sent = false
		_far_density = 0.0
		return
	if _noise == null:
		_noise = _gust_noise()
		if _noise == null:
			return  # the layer shows once its noise is made
		renderer.set_dust_param(&"dust_noise", _noise)
	_dust_sent = true
	renderer.set_dust_param(&"dust_albedo", blow_albedo_of(_dust_colour.toward(_dust_colour_target, delta)))
	var to_planet: Basis = planet.global_basis.orthonormalized().inverse()
	var wind_planet: Vector3 = to_planet * _dust_wind
	# The streaks' direction, smoothed: it turns over seconds, never in a frame.
	if wind_planet.length() > 0.1:
		var target: Vector3 = wind_planet.normalized()
		_wind_dir = target if _wind_dir.is_zero_approx() \
				else _wind_dir.lerp(target, clampf(delta * WIND_DIR_RATE, 0.0, 1.0)).normalized()
	var w: Vector3 = _wind_dir if not _wind_dir.is_zero_approx() else Vector3.RIGHT
	var cam_planet: Vector3 = to_planet * (camera.global_position - planet.global_position)
	# The noise is anchored near the player (re-anchored past ANCHOR_RESET_M, rarely): the stretched
	# coordinates stay a few km long, and a turn of the wind moves the pattern by millimetres.
	if not _anchor_set or cam_planet.distance_to(_anchor) > ANCHOR_RESET_M:
		_anchor = cam_planet
		_anchor_set = true
	var squeeze: float = 1.0 - 1.0 / DUST_STRETCH
	var cam_q: Vector3 = _stretch(cam_planet - _anchor, w, squeeze)
	# The air's travel, in the stretched space, wrapped to each scale's period as it goes.
	var travel: Vector3 = _stretch(-wind_planet * delta, w, squeeze)
	var period_c: float = DUST_NOISE_SCALE
	var period_f: float = DUST_NOISE_SCALE * FINE_SCALE
	_scroll = wrap_to_period(_scroll + travel, period_c)
	_scroll_fine = wrap_to_period(_scroll_fine + travel * FINE_GUST_SPEED, period_f)
	_far_scroll = wrap_to_period(_far_scroll - wind_planet * delta, FAR_NOISE_SCALE)
	renderer.set_dust_param(&"dust_wind_dir", w)
	renderer.set_dust_param(&"dust_stretch", DUST_STRETCH)
	renderer.set_dust_param(&"dust_noise_scale", DUST_NOISE_SCALE)
	var up: Vector3 = (camera.global_position - planet.global_position).normalized()
	if surface > 0.0:
		tok = ClientPerf.scope_begin()
		_lay_grounds(renderer, planet, dir * surface, cam_planet, height < NEAR_LAYER_GONE_M)
		ClientPerf.scope_end("dust:grids", tok)
	tok = ClientPerf.scope_begin()
	renderer.set_dust_param(&"dust_frame", to_planet)
	renderer.set_dust_param(&"dust_offset", wrap_to_period(cam_q + _scroll, period_c))
	renderer.set_dust_param(&"dust_offset_fine", wrap_to_period(cam_q + _scroll_fine, period_f))
	renderer.set_dust_param(&"dust_up", up)
	renderer.set_dust_param(&"dust_cam_height", height)
	var share: float = near_layer_share(height)
	renderer.set_dust_param(&"dust_density", _dust_density * share)
	_push_far(renderer, cam_planet, height, share, delta)
	var masks: Array[Projection] = renderer.weather_masks.masks_for(camera.global_position) \
			if renderer.weather_masks != null else ([] as Array[Projection])
	renderer.set_dust_param(&"dust_mask_count", masks.size())
	if not masks.is_empty():
		renderer.set_dust_param(&"dust_mask", masks)
	DustLight.push(renderer, up, renderer.storm_tau_above)
	ClientPerf.scope_end("dust:params", tok)


## The far dust: its density whatever the eye's height, its reach (longer by the eye's height, so the
## land below is still covered from EVA), where it starts (past the near layer while that is seen,
## from the eye once it is gone) and its banks' place on the planet (wrapped in double precision).
func _push_far(renderer: AtmosphereRenderer, cam_planet: Vector3, height: float, share: float, delta: float) -> void:
	var cover: float = far_ground_cover((cam_planet - _far_ground.anchor), _far_ground.up, _far_ground.half()) \
			if _far_ground.ready else 0.0
	_far_density = lerpf(_far_weather * FAR_SHARE * cover, _far_density, exp(-delta / FAR_EASE_S))
	renderer.set_dust_param(&"dust_far_density", _far_density * far_layer_share(height))
	renderer.set_dust_param(&"dust_far_range", FAR_RANGE_M + maxf(height, 0.0))
	renderer.set_dust_param(&"dust_far_start", lerpf(0.0, NEAR_LAYER_RANGE_M * 0.7, share))
	renderer.set_dust_param(&"dust_far_fade", lerpf(1.0, NEAR_LAYER_RANGE_M * 0.3, share))
	renderer.set_dust_param(&"dust_far_noise_offset", wrap_to_period(cam_planet + _far_scroll, FAR_NOISE_SCALE))


## The two ground grids, by name, for the dust's cost probe (DustCostProbe).
func grids() -> Dictionary:
	return {"near": _ground, "far": _far_ground}


## Keep both ground grids around [param ground_point] (planet-local, the ground under the camera) and
## hand the layer the camera's place on them. Grids laid on another planet are dropped first.
## [param near]: lay the near grid too (only while the near layer can be seen, under NEAR_LAYER_GONE_M).
func _lay_grounds(renderer: AtmosphereRenderer, planet: Planet, ground_point: Vector3, cam_planet: Vector3,
		near: bool) -> void:
	if planet.get_instance_id() != _ground_planet:
		_ground = DustGround.new()
		_far_ground = DustGround.new(FAR_CELL_M, FAR_REBUILD_M)
		_ground_planet = planet.get_instance_id()
		_readers.clear()
		renderer.set_dust_param(&"dust_ground_on", 0)
		renderer.set_dust_param(&"dust_far_ground_on", 0)
	var data: PlanetData = planet.planet_data
	var colour: Callable = func(dir: Vector3, ground_r: float) -> Color:
		var a: Vector3 = blow_albedo_of(GroundLook.colour_at(data, dir, BLOW_FALLBACK_COLOUR, ground_r - data.radius))
		return Color(a.x, a.y, a.z)
	# A whole grid's heights go to a worker, each worker reader new (DustGround.update's radius_source).
	# The reader is handed inside a lambda that captures it: a method Callable (fresh.ground_dist) holds no
	# reference, so the RefCounted reader was freed on return and the worker called a dead object (release
	# build: SIGSEGV in Callable::callp on arrival, 2026-11-30).
	var source: Callable = func() -> Callable:
		var fresh: CaveGround = CaveGround.reader(data)
		if fresh == null:
			return data.crack_aware_surface_dist
		return func(dir: Vector3) -> float: return fresh.ground_dist(dir)
	if near:
		var near_radius: Callable = _reader(_ground, data, not _ground.is_building())
		_lay_grid(renderer, _ground, "dust_ground", ground_point, cam_planet, near_radius, DustGround.BUDGET_MS, colour,
				source)
	var far_radius: Callable = _reader(_far_ground, data, not _far_ground.is_building())
	_lay_grid(renderer, _far_ground, "dust_far_ground", ground_point, cam_planet, far_radius, FAR_BUDGET_MS, colour,
			source)
	# The far grid's highest ground over the ground under the camera: where the far dust ends going up.
	renderer.set_dust_param(&"dust_far_ground_lift", _lift_over(_far_ground, ground_point))
	# How far the near grid's highest ground stands over the ground under the camera: the layer
	# reaches that much higher than the flat test says (a hill ahead holds dust over the eye's level).
	renderer.set_dust_param(&"dust_ground_lift", _lift_over(_ground, ground_point))


## How far (m) the highest ground of [param grid] stands over [param ground_point]; 0 once the camera has left it.
static func _lift_over(grid: DustGround, ground_point: Vector3) -> float:
	if not grid.holds(ground_point):
		return 0.0
	return maxf(0.0, grid.top_m - (ground_point - grid.anchor).dot(grid.up))


## How [param key] (a ground grid, or the eye) reads the ground: through its reader, a new one every
## READER_LIFE_S and whenever [param fresh] (a grid with no build running: the next update may start one).
## A TileFrame remembers what it read, a tile still streaming in included: kept for a whole build, the
## arrival's first grids lay on the coarser level the frame climbed to (up to 10 m off, 2026-11-23);
## renewed, they catch up as the GDScript query does.
func _reader(key: Variant, data: PlanetData, fresh: bool) -> Callable:
	var now: int = Time.get_ticks_msec()
	var held: Array = _readers.get(key, [])
	if held.is_empty() or fresh or now - int(held[1]) > READER_LIFE_S * 1000.0:
		held = [CaveGround.reader(data), now]
		_readers[key] = held
	var reader: CaveGround = held[0]
	return reader.ground_dist if reader != null else data.crack_aware_surface_dist


## Keep [param grid] around [param ground_point] and hand the layer its uniforms, named [param prefix]_*:
## the texture and frame when a new grid is swapped in, the camera relative to its anchor every frame
## (computed here in double precision: small numbers for the shader).
static func _lay_grid(renderer: AtmosphereRenderer, grid: DustGround, prefix: String, ground_point: Vector3,
		cam_planet: Vector3, radius: Callable, budget_ms: float, colour: Callable,
		radius_source: Callable = Callable()) -> void:
	if grid.update(ground_point, radius, budget_ms, colour, radius_source):
		renderer.set_dust_param(prefix, grid.texture)
		renderer.set_dust_param(prefix + "_colour", grid.colour_texture)
		renderer.set_dust_param(prefix + "_east", grid.east)
		renderer.set_dust_param(prefix + "_north", grid.north)
		renderer.set_dust_param(prefix + "_up", grid.up)
		renderer.set_dust_param(prefix + "_half", grid.half())
	# A grid the camera has left tells nothing of the ground here: the flat plane under the camera until the next one.
	var under: bool = grid.holds(ground_point)
	renderer.set_dust_param(prefix + "_on", 1 if under else 0)
	if under:
		renderer.set_dust_param(prefix + "_cam", cam_planet - grid.anchor)


## The layer's extinction at the ground (1/m): the dust the wind lifts ([param lifted], 0..1, DustLift)
## plus a storm's [param dust_tau] spread over STORM_COLUMN_M.
static func density_for(lifted: float, dust_tau: float) -> float:
	return blow_extinction(lifted) + maxf(dust_tau, 0.0) / STORM_COLUMN_M


## [param v] with its part along [param w] shrunk by [param squeeze]: the streaks' stretch.
static func _stretch(v: Vector3, w: Vector3, squeeze: float) -> Vector3:
	return v - w * v.dot(w) * squeeze


## Each component of [param v] wrapped into [0, period): the noise repeats every period, so the
## pattern is the same and the numbers stay small for the float32 shader.
static func wrap_to_period(v: Vector3, period: float) -> Vector3:
	return Vector3(fposmod(v.x, period), fposmod(v.y, period), fposmod(v.z, period))


## A seamless 3D noise for the layer's gusts: NOISE_TEXELS a side, NOISE_CELLS features across, three octaves.
static func _gust_fast_noise() -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = NOISE_CELLS / float(NOISE_TEXELS)
	noise.fractal_octaves = 3
	return noise


## The layers a seamless NoiseTexture3D of _gust_fast_noise() makes (its default skirt and normalisation), on any
## thread. A NoiseTexture3D makes its first ones on the main thread, at once: 2.4 s in the frame the player
## appeared (2026-11-24).
static func gust_layers() -> Array:
	return _gust_fast_noise().get_seamless_image_3d(NOISE_TEXELS, NOISE_TEXELS, NOISE_TEXELS, false, 0.1, true)


## The gusts' texture, or null while its layers are being made (asked first: their making starts).
static func _gust_noise() -> Texture3D:
	if _shared_noise != null:
		return _shared_noise
	if _noise_task < 0:
		_noise_task = PerfTasks.add_task("weather:gust_noise", func() -> void: _noise_layers = gust_layers(), false, "dust gust noise")
		return null
	if not WorkerThreadPool.is_task_completed(_noise_task):
		return null
	PerfTasks.wait(_noise_task, "weather_sky")
	var layers: Array[Image] = []
	layers.assign(_noise_layers)
	var texture := ImageTexture3D.new()
	texture.create(layers[0].get_format(), NOISE_TEXELS, NOISE_TEXELS, NOISE_TEXELS, false, layers)
	_shared_noise = texture
	_noise_layers = []
	return _shared_noise


## How far the far grid's ground is still the ground around an eye at [param from_anchor] of its anchor (planet-local, m):
## 1 over its middle, 0 at its edge ([param half_m]). Past it the grid's edge carries on flat while the planet curves away:
## an eye that outran its grid saw the plains under a thick pink veil, gone in one frame when the next grid came.
static func far_ground_cover(from_anchor: Vector3, up: Vector3, half_m: float) -> float:
	return 1.0 - smoothstep(half_m * 0.5, half_m, (from_anchor - up * from_anchor.dot(up)).length())


## How much of the far dust an eye [param height_m] over the ground still sees: all of it under
## DUST_FADE_FROM_M, none from DUST_CEILING_M up.
static func far_layer_share(height_m: float) -> float:
	return 1.0 - smoothstep(DUST_FADE_FROM_M, DUST_CEILING_M, height_m)


## How much of the near layer an eye [param height_m] over the ground sees (see NEAR_LAYER_FULL_M).
static func near_layer_share(height_m: float) -> float:
	return smoothstep(-2.0, 0.5, height_m) * (1.0 - smoothstep(NEAR_LAYER_FULL_M, NEAR_LAYER_GONE_M, height_m))


## The near layer's grey extinction (1/m) for a ground lifted [param lifted] (0..1, DustLift):
## β = 3.912 / BLOW_VISIBILITY_FULL_M × lifted^BLOW_POWER (Koschmieder). 0 without lift.
static func blow_extinction(lifted: float) -> float:
	if lifted <= 0.0:
		return 0.0
	return 3.912 / BLOW_VISIBILITY_FULL_M * pow(clampf(lifted, 0.0, 1.0), BLOW_POWER)


## The dust's single-scattering albedo from the colour of the ground it is made of: the colour scaled
## so its brightest channel is BLOW_ALBEDO_MAX (mineral dust absorbs a little of everything, and more of
## what the ground does not reflect), paler than the rock (BLOW_SATURATION). A black or unknown ground
## gives the fallback.
static func blow_albedo_of(ground: Color) -> Vector3:
	var top: float = maxf(ground.r, maxf(ground.g, ground.b))
	if top <= 1e-6:
		return blow_albedo_of(BLOW_FALLBACK_COLOUR)
	var full: Vector3 = Vector3(ground.r, ground.g, ground.b) / top * BLOW_ALBEDO_MAX
	return (Vector3.ONE * BLOW_ALBEDO_MAX).lerp(full, BLOW_SATURATION)


## The hue the light scattered inside a dust of [param albedo] takes: the albedo over its brightest channel,
## so it only takes light away. One scattering's worth: the light inside a thick dust has scattered several
## times and is redder still, a simplification on the side of too little colour.
static func dust_hue(albedo: Vector3) -> Vector3:
	var top: float = maxf(albedo.x, maxf(albedo.y, albedo.z))
	return albedo / top if top > 1e-6 else Vector3.ONE
