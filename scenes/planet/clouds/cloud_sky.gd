class_name CloudSky
extends Node
## The clouds of a planet with water (WaterWeather), seen from the ground, from inside and from orbit: volumes marched on the
## graphics card before each frame, lit by the star through the planet's own air, with their shadow on the land, their light in
## the sky's ambient and the rain falling under them. Client only; one per observer, made by ClientSky.
##
## Nothing here decides the weather: the shaders read the rule WaterWeather holds (cloud_rule.glslinc is its twin), under the
## same systems and the same clock, so two players see the same sky.
##
## A frame: the rule laid on maps round the eye (now and then, it moves slowly), the clouds' shadow maps (in turn), a quarter of
## the picture (cloud_march), the rest kept from the frames before (cloud_resolve), the sky all round for the ambient light
## (cloud_dome), and one reading of the light where the eye is (cloud_probe), given back to the sun and the haze. The card's side
## is CloudGpu.

const GameLookScript := preload("res://scenes/common/game_look.gd")
const CloudGpuScript := preload("res://scenes/planet/clouds/cloud_gpu.gd")
const CloudCoverScript := preload("res://scenes/planet/clouds/cloud_cover.gd")
const RainFallScript := preload("res://scenes/planet/clouds/rain_fall.gd")
const StormFlashesScript := preload("res://scenes/planet/clouds/storm_flashes.gd")
const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
## Under this height (m) one is under the clouds, over that one the rain has not begun to fall.
const RAIN_UNDER_M := Vector2(900.0, 1700.0)
## How often the wind and the wet of the ground are read (s), and how fast they glide to it (per second).
const WIND_EVERY_S := 0.5
const WET_EVERY_S := 2.0
const WET_RATE := 0.25
## Half the width (m) of the rule's three maps round the eye when it is low. High up they widen: the last one holds all that is
## in sight, up to MAP_MOST_M (over that the whole planet's map is as fine), the first one MAP_PER_HEIGHT of the height.
const MAP_HALF_M := [45000.0, 200000.0, 900000.0]
const MAP_MOST_M := 7.0e6
const MAP_PER_HEIGHT := 0.35
## Rows of a map done in one frame; a map is done again when the eye has gone that share of its half width, when its width should
## change by that share, or when it is that old (s).
const MAP_ROWS := 128
const MAP_GONE := 0.05
const MAP_OLD_S := [1.0, 4.0, 12.0]
## The shadow's: the last one widens too, by that much of the height.
const SHADE_HALF_M := [7000.0, 36000.0, 190000.0]
const SHADE_PER_HEIGHT := 1.2
const SHADE_MOST_M := 2.5e6
## Rows of the whole planet's map done in one frame, how often it is done again (s), and over what height it is looked at (m).
const WORLD_ROWS := 32
const WORLD_EVERY_S := 45.0
const WORLD_FROM_M := 1.5e6
## The highest clouds (m): what is seen of them goes past the horizon.
const TOP_M := 13200.0
## Periods of the puffs and of the wisps that eat them (m), and how fast they go round with the wind (m/s, eastwards).
const PUFF_M := 8200.0
const WISP_M := 950.0
const BROAD_M := PUFF_M * 6.0
const DRIFT_M_S := -5.0
## Over that many planet's radii from its centre, nothing is drawn.
const FAR_RADII := 14.0
const SYSTEMS := 40
## How much the water torn up by the strongest wind hides (1/m): two thirds at 300 m.
const TORN_PER_M := 0.0036
## A flash hides the rain for a frame or two when it adds more than this share to the light there was.
const FLASH_SHOWS := 0.35
const FLASHES := 6
## How much the eye opens at most by day under clouds that leave less than a sixteenth of the light (1: not at all).
const EYE_OPENS := 2.5
const SUB_PIXELS := [0, 3, 1, 2]
## The damp air the sun's shafts show in, at its thickest: how much of the light a metre of it takes at sea level, and its scale
## height (m). It comes in spells, three slow waves that cross the land: their periods (s) and their ways (rad to a planet's radius).
const DAMP_PER_M := 1.0 / 9000.0
const DAMP_HIGH_M := 1100.0
const SPELL_S := [1260.0, 787.0, 2030.0]
const SPELL_WAYS := [Vector3(61.0, 24.0, -37.0), Vector3(-29.0, 71.0, 43.0), Vector3(17.0, -52.0, 58.0)]
const SPELL_FROM := Vector2(0.75, 1.7)
## The weather called in to see them (WaterWeather.call_weather).
const SHAFTS_CALLED := &"breaks"

