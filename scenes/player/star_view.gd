extends RefCounted
## Client-only: draws the system's star for the local player, the same one from the ground, from orbit and from
## close by. AtmosphereRenderer owns it and calls [method update] once a frame.
##
## The disc, its spots and its corona are painted by the sky shader (star_surface.gdshaderinc), at the size and the
## brightness its distance gives; the dazzle round it by a quad on the camera (star_glare.gdshader). The LIGHT on the ground
## is not here: PlayerSunLight's, unchanged.
##
## The disc is tens of thousands of times brighter than what it lights: from a planet nobody sees its surface, only the
## dazzle. Its granules and its spots show through a solar filter ([member solar_filter]), or from so near that the eye
## closes down on it (NEAR_DEG).

const GameLook := preload("res://scenes/common/game_look.gd")
const SUN_ENERGY := GameLook.SUN_ENERGY
const LOOK_EXPOSURE := GameLook.LOOK_EXPOSURE
const PROFILE := preload("res://scenes/_universe/environment/space/tarsis_alpha.tres")
const GLARE_SHADER := preload("res://scenes/_universe/environment/space/star_glare.gdshader")

## Spots the shader takes (star_spots).
const SPOTS_MAX := 24
## Groups of spots alive at the same time over the whole star, each reborn elsewhere when its time is up.
const GROUPS := 7
## The spots' temperature and the pace of the surface are the star's own; only where the groups appear is drawn, from
## this seed and the shared clock: every player sees the same spots.
const SEED := 4831
## Tilt of the star's axis on the plane of the orbits, degrees (the Sun's is 7.25).
const AXIS_TILT_DEG := 6.0
## Apparent diameters (degrees) between which the eye closes down on a star it looks at. No planet sees it over 8.1
## (Tarsis I): from a planet the exposure is never touched, the light there stays the one it was given.
const NEAR_DEG := Vector2(10.0, 34.0)
## Level the disc is brought to once the eye has closed down on it, before the tone mapper (a white wall in the sun reads 2).
const ADAPTED_LEVEL := 1.3
## The same behind the solar filter, as shown on the screen (1 = white): its picture is linear, so the star's own colour and
## the contrast of its spots are the true ones (the game's AgX pales what is bright).
const FILTER_LEVEL := 0.62
## A half-float frame holds 65504: the disc is drawn this many times dimmer behind the filter, and the exposure makes up.
const FILTER_STORE := 16.0
## Seconds between two sendings of the spots.
const SLOW_S := 2.0

## The solar filter over the eye, 0 (none) .. 1 (the disc alone is left, every detail in it).
var solar_filter: float = 0.0
## Share of the eye's own dazzle that is drawn: 1 is the measured human eye, a good camera lens is near 0.1.
var glare_strength: float = 0.2

var _sky: ShaderMaterial = null
var _quad: MeshInstance3D = null
var _glare: ShaderMaterial = null
var _closed: float = 0.0  # how far the eye has closed down, 0..1
var _env: Environment = null  # the frame this frame's exposure goes to
var _factor: float = 1.0  # what the closed eye multiplies the exposure by
var _filter_down: bool = false  # the filter's linear picture, this frame
var _open: Dictionary = {}  # the frame's look as the game sets it, kept while the eye is closed (apply_exposure)
var _given: float = -1.0  # the exposure last set here
var _slow_left: float = 0.0


func _init(sky: ShaderMaterial) -> void:
	_sky = sky
	# After every _process: the forest sets the exposure too (FoliageField, the eye opening under the trees).
	RenderingServer.frame_pre_draw.connect(apply_exposure)
	var p := PROFILE
	for pair: Array in [["star_limb_u", p.limb_u], ["star_limb_a", p.limb_a], ["star_planck_k", p.planck_k],
			["star_temperature_k", p.temperature_k], ["star_granule", p.granule_radii]]:
		_sky.set_shader_parameter(pair[0], pair[1])


