extends "res://scenes/planet/nova/nova_crash.gd"
## A ship that comes down in the open (a savanna): it is seen from far off, trailing fire; it touches, bounces, comes down again,
## loses its engines and slides askew to a stop at the end of a trench. The trench is dug for real: cut out of the ground
## (crash_ground.gdshaderinc) and shown by a mesh of its own. What burns starts a fire in the grass, that the wind drives.
## All of it follows from where it touches down, its heading and the wind then: the same crash for everyone.

const SOIL := Color(0.37, 0.28, 0.19)
## Its fall for a metre ahead, how fast it comes in and leaves the ground after the first touch (m/s), how long that touch is (m).
const PLAIN_SLOPE := 0.13
const IN_SPEED := 105.0
const OUT_SPEED := 86.0
const TOUCH_M := 38.0
## Its leap: how long (s), under the planet's pull (m/s2); how fast it slides then, over how far (m).
const LEAP_S := 1.9
const PULL := 9.04
const SLIDE_SPEED := 80.0
const LAST_M := 250.0
## Where it falls again, and where it stops (m from the first touch).
const AGAIN_M := TOUCH_M + OUT_SPEED * LEAP_S
const STOP_M := AGAIN_M + LAST_M
const BRAKE := SLIDE_SPEED * SLIDE_SPEED / (2.0 * LAST_M)
## The trench's end, under the nose; how deep it is, how high its banks (m).
const TRENCH_END := STOP_M + 22.0
const DEEP_M := 1.7
const BANK_M := 1.25
## Half the width of what it destroys (m), how far the fire goes down the wind (m), where on its way the grass takes fire.
const PLAIN_HALF_M := 9.5
const FIRE_M := 95.0
const FIRE_FROM := AGAIN_M + 70.0
const COLUMNS := 51
const TRENCH_HALF_M := 12.5
const ROWS_A_STEP := 12
const CLODS := 1500
const SIDES_M := 12.0
const Wreck := preload("res://scenes/planet/nova/nova_crash_wreck.gd")
const STAND_IN_GROUND := preload("res://scenes/planet/stand_in_ground.gd")
## What the ground's shader is given while there is a trench to cut out of it, and only then (StandInGround: what a discard costs).
const CUT := "#define GROUND_CUT"
## Where the engines' middle is on the ship.
const ENGINES_AT := Vector3(0.0, 2.5, 22.0)
## The earth its nose pushes: how many heaps it meets on its way, how high they stand over the ground at most (m): never even across.
const HEAPS := 6
const HEAP_M := 3.4

## The ground's material of the planet, that the trench is cut out of.
var ground_material: ShaderMaterial

## What another kind of place changes (nova_crash_forest.gd): where it falls for good and stops (m from the first touch), how fast
## it slides then (m/s), how hard it brakes (m/s2), what it hits ([m, how hard]), where the engines come off, how they roll
## (m/s, for how many s, how far aside in m, their leaps in s), the colours of the earth and of its dust.
var again_m := AGAIN_M
var stop_m := STOP_M
var slide_speed := SLIDE_SPEED
var brake := BRAKE
var hits: Array = [[0.0, 0.6], [AGAIN_M, 1.0]]
var engines_off_m := AGAIN_M
var roll_speed := 72.0
var roll_s := 5.6
var roll_aside_m := -30.0
var leaps := PackedFloat32Array([1.7, 1.1, 0.7, 0.4])
var soil := SOIL
var dust := Color(0.36, 0.245, 0.155)
var litter := Color(0.66, 0.56, 0.30)  # what lies on the ground and is torn up, how much dust rises (puffs a metre)
var dust_a_m := 8.0
var heaps_take := 0.2  # the share of its speed that the earth it pushes takes from it (the rest is friction)
var brushes := 0.0  # 0..1: how much what stands on its way rubs off on its hull
var haze_puffs := 700  # the thin smoke of what burns on the ground, at most

var _wind_turn := 0.0
var _sides: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]  # the ground SIDES_M left and right of the way
var _trench: ShaderMaterial
var _clods: ShaderMaterial
var _strewn: MultiMesh
var _n_strewn := 0
var _engines: Node3D
var _glows: Array[Node3D] = []  # the engines' and the hull's lights
var _engines_solid: StaticBody3D
var _flames: GPUParticles3D
var _haze: GPUParticles3D
var _straw: GPUParticles3D
var _plates: GPUParticles3D
var _n_hits := 0
var _row := 0
var _wreck: Wreck


func _start_m() -> float:
	return 2600.0


func _belly_at(s: float) -> float:
	if s <= 0.0:
		return -s * PLAIN_SLOPE
	if s < TOUCH_M or s >= AGAIN_M:
		return 0.0
	var t := (s - TOUCH_M) / OUT_SPEED
	return 0.5 * PULL * t * (LEAP_S - t)


func _time_of(s: float) -> float:
	var t := (minf(s, 0.0) + CROWNS_M) / IN_SPEED
	if s > 0.0:
		var slowing := (IN_SPEED * IN_SPEED - OUT_SPEED * OUT_SPEED) / (2.0 * TOUCH_M)
		t += (IN_SPEED - sqrt(IN_SPEED * IN_SPEED - 2.0 * slowing * minf(s, TOUCH_M))) / slowing
	if s > TOUCH_M:
		t += (minf(s, AGAIN_M) - TOUCH_M) / OUT_SPEED
	if s > AGAIN_M:
		t += (SLIDE_SPEED - sqrt(maxf(SLIDE_SPEED * SLIDE_SPEED - 2.0 * BRAKE * (s - AGAIN_M), 0.0))) / BRAKE
	return t


