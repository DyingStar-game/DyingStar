class_name UnderwaterView
extends MeshInstance3D
## What an eye in the water sees: the water between it and the rest (underwater.gdshader), and the sea's surface from below
## (sea_underside.gdshader, on the waves drawn). On the camera of this machine's player (attach); while the eye is well out of the water,
## only where it is is asked. Per pixel: a lens half in the water is half blue.

const SHADER := preload("res://scenes/planet/water/underwater.gdshader")
## After the air (-100), the sea from above (-99) and the clouds (-98); before every other transparent thing.
const PRIORITY := -97
## Drawn from this far over the surface on (m): the lens has a height.
const FROM_M := 0.6
## The pattern of the light under the waves comes back every so many metres (underwater.gdshader's LIGHT_WRAP).
const WRAP_M := 256.0
const SLOPE_STEP_M := 0.4
const INDEX := 1.333
## What a water holds in suspension (1/m): the open sea's, what the waves stir up over a shallow bed, over how many metres of depth, a
## river's; and what a river's swallows (as river_plume.gdshaderinc's river_absorption).
const SEA_HAZE := 0.035
const SHORE_HAZE := 0.16
const SHORE_M := 5.0
const RIVER_HAZE := 0.55
const RIVER_TAKE := Vector3(0.42, 0.13, 0.17)
## An eye gets used to the little light in there: this much just under the surface, more for each metre down, up to so much,
## in about so long (s).
const USED_TO := 2.0
const USED_PER_M := 0.05
const USED_MOST := 4.5
const USES_S := 1.2
## The share of the light that comes in through the surface.
const LET_IN := 0.95

var _camera: Camera3D
var _material: ShaderMaterial
var _watch := WaterWatch.new()
var _day := DayLight.new()
var _sea: SeaWaveDriver = null
var _used := 1.0


## A view for [param camera] (its child).
static func attach(camera: Camera3D) -> UnderwaterView:
	var view := UnderwaterView.new()
	view.name = "UnderwaterView"
	view._camera = camera
	camera.add_child(view)
	return view


func _ready() -> void:
	process_priority = 100  # once the camera has moved
	_material = ShaderMaterial.new()
	_material.shader = SHADER
	_material.render_priority = PRIORITY
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	mesh = quad
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 16384.0
	layers = Globals.RENDER_MASK_LOCAL
	position = Vector3(0.0, 0.0, -1.0)
	visible = false


func _exit_tree() -> void:
	_from_below({})


func _process(delta: float) -> void:
	_watch.update(_camera, delta)
	var sees := _watch.depth > -FROM_M
	var to := minf(USED_TO + USED_PER_M * _watch.depth, USED_MOST) if _watch.depth > 0.1 else 1.0
	_used = lerpf(_used, to, 1.0 - exp(-delta / USES_S))
	if sees != visible:
		visible = sees
	if not sees:
		_from_below({})
		return
	var planet := _watch.of.frame
	var at := planet.to_local(_camera.global_position)
	var axes := Planet.local_axes(at.normalized())
	var up := (planet.global_basis * at.normalized()).normalized()
	var east: Vector3 = axes[0]
	var north: Vector3 = axes[1]
	var tilt := up
	for along: Vector3 in [east, north]:
		var rise := (_watch.of.wave_at(_watch.place, at + along * SLOPE_STEP_M).x - _watch.wave.x) / SLOPE_STEP_M
		tilt -= (planet.global_basis * along).normalized() * rise
	_day.read(_camera, up)
	var water := _look_of(_watch.place, up)
	for k: StringName in water:
		_material.set_shader_parameter(k, water[k])
	_material.set_shader_parameter(&"eye_over", -_watch.depth)
	_material.set_shader_parameter(&"used_to", _used)
	_material.set_shader_parameter(&"surface_up", tilt.normalized())
	_material.set_shader_parameter(&"up_world", up)
	_material.set_shader_parameter(&"east_world", (planet.global_basis * east).normalized())
	_material.set_shader_parameter(&"north_world", (planet.global_basis * north).normalized())
	_material.set_shader_parameter(&"eye_at", _on_the_ground(at))
	_material.set_shader_parameter(&"time_s", fposmod(PlanetWater.now(), 3600.0))
	_material.set_shader_parameter(&"bare_top", _watch.place.river)
	_from_below({} if _watch.place.river else water)


## The numbers of water_inside.gdshaderinc for [param place].
func _look_of(place: PlanetWater.Place, up: Vector3) -> Dictionary:
	var near := _watch.of.data.sea_surface_material(false) as ShaderMaterial if _watch.of.data != null else null
	var take: Variant = near.get_shader_parameter(&"absorption_per_m") if near != null else null
	var back: Variant = near.get_shader_parameter(&"backscatter_per_m") if near != null else null
	var u := {&"water_take": take if take is Vector3 else Vector3(0.35, 0.06, 0.015), &"water_back": float(back) if back != null else 0.003,
			&"water_haze": SEA_HAZE + SHORE_HAZE * exp(-place.depth / SHORE_M)}
	if place.river:
		u[&"water_take"] = RIVER_TAKE
		u[&"water_haze"] = RIVER_HAZE
	var high := maxf(_day.to_sun.dot(up), 0.0)
	var direct := _day.sun * high
	var all := (direct + _day.sky) * LET_IN
	u[&"water_day"] = Vector3(all.r, all.g, all.b)
	u[&"water_beam"] = clampf(direct.get_luminance() / maxf(direct.get_luminance() + _day.sky.get_luminance(), 1e-4), 0.0, 1.0)
	u[&"water_sun"] = bent(_day.to_sun, up)
	return u


## Where the sun ([param to_sun]) is seen from in the water.
static func bent(to_sun: Vector3, up: Vector3) -> Vector3:
	var level := to_sun.slide(up) / INDEX
	return (level + up * sqrt(maxf(1.0 - level.length_squared(), 0.0))).normalized()


## Where the planet-frame point [param at] stands on the light's pattern: along the two axes of its cell of the sea's waves, which do not
## turn with the eye.
static func _on_the_ground(at: Vector3) -> Vector2:
	var middle := SeaWaves.anchor_for(at)
	var axes := Planet.local_axes(middle)
	return Vector2(fposmod(at.dot(axes[0]), WRAP_M), fposmod(at.dot(axes[1]), WRAP_M))


func _from_below(water: Dictionary) -> void:
	if water.is_empty():
		if _sea != null:
			_sea.show_from_below(water)
			_sea = null
		return
	var planet := _watch.of.frame as Planet
	var level_sea: PlanetSea = planet.planet_terrain.level_sea if planet != null and planet.planet_terrain != null else null
	_sea = level_sea.waves if level_sea != null else null
	if _sea != null:
		_sea.show_from_below(water)
