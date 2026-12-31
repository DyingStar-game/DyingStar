extends Node3D
## A ship that comes down in the scatter and ploughs through it: the wreck on its way, what it throws up, and the scar it leaves
## (NovaScars, which fells the plants by itself). Its way is worked out once, from where it touches down and its heading, so every
## machine that is given the same two plays the same crash; its time is the scars' clock.
## Placed beside the planet's chunks: its frame is on the ground where the belly touches, +Y up, -Z ahead.
## Loaded by path (no class_name).

const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Rocks := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const GlobalsDefs := preload("res://scenes/globals/globals.gd")
const HERE := "res://scenes/planet/nova/"
const SHIP := "res://assets/_universe/vehicles/spaceship/ares_shuttle.glb"
const JUNGLE := "res://assets/planets/tarsis_4/environment/jungle/"
const DUST := "res://assets/_universe/vfx/"
## How fast it comes in (m/s), how steeply (its fall for a metre ahead), how far it slides once down (m).
const SPEED := 110.0
const SLOPE := 0.21
const SLIDE_M := 280.0
## Where the show starts and where the first crowns can be touched, before the touch-down (m).
const FROM_M := 1500.0
const CROWNS_M := 340.0
## How wide its own furrow is (m).
const FURROW_M := 34.0
## Half the width of what it destroys (m: its hull is 10 wide, the trunks it throws break the next ones), the model's belly under
## its origin (m), how deep it digs (m).
const HALF_M := 36.0
const BELLY_M := 1.8
const DIG_M := 0.9
const NOSE_M := 27.0
const GROUND_STEP_M := 4.0
## Lengths of trunk given to the physics engine, and how long they stay awake (s).
const LOGS := 16
const LOG_AWAKE_S := 14.0
## The boughs and leaves torn off: their layers in the jungle's sheet.
const BOUGHS: Array[int] = [4, 4, 4, 10, 10, 14, 5, 7, 7, 8]

## Ground heights read at a frame, while it gets ready (_get_ready).
const GROUND_A_STEP := 60

## What a crash loads, kept for the next one: path -> Resource.
static var _loaded: Dictionary = {}

var scar_id := 0
var _scar: Dictionary
var _t := -INF
var _s := -FROM_M
var _radius := 0.0
var _ground_at: Callable
var _world := Basis.IDENTITY  # its axes in the world's, when it begins
var _ground: PackedFloat32Array  # height of the ground in this frame, GROUND_STEP_M apart from -FROM_M
var _ship: Node3D
var _solid: StaticBody3D
var _dust: GPUParticles3D
var _smoke: GPUParticles3D
var _fire: GPUParticles3D
var _glow: OmniLight3D
var _heat := 0.0  # the last burst of fire, going out
var _day := DayLight.new()
var _next_burst := 0.0
var _air: Array[ShaderMaterial] = []
var _bits: GPUParticles3D
var _leaves: GPUParticles3D
var _earth: ShaderMaterial
var _marks: Array[Decal] = []
var _logs: Array[RigidBody3D] = []
var _log_mat: Array[ShaderMaterial] = []
var _next_log := -60.0
var _debt := {}
var _down := false
var _trunks: Array = []  # [body, its felled colliders]: still to change
var _rng := RandomNumberGenerator.new()
var _steps: Array[Callable] = []  # what is still to be made ready, a step a frame: true once it is done


## Starts a crash beside [param chunks] (the node the planet's chunks hang from), touching down at unit [param dir] heading along
## [param heading] (the planet's frame). [param ground]: unit direction -> height over [param radius] (m). [param keep_s],
## [param regrow_s]: how long the scar stays (0: for good) and how long the plants take to grow again.
## [param open] true: in the open (nova_crash_plain.gd), not in a forest (nova_crash_forest.gd). [param soil]: the ground's
## material, that both dig their trench out of; without it, the furrow is only painted.
static func begin(chunks: Node3D, body: String, radius: float, ground: Callable, dir: Vector3, heading: Vector3,
		keep_s := 0.0, regrow_s := 60.0, open := false, soil: ShaderMaterial = null) -> Node3D:
	var kind := "nova_crash_plain.gd" if open else ("nova_crash_forest.gd" if soil != null else "nova_crash.gd")
	var it: Node3D = load(HERE + kind).new()
	if open or soil != null:
		it.ground_material = soil
	return _placed(it, chunks, body, radius, ground, dir, heading, keep_s, regrow_s)


