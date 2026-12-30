class_name WaterSpray
extends GPUParticles3D
## Water in the air: drops and torn sheets, each thrown (throw) and then flown by the graphics card. In the frame of a place on the water: Y
## up, 0 its mean level.

const PROCESS := preload("res://scenes/planet/water/water_spray_process.gdshader")
const LOOK := preload("res://scenes/planet/water/water_spray.gdshader")
## The sea is see-through too: drawn last, it hid what flies over it.
const OVER_SEA := 5000.0
const COLOR := Color(0.90, 0.94, 0.96)

var look := ShaderMaterial.new()


## At most [param most] at once, [param life] s each, seen within [param reach], flown by [param process_by].
static func make(most: int, life: float, reach: AABB, process_by: Shader = PROCESS) -> WaterSpray:
	var it := WaterSpray.new()
	it.emitting = false
	it.amount = most
	it.lifetime = life
	it.local_coords = true
	it.fixed_fps = 0
	it.interpolate = false
	it.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	it.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	it.visibility_aabb = reach
	it.sorting_offset = OVER_SEA
	it.look.shader = LOOK
	var process := ShaderMaterial.new()
	process.shader = process_by
	it.process_material = process
	var quad := QuadMesh.new()
	quad.material = it.look
	it.draw_pass_1 = quad
	return it


## The air it flies in: how it moves (its own frame, m/s), and the weight there (m/s2).
func fly_in(wind: Vector3, gravity: float) -> void:
	var process := process_material as ShaderMaterial
	process.set_shader_parameter(&"wind", wind)
	process.set_shader_parameter(&"gravity", gravity)


func light(day: DayLight, up: Vector3) -> void:
	# All the sky lights a drop, not the half of it over a ground.
	var all := day.sky * 2.0 + day.sun * 0.72 * clampf(day.to_sun.dot(up) * 3.0 + 0.1, 0.0, 1.0)
	look.set_shader_parameter(&"sun_to", day.to_sun)
	look.set_shader_parameter(&"day_light", Vector3(all.r, all.g, all.b) * 0.5)


## A sheet ([param whole]) or drops, [param size] m wide, from [param at] at [param speed] (its own frame).
func throw(at: Vector3, speed: Vector3, size: float, whole: bool, shade := 1.0) -> void:
	emit_particle(Transform3D(Basis.from_scale(Vector3.ONE * size), at), speed,
			Color(COLOR.r * shade, COLOR.g * shade, COLOR.b * shade, 0.55 if whole else 0.9), Color(),
			EMIT_FLAG_POSITION | EMIT_FLAG_ROTATION_SCALE | EMIT_FLAG_VELOCITY | EMIT_FLAG_COLOR)