## Draw the star for this frame.
## [param to_star] unit vector from the eye, [param distance_m] to its centre, [param star_axes] the star node's own basis
## (its poles hold still in it while the world's frame may turn); [param light] the starlight that reaches the eye
## per channel (PI x the sun's energy x its colour x what the air, the dust and the clouds leave); [param up] the local
## vertical and [param squash] how much the air flattens the disc (1: not at all).
func update(camera: Camera3D, env: Environment, to_star: Vector3, distance_m: float, star_axes: Basis, light: Vector3,
		up: Vector3, squash: float, layers: int, delta: float) -> void:
	var sin_radius: float = PROFILE.sin_radius_at(distance_m)
	var diameter: float = rad_to_deg(2.0 * asin(sin_radius))
	_adapt(camera, env, to_star, sin_radius, diameter, delta)
	var store: float = _store()
	_sky.set_shader_parameter("star_angular_diameter", diameter)
	_sky.set_shader_parameter("star_store", store)
	_sky.set_shader_parameter("star_up", up)
	_sky.set_shader_parameter("star_squash", squash)
	_slow_left -= delta
	if _slow_left <= 0.0:
		_slow_left = SLOW_S
		var spots: PackedVector4Array = spots_at(Globals.sim_time())
		_sky.set_shader_parameter("star_spot_count", spots.size())
		spots.resize(SPOTS_MAX)
		_sky.set_shader_parameter("star_spots", spots)
	# The surface only turns and stirs when it can be seen: from a planet, without the filter, nothing is sent.
	if solar_filter > 0.0 or diameter > NEAR_DEG.x:
		_sky.set_shader_parameter("star_frame", (star_axes.orthonormalized() * frame_at(Globals.sim_time())).inverse())
		# The granules at their own pace, whatever the pace the sky is shown at.
		_sky.set_shader_parameter("star_clock", fmod(Globals.reference_time(), 86400.0))
	_update_glare(camera, to_star, sin_radius, light * store, layers)


## The star's axes in the world at time [param t]: Y its axis, turning once in PROFILE.rotation_days.
static func frame_at(t: float) -> Basis:
	var tilt := Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(AXIS_TILT_DEG))
	return tilt * Basis(Vector3.UP, fposmod(t / (PROFILE.rotation_days * 86400.0), 1.0) * TAU)


## The spots at time [param t], in the star's own axes: xyz a unit direction, w the radius in star radii, penumbra
## included. Groups live from ten days to two months: they swell in a few days, then waste away slowly, each led by its largest spot,
## and slip back a little against the equator when they sit further from it.
static func spots_at(t: float) -> PackedVector4Array:
	var spots := PackedVector4Array()
	var rng := RandomNumberGenerator.new()
	for slot in GROUPS:
		var life: float = (12.0 + 7.0 * slot) * 86400.0
		var turn: float = t / life + slot * 0.37
		var age: float = fposmod(turn, 1.0)
		rng.seed = hash([SEED, slot, int(floor(turn))])
		var size: float = smoothstep(0.0, 0.18, age) * (1.0 - smoothstep(0.35, 1.0, age))
		# Bands on both sides of the equator, none at the poles.
		var lat: float = deg_to_rad(rng.randf_range(6.0, 34.0)) * (1.0 if rng.randf() < 0.5 else -1.0)
		var lon: float = rng.randf() * TAU - 0.18 * sin(lat) ** 2 * age * life / (PROFILE.rotation_days * 86400.0) * TAU
		var lead: float = (0.012 + 0.034 * rng.randf() ** 2) * sqrt(size)
		var gap: float = (0.012 + 0.034 * rng.randf()) + lead * 2.0
		var tail: float = lead * rng.randf_range(0.45, 0.8)
		var slope: float = -signf(lat) * rng.randf_range(0.05, 0.2)
		_add_spot(spots, lat, lon, lead)
		_add_spot(spots, lat - gap * slope, lon - gap / cos(lat), tail)
		_add_spot(spots, lat + gap * rng.randf_range(-0.35, 0.35), lon - gap * rng.randf_range(0.2, 0.8) / cos(lat),
				lead * rng.randf_range(0.10, 0.25))
	return spots


static func _add_spot(spots: PackedVector4Array, lat: float, lon: float, radius: float) -> void:
	if radius < 0.0008:
		return
	var dir := Vector3(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon))
	spots.append(Vector4(dir.x, dir.y, dir.z, radius))


## Share of its height the disc keeps [param elevation_deg] over the horizon: the air bends the lower edge up more than
## the upper one. Bennett's refraction, scaled from the Earth's air to one [param density] times as dense
## and [param curve] = sqrt(planet radius / scale height) against the Earth's 27.5.
static func squash_at(elevation_deg: float, density: float, curve: float = 27.5) -> float:
	var h: float = clampf(elevation_deg, -1.0, 89.0)
	var scale: float = density * curve / 27.5
	var bend := func(at: float) -> float: return scale * 1.02 / 60.0 / tan(deg_to_rad(at + 10.3 / (at + 5.11)))
	return clampf(1.0 + (bend.call(h + 0.25) - bend.call(h - 0.25)) / 0.5, 0.6, 1.0)


