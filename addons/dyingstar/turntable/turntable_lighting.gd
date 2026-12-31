@tool
extends RefCounted

## How the TurnTable lights its asset. First of all as the game does: the game's sky shader over a body's air
## (an AtmosphereProfile, Sandbox by default), its sun tinted and dimmed by that air at the chosen height of the
## star, the team's look of the frame (AgX, GameLook.apply_look). Then four inspection lightings that do not
## exist in the game, to read colours, shapes, relief and metals.
##
## Everything lives in the stage's own world: a new Environment and new lights each time, never a resource of
## the project; going back to the game's lighting rebuilds it as it was. The game's numbers come from
## scenes/common/game_look.gd, the same place the game reads them, so the two cannot drift apart.
##
## Limits of this first version: a clear sky (no dust sea, no weather), no moons at night (the sun below the
## horizon leaves the sky's last light only).

const GameLook := preload("res://scenes/common/game_look.gd")
const LightExport := preload("res://addons/dyingstar/turntable/light_export.gd")

## Lighting modes: key, label, what it is for.
const GAME := &"game"
const NEUTRAL := &"neutral"
const KEY := &"key"
const GRAZING := &"grazing"
const MATERIAL_CHECK := &"material_check"
const MODES := [
	[GAME, "Game: sky and sun of a planet", "The game's own daylight: its sky shader, the planet's air, the sun at the "
			+ "chosen height, the team's look (AgX). Judge the asset as players will see it."],
	[NEUTRAL, "Neutral studio", "Soft even light from all around and a gentle key: read the colours and the "
			+ "materials without the game's warm star."],
	[KEY, "Key light only", "One light, no ambient: read the shapes, the silhouette and the shadows."],
	[GRAZING, "Grazing side light", "A light skimming the surfaces from the side: reveals relief, normal maps and "
			+ "uneven faces."],
	[MATERIAL_CHECK, "Material check (3 lights + sky)", "Key, fill and rim lights and a bright sky to reflect: "
			+ "metals and glossy surfaces read, dark ones stay legible."],
]
## The air the game lighting starts with: Sandbox (Tarsis 3), the planet the game is played on.
const DEFAULT_PROFILE := "res://scenes/planet/atmospheres/tarsis_3.tres"
const PROFILES_DIR := "res://scenes/planet/atmospheres"
## Height of the eye above the planet's sphere, metres, for each profile the game is played on: Sandbox's
## plateau. Any other body: sea level.
const GROUND_ALTITUDE := {"tarsis_3": 5634.0}
## The sky's ray-march steps (the game's "High" atmosphere quality, GraphicsOptions.ATMOSPHERE_STEPS).
const SKY_STEPS := Vector2i(32, 8)
## The star's height and bearing the game lighting starts with, degrees.
const DEFAULT_ELEVATION := 35.0
const DEFAULT_AZIMUTH := 130.0  # three-quarter side light: shapes and shadows read from the default views

var mode: StringName = GAME
## The star's height above the horizon, degrees (negative: below it, night).
var elevation_deg := DEFAULT_ELEVATION
## Where the star stands around the asset, degrees from the stage's -Z (the front view looks from +Z).
var azimuth_deg := DEFAULT_AZIMUTH
var shadows := true
## Show colours as the shaders give them: no exposure, tone mapping, colour adjustment nor glow. For the
## technical views (normals, faces), whose colours are a code, not a picture to grade.
var true_colour := false

var _stage: SubViewport
var _profile: AtmosphereProfile = null
var _profile_path := ""
var _sun: DirectionalLight3D
var _extra: Array[Light3D] = []
var _backdrop := Color(0.08, 0.078, 0.075)
var _backdrop_sky := true
var _reach := 10.0
## Counts the game lightings built, so that only the last of a quick series is written for Blender.
var _export_generation := 0


func _init(stage: SubViewport) -> void:
	_stage = stage
	# The library stage made a plain light of its own: it becomes the sun.
	for child in stage.get_children():
		if child is DirectionalLight3D:
			_sun = child
			break
	if _sun == null:
		_sun = DirectionalLight3D.new()
		stage.add_child(_sun)
	_sun.name = "Sun"
	set_profile(DEFAULT_PROFILE)