## The observer (its `camera`), its atmosphere and its sun: set by ClientSky.
var player: Node3D = null
var atmosphere: AtmosphereRenderer = null
var sun: PlayerSunLight = null
## Steps a ray may take, and how much one grows with the distance: the picture's quality.
var steps := 220
var stride := 0.018
## The picture's size next to the screen's (each frame marches a quarter of it), and the most lines it has.
var picture_scale := 1.0
var picture_lines := 1080.0
## The share of the sun the clouds leave where the eye is (0..1).
var beam := 1.0
## The sky over the eye: cover, kind, rain (mm/h).
var over := Vector3.ZERO
## Lightning now: [position in the planet's frame (m from its centre), brightness].
var flashes: Array = []

## What the clouds send down where the observer is, on the scale of the sun's own light (linear): what lights the forest under an
## overcast sky. Black without clouds.
static var soft_light := Color.BLACK
## The light of the open sky there, between the clouds, by how much they hide the sun: black as long as it shines.
static var open_light := Color.BLACK
## How much the eye opens under clouds that leave little of the day (1: not at all): the picture's exposure (FoliageField).
static var eye_opens := 1.0
## The wind where the observer is, the planet's own axes (m/s): what the plants bend to. A breeze without a water weather.
static var wind := Vector3(1.0, 0.0, 0.3)

var gpu: CloudGpu = CloudGpuScript.new()

var _weather: WaterWeather = null
var _body: Planet = null
var _quad: MeshInstance3D = null
var _cover: CloudCoverScript = null  # what stands before them, on the camera that has _quad
var _material: ShaderMaterial = null
var _count := 0
var _was := {}
var _map_axes: Array[Basis] = [Basis(), Basis(), Basis()]
var _map_half := [MAP_HALF_M[0], MAP_HALF_M[1], MAP_HALF_M[2]]
var _map_slot := [0, 1, 2]
var _map_age := [0.0, 0.0, 0.0]
var _map_filled := [false, false, false]
var _made := {}  # the map being made: layer, slot, axes, half, row
var _shade_axes: Array[Basis] = [Basis(), Basis(), Basis()]
var _shade_half := [SHADE_HALF_M[0], SHADE_HALF_M[1], SHADE_HALF_M[2]]
var _shade_filled := [false, false, false]
var _world_row := 0
var _world_since := 0.0
var _systems := 0  # how many the whole planet's map was drawn under
var _rule_t := -1.0e12
var _shown := false
var _rain: RainFall = null
var _storm: StormFlashes = null
var _wind_to := Vector3(1.0, 0.0, 0.3)
var _wind_in := 0.0
var _wet_in := 0.0
var _wet_to := 0.0
var _wet := 0.0
var _delta := 0.016
var _flash := 0.0  # what the flashes add to the light, the frame before
var _damp := 0.0  # the damp air now, a share of its thickest


func _ready() -> void:
	if OS.has_feature("dedicated_server") or RenderingServer.get_rendering_device() == null:
		set_process(false)
		return
	process_priority = 120  # after the sun (100) and the atmosphere (110)
	RenderingServer.frame_pre_draw.connect(_before_draw)


func _exit_tree() -> void:
	_show(false)
	if RenderingServer.frame_pre_draw.is_connected(_before_draw):
		RenderingServer.frame_pre_draw.disconnect(_before_draw)


func _enter_tree() -> void:
	if is_node_ready() and is_processing() and not RenderingServer.frame_pre_draw.is_connected(_before_draw):
		RenderingServer.frame_pre_draw.connect(_before_draw)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and gpu != null:
		RenderingServer.call_on_render_thread(gpu.free_all)


## Whether clouds are drawn now.
func is_shown() -> bool:
	return _shown


## The weather they are drawn from, null while none are.
func weather() -> WaterWeather:
	return _weather if _shown else null


func body() -> Planet:
	return _body if _shown else null