func _way_of(t: float) -> float:
	t -= CROWNS_M / IN_SPEED
	if t <= 0.0:
		return maxf(t * IN_SPEED, -_start_m())
	var slowing := (IN_SPEED * IN_SPEED - OUT_SPEED * OUT_SPEED) / (2.0 * TOUCH_M)
	var touch := (IN_SPEED - OUT_SPEED) / slowing
	if t <= touch:
		return IN_SPEED * t - 0.5 * slowing * t * t
	t -= touch
	if t <= LEAP_S:
		return TOUCH_M + OUT_SPEED * t
	t = minf(t - LEAP_S, SLIDE_SPEED / BRAKE)
	return AGAIN_M + SLIDE_SPEED * t - 0.5 * BRAKE * t * t


func _stop_m() -> float:
	return STOP_M


func _half_m() -> float:
	return PLAIN_HALF_M


## How deep the trench is there, 0..1 (crash_ground.gdshaderinc, crash_dig, the same).
static func dig(s: float) -> float:
	var a := smoothstep(0.0, 10.0, s) * (1.0 - smoothstep(TOUCH_M - 14.0, TOUCH_M + 4.0, s)) * 0.7
	var b := smoothstep(AGAIN_M - 2.0, AGAIN_M + 12.0, s) * (1.0 - smoothstep(TRENCH_END - 9.0, TRENCH_END + 2.0, s))
	return maxf(a, b)


func _dig(s: float) -> float:
	return dig(s)


## Its two diggings, for the ground's shader (crash_spans).
func _spans() -> Vector4:
	return Vector4(0.0, TOUCH_M, AGAIN_M, TRENCH_END)


static func _hash(x: int, y: int) -> float:
	var n := (((x + 32768) * 1597334677) & 0xFFFFFFFF) ^ (((y + 32768) * 3812015801) & 0xFFFFFFFF)
	n = ((n ^ (n >> 15)) * 2246822519) & 0xFFFFFFFF
	return float((n ^ (n >> 13)) & 0xFFFFFF) / 16777215.0


static func noise(p: Vector2) -> float:
	var i := p.floor()
	var f := p - i
	f = f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var x := int(i.x)
	var y := int(i.y)
	return lerpf(lerpf(_hash(x, y), _hash(x + 1, y), f.x), lerpf(_hash(x, y + 1), _hash(x + 1, y + 1), f.x), f.y)


## How long ago (s) the fire came to a point (crash_fire.gdshaderinc, fire_age, line for line).
static func fire_age(at: Vector2, off: Vector2, age: float, burn: float) -> float:
	var turn := (burn - floorf(burn)) * TAU
	var d := off.length()
	var down := (off / d).dot(Vector2(sin(turn), cos(turn))) * 0.5 + 0.5 if d > 0.01 else 0.5
	var ragged := d * (0.55 + 0.50 * noise(at / 11.0) + 0.45 * noise(at / 37.0 + Vector2(9.0, 9.0)))
	ragged += 5.0 * (noise(at / 3.1 + Vector2(40.0, 40.0)) - 0.5)
	if ragged > floorf(burn) * lerpf(0.30, 1.0, down):
		return -1000.0
	return age - 1.0 - maxf(ragged - 6.0, 0.0) / lerpf(0.22, 1.9, down * down)


func _scar_more() -> Dictionary:
	# The wind, from ahead to the right, when it crashes.
	var w: Vector3 = _world.inverse() * CloudSky.wind
	_wind_turn = minf(fposmod(atan2(w.x, -w.z) / TAU, 1.0), 0.999)
	return {"burn": floorf(FIRE_M) + _wind_turn, "burn_from": CROWNS_M + FIRE_FROM}


func _stops() -> PackedFloat32Array:
	return PackedFloat32Array([0.0, TOUCH_M, TOUCH_M + 40.0, TOUCH_M + 80.0, TOUCH_M + 120.0, AGAIN_M, FIRE_FROM, STOP_M])


func _lay_marks() -> bool:
	var grain := load("res://assets/textures/grounds/soil/forest_ground_04_color_4k.jpg") as Texture2D
	var bumps := load("res://assets/textures/grounds/soil/forest_ground_04_normal_gl_4k.jpg") as Texture2D
	for clod: bool in [false, true]:
		var m := ShaderMaterial.new()
		m.shader = load(HERE + "crash_trench.gdshader")
		m.set_shader_parameter("grain", grain)
		m.set_shader_parameter("grain_normal", bumps)
		m.set_shader_parameter("soil", soil)
		m.set_shader_parameter("clod", clod)
		if clod:
			_clods = m
		else:
			_trench = m
	_steps.insert(1, _lay_sides)
	_steps.insert(2, _lay_wreck)
	_steps.append(_lay_clods)
	return true


## The ground beside the way, for a trench that lies on a slope as it should.
func _lay_sides() -> bool:
	var inv := transform.affine_inverse()
	var all := int((_spans().w + 40.0) / SIDES_M) + 2
	for n in 16:
		var k := 0 if _sides[0].size() <= _sides[1].size() else 1
		if _sides[k].size() >= all:
			return true
		var d := (transform * Vector3(-SIDES_M if k == 0 else SIDES_M, 0.0, 12.0 - _sides[k].size() * SIDES_M)).normalized()
		_sides[k].append((inv * (d * (_radius + float(_ground_at.call(d))))).y)
	return false