## The atmosphere profiles a game lighting can use: [path, body name], Sandbox first.
static func profiles() -> Array:
	var found: Array = []
	var directory := DirAccess.open(PROFILES_DIR)
	if directory == null:
		return found
	for file in directory.get_files():
		var file_name := file.trim_suffix(".remap")
		if file_name.get_extension() == "tres":
			found.append(["%s/%s" % [PROFILES_DIR, file_name], file_name.get_basename()])
	found.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] == DEFAULT_PROFILE or (b[0] != DEFAULT_PROFILE and String(a[1]) < String(b[1])))
	return found


## Light the asset with the air of the profile at [param path].
func set_profile(path: String) -> void:
	var loaded := load(path) as AtmosphereProfile if ResourceLoader.exists(path) else null
	_profile = loaded
	_profile_path = path if loaded != null else ""
	apply()


func profile_path() -> String:
	return _profile_path


## Size the lights to an asset filling [param bounds]: the sun's shadows reach past it, no farther.
func fit(bounds: AABB) -> void:
	_reach = maxf(bounds.size.length() * 2.5, 4.0)
	apply()


## What stands behind the asset; with [param use_sky], the game lighting's sky (the other lightings keep the
## colour).
func set_backdrop(colour: Color, use_sky: bool) -> void:
	_backdrop = colour
	_backdrop_sky = use_sky
	var environment := _world().environment if _world() != null else null
	if environment != null:
		_apply_backdrop(environment)


## Build the stage's lighting again from the current settings.
func apply() -> void:
	for light in _extra:
		if is_instance_valid(light):
			light.queue_free()
	_extra.clear()
	_sun.visible = true
	_sun.light_angular_distance = 0.0
	_sun.light_cull_mask = 0xFFFFFFFF
	_sun.shadow_enabled = shadows
	_sun.shadow_opacity = GameLook.SUN_SHADOW_OPACITY
	_sun.shadow_blur = GameLook.SUN_SHADOW_BLUR
	_sun.directional_shadow_blend_splits = true
	_sun.directional_shadow_max_distance = _reach
	var environment := Environment.new()
	GameLook.apply_look(environment)
	environment.glow_enabled = true
	match mode:
		GAME:
			_light_game(environment)
		NEUTRAL:
			_light_neutral(environment)
		KEY:
			_aim(_sun, 45.0, 35.0)
			_sun.light_color = Color.WHITE
			_sun.light_energy = 2.0
			environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			environment.ambient_light_color = Color.BLACK
			environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		GRAZING:
			_aim(_sun, 4.0, 90.0)
			_sun.light_color = Color.WHITE
			_sun.light_energy = 2.4
			environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			environment.ambient_light_color = Color(0.05, 0.05, 0.06)
			environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		MATERIAL_CHECK:
			_light_material_check(environment)
	_apply_backdrop(environment)
	if true_colour:
		environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		environment.tonemap_exposure = 1.0
		environment.adjustment_enabled = false
		environment.glow_enabled = false
	_world().environment = environment


## The world the stage draws. The stage has its own world (own_world_3d), a copy of world_3d made by the
## viewport: writing to world_3d makes the viewport throw its copy away and build another, freeing the
## rendering scene under the asset just put in it, which crashed the editor. The copy is written to instead.
func _world() -> World3D:
	return _stage.find_world_3d()


func _light_game(environment: Environment) -> void:
	var sky_material := ShaderMaterial.new()
	sky_material.shader = load("res://scenes/_universe/environment/sky.gdshader")
	var sky := Sky.new()
	sky.sky_material = sky_material
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	var to_star := _direction(elevation_deg, azimuth_deg)
	var sin_e := to_star.y
	_sun.basis = GameLook.aim_basis(to_star, Vector3.UP, Vector3.RIGHT)
	if _profile == null:
		_sun.light_color = Color.WHITE
		_sun.light_energy = GameLook.SUN_ENERGY if sin_e > 0.0 else 0.0
		return
	var altitude: float = GROUND_ALTITUDE.get(_profile_path.get_file().get_basename(), 0.0)
	var light: Dictionary = GameLook.sun_light(_profile, altitude, sin_e)
	_sun.light_color = light["color"]
	_sun.light_energy = light["energy"]
	_sun.visible = float(light["energy"]) > 0.0001
	var values := GameLook.sky_uniforms(_profile)
	values.merge(GameLook.haze_uniforms(_profile), true)
	values.merge({
		# The eye stands at the stage's origin, [altitude] above the sphere.
		"planet_center": Vector3(0.0, -(_profile.planet_radius + altitude), 0.0),
		"to_star": to_star,
		"view_steps": SKY_STEPS.x,
		"light_steps": SKY_STEPS.y,
		"sky_exposure": GameLook.sky_exposure(_profile, GameLook.SUN_ENERGY),
		"use_transmittance_lut": false,
		"sky_bounce": Vector3.ZERO,
		"star_angular_diameter": _profile.star_angular_diameter,
		# As AtmosphereRenderer pushes them in a clear sky (its exports' defaults; no dust over the disc).
		"star_brightness": 1.0,
		# The star itself: the shader's defaults are Tarsis's star, without spots.
		"star_disc_dust": 1.0,
	}, true)
	for key: String in values:
		sky_material.set_shader_parameter(key, values[key])
	var planet := _profile_path.get_file().get_basename()
	_export_for_blender(LightExport.describe(planet, elevation_deg, azimuth_deg, to_star, _sun.light_color,
			_sun.light_energy if _sun.visible else 0.0, _profile.star_angular_diameter,
			environment.background_energy_multiplier))