func _process(delta: float) -> void:
	_find_weather()
	if not _shown:
		return
	_world_since += delta
	_delta = delta
	_read_weather(delta)
	# the light where the eye is, as the card last read it: glided to
	if gpu.probe.size() >= 12:
		var k := 1.0 - exp(-delta * 2.5)
		beam = lerpf(beam, clampf(gpu.probe[8], 0.0, 1.0), k)
		soft_light = soft_light.lerp(Color(gpu.probe[4], gpu.probe[5], gpu.probe[6]), k)
		open_light = open_light.lerp(Color(gpu.probe[0], gpu.probe[1], gpu.probe[2]) * (gpu.probe[7] * (1.0 - beam)), k)
		over = over.lerp(Vector3(gpu.probe[9], gpu.probe[10], 60.0 * gpu.probe[11] * gpu.probe[11]), k)


## The wind and how wet the ground is, read now and then and glided to.
func _read_weather(delta: float) -> void:
	_wind_in -= delta
	_wet_in -= delta
	var at: Vector3 = player.camera.global_position
	var up := _body.to_local(at).normalized()
	if _wind_in <= 0.0:
		_wind_in = WIND_EVERY_S
		var s := _body.weather_at(at)
		var axes: Array = Planet.local_axes(up)
		_wind_to = (axes[0] as Vector3) * float(s.get("wind_east_m_s", 1.0)) + (axes[1] as Vector3) * float(s.get("wind_north_m_s", 0.0))
	if _wet_in <= 0.0:
		var first := _wet_in < -1000.0
		_wet_in = WET_EVERY_S
		_wet_to = _weather.wet_at(_body, up)
		if first:
			_wet = _wet_to
	wind = wind.lerp(_wind_to, clampf(delta * 0.8, 0.0, 1.0))
	_wet = move_toward(_wet, _wet_to, delta * WET_RATE)
	RenderingServer.global_shader_parameter_set(&"wet_ground", Vector4(_wet, clampf(over.z / 12.0, 0.0, 1.0),
			fposmod(ClimateWeather.now(), 4096.0), 0.0))


## The rain and the lightning, right before the frame is drawn.
func _fall_and_flash(eye: Vector3, frame: Basis, height: float) -> void:
	var open := 1.0 - sun.underground
	if not is_instance_valid(_storm):
		_storm = StormFlashesScript.new()
		_body.add_child(_storm)
		_storm.setup(_body, _weather)
	_storm.open_air = open
	_storm.advance(eye)
	flashes = _storm.alight
	if not is_instance_valid(_rain):
		_rain = RainFallScript.new()
		_rain.player = player
		player.camera.add_child(_rain)
	if _body.planet_data.sea_surface and height < _body.planet_data.sea_level():
		open = 0.0  # under the sea
	var falls := over.z * open * (1.0 - smoothstep(RAIN_UNDER_M.x, RAIN_UNDER_M.y, height)) * (1.0 - 0.75 * FoliageField.roofed)
	var light := Vector3(soft_light.r, soft_light.g, soft_light.b)
	if gpu.probe.size() >= 12:
		light += Vector3(gpu.probe[0], gpu.probe[1], gpu.probe[2]) * gpu.probe[7]
	_tear(eye, frame, light, falls)
	light = light * 1.5 + Vector3.ONE * (0.25 * sun.sun_energy * beam)
	var flash := 0.0
	for f: Array in flashes:
		flash += float(f[1]) * 90.0 / maxf(eye.distance_to(f[0]), 500.0)
	# When a flash lights a dark sky at once, the picture's smoothing (TAA) keeps the sky of the frame before round every drop: the
	# drops wait for the sky, a few hundredths of a second. By day, or far off, a flash adds little: under the great cyclone, where one
	# strikes every moment, the rain was gone from a frame in four.
	_rain.strength = 0.0 if flash > _flash * 1.1 + 0.02 + FLASH_SHOWS * light.y else minf(_rain.strength + _delta * 25.0, 1.0)
	_flash = flash
	light += Vector3(0.78, 0.86, 1.0) * flash
	# the crowns stop the wind as they stop the rain
	var blown := wind * (1.0 - 0.88 * FoliageField.roofed)
	_rain.advance(_body, eye, frame, player.camera.global_basis.orthonormalized(), falls, blown, light, _delta)