## The ground at a place of the crash (m right of the way, along it), in this frame.
func _under(x: float, s: float) -> float:
	var k := clampf((s + 12.0) / SIDES_M, 0.0, _sides[0].size() - 1.001)
	var i := int(k)
	var side := _sides[1] if x > 0.0 else _sides[0]
	return lerpf(_floor(s), lerpf(side[i], side[i + 1], k - i), minf(absf(x) / SIDES_M, 1.5))


## The trench across: how high over the old ground (m), there where it is [param e] deep.
static func cut(x: float, s: float, e: float, stop := STOP_M) -> float:
	# It only ever wanders inwards: the hole in the ground is the same width all along.
	var r := absf(x) + 1.3 * noise(Vector2(s * 0.16, 3.0 + signf(x))) + 0.5 * noise(Vector2(s * 0.7, 6.0 + signf(x)))
	if r < 5.2:
		var rough := 0.20 * (noise(Vector2(x * 2.4, s * 0.13)) - 0.5) + 0.22 * (noise(Vector2(x * 1.1, s * 0.8)) - 0.5)
		var deep := DEEP_M * (0.75 + 0.5 * noise(Vector2(s * 0.11, 21.0)))
		return e * (1.6 * rough * (1.0 - r / 5.2) - deep * (1.0 - pow(r / 5.2, 3.5))) - (1.0 - smoothstep(0.0, 0.12, e)) * 0.8
	var lumps := 0.10 + 1.20 * noise(Vector2(s * 0.29, 9.0 + signf(x) * 4.0)) + 0.9 * (noise(Vector2(x * 1.3, s * 1.1)) - 0.5)
	var bank := smoothstep(5.2, 6.5, r) * (1.0 - smoothstep(6.8, 11.0, r))
	var pushed := 1.0 + 0.9 * smoothstep(stop - 80.0, stop, s)
	return e * bank * BANK_M * lumps * pushed - 0.75 * smoothstep(9.5, TRENCH_HALF_M, r) - (1.0 - smoothstep(0.0, 0.12, e)) * 0.8


## The mesh of the trench, a stretch a frame. The base calls it for each side: once does for both.
func _lay_bank(side: float) -> bool:
	if side < 0.0:
		return true
	var rows := int(_spans().w + 14.0)
	var last := mini(_row + ROWS_A_STEP, rows)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(_row, last + 1):
		var s := float(i) - 6.0
		var e := _dig(s)
		for j in COLUMNS:
			var x := (float(j) / (COLUMNS - 1) * 2.0 - 1.0) * TRENCH_HALF_M
			var h := cut(x, s, e, stop_m)
			var deep := clampf(-h / DEEP_M, 0.0, 1.0)
			st.set_color(Color(clampf(h, 0.0, 1.0), deep * e, 1.0 - 0.45 * deep))
			st.set_uv(Vector2(x, s))
			st.add_vertex(Vector3(x, _under(x, s) + h, -s))
	for i in last - _row:
		for j in COLUMNS - 1:
			var a := i * COLUMNS + j
			for k: int in [a, a + COLUMNS, a + 1, a + 1, a + COLUMNS, a + COLUMNS + 1]:
				st.add_index(k)
	st.generate_normals()
	st.generate_tangents()
	var m := MeshInstance3D.new()
	m.name = "Trench%d" % _row
	m.mesh = st.commit()
	m.material_override = _trench
	m.extra_cull_margin = 6.0
	add_child(m)
	_row = last
	return _row >= rows


## Clods of earth, on the banks and flung beside them, some a frame.
func _lay_clods() -> bool:
	if _strewn == null:
		var lump := SphereMesh.new()
		lump.radius = 0.5
		lump.height = 1.0
		lump.radial_segments = 8
		lump.rings = 5
		var arrays := lump.get_mesh_arrays()
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in points.size():
			var p := points[i]
			points[i] = p * (0.55 + 0.9 * noise(Vector2(p.x * 5.1 + p.y * 3.0, p.z * 5.1 - p.y * 2.0) + Vector2(50.0, 50.0)))
		arrays[Mesh.ARRAY_VERTEX] = points
		var st := SurfaceTool.new()
		st.create_from_arrays(arrays)
		st.generate_normals()
		st.generate_tangents()
		_strewn = MultiMesh.new()
		_strewn.transform_format = MultiMesh.TRANSFORM_3D
		_strewn.use_custom_data = true
		_strewn.mesh = st.commit()
		_strewn.instance_count = CLODS
	for i in range(_n_strewn, mini(_n_strewn + 150, CLODS)):
		var s := _rng.randf_range(0.0, TOUCH_M) if _rng.randf() < 0.08 else _rng.randf_range(again_m, _spans().w + 6.0)
		var far := _rng.randf()
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		var x := side * (5.4 + 16.0 * far * far * far + _rng.randf() * 3.0)
		var size := _rng.randf_range(0.12, 0.42) * (1.8 if _rng.randf() < 0.10 else 1.0) * lerpf(1.0, 0.6, far)
		var y := _under(x, s) + maxf(cut(x, s, _dig(s), stop_m), 0.0) + size * 0.15
		var turned := Basis.from_euler(Vector3(_rng.randf(), _rng.randf(), _rng.randf()) * TAU) * Basis.from_scale(
				Vector3(size, size * _rng.randf_range(0.55, 0.9), size * _rng.randf_range(0.7, 1.2)))
		_strewn.set_instance_transform(i, Transform3D(turned, Vector3(x, y, -s)))
		_strewn.set_instance_custom_data(i, Color(s, _rng.randf(), _rng.randf(), _rng.randf()))
	_n_strewn += 150
	if _n_strewn < CLODS:
		return false
	var m := MultiMeshInstance3D.new()
	m.name = "Clods"
	m.multimesh = _strewn
	m.material_override = _clods
	add_child(m)
	return true