## [param it], a crash of any kind, on its way: as begin.
static func _placed(it: Node3D, chunks: Node3D, body: String, radius: float, ground: Callable, dir: Vector3, heading: Vector3,
		keep_s: float,
		regrow_s: float) -> Node3D:
	it.name = "NovaCrash"
	var ahead := heading.slide(dir).normalized()
	it.position = dir * (radius + float(ground.call(dir)))
	it.basis = Basis(ahead.cross(dir).normalized(), dir, -ahead)
	it._world = chunks.global_basis * it.basis
	it._lay_way(body, radius, ground, dir, ahead, keep_s, regrow_s)
	chunks.add_child(it)
	return it


## How high the belly is over the ground at [param s] (m past the touch-down).
static func belly(s: float) -> float:
	return maxf(-s, 0.0) * SLOPE


## Seconds from the first crowns to [param s].
static func time_at(s: float) -> float:
	if s <= 0.0:
		return (s + CROWNS_M) / SPEED
	var brake := SPEED * SPEED / (2.0 * SLIDE_M)
	return CROWNS_M / SPEED + (SPEED - sqrt(maxf(SPEED * SPEED - 2.0 * brake * s, 0.0))) / brake


static func way_at(t: float) -> float:
	var down := t - CROWNS_M / SPEED
	if down <= 0.0:
		return maxf(down * SPEED, -FROM_M)
	var brake := SPEED * SPEED / (2.0 * SLIDE_M)
	down = minf(down, SPEED / brake)
	return SPEED * down - brake * down * down * 0.5


## Its motion and its measures, for a crash of another kind (nova_crash_plain.gd) to have its own.
func _belly_at(s: float) -> float:
	return belly(s)


## The time on its own clock (s).
func _now() -> float:
	return Scars.clock - float(_scar.start)


func _time_of(s: float) -> float:
	return time_at(s)


func _way_of(t: float) -> float:
	return way_at(t)


func _start_m() -> float:
	return FROM_M


func _stop_m() -> float:
	return SLIDE_M


func _half_m() -> float:
	return HALF_M


## What else its scar says (NovaScars), and where its way is told at least (m past the touch-down).
func _scar_more() -> Dictionary:
	return {}


func _stops() -> PackedFloat32Array:
	return PackedFloat32Array([0.0, SLIDE_M])


## Where the ship's middle is when it breaks what stands at [param s].
func _felled_from(s: float) -> float:
	return minf(s, _stop_m())


func _lay_way(body: String, radius: float, ground: Callable, dir: Vector3, ahead: Vector3, keep_s: float, regrow_s: float) -> void:
	_radius = radius
	_ground_at = ground
	_s = -_start_m()
	var inv := transform.affine_inverse()
	var at := func(s: float) -> Vector3:
		var d := (dir * radius + ahead * s).normalized()
		return d * (radius + float(ground.call(d)))
	_steps.append(func() -> bool:
		var all := int((_start_m() + _stop_m() + 60.0) / GROUND_STEP_M) + 2
		for i in range(_ground.size(), mini(_ground.size() + GROUND_A_STEP, all)):
			_ground.append((inv * (at.call(i * GROUND_STEP_M - _start_m()) as Vector3)).y)
		return _ground.size() >= all)
	var points := PackedVector3Array()
	var bellies := PackedFloat32Array()
	var times := PackedFloat32Array()
	var along := PackedFloat32Array()
	var s := -CROWNS_M
	while true:
		points.append(at.call(s))
		bellies.append(_belly_at(s))
		times.append(_time_of(_felled_from(s)))
		along.append(s + CROWNS_M)
		if s >= _stop_m():
			break
		var next := s + (24.0 if s < -1.0 else 14.0)
		for stop in _stops():
			if stop > s + 0.01:
				next = minf(next, stop)
		s = next
	# The nose stops ahead of where the ship's middle does.
	points.append(at.call(_stop_m() + NOSE_M * 0.8))
	bellies.append(0.0)
	times.append(_time_of(_felled_from(_stop_m() + NOSE_M * 0.8)))
	along.append(_stop_m() + NOSE_M * 0.8 + CROWNS_M)
	var scar := {"body": body, "half_m": _half_m(), "keep_s": keep_s, "regrow_s": regrow_s, "points": points, "belly": bellies,
			"at": times, "along": along, "start": Scars.clock - _time_of(-_start_m())}
	scar.merge(_scar_more())
	scar_id = Scars.add(scar)
	for q in Scars.near(body, position, 1.0):
		if int(q.id) == scar_id:
			_scar = q
	_rng.seed = scar_id