## The water a gale tears up round the eye: one sees no farther than some hundred metres. [param light] comes from all round, it rains
## [param falls] mm/h there.
func _tear(eye: Vector3, frame: Basis, light: Vector3, falls: float) -> void:
	var gusts := 1.0 + 0.18 * sin(ClimateWeather.now() * 0.9) + 0.12 * sin(ClimateWeather.now() * 2.3 + 1.0)
	var hides := TORN_PER_M * smoothstep(26.0, 60.0, wind.length()) * clampf(falls / 12.0, 0.0, 1.0) * gusts
	_material.set_shader_parameter("torn", Vector4(light.x, light.y, light.z, hides))
	_material.set_shader_parameter("up_view",
			player.camera.global_basis.orthonormalized().transposed() * (frame.transposed() * eye.normalized()))


func _find_weather() -> void:
	var under: Planet = atmosphere.current_body() if is_instance_valid(atmosphere) else null
	var found: WaterWeather = null
	if under != null and under.planet_data != null and atmosphere.current_profile() != null and not XRMode.is_active() \
			and is_instance_valid(player) and player.camera != null:
		found = under.current_weather_source() as WaterWeather
		if found != null and (not found.maps_ready() or under.to_local(player.camera.global_position).length() \
				> under.planet_data.radius * FAR_RADII):
			found = null
	if found != _weather or under != _body:
		_weather = found
		_body = under
		_forget()
	_show(found != null)


## Everything again from nothing: another planet, another hour.
func _forget() -> void:
	_was = {}
	_map_filled = [false, false, false]
	_shade_filled = [false, false, false]
	_world_row = 0
	_wind_in = 0.0
	_wet_in = -2000.0
	if is_instance_valid(_storm):
		_storm.queue_free()
		_storm = null


func _show(on: bool) -> void:
	if on == _shown:
		return
	_shown = on
	if is_instance_valid(_quad):
		_quad.visible = on
		_cover.enabled = on
	if not on:
		beam = 1.0
		over = Vector3.ZERO
		soft_light = Color.BLACK
		open_light = Color.BLACK
		eye_opens = 1.0
		wind = Vector3(1.0, 0.0, 0.3)
		_wet = 0.0
		RenderingServer.global_shader_parameter_set(&"wet_ground", Vector4.ZERO)
		for one: Node in [_rain, _storm]:
			if is_instance_valid(one):
				one.queue_free()
		_rain = null
		_storm = null
	if not on and is_instance_valid(atmosphere):
		atmosphere.set_clouds(false, {})


func _make_quad() -> void:
	_material = ShaderMaterial.new()
	_material.shader = load("res://scenes/planet/clouds/cloud_composite.gdshader")
	_material.render_priority = -98  # after the air (-100) and the jungle's shafts of light (-99)
	_material.set_shader_parameter("cloud_light", gpu.light_tex)
	_material.set_shader_parameter("cloud_far", gpu.far_tex)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_quad = MeshInstance3D.new()
	_quad.name = "Clouds"
	_quad.mesh = quad
	_quad.material_override = _material
	_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_quad.extra_cull_margin = 16384.0
	_quad.layers = Globals.RENDER_MASK_LOCAL
	_quad.position = Vector3(0.0, 0.0, -1.0)
	player.camera.add_child(_quad)
	_cover = CloudCoverScript.new(gpu)
	var over_all: Compositor = player.camera.compositor if player.camera.compositor != null else Compositor.new()
	over_all.compositor_effects = over_all.compositor_effects + ([_cover] as Array[CompositorEffect])
	player.camera.compositor = over_all


static func _axes_of(up: Vector3) -> Basis:
	var east := Vector3(up.z, 0.0, -up.x).normalized() if absf(up.y) < 0.999 else Vector3.RIGHT
	east = (east - up * east.dot(up)).normalized()
	return Basis(east, up.cross(east), up)