func _lay_ship() -> bool:
	super()
	for c in _solid.get_children():
		if (c as Node3D).position.z > 18.0:
			c.free()  # the engines' box: they are not there when it stops
	# The engines come off: the last section of the hull, and what lay between them and the hold is closed by a torn bulkhead.
	_engines = Node3D.new()
	_engines.name = "Engines"
	add_child(_engines)
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.03, 0.028, 0.027)
	dark.roughness = 0.9
	for part: String in ["hull_engines", "engine_glow"]:
		var m := _ship.find_child(part, true, false) as MeshInstance3D
		if m != null:
			m.get_parent().remove_child(m)
			m.owner = null
			_engines.add_child(m)
			m.position = -ENGINES_AT
	for part: Array in [[_engines, "engine_glow"], [_ship, "lights"]]:
		_glows.append((part[0] as Node3D).find_child(part[1], true, false) as Node3D)
	for z: float in [16.7, -4.8]:
		var wall := MeshInstance3D.new()
		wall.name = "bulkhead"
		var box := BoxMesh.new()
		box.size = Vector3(8.4, 6.6, 0.3)
		box.material = dark
		wall.mesh = box
		wall.position = Vector3(0.0, 2.0 if z > 0.0 else -0.5, z)
		(_ship if z > 0.0 else _engines).add_child(wall)
	_engines_solid = StaticBody3D.new()
	_engines_solid.name = "Hull"
	_engines_solid.collision_layer = 0
	_engines_solid.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = Vector3(9.0, 7.0, 9.5)
	var solid := CollisionShape3D.new()
	solid.shape = shape
	_engines_solid.add_child(solid)
	_engines.add_child(_engines_solid)
	return true


## Its metal, a mesh a frame, then all that hits it, for the workers to crush it before it comes down.
func _lay_wreck() -> bool:
	if _wreck == null:
		_wreck = Wreck.new(_ship, _engines, ENGINES_AT)
	if not _wreck.read_one():
		return false
	var blows := _blows()
	blows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.when < b.when)
	_wreck.start(blows, _parts_at() - 0.01)
	return true


## When its engines come off (s).
func _parts_at() -> float:
	return _time_of(engines_off_m)


## All that hits the ship on its way, and its engines once they are off, as NovaCrashWreck.start takes it.
func _blows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for hit: Array in hits:
		out.append(_ground_blow(_time_of(float(hit[0])), _pose))
	for k in HEAPS:  # as much speed lost between two of them
		var fast := slide_speed * (1.0 - (k + 0.5) / HEAPS)
		var s := again_m + (slide_speed * slide_speed - fast * fast) / (2.0 * brake)
		var top := _floor(s + NOSE_M)
		var kg := Wreck.MASS_KG * slide_speed / HEAPS * heaps_take / fast
		out.append(_ahead_blow(_time_of(s), kg, _earth_pa(), func(x: float, y: float) -> float:
			return 0.0 if y < top + HEAP_M * (0.15 + 0.85 * noise(Vector2(x * 0.35 + 50.0, s * 0.13))) else INF))
	var off := _time_of(engines_off_m)
	var at := 0.0
	for leap in leaps:
		at += leap
		var blow := _ground_blow(off + at, func(t: float) -> Transform3D: return _loose(t - off))
		blow.loose = true
		out.append(blow)
	return out


## The pressure (Pa) under which the loose earth it digs gives way.
static func _earth_pa() -> float:
	return CharpyMaterial.of_family(&"sand").crush_pa()


## What it does to come down on the ground at [param t], [param pose] (time -> its place) telling how it lies and how fast it goes.
func _ground_blow(t: float, pose: Callable) -> Dictionary:
	var at: Transform3D = pose.call(t)
	return _blow(t, pose, Vector3.DOWN, INF, _earth_pa(), Vector2(6.0, 30.0), func(u: float, f: float) -> float:
		return at.origin.y - _under(at.origin.x + u, f - at.origin.z))


## What stands in front of its nose at [param t]: [param kg] in all, giving way under [param pa]. [param ahead]: how much farther than
## the nearest it is (m, INF nothing) at a place across the way (m right of it) and at a height, in this frame.
func _ahead_blow(t: float, kg: float, pa: float, ahead: Callable) -> Dictionary:
	var at := _pose(t)
	return _blow(t, _pose, Vector3.FORWARD, kg, pa, Vector2(7.0, 11.0), func(u: float, f: float) -> float:
		return ahead.call(at.origin.x + u, at.origin.y - f))


