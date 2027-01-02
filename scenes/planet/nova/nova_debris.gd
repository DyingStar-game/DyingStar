extends RefCounted
## What flies off what breaks (NovaCrash, ForestDebris): emitters that throw nothing by themselves, and what is thrown from them, one
## piece at a time. An emitter's own frame has +Y up. Loaded by path (no class_name).

const HERE := "res://scenes/planet/nova/"
const DUST_PROCESS := "res://assets/_universe/vfx/ground_dust_process.gdshader"
## The jungle's own pictures, whose boughs and leaves fly.
const SHEET := "res://assets/planets/tarsis_4/environment/jungle/flore_couleur.webp"
## The boughs and leaves torn off: their layers in the jungle's sheet.
const BOUGHS: Array[int] = [4, 4, 4, 10, 10, 14, 5, 7, 7, 8]
const BIT_S := 9.0
const LEAF_S := 11.0


## Clouds, [param life] (s) each. [param move], [param look]: the uniforms of ground_dust_process.gdshader and crash_puff.gdshader.
static func puffs(amount: int, life: float, move: Dictionary, look: Dictionary) -> GPUParticles3D:
	return _emitter(amount, life, _material(DUST_PROCESS, move), QuadMesh.new(), _material(HERE + "crash_puff.gdshader", look))


## Solid bits shaped as [param mesh]. [param move], [param look]: the uniforms of crash_bits_process.gdshader and crash_bits.gdshader.
static func flying(amount: int, life: float, mesh: PrimitiveMesh, move: Dictionary, look := {}) -> GPUParticles3D:
	return _emitter(amount, life, _material(HERE + "crash_bits_process.gdshader", move), mesh, _material(HERE + "crash_bits.gdshader", look))


## Splinters of wood.
static func splinters(amount: int) -> GPUParticles3D:
	var chip := BoxMesh.new()
	chip.size = Vector3(0.13, 0.9, 0.09)
	chip.subdivide_height = 5
	return flying(amount, BIT_S, chip, {"gravity": 9.04, "drag": 0.12, "spin": 9.0})


## Boughs and leaves.
static func leaves(amount: int) -> GPUParticles3D:
	var quad := QuadMesh.new()
	quad.size = Vector2(0.55, 0.55)
	return flying(amount, LEAF_S, quad, {"gravity": 9.04, "drag": 2.6, "sway": 1.3, "spin": 4.0}, {"leaf": true, "sheet": load(SHEET)})


## What [param emitter] is drawn with.
static func look_of(emitter: GPUParticles3D) -> ShaderMaterial:
	return (emitter.draw_pass_1 as PrimitiveMesh).material


## The daylight on [param looks], over [param node]: the sun's and, under clouds, the sky's.
static func light(day: DayLight, node: Node3D, looks: Array[ShaderMaterial]) -> void:
	var up := node.global_basis.y.normalized()
	day.read(node, up)
	var all := day.sky + day.sun * clampf(day.to_sun.dot(up) * 3.0 + 0.1, 0.0, 1.0)
	for look in looks:
		look.set_shader_parameter("sun_to", day.to_sun)
		look.set_shader_parameter("day_light", Vector3(all.r, all.g, all.b) * 0.5)


static func puff(to: GPUParticles3D, at: Vector3, speed: Vector3, color: Color, size: float) -> void:
	to.emit_particle(Transform3D(Basis.from_scale(Vector3.ONE * size), at), speed, color, Color(), GPUParticles3D.EMIT_FLAG_POSITION
			| GPUParticles3D.EMIT_FLAG_ROTATION_SCALE | GPUParticles3D.EMIT_FLAG_VELOCITY | GPUParticles3D.EMIT_FLAG_COLOR)


## A solid bit that falls to [param ground] (m, the emitter's frame) and lies there until its [param life] (s) is over.
static func bit(to: GPUParticles3D, rng: RandomNumberGenerator, at: Vector3, speed: Vector3, color: Color, size: float, ground: float,
		life := BIT_S) -> void:
	var turned := Basis.from_euler(Vector3(rng.randf(), rng.randf(), rng.randf()) * TAU) * Basis.from_scale(Vector3.ONE * size)
	to.emit_particle(Transform3D(turned, at), speed, color, Color(ground, 0.0, 0.0, life * rng.randf_range(0.7, 1.0)),
			GPUParticles3D.EMIT_FLAG_POSITION | GPUParticles3D.EMIT_FLAG_ROTATION_SCALE | GPUParticles3D.EMIT_FLAG_VELOCITY
			| GPUParticles3D.EMIT_FLAG_COLOR | GPUParticles3D.EMIT_FLAG_CUSTOM)


static func splinter(to: GPUParticles3D, rng: RandomNumberGenerator, at: Vector3, speed: Vector3, size: float, ground: float) -> void:
	bit(to, rng, at, speed, Color(0.46, 0.30, 0.16).lerp(Color(0.17, 0.11, 0.07), rng.randf()), size, ground)


static func leaf(to: GPUParticles3D, rng: RandomNumberGenerator, at: Vector3, speed: Vector3, ground: float) -> void:
	var layer: int = BOUGHS[rng.randi() % BOUGHS.size()]
	var shade := rng.randf_range(0.7, 1.3)
	var size := rng.randf_range(0.6, 1.4) if layer == 7 or layer == 8 else rng.randf_range(1.2, 4.5)
	bit(to, rng, at, speed, Color(shade, shade, shade, layer / 32.0), size, ground, LEAF_S)


static func _material(path: String, uniforms: Dictionary) -> ShaderMaterial:
	var out := ShaderMaterial.new()
	out.shader = load(path)
	for k: String in uniforms:
		out.set_shader_parameter(k, uniforms[k])
	return out


static func _emitter(amount: int, life: float, process: ShaderMaterial, mesh: PrimitiveMesh, look: ShaderMaterial) -> GPUParticles3D:
	mesh.material = look
	var p := GPUParticles3D.new()
	p.emitting = false
	p.amount = amount
	p.lifetime = life
	p.local_coords = true
	p.fixed_fps = 0
	p.interpolate = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.process_material = process
	p.draw_pass_1 = mesh
	p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	return p