func _floor(s: float) -> float:
	var k := clampf((s + _start_m()) / GROUND_STEP_M, 0.0, _ground.size() - 1.001)
	return lerpf(_ground[int(k)], _ground[int(k) + 1], k - floorf(k))


## The ground under the whole hull, its bumps left out.
func _bed(s: float) -> float:
	var sum := 0.0
	for k in 9:
		sum += _floor(s + (k - 4) * 6.0)
	return sum / 9.0


func _ready() -> void:
	var paths: Array[String] = [SHIP, JUNGLE + "flore_couleur.webp", HERE + "crash_furrow.png", DUST + "ground_dust_process.gdshader"]
	for shader_name: String in ["crash_puff", "crash_bits_process", "crash_bits", "crash_log", "crash_earth"]:
		paths.append(HERE + shader_name + ".gdshader")
	for path in paths:
		if not _loaded.has(path):
			ResourceLoader.load_threaded_request(path)
	_steps.append_array([_all_loaded.bind(paths), _lay_ship, _lay_clouds, _lay_bits, _lay_marks, _lay_bank.bind(-1.0), _lay_bank.bind(1.0)])


## A step a frame: all at once, the first crash held the picture for 340 ms (2026-12-23). The ship is still far away then
## (FROM_M is ten seconds before the first crowns).
func _get_ready() -> void:
	if _steps[0].call():
		_steps.pop_front()


func _all_loaded(paths: Array[String]) -> bool:
	for path in paths:
		if _loaded.has(path):
			continue
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
		_loaded[path] = ResourceLoader.load_threaded_get(path)
	return true


func _lay_ship() -> bool:
	_ship = (_loaded[SHIP] as PackedScene).instantiate()
	_solid = StaticBody3D.new()
	_solid.name = "Hull"
	_solid.collision_layer = 0
	_solid.collision_mask = 0
	_ship.add_child(_solid)
	for node in _ship.find_children("*", "MeshInstance3D", true, false):
		var m := node as MeshInstance3D
		if m.name.begins_with("Col_"):
			m.visible = false
			var box := BoxShape3D.new()
			var aabb := m.get_aabb()
			box.size = aabb.size
			var c := CollisionShape3D.new()
			c.shape = box
			c.position = m.position + aabb.get_center()
			_solid.add_child(c)
		elif m.name == "gear":
			m.visible = false
		elif m.name in ["decals", "glass", "glass_dark"]:
			m.sorting_offset = -500.0  # behind the clouds, not over them
	_glow = OmniLight3D.new()
	_glow.light_color = Color(1.0, 0.5, 0.18)
	_glow.omni_range = 60.0
	_glow.light_energy = 0.0
	_ship.add_child(_glow)
	_glow.position = Vector3(0.0, 8.0, 14.0)
	_ship.transform = _pose(_now())
	add_child(_ship)
	return true


func _lay_clouds() -> bool:
	_dust = _puffs(1600, 8.0, 0.9, 0.60, 3.4, {"opacity": 0.62})
	_smoke = _puffs(900, 15.0, -2.2, 0.45, 5.0, {"opacity": 0.85})
	_fire = _puffs(300, 2.4, -3.0, 1.2, 3.2, {"opacity": 0.95, "fire": 6.5, "young": 0.45})
	return true


func _lay_bits() -> bool:
	var chip := BoxMesh.new()
	chip.size = Vector3(0.13, 0.9, 0.09)
	chip.subdivide_height = 5
	_bits = _flying(2600, 9.0, chip, {}, {"gravity": 9.04, "drag": 0.12, "spin": 9.0})
	_lay_leaves()
	return true


