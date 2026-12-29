class_name OrbitView
extends RefCounted
## How a dusty body reads from an orbit: its sea in currents of dark and bright dust instead of a flat white, a veil of
## that dust over the plateaus, coasts that fray, the blue of the air back at the limb, and the ground's zones blended into
## each other instead of cut in straight lines. Owned by DustSea, client side; drawn by the aerial pass
## (orbit_view.gdshaderinc) and by the body's Nova ground (orbit_colours.gdshaderinc).
##
## Only for a body with its two maps in MAPS_DIR (tarsis_3). Everything fades in with the distance: near the ground,
## in flight and at the end of a descent the picture is the one without it. No mesh, no height and no atmosphere data
## changes. The maps are made from the body's published map: change its zones or its coasts, and they must be made again.

const MAPS_DIR := "res://assets/planets/%s/environment/orbit/"
## The dust's currents: r the sea's tone, g the veil over the plateaus, b the sea's swell.
const CURRENTS := "orbit_currents.webp"
## The ground's colours: the square root of the albedo.
const COLOURS := "orbit_colours.webp"

## The look (chosen on captures, 2026-12-22): the uniforms of orbit_view.gdshaderinc.
const LOOK := {
	&"orbit_sea_gain": 0.46,
	&"orbit_dark": Vector3(0.15, 0.085, 0.045),
	&"orbit_bright": Vector3(0.93, 0.79, 0.61),
	&"orbit_contrast": 1.05,
	&"orbit_swell": 0.45,
	&"orbit_neutral": 0.1,
	&"orbit_coast_m": 600.0,
	&"orbit_ground_gain": 0.42,
	&"orbit_veil": 0.55,
}
## From an orbit, the share of the thin dust in the air that shows (the rest is part of the sea's own white and hid the
## blue of the air), and of the light the ground sends back up into it (the sea is drawn dimmer from there).
const HAZE: float = 0.1
const BOUNCE: float = 0.4
## The camera's altitude (m) from which the ground takes its blended colours, and where it has them all.
const GROUND_FROM_M: float = 20000.0
const GROUND_FULL_M: float = 90000.0
## The look comes in over this time (s) once the maps are read.
const FADE_S: float = 1.5

var _planet_name: String = ""
var _currents: Texture2D = null
var _colours: Texture2D = null
## The maps still being read on the loader's threads.
var _waiting: Array[String] = []
var _shown: float = 0.0
## The Nova ground's material the colours were handed to.
var _ground: ShaderMaterial = null


## The share of the ground's blended colours for a camera [param altitude] m over the body's sphere.
static func ground_share(altitude: float) -> float:
	return smoothstep(GROUND_FROM_M, GROUND_FULL_M, altitude)


## Every frame the dust sea is drawn: the maps of [param data]'s body, the share of the look, the camera's
## [param altitude] (m) and the angle one pixel spans, [param pixel_rad].
func animate(renderer: AtmosphereRenderer, data: PlanetData, altitude: float, pixel_rad: float, delta: float) -> void:
	if data.planet_name != _planet_name:
		off(renderer)
		_start(data.planet_name)
	if not _maps_ready(renderer):
		return
	if _shown < 1.0:
		_shown = move_toward(_shown, 1.0, delta / FADE_S)
		renderer.set_dust_param(&"orbit_on", _shown)
		renderer.set_dust_param(&"orbit_haze", lerpf(1.0, HAZE, _shown))
		renderer.set_dust_param(&"orbit_bounce", lerpf(1.0, BOUNCE, _shown))
	_push_ground(data, ground_share(altitude) * _shown, pixel_rad)


## Nothing of it drawn any more: the sea is off, or the eye is on another body.
func off(renderer: AtmosphereRenderer) -> void:
	if _shown > 0.0:
		renderer.set_dust_param(&"orbit_on", 0.0)
		renderer.set_dust_param(&"orbit_haze", 1.0)
		renderer.set_dust_param(&"orbit_bounce", 1.0)
	if is_instance_valid(_ground):
		_ground.set_shader_parameter(&"orbit_colours", 0.0)
	_ground = null
	_shown = 0.0


func _start(planet_name: String) -> void:
	_planet_name = planet_name
	_currents = null
	_colours = null
	_waiting.clear()
	var dir: String = MAPS_DIR % planet_name
	if not ResourceLoader.exists(dir + CURRENTS) or not ResourceLoader.exists(dir + COLOURS):
		return
	for path: String in [dir + CURRENTS, dir + COLOURS]:
		if ResourceLoader.load_threaded_request(path) == OK:
			_waiting.append(path)


## True once both maps are read (off the main thread) and handed to the pass.
func _maps_ready(renderer: AtmosphereRenderer) -> bool:
	if _waiting.is_empty():
		return _currents != null and _colours != null
	for path: String in _waiting:
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
	for path: String in _waiting:
		var map := ResourceLoader.load_threaded_get(path) as Texture2D
		if path.ends_with(CURRENTS):
			_currents = map
		else:
			_colours = map
	_waiting.clear()
	if _currents == null or _colours == null:
		push_warning("[OrbitView] %s: its maps cannot be read, seen from orbit as before" % _planet_name)
		return false
	renderer.set_dust_param(&"orbit_currents", _currents)
	for param: StringName in LOOK:
		renderer.set_dust_param(param, LOOK[param])
	return true


func _push_ground(data: PlanetData, share: float, pixel_rad: float) -> void:
	var material: ShaderMaterial = data.nova.material if data.nova != null else null
	if material != _ground:
		if is_instance_valid(_ground):
			_ground.set_shader_parameter(&"orbit_colours", 0.0)
		_ground = material
		if material != null:
			material.set_shader_parameter(&"orbit_ground_map", _colours)
	if material != null:
		material.set_shader_parameter(&"orbit_colours", share)
		material.set_shader_parameter(&"orbit_pixel_rad", pixel_rad)
