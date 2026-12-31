class_name CharpyCrash
extends RefCounted
## Charpy, the frame, where the physics runs: one body's crash, from the first contact to the metal bent. The solver
## (CharpyFrameNative, C#) works it out on a worker thread; this looks at what is hit, starts it, and once the new shape is
## there carries the body through the blow.
##
## The obstacle is SEEN: rays along the way of the blow give its depth in front of every part of the body, so a wall, a pole,
## the corner of a building or a slope each leave their own print, with no rule for any of them.
##
## A rigid body stops dead on what it hits; a crumpling one goes on by as much as it crumples, turning if it was hit off its
## middle. carry() gives the body that motion, tick by tick, from the one the solver found.

const NATIVE_PATH := "res://scenes/common/charpy/CharpyFrameNative.cs"
const NATIVE_METHODS: Array[String] = ["HasModel", "Model", "Start", "IsDone", "Shape", "Motion", "Velocity", "Spin", "Numbers"]
## Distance (m) between two points of the lattice.
const CELL_M := 0.31
## Energy (J) under which a blow bends no frame: 10 km/h for a 1.4 t truck.
const LEAST_J := 5000.0
## How far (m) back from the body's face the rays start, and how far past it they look: more than any blow crushes.
const LOOK_BACK_M := 1.5
const LOOK_AHEAD_M := 1.8
## Distance (m) between two rays, and the most of them for one blow (farther apart on a big face).
const RAY_STEP_M := 0.155
const MAX_RAYS := 220
## A ray that met nothing.
const NOTHING_M := 1.0e9

static var _native_tried := false
static var _native_script: Script = null
static var _ray := ReusableRay.new()  # what stands in front of the body

var _body: RigidBody3D
var _frame: CharpyFrame = null  # the shape before the blow
var _solver: RefCounted = null
var _basis: Basis  # the body's when it struck
var _velocity: Vector3  # its own then, and the obstacle's (global)
var _spin: Vector3
var _drift: Vector3
# The way through the blow (global): how far and how much it turns, the velocities at the end, over how long.
var _seconds: float = 0.0
var _elapsed: float = 0.0
var _way: Vector3
var _turn: Vector3
var _velocity_after: Vector3
var _spin_after: Vector3


## Whether crashes can be worked out here (the C# assembly is built and current): without it a blow leaves a dent.
static func available() -> bool:
	if not _native_tried:
		_native_tried = true
		_native_script = NativeScript.load_usable(NATIVE_PATH, NATIVE_METHODS)
	return _native_script != null


func _init(body: RigidBody3D) -> void:
	_body = body


## One surface of a body as the solver takes it: [param arrays] (Mesh.surface_get_arrays) moved [param to_body], and what
## [param material] is worth.
static func sheet(arrays: Array, material: Material, to_body: Transform3D) -> Array:
	var indices: Variant = arrays[Mesh.ARRAY_INDEX]
	return [to_body * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array), indices if indices != null else PackedInt32Array(),
			CharpyMaterial.of(material).beside_steel()]


## Have the lattice of model [param key] made off the main thread, from its metal's [param sheets] (sheet, the body's frame), for a
## body of [param mass] kg resisting with [param crush_force] N, were it all of steel. Once per model.
static func learn(key: String, sheets: Array[Array], shape: CharpyFrame, mass: float, crush_force: float) -> void:
	if available():
		var solver: RefCounted = _native_script.new()
		if not solver.call("HasModel", key):
			solver.call("Model", key, sheets, shape.origin, shape.cell, shape.size, mass, crush_force)


## The body, of model [param key] and bent as [param frame], has just struck something: [param velocity] and [param spin] were its
## own before (global), [param drift] the velocity of what it hit, [param normal] points from that to the body and [param points] are
## where they touch (global). [param mass] (kg) and [param yields] (Pa) are the obstacle's, INF for what neither moves nor gives.
## [param ignored]: what the rays go through (the load, the people aboard).
func begin(key: String, frame: CharpyFrame, velocity: Vector3, spin: Vector3, drift: Vector3, normal: Vector3,
		points: PackedVector3Array, mass: float, yields: float, ignored: Array[RID]) -> void:
	_frame = frame
	_basis = _body.global_basis.orthonormalized()
	_velocity = velocity
	_spin = spin
	_drift = drift
	var into := _basis.inverse()
	var way := -(into * normal).normalized()
	var across := way.cross(Vector3.UP if absf(way.y) < 0.8 else Vector3.RIGHT).normalized()
	var seen := _look(Basis(way, across, way.cross(across)), points, ignored)
	_solver = _native_script.new()
	_solver.call("Start", key, frame.moved, into * (velocity - drift), into * spin, _body.center_of_mass,
			Basis(way, across, way.cross(across)), seen.map, seen.count, seen.corner, seen.step, mass, yields)


## Whether a blow is being worked out, or the body carried through one.
func is_running() -> bool:
	return _solver != null or _elapsed < _seconds