## The boughs and leaves it tears off, and the bark of the trunks it throws.
func _lay_leaves() -> void:
	var sheet: TextureLayered = _loaded[JUNGLE + "flore_couleur.webp"]
	var quad := QuadMesh.new()
	quad.size = Vector2(0.55, 0.55)
	_leaves = _flying(5000, 11.0, quad, {"leaf": true, "sheet": sheet}, {"gravity": 9.04, "drag": 2.6, "sway": 1.3, "spin": 4.0})
	for k in 3:
		var m := ShaderMaterial.new()
		m.shader = _loaded[HERE + "crash_log.gdshader"]
		m.set_shader_parameter("sheet", sheet)
		m.set_shader_parameter("layer", float(k))
		_log_mat.append(m)


func _exit_tree() -> void:
	# The trunks stand again.
	var gone: Array[Dictionary] = [_scar]
	Scars.remove(scar_id)
	var left := Scars.near(str(_scar.body), position, 2000.0)
	for node in get_tree().get_nodes_in_group(Rocks.GROUP):
		for piece: Array in Rocks.pieces_near(node as StaticBody3D, gone):
			Rocks.set_felled.call_deferred(piece[0], Rocks.felled(piece[2], piece[1], left))


func _process(_delta: float) -> void:
	if not _steps.is_empty():
		_get_ready()
		return
	if not _trunks.is_empty():
		_change_trunks()
	_play(_now())


func _puffs(amount: int, life: float, settle: float, drag: float, growth: float, uniforms: Dictionary) -> GPUParticles3D:
	var process := ShaderMaterial.new()
	process.shader = _loaded[DUST + "ground_dust_process.gdshader"]
	for q: Array in [["settle", settle], ["drag", drag], ["growth", growth]]:
		process.set_shader_parameter(q[0], q[1])
	var look := ShaderMaterial.new()
	look.shader = _loaded[HERE + "crash_puff.gdshader"]
	for k: String in uniforms:
		look.set_shader_parameter(k, uniforms[k])
	_air.append(look)
	var quad := QuadMesh.new()
	quad.material = look
	return _emitter(amount, life, process, quad)


func _flying(amount: int, life: float, mesh: PrimitiveMesh, look: Dictionary, move: Dictionary) -> GPUParticles3D:
	var process := ShaderMaterial.new()
	process.shader = _loaded[HERE + "crash_bits_process.gdshader"]
	for k: String in move:
		process.set_shader_parameter(k, move[k])
	var m := ShaderMaterial.new()
	m.shader = _loaded[HERE + "crash_bits.gdshader"]
	for k: String in look:
		m.set_shader_parameter(k, look[k])
	mesh.material = m
	_air.append(m)
	return _emitter(amount, life, process, mesh)


func _emitter(amount: int, life: float, process: ShaderMaterial, mesh: Mesh) -> GPUParticles3D:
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
	p.visibility_aabb = AABB(Vector3(-400.0, -150.0, -_stop_m() - 300.0), Vector3(800.0, 900.0, _start_m() + _stop_m() + 600.0))
	add_child(p)
	return p


## The ploughed earth: marks on the ground (decals), and a bank on each side (_lay_bank).
func _lay_marks() -> bool:
	var furrow: Texture2D = _loaded[HERE + "crash_furrow.png"]
	var length := FURROW_M
	var s := 0.0
	while s < SLIDE_M + NOSE_M * 0.6:
		var d := Decal.new()
		d.texture_albedo = furrow
		d.size = Vector3(FURROW_M, 6.0, length)
		d.normal_fade = 0.45  # the ground, not what stands on it
		d.upper_fade = 0.02
		d.lower_fade = 0.02
		d.position = Vector3(0.0, _bed(s), -s)
		d.visible = false
		add_child(d)
		_marks.append(d)
		s += length
	_earth = ShaderMaterial.new()
	_earth.shader = _loaded[HERE + "crash_earth.gdshader"]
	_earth.set_shader_parameter("soil", furrow)
	_earth.set_shader_parameter("front", -1000.0)
	return true