## A blow along [param way] (this frame): its depths, [param depth] of a place across (along the right, then the third axis), are read every
## half metre or so as far as [param wide].
func _blow(t: float, pose: Callable, way: Vector3, kg: float, pa: float, wide: Vector2, depth: Callable) -> Dictionary:
	var step := maxf(wide.x, wide.y) / 20.0
	var count := Vector2i((wide * 2.0 / step).ceil()) + Vector2i.ONE
	var corner := -Vector2(count - Vector2i.ONE) * step * 0.5
	var map := PackedFloat32Array()
	for j in count.y:
		for i in count.x:
			map.append(minf(depth.call(corner.x + i * step, corner.y + j * step), CharpyCrash.NOTHING_M))
	var turn := (pose.call(t) as Transform3D).basis.inverse()
	var speed := ((pose.call(t - 0.02) as Transform3D).origin - (pose.call(t - 0.04) as Transform3D).origin) / 0.02
	if way == Vector3.DOWN:  # its way is eased where it lands: it falls as fast as it did just before
		for i in range(2, 12):
			var then := t - i * 0.03
			speed.y = minf(speed.y, ((pose.call(then) as Transform3D).origin.y - (pose.call(then - 0.03) as Transform3D).origin.y) / 0.03)
	return {"when": t, "loose": false, "velocity": turn * speed, "way": turn * Basis(way, Vector3.RIGHT, way.cross(Vector3.RIGHT)), "map": map,
			"count": count, "corner": corner, "step": step, "mass": kg, "yields": pa}


func _bend_solid() -> void:
	var shape := _wreck.shape() if _wreck != null else null
	if shape == null:
		return
	for c in _solid.get_children():
		var col := c as CollisionShape3D
		var box := AABB(col.position - (col.shape as BoxShape3D).size * 0.5, (col.shape as BoxShape3D).size)
		var corners := PackedVector3Array()
		for i in 8:
			corners.append(box.get_endpoint(i))
		for piece in VehicleFrame.split(corners, shape):
			var hull := ConvexPolygonShape3D.new()
			hull.points = VehicleFrame.moved(piece, shape, Transform3D.IDENTITY)
			var bent := CollisionShape3D.new()
			bent.shape = hull
			_solid.add_child(bent)
		col.free()


func _lay_clouds() -> bool:
	_dust = _puffs(6000, 24.0, -0.12, 0.60, 4.2, {"opacity": 0.42})
	_smoke = _puffs(3500, 30.0, -1.5, 0.40, 6.0, {"opacity": 0.85})
	_fire = _puffs(700, 2.2, -3.0, 1.2, 3.2, {"opacity": 0.95, "fire": 2.4, "young": 0.5})
	_flames = _puffs(6000, 1.1, -3.0, 1.5, 1.7, {"opacity": 0.7, "fire": 1.9, "young": 0.85, "tongue": 1.0})
	_haze = _puffs(haze_puffs, 20.0, -0.9, 0.5, 7.0, {"opacity": 0.38})
	for p: GPUParticles3D in [_dust, _smoke, _haze, _flames]:
		(p.process_material as ShaderMaterial).set_shader_parameter("wind", _world.inverse() * CloudSky.wind * 0.8)
	return true


func _lay_bits() -> bool:
	var chip := BoxMesh.new()
	chip.size = Vector3(0.13, 0.9, 0.09)
	chip.subdivide_height = 5
	_bits = _flying(3000, 9.0, chip, {}, {"gravity": PULL, "drag": 0.12, "spin": 9.0})
	var stalk := BoxMesh.new()
	stalk.size = Vector3(0.012, 0.6, 0.004)
	stalk.subdivide_height = 2
	_straw = _flying(5000, 9.0, stalk, {}, {"gravity": PULL, "drag": 2.2, "sway": 1.2, "spin": 5.0})
	var plate := BoxMesh.new()
	plate.size = Vector3(1.3, 0.05, 0.9)
	_plates = _flying(70, 3000.0, plate, {}, {"gravity": PULL, "drag": 0.10, "spin": 5.0, "thick": 0.12})
	return true


func _exit_tree() -> void:
	super()
	if ground_material != null:
		ground_material.set_shader_parameter(&"crash_spans", Vector4.ZERO)
		ground_material.shader = load(NovaBody.NOVA_SHADER)


func _pose(t: float) -> Transform3D:
	var s := _way_of(t)
	var high := _belly_at(s)
	var last := clampf((s - AGAIN_M) / LAST_M, 0.0, 1.0)
	var on := 1.0 if high <= 0.01 and s > 0.0 and last < 1.0 else 0.0
	var speed := (_way_of(t + 0.02) - _way_of(t - 0.02)) / 0.04
	var shake := on * clampf(speed / IN_SPEED, 0.0, 1.0)
	# It flares, hits with its tail, is thrown up nose high, and falls again nose first.
	var leap := clampf((s - TOUCH_M) / (AGAIN_M - TOUCH_M), 0.0, 1.0)
	var pitch := 0.05 * smoothstep(-500.0, -60.0, s) * (1.0 - smoothstep(0.0, TOUCH_M, s))
	pitch += 0.085 * smoothstep(0.0, 0.3, leap) * (1.0 - smoothstep(0.35, 1.0, leap))
	pitch -= 0.045 * smoothstep(0.6, 1.0, leap) * (1.0 - smoothstep(0.0, 0.25, last))
	pitch += shake * 0.012 * sin(t * 19.0)
	var roll := -0.10 * sin(leap * PI) + shake * 0.05 * sin(t * 7.3) + 0.16 * smoothstep(0.25, 1.0, last)
	var yaw := 0.06 * leap + 0.22 * last * last * (3.0 - 2.0 * last)
	# The hull sinks as deep as it digs; on its nose or its tail, its middle rides higher.
	var y := _bed(s) + high + BELLY_M - 0.75 * DEEP_M * dig(s) + shake * 0.16 * sin(t * 13.0)
	y += absf(sin(pitch)) * 14.0 * (1.0 - smoothstep(0.0, 1.5, high))
	return Transform3D(Basis.from_euler(Vector3(pitch, yaw, roll)), Vector3(1.2 * last * last, y, -s))