## Leave this game lighting for Blender's DyingStar Visual Settings (light_export.gd), once it has stayed
## unchanged for LightExport.DELAY seconds and the sky has been drawn.
func _export_for_blender(info: Dictionary) -> void:
	_export_generation += 1
	var generation := _export_generation
	if not _stage.is_inside_tree():
		return
	await _stage.get_tree().create_timer(LightExport.DELAY).timeout
	if generation != _export_generation or mode != GAME or not is_instance_valid(_stage):
		return
	var outcome := LightExport.write(_world().environment, info)
	if outcome != OK and outcome != ERR_UNAVAILABLE:
		push_warning("DyingStar: the TurnTable's light was not written for Blender (%s)." % error_string(outcome))


func _light_neutral(environment: Environment) -> void:
	_aim(_sun, 50.0, 30.0)
	_sun.light_color = Color.WHITE
	_sun.light_energy = 1.0
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.62, 0.62, 0.62)
	environment.ambient_light_energy = 1.0
	_studio_sky(environment, Color(0.55, 0.55, 0.56), Color(0.35, 0.35, 0.36))
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY


func _light_material_check(environment: Environment) -> void:
	_aim(_sun, 40.0, 35.0)
	_sun.light_color = Color(1.0, 0.98, 0.95)
	_sun.light_energy = 1.8
	_add_light(25.0, -110.0, 0.5, Color(0.85, 0.9, 1.0), false)  # fill, from the other side
	_add_light(15.0, 170.0, 1.4, Color.WHITE, false)  # rim, from behind
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_studio_sky(environment, Color(0.75, 0.8, 0.9), Color(0.25, 0.24, 0.22))


## A plain gradient sky the inspection lightings reflect and take their ambient from (never shown unless asked).
func _studio_sky(environment: Environment, top: Color, ground: Color) -> void:
	var procedural := ProceduralSkyMaterial.new()
	procedural.sky_top_color = top
	procedural.sky_horizon_color = top.lerp(ground, 0.4)
	procedural.ground_horizon_color = top.lerp(ground, 0.6)
	procedural.ground_bottom_color = ground
	procedural.sun_angle_max = 0.0
	var sky := Sky.new()
	sky.sky_material = procedural
	environment.sky = sky


func _add_light(elevation: float, azimuth: float, energy: float, colour: Color, cast: bool) -> void:
	var light := DirectionalLight3D.new()
	_aim(light, elevation, azimuth)
	light.light_energy = energy
	light.light_color = colour
	light.shadow_enabled = cast and shadows
	_stage.add_child(light)
	_extra.append(light)


func _apply_backdrop(environment: Environment) -> void:
	var sky_shown := _backdrop_sky and mode == GAME and environment.sky != null
	environment.background_mode = Environment.BG_SKY if sky_shown else Environment.BG_COLOR
	environment.background_color = _backdrop


static func _aim(light: DirectionalLight3D, elevation: float, azimuth: float) -> void:
	light.basis = GameLook.aim_basis(_direction(elevation, azimuth), Vector3.UP, Vector3.RIGHT)


## The unit vector toward a light [param elevation] degrees above the horizon, [param azimuth] degrees around.
static func _direction(elevation: float, azimuth: float) -> Vector3:
	var e := deg_to_rad(elevation)
	var a := deg_to_rad(azimuth)
	return Vector3(sin(a) * cos(e), sin(e), cos(a) * cos(e)).normalized()