func _lay_bank(side: float) -> bool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Across a bank: how far out (m), how high.
	var cut: Array[Vector2] = [Vector2(4.4, -1.2), Vector2(5.0, 0.25), Vector2(5.9, 1.15),
			Vector2(6.9, 0.75), Vector2(8.2, 0.1), Vector2(9.0, -1.2)]
	var rows := int((SLIDE_M + NOSE_M) / 2.0)
	for i in rows:
		var along := i * 2.0
		var bed := _bed(along)
		var swell := smoothstep(0.0, 20.0, along) * (0.65 + 0.35 * sin(along * 0.37 + side) + 0.3 * sin(along * 0.91 + side * 3.0)) \
				* (1.0 + 0.6 * smoothstep(SLIDE_M - 60.0, SLIDE_M, along))
		for q in cut:
			var h := q.y * swell if q.y > 0.0 else q.y
			h += 0.22 * sin(along * 1.9 + q.x * 4.0) * swell
			st.set_color(Color(clampf(h, 0.0, 1.0), 0.0, 0.0))
			st.set_uv(Vector2(0.5 + (q.x - 6.5) * side * 0.06, along / 14.0))
			st.set_uv2(Vector2(along, 0.0))
			st.add_vertex(Vector3(side * (q.x + 0.5 * sin(along * 0.23 + side)), bed + h, -along))
	for i in rows - 1:
		for j in cut.size() - 1:
			var a := i * cut.size() + j
			var b := a + cut.size()
			var tri := [a, b, a + 1, a + 1, b, b + 1] if side > 0.0 else [a, a + 1, b, a + 1, b + 1, b]
			for k: int in tri:
				st.add_index(k)
	st.generate_normals()
	var bank := MeshInstance3D.new()
	bank.name = "BankRight" if side > 0.0 else "BankLeft"
	bank.mesh = st.commit()
	bank.material_override = _earth
	bank.extra_cull_margin = 8.0
	add_child(bank)
	return true


## The ship [param t] seconds after the first crowns, in this frame.
func _pose(t: float) -> Transform3D:
	var s := way_at(t)
	var slid := clampf(s / SLIDE_M, 0.0, 1.0)
	var shake := (1.0 - slid) * smoothstep(-180.0, 0.0, s) * (1.0 if slid < 1.0 else 0.0)
	var pitch := -atan(SLOPE) * (1.0 - smoothstep(-60.0, 25.0, s)) + shake * 0.025 * sin(t * 17.0)
	var roll := shake * 0.07 * sin(t * 6.1) + 0.10 * smoothstep(0.3, 1.0, slid)
	var yaw := 0.30 * slid * slid
	var y := _bed(s) + belly(s) + BELLY_M - DIG_M * smoothstep(-20.0, 20.0, s) + shake * 0.25 * sin(t * 11.0)
	return Transform3D(Basis.from_euler(Vector3(pitch, yaw, roll)), Vector3(0.0, y, -s))


func _play(t: float) -> void:
	if float(_scar.keep_s) > 0.0 and t > float(_scar.keep_s) + float(_scar.regrow_s) + time_at(SLIDE_M):
		queue_free()
		return
	var before := _s
	_s = way_at(t)
	_ship.transform = _pose(t)
	_earth.set_shader_parameter("front", _s + NOSE_M * 0.6 if _s > 0.0 else -1000.0)
	for i in _marks.size():
		_marks[i].visible = _s + NOSE_M > (i + 0.5) * FURROW_M
	# Someone who arrives later sees it as it lies: nothing is thrown up again.
	if _t == -INF or t - _t > 1.0:
		_t = t
		if t > time_at(SLIDE_M):
			_land()
		return
	_t = t
	_light()
	var ran := _s - before
	if ran > 0.0:
		_throw(before, ran, belly(_s))
	if not _down and _s > -25.0:
		_down = true
		_clear_trunks()
	if _s >= SLIDE_M - 0.01:
		_land()
		if _next_burst < INF:
			_next_burst = INF
			_burst(_ship.transform * Vector3(0.0, 4.0, 16.0), 1.5, 0.0)
		if t < time_at(SLIDE_M) + 60.0:
			for i in _owed("flames", 9.0 * get_process_delta_time()):
				_puff(_fire, _ship.transform * Vector3(_rng.randf_range(-3.0, 3.0), 4.5, _rng.randf_range(8.0, 22.0)), Vector3(0.0, 3.5, 0.0),
						Color(0.08, 0.07, 0.06, 0.9), _rng.randf_range(2.0, 3.8))
		if t < time_at(SLIDE_M) + 90.0:
			for i in _owed("wreck", 7.0 * get_process_delta_time()):
				var from := _ship.transform * Vector3(_rng.randf_range(-3.0, 3.0), 5.0, _rng.randf_range(8.0, 24.0))
				_puff(_smoke, from, Vector3(_rng.randf_range(-0.8, 0.8), 7.0, _rng.randf_range(-0.8, 0.8)), Color(0.05, 0.05, 0.055, 0.9), 4.5)
	_settle(t)