## The frame's numbers and the passes to run, once everything that moves the camera has.
func _before_draw() -> void:
	if not _shown or not is_instance_valid(player) or player.camera == null or not is_instance_valid(_body):
		return
	if not is_instance_valid(_quad):
		_make_quad()
	var cam: Camera3D = player.camera
	var frame := _body.global_transform.basis.orthonormalized().inverse()
	var eye := frame * (cam.global_position - _body.global_position)
	var up := eye.normalized()
	var proj := cam.get_camera_projection()
	var view := cam.get_viewport().get_visible_rect().size
	if cam.get_viewport() is Window:
		view = Vector2((cam.get_viewport() as Window).size)
	_cover.view = Vector4(1.0 / proj.x.x, 1.0 / proj.y.y, cam.near, cam.far)
	var kept := Vector2i(view * minf(picture_scale, picture_lines / view.y) / 2.0).max(Vector2i(64, 36)) * 2
	var height := eye.length() - _body.planet_data.radius
	_fall_and_flash(eye, frame, height)
	var rule := _weather.rule_now(_body)
	if absf(rule.t - _rule_t) > 120.0:
		_forget()
	_rule_t = rule.t
	if _weather.called() != _was.get("called", _weather.called()):
		_map_filled = [false, false, false]
		_world_row = 0
	if rule.at.size() != _systems:  # the service's first word, or a storm is born: the planet's map is of another sky
		_world_row = 0
		_systems = rule.at.size()
	var jobs := []
	_plan_maps(jobs, up, height)
	_plan_shades(jobs, up, height)
	_plan_shafts(jobs, up, height)
	var now := {"size": kept, "eye": eye, "axes": frame * cam.global_basis.orthonormalized(),
		"tan": Vector2(1.0 / proj.x.x, 1.0 / proj.y.y), "called": _weather.called()}
	var same: bool = _was.get("size", Vector2i.ZERO) == kept and (_was["eye"] as Vector3).distance_to(eye) < 20000.0
	var data := _pack(rule, now, _was if same else {}, frame)
	_was = now
	_count += 1
	RenderingServer.call_on_render_thread(gpu.draw.bind(data.to_byte_array(), jobs, kept, _count, _weather.maps_bytes()))
	_give_light(frame)


## How wide (half, m) the rule's maps should be for an eye [param height] m up over a planet of [param radius].
static func map_halves(height: float, radius: float) -> Array:
	var seen := acos(radius / (radius + maxf(height, 0.0) + TOP_M)) + acos(radius / (radius + TOP_M))
	var last := clampf(2.0 * tan(seen * 0.5) * radius / 0.8, MAP_HALF_M[2], MAP_MOST_M)
	var first := clampf(height * MAP_PER_HEIGHT, MAP_HALF_M[0], MAP_HALF_M[2])
	return [first, maxf(sqrt(first * last), MAP_HALF_M[1]), last]


func _plan_maps(jobs: Array, up: Vector3, height: float) -> void:
	var radius: float = _body.planet_data.radius
	var halves := map_halves(height, radius)
	var side := CloudGpuScript.MAP_SIZE
	var most := 1.0
	var next := -1
	for i in 3:
		_map_age[i] += _delta
		if not _map_filled[i]:
			_map_axes[i] = _axes_of(up)
			_map_half[i] = halves[i]
			_map_age[i] = 0.0
			_map_filled[i] = true
			_made = {}
			jobs.append(["map", _map_slot[i], 0, side, _map_axes[i], halves[i]])
			continue
		var late := maxf(_map_axes[i].z.distance_to(up) * radius / (float(_map_half[i]) * MAP_GONE),
				maxf(absf(log(float(halves[i]) / float(_map_half[i]))) / MAP_GONE, float(_map_age[i]) / float(MAP_OLD_S[i])))
		if late > most:
			most = late
			next = i
	if _made.is_empty() and next >= 0:
		_made = {"layer": next, "slot": 6 - int(_map_slot[0]) - int(_map_slot[1]) - int(_map_slot[2]), "axes": _axes_of(up),
			"half": halves[next], "row": 0}
	elif not _made.is_empty() and int(_made["row"]) >= side:  # drawn in the frames before: read from now on
		var i: int = _made["layer"]
		_map_slot[i] = _made["slot"]
		_map_axes[i] = _made["axes"]
		_map_half[i] = _made["half"]
		_map_age[i] = 0.0
		_made = {}
	if not _made.is_empty():
		jobs.append(["map", _made["slot"], _made["row"], MAP_ROWS, _made["axes"], _made["half"]])
		_made["row"] += MAP_ROWS
	if _world_row < CloudGpuScript.WORLD_SIZE.y:
		jobs.append(["world", _world_row, WORLD_ROWS])
		_world_row += WORLD_ROWS
		_world_since = 0.0
	elif _world_since > WORLD_EVERY_S and height > WORLD_FROM_M:
		_world_row = 0