## The engines once they are off, [param t] s after they broke away: they leap, tumble and roll to a stop on the left.
func _loose(t: float) -> Transform3D:
	var stop := roll_s
	var k := minf(t, stop)
	var ran := roll_speed * k - 0.5 * (roll_speed / stop) * k * k
	var s := engines_off_m - 12.0 + ran
	var x := roll_aside_m * smoothstep(0.0, 0.47 * roll_speed * stop, ran)
	var up := 0.0
	var from := 0.0
	for leap in leaps:
		if k >= from and k < from + leap:
			up = 0.5 * PULL * (k - from) * (from + leap - k)
		from += leap
	var over := TAU * 2.0 * (1.0 - pow(1.0 - minf(k / stop, 1.0), 1.7))
	var turned := Basis.from_euler(Vector3(-over, 0.9 * smoothstep(0.0, stop, k), 0.35 * sin(over)))
	# On an edge it stands higher than on its side.
	var rests := 3.4 + 1.6 * absf(sin(over * 2.0)) * (1.0 - smoothstep(stop * 0.9, stop, k))
	return Transform3D(turned, Vector3(x, _under(clampf(x, -15.0, 15.0), s) + rests + up - 0.7, -s))


## How far along the ground is ploughed (m).
func _front() -> float:
	if _s <= 0.0:
		return -1000.0
	if _s < again_m:
		return minf(_s + 9.0, TOUCH_M + 6.0)
	return _s + 9.0 + 53.0 * smoothstep(stop_m - 20.0, stop_m, _s)


func _tell_ground(t: float) -> void:
	var front := _front()
	_trench.set_shader_parameter("front", front)
	_clods.set_shader_parameter("front", front)
	if ground_material == null:
		return
	var cut: Shader = STAND_IN_GROUND.shader_of(load(NovaBody.NOVA_SHADER), CUT)
	if ground_material.shader != cut:
		ground_material.shader = cut
	# In the planet's frame, as the ground's own fine position (tri_pos): the same place in the picture and in the shadows.
	ground_material.set_shader_parameter(&"crash_where", position)
	ground_material.set_shader_parameter(&"crash_fine", position.posmod(8192.0))
	ground_material.set_shader_parameter(&"crash_axes", basis.inverse())
	ground_material.set_shader_parameter(&"crash_spans", _spans())
	ground_material.set_shader_parameter(&"crash_soil", soil)
	ground_material.set_shader_parameter(&"crash_brake", Vector4(_time_of(again_m), slide_speed, brake, front))
	ground_material.set_shader_parameter(&"crash_burn", Vector4(t, float(_scar.burn), FIRE_FROM, STOP_M))


func _play(t: float) -> void:
	if float(_scar.keep_s) > 0.0 and t > float(_scar.keep_s) + float(_scar.regrow_s) + _time_of(stop_m):
		queue_free()
		return
	var before := _s
	_s = _way_of(t)
	_ship.transform = _pose(t)
	_wreck.show(t)
	_ship.position.y -= _wreck.lifted(t)
	_wreck.tell({"soil": soil, "scraped": smoothstep(0.0, 60.0, _s), "earthy": smoothstep(again_m - 5.0, again_m + 90.0, _s),
			"sooty": smoothstep(0.0, 14.0, t - _time_of(engines_off_m)), "brushed": brushes * smoothstep(-10.0, 130.0, _s)})
	var off := t - _time_of(engines_off_m)
	var fixed := _ship.transform * Transform3D(Basis.IDENTITY, ENGINES_AT)
	_engines.transform = fixed if off <= 0.0 else fixed.interpolate_with(_loose(off), minf(off / 0.25, 1.0))
	# The power goes: the lights falter while it slides, and the engines are cold once they are off.
	_glows[0].visible = off <= 0.0
	_glows[1].visible = off <= 0.0 or (_s < stop_m - 0.01 and noise(Vector2(t * 9.0, 1.0)) > 0.5)
	_tell_ground(t)
	# Someone who arrives later sees it as it lies: nothing is thrown up again.
	var late := _t == -INF or t - _t > 1.0
	_t = t
	if late:
		_n_hits = hits.size() if _s > 0.0 else 0
		if t > _time_of(stop_m):
			_land()
		return
	_light()
	var ran := _s - before
	if ran > 0.0:
		_fly_in(ran, _belly_at(_s))
		_plough(before, ran)
		_more(before, ran)
	while _n_hits < hits.size() and _s >= float(hits[_n_hits][0]):
		_strike(float(hits[_n_hits][0]), float(hits[_n_hits][1]))
		_n_hits += 1
	if not _down and _s > -25.0:
		_down = true
		_clear_trunks()
	if _s >= stop_m - 0.01:
		_land()
	if off > 0.0:
		_burn_on(t, off)
	_after(t)


## What another kind of place adds while it goes from [param from] on, [param ran] m in a frame; and at every moment.
func _more(_from: float, _ran: float) -> void:
	pass


func _after(_time: float) -> void:
	pass