## The trees come down a moment after the wreck has gone by: leaves and dust along the edges. The trunks thrown come to rest.
func _settle(t: float) -> void:
	var late := _way_of(t - 2.0)
	var lately := late - _way_of(t - 2.0 - get_process_delta_time())
	if lately > 0.0 and late > -170.0:
		for i in _owed("late", lately * 0.7):
			var side := 1.0 if _rng.randf() < 0.5 else -1.0
			var at := Vector3(side * _rng.randf_range(8.0, 26.0), _floor(late) + 1.0, -late + _rng.randf_range(-10.0, 10.0))
			_puff(_dust, at, Vector3(side * 3.0, 5.0, 0.0), Color(0.21, 0.165, 0.12, 0.6), 4.0)
			for k in 4:
				_leaf(at + Vector3(0.0, _rng.randf_range(4.0, 20.0), 0.0), Vector3(side * 3.0, 1.0, 0.0), _floor(late))
	for b in _logs:
		if not b.freeze and (Scars.clock - float(b.get_meta("born")) > LOG_AWAKE_S or b.position.y < _floor(-b.position.z) - 6.0):
			b.freeze = true
			b.visible = b.position.y > _floor(-b.position.z) - 3.0


## The daylight on the clouds: the sun's and, under clouds, the sky's; and the fire's on what is round it.
func _light() -> void:
	_day.read(self, global_basis.y.normalized())
	var day := _day.sky + _day.sun * clampf(_day.to_sun.dot(global_basis.y) * 3.0 + 0.1, 0.0, 1.0)
	for m in _air:
		m.set_shader_parameter("sun_to", _day.to_sun)
		m.set_shader_parameter("day_light", Vector3(day.r, day.g, day.b) * 0.5)
	_heat = move_toward(_heat, _smoulders(), get_process_delta_time() * 9.0)
	_glow.light_energy = _heat * (0.85 + 0.15 * sin(_t * 23.0))


## The light of the fires left once it lies still.
func _smoulders() -> float:
	return 1.0 if _s >= _stop_m() - 0.01 and _t < _time_of(_stop_m()) + 60.0 else 0.0


## Something in the ship gives way: a ball of fire, and what it throws.
func _burst(at: Vector3, size: float, speed: float) -> void:
	_heat = maxf(_heat, 10.0 * size)
	for i in int(14.0 * size):
		var way := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(0.1, 1.4), _rng.randf_range(-1.0, 1.0))
		_puff(_fire, at + way * 2.0, way * 11.0 * size + Vector3(0.0, 2.0, -speed * 0.5),
				Color(0.10, 0.08, 0.07, 1.0), _rng.randf_range(4.5, 8.0) * size)
		_puff(_smoke, at + way * 3.0, way * 8.0 * size + Vector3(0.0, 5.0, -speed * 0.4),
				Color(0.07, 0.065, 0.06, 0.8), _rng.randf_range(3.0, 5.0) * size)
	for i in int(40.0 * size):
		var way := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(0.2, 1.5), _rng.randf_range(-1.0, 1.0))
		_bit(at, way * _rng.randf_range(8.0, 28.0), Color(0.12, 0.12, 0.13), _rng.randf_range(0.4, 1.6), _floor(-at.z))


## How many of a kind are due: [param n] more, whole ones.
func _owed(kind: String, n: float) -> int:
	var owed: float = _debt.get(kind, 0.0) + minf(n, 60.0)
	_debt[kind] = owed - floorf(owed)
	return int(owed)