func _plan_shades(jobs: Array, up: Vector3, height: float) -> void:
	for i in 3:
		if _shade_filled[i] and _count % 6 != i * 2:
			continue
		var half: float = SHADE_HALF_M[i] if i < 2 else clampf(height * SHADE_PER_HEIGHT, SHADE_HALF_M[2], SHADE_MOST_M)
		# they stay where they are until the eye has gone some way: their grain does not swim
		var way: float = half / atmosphere.current_profile().planet_radius * 0.08
		if not _shade_filled[i] or _shade_axes[i].z.distance_to(up) > way or absf(log(half / float(_shade_half[i]))) > 0.08:
			_shade_axes[i] = _axes_of(up)
			_shade_half[i] = half
		_shade_filled[i] = true
		jobs.append(["shade", i])


## How damp the air under the clouds is by itself at a place [param up] at [param t] (s), 0 most of the time, 1 at its thickest: the
## same for all who stand there.
static func damp_spell(up: Vector3, t: float) -> float:
	var s := 0.0
	for i in SPELL_S.size():
		s += sin(fposmod(t / SPELL_S[i], 1.0) * TAU + up.dot(SPELL_WAYS[i]))
	return smoothstep(SPELL_FROM.x, SPELL_FROM.y, s)


## How much of the damp air there is to see shafts in: a spell of it or the ground still [param wet] once the rain is over, under
## clouds ([param sky]: cover, kind, rain in mm/h), by day ([param high]: the star's height, a sine), for an eye [param height] m up.
static func damp_air(spell: float, wet: float, sky: Vector3, high: float, height: float) -> float:
	var damp := maxf(spell, smoothstep(0.25, 0.7, wet)) * (1.0 - smoothstep(0.3, 4.0, sky.z))
	damp *= lerpf(1.0, 0.3, smoothstep(0.62, 0.9, high))  # from right above there is no shaft to see in it, only a paler sky
	return damp * smoothstep(0.20, 0.60, sky.x) * smoothstep(0.02, 0.12, high) * (1.0 - smoothstep(4000.0, 9000.0, height))


## The sun's shafts, when the air is damp enough to show them; no pass at all otherwise.
func _plan_shafts(jobs: Array, up: Vector3, height: float) -> void:
	var spell := 1.0 if _weather.called() == SHAFTS_CALLED else damp_spell(up, ClimateWeather.now())
	var high := (_body.global_transform.basis.orthonormalized().inverse() * sun.star_direction).dot(up)
	var to := damp_air(spell, _wet, over, high, height)
	if sun.underground >= 1.0 or (_body.planet_data.sea_surface and height < _body.planet_data.sea_level()):
		to = 0.0
	_damp = move_toward(_damp, to, _delta * 0.25)
	if _damp > 0.0:
		jobs.append(["rays"])


static func _put(out: PackedFloat32Array, v: Vector3, w: float) -> void:
	out.append(v.x)
	out.append(v.y)
	out.append(v.z)
	out.append(w)


static func _wrapped(v: Vector3) -> Vector3:
	return Vector3(fposmod(v.x, 1.0), fposmod(v.y, 1.0), fposmod(v.z, 1.0))


## The brightest moon's light, for the nights.
func _moon() -> DirectionalLight3D:
	var moons := player.get_node_or_null(^"MoonLights")
	var best: DirectionalLight3D = null
	if moons != null:
		for one in moons.get_children():
			var l := one as DirectionalLight3D
			if l != null and l.visible and (best == null or l.light_energy > best.light_energy):
				best = l
	return best