## The way down: engines in flames, a trail of black smoke that stays in the sky.
func _fly_in(ran: float, high: float) -> void:
	var speed := ran / maxf(get_process_delta_time(), 1e-4)
	if _s > again_m:
		return
	for i in _owed("trail", ran * 0.8 * smoothstep(-_start_m(), 900.0 - _start_m(), _s)):
		var at := _ship.transform * Vector3(_rng.randf_range(-2.5, 2.5), 3.5, 26.0 + _rng.randf() * ran)
		_puff(_smoke, at, Vector3(_rng.randf_range(-1.5, 1.5), 1.0, -speed * 0.10), Color(0.055, 0.052, 0.05, 0.75), _rng.randf_range(1.8, 3.0))
	for i in _owed("burning", ran * 0.5):
		var at := _ship.transform * Vector3(_rng.randf_range(-3.0, 3.0), _rng.randf_range(1.0, 5.5), 25.0)
		_puff(_fire, at, Vector3(0.0, 1.0, -speed * 0.55), Color(0.08, 0.07, 0.06, 0.8), _rng.randf_range(1.2, 2.4))
	if high < 9.0 and high > 0.3:  # its breath raises the dust under it
		for i in _owed("breath", ran * 0.5):
			var side := 1.0 if _rng.randf() < 0.5 else -1.0
			_puff(_dust, Vector3(side * _rng.randf_range(2.0, 9.0), _floor(_s) + 0.8, -_s + 20.0), Vector3(side * 7.0, 1.5, -speed * 0.1),
					_earth_color(0.35), 2.2)


func _earth_color(alpha: float) -> Color:
	var k := _rng.randf_range(0.85, 1.15)
	return Color(dust.r * k, dust.g * k, dust.b * k, alpha)


## It hits the ground at [param s], that hard (0..1).
func _strike(s: float, hard: float) -> void:
	var at := Vector3(0.0, _floor(s) + 1.0, -s)
	for i in int(260.0 * hard):
		var a := _rng.randf() * TAU
		var out := Vector3(sin(a), 0.0, -cos(a) * 1.3 - 0.5)
		var fast := pow(_rng.randf(), 2.2)  # the farther it goes, the thinner
		_puff(_dust, at + out * _rng.randf_range(3.0, 10.0), out * lerpf(2.0, 14.0, fast) * hard
				+ Vector3(0.0, 15.0 * hard * pow(_rng.randf(), 1.7) * (1.0 - 0.7 * fast), 0.0),
				_earth_color(lerpf(0.9, 0.05, fast)), lerpf(3.0, 9.0, fast))
	for i in int(420.0 * hard):
		var out := Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.6, 0.2))
		_bit(at + out * 4.0, out * _rng.randf_range(6.0, 26.0) + Vector3(0.0, _rng.randf_range(5.0, 26.0) * hard, 0.0),
				soil * _rng.randf_range(0.35, 0.8), _rng.randf_range(0.3, 1.5), _floor(s))
	for i in int(24.0 * hard):
		var out := Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.8, -0.2))
		var paint: Color = [Color(0.30, 0.31, 0.32), Color(0.10, 0.16, 0.30), Color(0.05, 0.05, 0.055)][_rng.randi() % 3]
		_fly(_plates, at + Vector3(out.x * 4.0, 2.0, 0.0), out * _rng.randf_range(10.0, 34.0) + Vector3(0.0, _rng.randf_range(8.0, 22.0), 0.0),
				paint, _rng.randf_range(0.5, 1.9), _floor(s + 50.0 * _rng.randf()), 3000.0)
	if hard > 0.8:
		_burst(_ship.transform * Vector3(0.0, 3.0, 18.0), 1.2, 0.4 * slide_speed)


## While it ploughs: earth thrown aside, torn grass, sparks of metal, and the great cloud behind it.
func _plough(from: float, ran: float) -> void:
	if _dig(_s) < 0.05 or _belly_at(_s) > 0.5:
		return
	var speed := ran / maxf(get_process_delta_time(), 1e-4)
	var share := clampf(speed / slide_speed, 0.12, 1.2)
	for i in _owed("clods", ran * 9.0 * share):
		var s := from + _rng.randf() * ran + NOSE_M * _rng.randf_range(0.2, 0.9)
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		_bit(Vector3(side * _rng.randf_range(3.5, 6.0), _under(side * 6.0, s) + 0.5, -s), Vector3(side * _rng.randf_range(3.0, 17.0),
				_rng.randf_range(3.0, 17.0) * share, -speed * _rng.randf_range(0.15, 0.6)), soil * _rng.randf_range(0.35, 0.8),
				_rng.randf_range(0.25, 1.3), _under(side * 12.0, s))
	for i in _owed("straw", ran * 14.0 * share):
		var s := from + _rng.randf() * ran + NOSE_M * _rng.randf_range(0.3, 1.0)
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		_fly(_straw, Vector3(side * _rng.randf_range(2.0, 7.5), _under(side * 6.0, s) + 0.6, -s), Vector3(side * _rng.randf_range(2.0, 12.0),
				_rng.randf_range(4.0, 20.0) * share, -speed * _rng.randf_range(0.1, 0.5)), litter * _rng.randf_range(0.6, 1.1),
				_rng.randf_range(0.6, 1.5), _under(side * 9.0, s), 9.0)
	for i in _owed("dust", ran * dust_a_m):
		var s := from + _rng.randf() * ran + _rng.randf_range(-22.0, NOSE_M * 0.8)
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		_puff(_dust, Vector3(side * _rng.randf_range(2.0, 7.0), _floor(s) + 1.2, -s), Vector3(side * _rng.randf_range(1.0, 11.0),
				16.0 * share * pow(_rng.randf(), 1.8), -speed * _rng.randf_range(0.02, 0.30)), _earth_color(0.8), _rng.randf_range(2.5, 6.5))
	for i in _owed("sparks", ran * 1.2 * share):
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		_puff(_flames, _ship.transform * Vector3(side * 4.4, -0.8, _rng.randf_range(-18.0, 14.0)), Vector3(side * 5.0, 3.0, -speed * 0.5),
				Color(0.1, 0.08, 0.06, 0.8), 0.35)