func _throw(from: float, ran: float, high: float) -> void:
	var speed := ran / maxf(get_process_delta_time(), 1e-4)
	var share := clampf(speed / SPEED, 0.15, 1.0)
	for i in _owed("trail", ran * 0.25):
		var at := _ship.transform * Vector3(_rng.randf_range(-3.0, 3.0), 3.0, 27.0 + _rng.randf() * ran)
		_puff(_smoke, at, Vector3(0.0, 0.5, -speed * 0.05), Color(0.07, 0.07, 0.075, 0.55), 2.6)
	_break_trees(from, ran, high, speed)
	if high > 1.5:
		return
	if from + ran > _next_burst:
		_burst(_ship.transform * Vector3(_rng.randf_range(-3.0, 3.0), 3.0, _rng.randf_range(-10.0, 20.0)),
				1.0 if _next_burst == 0.0 else _rng.randf_range(0.5, 0.9), speed)
		_next_burst += _rng.randf_range(45.0, 85.0)
	for i in _owed("clods", ran * 4.0 * share):
		var s := from + _rng.randf() * ran + NOSE_M * 0.7
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		_bit(Vector3(side * _rng.randf_range(2.0, 6.0), _floor(s) + 0.5, -s), Vector3(side * _rng.randf_range(2.0, 13.0),
				_rng.randf_range(4.0, 17.0) * share, -speed * _rng.randf_range(0.05, 0.4)),
				Color(0.20, 0.14, 0.09), _rng.randf_range(0.4, 1.6), _floor(s))
	for i in _owed("dust", ran * 2.2):
		var s := from + _rng.randf() * ran + _rng.randf_range(-15.0, NOSE_M)
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		_puff(_dust, Vector3(side * _rng.randf_range(2.0, 8.0), _floor(s) + 1.5, -s), Vector3(side * _rng.randf_range(4.0, 14.0),
				_rng.randf_range(6.0, 30.0) * share, -speed * 0.2), Color(0.205, 0.155, 0.11, 0.85), _rng.randf_range(3.0, 7.0))


## The crowns, then the trunks it goes through: leaves, splinters, lengths of trunk.
func _break_trees(from: float, ran: float, high: float, speed: float) -> void:
	if high > 45.0:
		return
	var low := high < 24.0
	for i in _owed("leaves", ran * (9.0 if low else 5.0)):
		var s := from + _rng.randf() * ran + NOSE_M
		var ground := _floor(s)
		var at := Vector3(_rng.randf_range(-10.0, 10.0), ground + maxf(high, 0.0) + _rng.randf_range(1.0, 22.0), -s)
		_leaf(at, Vector3(at.x * 1.4, _rng.randf_range(4.0, 34.0), -speed * _rng.randf_range(0.1, 0.7)), ground)
	if low:
		for i in _owed("chips", ran * 5.0):
			var s := from + _rng.randf() * ran + NOSE_M
			var at := Vector3(_rng.randf_range(-8.0, 8.0), _floor(s) + high + _rng.randf_range(0.5, 7.0), -s)
			var wood := Color(0.46, 0.30, 0.16).lerp(Color(0.17, 0.11, 0.07), _rng.randf())
			_bit(at, Vector3(at.x * _rng.randf_range(0.5, 3.0), _rng.randf_range(5.0, 30.0), -speed * _rng.randf_range(0.1, 0.65)), wood,
					_rng.randf_range(0.5, 1.4) if _rng.randf() < 0.85 else _rng.randf_range(2.0, 3.6), _floor(s))
	if _s > _next_log and _logs.size() < LOGS:
		_next_log += 17.0
		_log(speed)


func _puff(to: GPUParticles3D, at: Vector3, speed: Vector3, color: Color, size: float) -> void:
	to.emit_particle(Transform3D(Basis.from_scale(Vector3.ONE * size), at), speed, color, Color(), GPUParticles3D.EMIT_FLAG_POSITION
			| GPUParticles3D.EMIT_FLAG_ROTATION_SCALE | GPUParticles3D.EMIT_FLAG_VELOCITY | GPUParticles3D.EMIT_FLAG_COLOR)


func _bit(at: Vector3, speed: Vector3, color: Color, size: float, ground: float) -> void:
	_fly(_bits, at, speed, color, size, ground, 9.0)


func _leaf(at: Vector3, speed: Vector3, ground: float) -> void:
	var layer: int = BOUGHS[_rng.randi() % BOUGHS.size()]
	var light := _rng.randf_range(0.7, 1.3)
	var size := _rng.randf_range(0.6, 1.4) if layer == 7 or layer == 8 else _rng.randf_range(1.2, 4.5)
	_fly(_leaves, at, speed, Color(light, light, light, layer / 32.0), size, ground, 11.0)