## The buffer every pass reads (cloud_frame.glslinc), in its order.
func _pack(rule: WaterWeather.Rule, now: Dictionary, old: Dictionary, frame: Basis) -> PackedFloat32Array:
	var p: AtmosphereProfile = atmosphere.current_profile()
	var eye: Vector3 = now["eye"]
	var height := eye.length() - p.planet_radius
	var o := PackedFloat32Array()
	_put(o, eye, height)
	_put_axes(o, now["axes"], now["tan"], float(_count % 1024))
	_put_axes(o, old.get("axes", now["axes"]), old.get("tan", now["tan"]), 0.0 if old.is_empty() else 1.0)
	_put(o, eye - (old.get("eye", eye) as Vector3), 0.0)
	_put_lights(o, p, eye.normalized(), height, frame, rule)
	_put(o, Vector3(p.planet_radius, p.atmosphere_top, p.rayleigh_scale_height), maxf(p.mie_scale_height, 1.0))
	_put(o, p.rayleigh_beta, p.mie_g)
	_put(o, p.mie_beta, p.mie_albedo)
	_put_noise(o, eye, p.planet_radius)
	var kept: Vector2i = now["size"]
	o.append_array([fposmod(ClimateWeather.now(), 4096.0), rule.month, float(steps), 170000.0])
	o.append_array([kept.x / 2.0, kept.y / 2.0, float(kept.x), float(kept.y)])
	for i in 3:
		_put(o, _map_axes[i].x, _map_half[i])
	for i in 3:
		_put(o, _map_axes[i].y, 1.0 if _map_filled[i] else 0.0)
	for i in 3:
		_put(o, _map_axes[i].z, float(_map_slot[i]))
	for i in 3:
		_put(o, _shade_axes[i].x, _shade_half[i])
	for i in 3:
		_put(o, _shade_axes[i].y, 0.0)
	for i in 3:
		_put(o, _shade_axes[i].z, 0.0)
	var rows := frame.transposed()
	for r: Vector3 in [rows.x, rows.y, rows.z]:
		_put(o, r, 0.0)
	for list: Array[Vector4] in [rule.take_a, rule.take_b, rule.run]:
		for v in list:
			o.append_array([v.x, v.y, v.z, v.w])
	var lit := flashes.slice(0, FLASHES)
	o.append_array([float(rule.at.size()), float(lit.size()), float(SUB_PIXELS[_count % 4]), stride])
	for list: Array[Vector4] in [rule.at, rule.what]:
		for i in SYSTEMS:
			var v := list[i] if i < list.size() else Vector4.ZERO
			o.append_array([v.x, v.y, v.z, v.w])
	for i in FLASHES:
		if i < lit.size():
			_put(o, (lit[i][0] as Vector3) - eye, float(lit[i][1]))
		else:
			_put(o, Vector3.ZERO, 0.0)
	for v in rule.wave:
		o.append_array([v.x, v.y, v.z, v.w])
	o.append_array([WaterWeather.BELTS_S, WaterWeather.EDDIES_RAD, 0.0, 0.0])
	var storm := rule.storm
	_put(o, storm.eye if storm != null else Vector3.UP, storm.strength if storm != null else 0.0)
	_put(o, Vector3(storm.spin, storm.phase, 0.0) if storm != null else Vector3.ZERO, 0.0)
	_put(o, Vector3(DAMP_PER_M * _damp, DAMP_HIGH_M, 0.0), 0.0)
	return o


static func _put_axes(o: PackedFloat32Array, axes: Basis, tan_half: Vector2, last: float) -> void:
	_put(o, axes.x, tan_half.x)
	_put(o, axes.y, tan_half.y)
	_put(o, axes.z, last)


## The star's light, or a moon's by night.
func _put_lights(o: PackedFloat32Array, p: AtmosphereProfile, up: Vector3, height: float, frame: Basis, rule: WaterWeather.Rule) -> void:
	var star := frame * sun.star_direction
	var hue := Vector3(p.star_color.r, p.star_color.g, p.star_color.b)
	# the eye takes a cloud for white, whatever the star
	var white := hue.lerp(Vector3.ONE * hue.dot(Vector3(0.3, 0.6, 0.1)), 0.65)
	var moon := _moon() if star.dot(up) < -0.11 and height < 25000.0 else null
	if moon != null:
		var c := moon.light_color.srgb_to_linear()
		_put(o, frame * moon.global_basis.z.normalized(), 0.0)
		_put(o, Vector3(c.r, c.g, c.b) * moon.light_energy, 1.0)
	else:
		_put(o, star, 1.0)
		_put(o, white * sun.sun_energy, 1.0)
	_put(o, star, rule.sun_lon)
	_put(o, hue * (p.star_irradiance * GameLookScript.sky_exposure(p, sun.sun_energy)), 0.0009)


