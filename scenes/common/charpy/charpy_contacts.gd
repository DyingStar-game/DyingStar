class_name CharpyContacts
extends RefCounted
## Charpy, layer 1: the contacts of every watched body, read in one call per physics tick. The GDScript
## reference of CharpyContactsNative (C#, 5 to 6 times faster on the crash-test bench), which
## CharpyContacts.make() picks when the assembly is built; both give the same rows
## (test/unit/test_charpy_contacts.gd).
##
## A body is read only on a tick whose velocity jumped by gate_dv m/s (gravity taken out) or more: the
## jump and the contacts come from the same physics step, so no blow is missed and a body resting,
## rolling or jittering costs one subtraction. A contact closes at (v_other - v_self) . n (Godot's normal
## points from the other body towards this one). Per body and collider: the highest closing speed, the
## contact where it is, the sum of the normal impulses (clamped at 0) and the number of points.

## Numbers per row of gather(): body index, contact index (of the highest closing), closing speed (m/s),
## normal impulse (N.s), points.
const ROW := 5
const NATIVE_PATH := "res://scenes/common/charpy/CharpyContactsNative.cs"

static var _native_tried := false
static var _native_script: Script = null

var _bodies: Array[RID] = []
var _last_v: PackedVector3Array = PackedVector3Array()
var _prev_v: PackedVector3Array = PackedVector3Array()
var _seen: PackedByteArray = PackedByteArray()


## The C# twin when its assembly is built and current, else this GDScript. Both answer watch, unwatch,
## gather and previous_velocity alike.
static func make() -> RefCounted:
	if not _native_tried:
		_native_tried = true
		_native_script = NativeScript.load_usable(NATIVE_PATH, ["Watch", "Unwatch", "Gather",
				"PreviousVelocity"])
	if _native_script != null:
		return NativeAdapter.new(_native_script.new())
	return CharpyContacts.new()


## Watch the body [param body] (a RigidBody3D's RID, contact reporting on). Returns its index in the rows:
## a slot left by unwatch, else a new one.
func watch(body: RID) -> int:
	var index := _bodies.find(RID())
	if index < 0:
		index = _bodies.size()
		_bodies.append(body)
		_last_v.append(Vector3.ZERO)
		_prev_v.append(Vector3.ZERO)
		_seen.append(0)
	_bodies[index] = body
	_seen[index] = 0
	return index


## Stop watching the body of index [param index]; its slot goes to the next watch.
func unwatch(index: int) -> void:
	if index >= 0 and index < _bodies.size():
		_bodies[index] = RID()


## One physics tick over every watched body: ROW numbers per collider closing faster than [param v0] m/s,
## for the bodies whose velocity jumped by [param gate_dv] m/s or more (0 = all of them).
func gather(delta: float, gate_dv: float, v0: float) -> PackedFloat64Array:
	var rows := PackedFloat64Array()
	for b in _bodies.size():
		if not _bodies[b].is_valid():
			continue
		var state := PhysicsServer3D.body_get_direct_state(_bodies[b])
		if state == null:
			continue
		var v := state.linear_velocity
		var dv := v - _last_v[b] - state.total_gravity * delta if _seen[b] == 1 else Vector3.ZERO
		_prev_v[b] = _last_v[b] if _seen[b] == 1 else v
		_last_v[b] = v
		_seen[b] = 1
		if gate_dv > 0.0 and dv.length() < gate_dv:
			continue
		var groups: Dictionary = {}  # collider instance id -> [closing, contact index, jn, points]
		for i in state.get_contact_count():
			var id := state.get_contact_collider_id(i)
			var n := state.get_contact_local_normal(i)
			var closing := (state.get_contact_collider_velocity_at_position(i)
					- state.get_contact_local_velocity_at_position(i)).dot(n)
			var jn := state.get_contact_impulse(i).dot(n)
			var g: Array = groups.get(id, [])
			if g.is_empty():
				g = [closing, i, 0.0, 0]
				groups[id] = g
			g[2] += maxf(jn, 0.0)
			g[3] += 1
			if closing > g[0]:
				g[0] = closing
				g[1] = i
		for id: int in groups:
			var g: Array = groups[id]
			if g[0] <= v0:
				continue
			rows.append_array([b, g[1], g[0], g[2], g[3]])
	return rows


## The velocity body [param index] had the tick before the last gather (m/s): its velocity before the
## step whose contacts that gather read.
func previous_velocity(index: int) -> Vector3:
	return _prev_v[index]


## The C# twin behind the same three methods (one call each per tick: nothing to measure).
class NativeAdapter:
	extends RefCounted
	var _native: RefCounted

	func _init(native: RefCounted) -> void:
		_native = native

	func watch(body: RID) -> int:
		return int(_native.call("Watch", body))

	func unwatch(index: int) -> void:
		_native.call("Unwatch", index)

	func gather(delta: float, gate_dv: float, v0: float) -> PackedFloat64Array:
		return PackedFloat64Array(_native.call("Gather", delta, gate_dv, v0))

	func previous_velocity(index: int) -> Vector3:
		return _native.call("PreviousVelocity", index)