## The eye closes down on a star that fills a good part of the view, and behind the solar filter: how much, this frame.
func _adapt(camera: Camera3D, env: Environment, to_star: Vector3, sin_radius: float, diameter: float, delta: float) -> void:
	var near: float = smoothstep(NEAR_DEG.x, NEAR_DEG.y, diameter)
	if near > 0.0:
		var off: float = rad_to_deg((-camera.global_basis.z).angle_to(to_star)) - diameter * 0.5
		near *= 1.0 - smoothstep(camera.fov * 0.45, camera.fov * 0.9, off)
	var wanted: float = maxf(near, solar_filter)
	_closed = move_toward(lerpf(_closed, wanted, 1.0 - exp(-3.0 * delta)), wanted, 0.02 * delta)
	if env != _env:
		_closed = 0.0
		apply_exposure()  # hand the last one back before leaving it
		_env = env
	_filter_down = _filtered()
	# Mean radiance of the disc, engine units: the light it gives over the solid angle it fills.
	var mean: float = PI * SUN_ENERGY / (4.0 * PI * sin(asin(sin_radius) * 0.5) ** 2)
	_factor = exp(log(ADAPTED_LEVEL / mean) * _closed)
	if _filter_down:
		_factor = exp(log(FILTER_LEVEL / LOOK_EXPOSURE / mean) * _closed) * FILTER_STORE


## Lay the closed eye over the exposure of the frame, whoever set it, just before the frame is drawn; behind the filter its
## tone mapper too. All of it is put back exactly when the eye opens.
func apply_exposure() -> void:
	if _env == null or (_closed <= 0.0 and _open.is_empty()):
		return
	if _open.is_empty():
		for setting: StringName in [&"tonemap_exposure", &"tonemap_mode", &"adjustment_enabled"]:
			_open[setting] = _env.get(setting)
	elif _env.tonemap_exposure != _given:
		_open[&"tonemap_exposure"] = _env.tonemap_exposure  # somebody else moved it since
	if _closed <= 0.0:
		for setting: StringName in _open:
			_env.set(setting, _open[setting])
		_open.clear()
		return
	_env.tonemap_exposure = float(_open[&"tonemap_exposure"]) * _factor
	_given = _env.tonemap_exposure
	_env.tonemap_mode = Environment.TONE_MAPPER_LINEAR if _filter_down else int(_open[&"tonemap_mode"])
	_env.adjustment_enabled = bool(_open[&"adjustment_enabled"]) and not _filter_down


## What is left of faint lights (the starfield) in an eye closed down on the star, 1 when it is open.
func faint_share() -> float:
	return 1.0 - _closed


## True once the solar filter is down.
func _filtered() -> bool:
	return solar_filter > 0.0 and _closed > 0.5


func _store() -> float:
	return 1.0 / FILTER_STORE if _filtered() else 1.0


func _update_glare(camera: Camera3D, to_star: Vector3, sin_radius: float, light: Vector3, layers: int) -> void:
	if not is_instance_valid(_quad):
		_glare = ShaderMaterial.new()
		_glare.shader = GLARE_SHADER
		_glare.render_priority = 100  # it is in the eye: over every other transparent thing
		var mesh := QuadMesh.new()
		_quad = MeshInstance3D.new()
		_quad.name = "StarGlare"
		_quad.mesh = mesh
		_quad.material_override = _glare
		_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_quad.extra_cull_margin = 16384.0
		_quad.position = Vector3(0.0, 0.0, -1.0)
		camera.add_child(_quad)
	_quad.layers = layers
	_quad.visible = light.x > 1.0e-5
	if not _quad.visible:
		return
	_glare.set_shader_parameter("to_star", to_star)
	_glare.set_shader_parameter("star_sin_radius", sin_radius)
	_glare.set_shader_parameter("star_light", light)
	# Measured for a small source: it goes as the disc fills the view, which has no dark around it left to veil.
	var wide: float = smoothstep(20.0, 90.0, rad_to_deg(2.0 * asin(sin_radius)))
	_glare.set_shader_parameter("strength", glare_strength * (1.0 - wide))
