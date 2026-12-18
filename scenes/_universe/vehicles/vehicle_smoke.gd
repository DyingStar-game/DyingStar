class_name VehicleSmoke
extends Node3D
## Charpy, layer 8 (smoke): the smoke a damaged vehicle gives off, on the clients. One particle system,
## built in code, rising straight up -- away from the planet's centre, however the vehicle lies: grey and
## thin while it is only damaged, thick and black once it is a wreck. The Vehicle places it (at the deepest
## dent) and tells it how much to smoke.

## Puffs alive at once at full smoke.
const PUFFS := 48
## How long a puff lives (s).
const LIFETIME_S := 3.5
## How fast a puff rises (m/s).
const RISE_M_S := 1.4
## A puff's size (m) when it is born; it grows threefold as it rises.
const PUFF_M := 0.6
## Grey smoke: a damaged vehicle.
const GREY := Color(0.55, 0.55, 0.55, 0.45)
## Black smoke: a wreck.
const BLACK := Color(0.08, 0.08, 0.08, 0.75)
## The puff's shader: lit with the sky's vertical as its normal, so the camera's pitch leaves its shade alone.
const SHADER := preload("res://scenes/_universe/vehicles/vehicle_smoke.gdshader")

var _particles: GPUParticles3D = null
var _material: ShaderMaterial = null


func _ready() -> void:
	_particles = GPUParticles3D.new()
	_particles.name = "Smoke"
	# Local: the GPU keeps each particle's place in float, and in the world's frame, 4e10 m out, it is
	# kilometres off (fumarole_spawner.gd). Local, the smoke also rides the vehicle.
	_particles.local_coords = true
	_particles.amount = PUFFS
	_particles.lifetime = LIFETIME_S
	_particles.randomness = 0.4
	_particles.visibility_aabb = AABB(Vector3(-4.0, -1.0, -4.0), Vector3(8.0, RISE_M_S * LIFETIME_S + 3.0, 8.0))
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 0.25
	process.direction = Vector3.UP
	process.spread = 15.0
	process.initial_velocity_min = RISE_M_S * 0.7
	process.initial_velocity_max = RISE_M_S * 1.3
	process.gravity = Vector3.ZERO
	process.damping_min = 0.2
	process.damping_max = 0.6
	process.scale_min = 0.8
	process.scale_max = 1.3
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.35))
	grow.add_point(Vector2(1.0, 1.0))
	process.scale_curve = _curve_texture(grow)
	var fade := Gradient.new()  # in, then out: a puff appears and dissolves, never pops
	fade.set_color(0, Color(1.0, 1.0, 1.0, 0.0))
	fade.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	fade.add_point(0.15, Color(1.0, 1.0, 1.0, 1.0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	process.color_ramp = ramp
	_particles.process_material = process
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE * PUFF_M * 3.0
	# Lit, like the volcanoes' ash and the dust: at night the smoke is as dark as the night around it.
	_material = ShaderMaterial.new()
	_material.shader = SHADER
	_material.set_shader_parameter("puff", _puff_texture())
	quad.material = _material
	_particles.draw_pass_1 = quad
	_particles.emitting = false
	add_child(_particles)


## Keep the emitter's +Y on the sky's vertical, the vehicle on its side or on its roof: its puffs rise
## along +Y. Local particles turn with it, so they rise straight from where they are too.
func _process(_delta: float) -> void:
	if _particles == null or not _particles.emitting:
		return
	var planet: Node3D = Planet.of(self)
	if planet == null:
		return  # deep space: no up, the smoke spreads along the vehicle's
	var out: Vector3 = global_position - planet.global_position  # subtracted first: exact far out
	if out.length_squared() < 1.0:
		return
	var up := out.normalized()
	var ref := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x := up.cross(ref).normalized()
	global_basis = Basis(x, up, x.cross(up))
	_material.set_shader_parameter("sky_up", up)


## [param level] 0..1: how much it smokes (0 = none); [param wrecked]: black smoke instead of grey.
func show_level(level: float, wrecked: bool) -> void:
	if _particles == null:
		return
	_particles.emitting = level > 0.0
	_particles.amount_ratio = clampf(level, 0.1, 1.0)
	_material.set_shader_parameter("albedo", BLACK if wrecked else GREY)


static func _curve_texture(curve: Curve) -> CurveTexture:
	var tex := CurveTexture.new()
	tex.curve = curve
	return tex


## A soft round puff: white in the middle, fading to nothing at the edge (the colour comes from the shader's albedo).
static func _puff_texture() -> GradientTexture2D:
	var soft := Gradient.new()
	soft.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	soft.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var tex := GradientTexture2D.new()
	tex.gradient = soft
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	return tex