## The wreck and its engines burn, then the grass, farther and farther down the wind.
func _burn_on(t: float, off: float) -> void:
	var step := get_process_delta_time()
	var dying := 1.0 - smoothstep(150.0, 260.0, off)
	# While they still move, their fire is drawn along with them: left where it was born, it made a row of balls.
	var ran := _s - _way_of(t - step)
	for i in _owed("wreck fire", (26.0 * step + 0.35 * ran) * dying):
		_puff(_fire, _ship.transform * Vector3(_rng.randf_range(-3.6, 3.6), _rng.randf_range(0.5, 5.5), _rng.randf_range(12.0, 18.0)
				+ _rng.randf() * ran), Vector3(0.0, 3.0, -ran / maxf(step, 1e-4) * _rng.randf_range(0.45, 0.95)),
				Color(0.08, 0.07, 0.06, 0.9), _rng.randf_range(1.6, 3.4))
	for i in _owed("wreck smoke", 11.0 * step * dying):
		_puff(_smoke, _ship.transform * Vector3(_rng.randf_range(-3.0, 3.0), 6.0, _rng.randf_range(10.0, 18.0)), Vector3(0.0, 8.0, 0.0),
				Color(0.05, 0.05, 0.05, 0.9), 3.6)
	var rolls := roll_speed * maxf(1.0 - off / roll_s, 0.0)
	for i in _owed("engine fire", (18.0 + 0.35 * rolls) * step * dying):
		_puff(_fire, _engines.position + Vector3(_rng.randf_range(-3.0, 3.0), _rng.randf_range(-1.0, 3.0), _rng.randf_range(-3.0, 3.0)),
				Vector3(0.0, 3.0, -rolls * _rng.randf_range(0.45, 0.95)), Color(0.08, 0.07, 0.06, 0.9), _rng.randf_range(1.2, 2.6))
	for i in _owed("engine smoke", 10.0 * step * dying):
		_puff(_smoke, _engines.position + Vector3(0.0, 3.0, 0.0), Vector3(0.0, 7.0, 0.0), Color(0.06, 0.06, 0.06, 0.65), 2.6)
	# The front of the grass fire: places tried at random, those where it has just come burn.
	if off > 130.0 or _s < FIRE_FROM or float(_scar.burn) <= 0.0:
		return
	for i in 90:
		var s := _rng.randf_range(FIRE_FROM, minf(_s, STOP_M))
		var a := _rng.randf() * TAU
		if _rng.randf() < 0.6:  # most of it runs with the wind
			a = _wind_turn * TAU + _rng.randf_range(-0.9, 0.9)
		# About where it has come by now, that way.
		var down := cos(a - _wind_turn * TAU) * 0.5 + 0.5
		var far := 6.0 + maxf(t - _time_of(s) - 2.0, 0.0) * lerpf(0.22, 1.9, down * down)
		var way := Vector2(sin(a), cos(a)) * minf(far * _rng.randf_range(0.6, 1.45), FIRE_M * 1.5)
		var at := Vector2(way.x, s + way.y)
		if absf(at.x) < 11.0 and at.y < TRENCH_END:
			continue  # bare earth
		var from_s := clampf(at.y, FIRE_FROM, STOP_M)
		var age := fire_age(at, Vector2(at.x, at.y - from_s), t - _time_of(from_s), float(_scar.burn))
		if age < 0.0 or age > 2.2:
			continue
		var foot := Vector3(at.x, _under(clampf(at.x, -18.0, 18.0), at.y) + 0.3, -at.y)
		for k in 3:  # a tuft burns with several tongues, never one candle
			_puff(_flames, foot + Vector3(_rng.randf_range(-1.1, 1.1), 0.0, _rng.randf_range(-1.1, 1.1)),
					Vector3(_rng.randf_range(-0.6, 0.6), _rng.randf_range(0.6, 2.4), _rng.randf_range(-0.6, 0.6)),
					Color(0.12, 0.10, 0.08, 0.8), _rng.randf_range(0.25, 0.95) * (1.0 - 0.25 * k))
		if _rng.randf() < 0.07:
			_puff(_haze, foot + Vector3(0.0, 1.0, 0.0), Vector3(0.0, 2.5, 0.0), Color(0.42, 0.40, 0.37, 0.6), _rng.randf_range(1.2, 2.6))


## A ball of fire that rolls up into its own smoke; the base's flings its smoke about in single puffs, seen for what they are here.
func _burst(at: Vector3, size: float, speed: float) -> void:
	_heat = maxf(_heat, 10.0 * size)
	for i in int(46.0 * size):
		var way := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(0.0, 1.0), _rng.randf_range(-1.0, 1.0))
		_puff(_fire if i % 2 == 0 else _smoke, at + way * 3.0 * size, way * 6.0 * size
				+ Vector3(0.0, _rng.randf_range(2.0, 9.0), -speed * _rng.randf_range(0.0, 0.3)), Color(0.07, 0.065, 0.06, 0.9),
				_rng.randf_range(2.0, 4.5) * size)


func _land() -> void:
	super()
	if _engines_solid.collision_layer == 0:
		_engines_solid.set_collision_layer_value(GlobalsDefs.LAYER_WORLD, true)