func _fly(to: GPUParticles3D, at: Vector3, speed: Vector3, color: Color, size: float, ground: float, life: float) -> void:
	var turned := Basis.from_euler(Vector3(_rng.randf(), _rng.randf(), _rng.randf()) * TAU) * Basis.from_scale(Vector3.ONE * size)
	to.emit_particle(Transform3D(turned, at), speed, color, Color(ground, 0.0, 0.0, life * _rng.randf_range(0.7, 1.0)),
			GPUParticles3D.EMIT_FLAG_POSITION | GPUParticles3D.EMIT_FLAG_ROTATION_SCALE | GPUParticles3D.EMIT_FLAG_VELOCITY
			| GPUParticles3D.EMIT_FLAG_COLOR | GPUParticles3D.EMIT_FLAG_CUSTOM)


## A length of trunk, given to the physics engine: it flies, hits the trees that stand and the ground, rolls, and stays there.
func _log(speed: float) -> void:
	var b := RigidBody3D.new()
	var tall := _rng.randf_range(4.0, 9.0)
	var thick := _rng.randf_range(0.28, 0.55)
	var mesh := CylinderMesh.new()
	mesh.height = tall
	mesh.bottom_radius = thick
	mesh.top_radius = thick * 0.8
	mesh.radial_segments = 14
	mesh.rings = 1
	mesh.material = _log_mat[_logs.size() % _log_mat.size()]
	var m := MeshInstance3D.new()
	m.mesh = mesh
	b.add_child(m)
	var shape := CylinderShape3D.new()
	shape.height = tall
	shape.radius = thick * 0.9
	var c := CollisionShape3D.new()
	c.shape = shape
	b.add_child(c)
	b.mass = 600.0 * PI * thick * thick * tall
	b.collision_layer = 0
	b.collision_mask = 0
	b.set_collision_mask_value(GlobalsDefs.LAYER_WORLD, true)
	b.gravity_scale = 0.0
	b.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	b.linear_damp = 0.05
	b.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	b.angular_damp = 0.4
	b.continuous_cd = true
	var side := 1.0 if _logs.size() % 2 == 0 else -1.0
	b.position = Vector3(side * _rng.randf_range(4.0, 8.0), _floor(_s + NOSE_M) + belly(_s) + 5.0, -_s - NOSE_M)
	b.basis = Basis.from_euler(Vector3(_rng.randf(), _rng.randf(), _rng.randf()) * TAU)
	b.set_meta("born", Scars.clock)
	add_child(b)
	b.constant_force = -global_basis.y.normalized() * 9.04 * b.mass
	b.linear_velocity = global_basis * Vector3(side * _rng.randf_range(4.0, 15.0), _rng.randf_range(12.0, 28.0),
			-speed * _rng.randf_range(0.15, 0.45))
	b.angular_velocity = global_basis * (Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0)) * 5.0)
	_logs.append(b)


## The wreck lies still: one can walk into it.
func _land() -> void:
	if _solid.collision_layer == 0:
		_bend_solid()
		_solid.set_collision_layer_value(GlobalsDefs.LAYER_WORLD, true)
		_clear_trunks()


## Its solid boxes as its metal is by now: nothing to do for a hull that stays whole.
func _bend_solid() -> void:
	pass


## The colliders of the trunks that are down: which ones is worked out on a worker, then a body at a time is changed (_change_trunks).
func _clear_trunks() -> void:
	var scars := Scars.near(str(_scar.body), position, 2000.0)
	var pieces: Array = []
	for node in get_tree().get_nodes_in_group(Rocks.GROUP):
		pieces.append_array(Rocks.pieces_near(node as StaticBody3D, scars))
	var out := _trunks
	WorkerThreadPool.add_task(func() -> void:
		for piece: Array in pieces:
			var down := Rocks.felled(piece[2], piece[1], scars)
			if down.has(1):
				out.append.call_deferred([piece[0], down]))


func _change_trunks() -> void:
	var piece: Array = _trunks.pop_front()
	if is_instance_valid(piece[0]) and (piece[0] as Node).is_inside_tree():
		Rocks.set_felled(piece[0], piece[1])