## Where the eye is in the clouds' noise, worked out in double precision; the puffs go round with the wind, all together.
static func _put_noise(o: PackedFloat32Array, eye: Vector3, radius: float) -> void:
	var t := ClimateWeather.now()
	var a := fposmod(DRIFT_M_S * t / radius, TAU)
	var rows: Array[Vector3] = [Vector3(cos(a), 0.0, -sin(a)), Vector3.UP, Vector3(sin(a), 0.0, cos(a))]
	var here := Vector3(rows[0].dot(eye), rows[1].dot(eye), rows[2].dot(eye))
	_put(o, _wrapped(here / PUFF_M), 1.0 / PUFF_M)
	_put(o, _wrapped(here / WISP_M + Vector3(0.0, -t * 0.0009, 0.0)), 1.0 / WISP_M)
	_put(o, _wrapped(here / BROAD_M), 1.0 / BROAD_M)
	for r in rows:
		_put(o, r, 0.0)


## What the clouds change for the sky's light, the haze and the land's shade (AtmosphereRenderer.set_clouds).
func _give_light(frame: Basis) -> void:
	if not gpu.ready:
		return
	_material.set_shader_parameter("open_sky", 1.0 - sun.underground)
	var star: Vector3 = player.camera.global_basis.orthonormalized().transposed() * sun.star_direction
	_material.set_shader_parameter("star_view", Vector4(star.x, star.y, star.z, atmosphere.DISC_THROUGH))
	_material.set_shader_parameter("cloud_rays", gpu.rays_tex)  # only once it is made: a volume has no blank to stand for it
	_material.set_shader_parameter("rays_far", CloudGpuScript.RAYS_FAR_M if _damp > 0.0 else 0.0)
	var world := frame.inverse()
	var out := {"cloud_dome": gpu.dome_tex, "cloud_shades": gpu.shade_tex, "cloud_key": sun.star_direction}
	for part: Array in [["cloud_shade_east", 0], ["cloud_shade_north", 1], ["cloud_shade_up", 2]]:
		var list := PackedVector4Array()
		for i in 3:
			var v: Vector3 = (world * _shade_axes[i])[part[1]]
			list.append(Vector4(v.x, v.y, v.z, _shade_half[i]))
		out[part[0]] = list
	var probe := gpu.probe
	if probe.size() >= 12:
		var clear := Vector3(probe[0], probe[1], probe[2])
		var grey := Vector3(probe[4], probe[5], probe[6])
		var lum := Vector3(0.3, 0.6, 0.1)
		var high := maxf(sun.star_direction.dot(sun.stable_up()), 0.0)
		var straight := sun.sun_energy * atmosphere.transmittance_at(maxf(high, 0.02)).get_luminance() * maxf(high, 0.05)
		out["cloud_direct"] = Vector3((clear * probe[7] + grey).dot(lum), straight, beam)
		var stays := ((clear * probe[7] + grey).dot(lum) + straight * beam) / maxf(clear.dot(lum) + straight, 1e-5)
		eye_opens = lerpf(1.0, EYE_OPENS, (1.0 - smoothstep(0.06, 0.26, stays)) * smoothstep(0.02, 0.15, high))
		# the haze is lit by what comes through: the sun's part, and the clouds' own grey light
		var low := 1.0 - smoothstep(2500.0, 9000.0, atmosphere.altitude_above_sphere())
		var left := (clear * probe[7] + grey * 0.8) / maxf(clear.dot(lum), 1e-5)
		left = (left * 0.55 + Vector3.ONE * (0.45 * beam)).clamp(Vector3.ONE * 0.05, Vector3.ONE * 1.15)
		out["cloud_air"] = Vector3.ONE.lerp(left, low * over.x)
	atmosphere.set_clouds(true, out, beam)


## One of the rule's maps, for the bench: its place in the pile, its axes, half its width (m).
func map_of(layer: int) -> Array:
	return [_map_slot[layer], _map_axes[layer], _map_half[layer]]