## The body's shape once the blow is worked out (once; null until then, or when it could not be).
func take() -> CharpyFrame:
	if _solver == null or not _solver.call("IsDone"):
		return null
	var solver := _solver
	_solver = null
	var shape: PackedInt32Array = solver.call("Shape")
	if shape.is_empty():
		return null
	var motion: Transform3D = solver.call("Motion")
	var numbers: PackedFloat64Array = solver.call("Numbers")
	_seconds = numbers[0]
	_elapsed = 0.0
	var centre := _body.center_of_mass
	_way = _basis * (motion * centre - centre) + _drift * _seconds
	var turn := motion.basis.orthonormalized().get_rotation_quaternion()
	_turn = _basis * (turn.get_axis() * turn.get_angle()) if turn.get_angle() > 1e-5 else Vector3.ZERO
	_velocity_after = _basis * (solver.call("Velocity") as Vector3) + _drift
	_spin_after = _basis * (solver.call("Spin") as Vector3)
	if OS.is_debug_build():
		print("[Charpy] %s crushed %.2f m: %.0f kJ taken in %.0f ms, worked out in %.1f ms; it goes on %.2f m, leaves at %.1f km/h" % [
				_body.name, numbers[2], numbers[1] / 1000.0, _seconds * 1000.0, numbers[3], _way.length(),
				_velocity_after.length() * 3.6])
	return _frame.bent(shape)


## Physics tick: the body goes on through its blow, [param delta] (s) further. Returns whether it still does.
func carry(delta: float) -> bool:
	if _elapsed >= _seconds:
		return false
	var from := _elapsed / _seconds
	_elapsed += delta
	if _elapsed >= _seconds:
		_body.linear_velocity = _velocity_after
		_body.angular_velocity = _spin_after
		return false
	var to := _elapsed / _seconds
	_body.linear_velocity = (_along(_velocity, _way, _velocity_after, to) - _along(_velocity, _way, _velocity_after, from)) / delta
	_body.angular_velocity = (_along(_spin, _turn, _spin_after, to) - _along(_spin, _turn, _spin_after, from)) / delta
	return true


## Whether the way through the blow is known (velocity_after): the solver has answered.
func is_known() -> bool:
	return _solver == null and _seconds > 0.0


## The velocity (global, m/s) the body has once through its blow: what the energy it lost is counted from.
func velocity_after() -> Vector3:
	return _velocity_after


## How far along at share [param s] (0..1) of the blow, leaving at [param before] and arriving [param way] further at [param after].
func _along(before: Vector3, way: Vector3, after: Vector3, s: float) -> Vector3:
	return before * (_seconds * (s * s * s - 2.0 * s * s + s)) + way * (s * s * (3.0 - 2.0 * s)) \
			+ after * (_seconds * (s * s * s - s * s))


## The obstacle's depths (m along [param axes].x from the body's origin) seen in front of the body: {map, count, corner, step}.
func _look(axes: Basis, points: PackedVector3Array, ignored: Array[RID]) -> Dictionary:
	var box := _frame.box()
	var low := Vector3.INF
	var high := -Vector3.INF
	for i in 8:
		var corner := box.get_endpoint(i)
		var p := Vector3(corner.dot(axes.x), corner.dot(axes.y), corner.dot(axes.z))
		low = low.min(p)
		high = high.max(p)
	var step := maxf(RAY_STEP_M, sqrt((high.y - low.y) * (high.z - low.z) / MAX_RAYS))
	var count := Vector2i(ceili((high.y - low.y) / step) + 1, ceili((high.z - low.z) / step) + 1)
	var corner := Vector2((low.y + high.y - (count.x - 1) * step) * 0.5, (low.z + high.z - (count.y - 1) * step) * 0.5)
	var map := PackedFloat32Array()
	map.resize(count.x * count.y)
	map.fill(NOTHING_M)
	var space := _body.get_world_3d().direct_space_state
	var place := _body.global_transform
	var start := high.x - LOOK_BACK_M
	for j in count.y:
		for i in count.x:
			var side := axes.y * (corner.x + i * step) + axes.z * (corner.y + j * step)
			var from := place * (side + axes.x * start)
			if _ray.cast(space, from, place * (side + axes.x * (high.x + LOOK_AHEAD_M)), _body.collision_mask, ignored):
				map[i + count.x * j] = start + from.distance_to(_ray.hit.position)
	var back := place.affine_inverse()
	for point in points:  # what is too thin for the rays is at least where it touches
		var p := back * point
		var i := clampi(roundi((p.dot(axes.y) - corner.x) / step), 0, count.x - 1)
		var j := clampi(roundi((p.dot(axes.z) - corner.y) / step), 0, count.y - 1)
		map[i + count.x * j] = minf(map[i + count.x * j], p.dot(axes.x))
	return {"map": map, "count": count, "corner": corner, "step": step}
