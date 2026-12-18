class_name CharpyCrush
extends RefCounted
## Charpy, layer 1b (slow crush): what a blow does not see. A lift coming down on a truck, a door closing on
## it, a press: the body is not hit, it is SQUEEZED -- caught between something that moves (the driver: an
## AnimatableBody3D, a kinematic body, or a dynamic one like the lift's platform, hung from a spring under
## its cart) and something on its other side (the holder), while the gap between the two closes. A rigid
## body stops a weaker driver dead, so a gap that keeps closing IS a push the body could not hold. (The
## contact forces are no measure: Jolt pushes interpenetrating bodies apart by moving them, and reports a
## fraction of the push.) A driver HUNG from a joint (the lift's platform, on a spring under its cart) is
## stopped by the body it lands on while its anchor goes on, the joint stretching: then the gap is measured
## from the ANCHOR, what really pushes. No speed is lost, so CharpyWatch's impacts read nothing; the energy the metal
## takes is the work of the force that crushes it: its crush force (charpy_stiffness, N) times how far the
## gap closed (m) -- plastic deformation, F x d.
##
## scan() looks at one watched body's contacts every tick; while it is squeezed the work adds up, and due()
## hands it over every WINDOW_S, as an impact of the CharpyWatch format, so the body dents (and loses its
## wheels, its parts...) the way a blow would do it.

## How fast (m/s) the gap must close for the body to be squeezed (slower: the suspension, the tyres).
const MIN_PRESS_MS := 0.02
## Faster than this (m/s) it is a blow, which CharpyWatch measures as one: not counted twice.
const MAX_PRESS_MS := CharpyWatch.V0_MS
## A squeeze worth less than this (J) is a load set down, not a crush: dropped.
const MIN_ENERGY_J := 1000.0
## A contact on the other side of the body: its normal against the driver's at most this (cosine).
const OPPOSED_DOT := -0.3
## How often (s) the work done is handed over while the squeeze lasts.
const WINDOW_S := 0.25

var _open: Dictionary = {}  # pair key -> the squeeze being gathered
var _offset: Dictionary = {}  # pair key -> [driver - holder, physics frame, press (m/s)] at the last look
var _anchors: Dictionary = {}  # driver instance id -> WeakRef to its anchor (null: none), found once


## Whether [param other] can drive a squeeze: it moves (an AnimatableBody3D, a rigid body), unlike a static
## body, which can only hold.
static func drives(other: Object) -> bool:
	return other is AnimatableBody3D or other is RigidBody3D


## Look at [param body]'s contacts this tick ([param delta] s, the watch's [param clock]): for each driver
## closing the gap to what holds the body on its other side, add the work of [param crush_force_n].
func scan(body: RigidBody3D, state: PhysicsDirectBodyState3D, crush_force_n: float, delta: float,
		clock: float) -> void:
	var count := state.get_contact_count()
	if count < 2:
		return  # squeezed takes two contacts at least
	var counted := {}  # pairs whose work this tick is in: a driver touches at several points
	for i in count:
		var driver := state.get_contact_collider_object(i)
		if not drives(driver) or body.is_ancestor_of(driver as Node):
			continue  # what rides the body (its load, its parts) moves with it: it squeezes nothing
		var normal := state.get_contact_local_normal(i)  # from the driver towards the body
		var holder := _holder(state, driver, normal)
		if holder == null:
			continue  # nothing behind: the driver only carries the body along
		var key := "%d:%d" % [body.get_instance_id(), driver.get_instance_id()]
		var anchor := _anchor_of(driver as Node3D)
		var press := _press(key, holder, anchor if anchor != null else driver as Node3D, normal, delta)
		# Faster, a free driver is a blow (measured as one); an anchor keeps pushing through what stops its body.
		if press < MIN_PRESS_MS or (anchor == null and press > MAX_PRESS_MS):
			continue
		var squeeze: Dictionary = _open.get(key, {})
		if squeeze.is_empty():
			squeeze = {"body": body, "other": driver, "energy_j": 0.0, "t": clock, "until": clock + WINDOW_S,
					"points": PackedVector3Array(), "press_ms": 0.0}
			_open[key] = squeeze
		if not counted.has(key):
			counted[key] = true
			squeeze.energy_j = float(squeeze.energy_j) + crush_force_n * press * delta
		squeeze.press_ms = maxf(float(squeeze.press_ms), press)
		squeeze.point = state.get_contact_local_position(i)  # global, despite the name
		squeeze.normal = normal
		squeeze.shape = state.get_contact_local_shape(i)
		var points: PackedVector3Array = squeeze.points
		points.append(squeeze.point)
		squeeze.points = points


## The squeezes whose window is over at [param clock], each {body, other, energy_j (J), t, press_ms (m/s),
## point, normal (global, from the driver towards the body), shape (the body's shape index), points}.
## One under MIN_ENERGY_J is dropped.
func due(clock: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for key: String in _open.keys():
		var squeeze: Dictionary = _open[key]
		if clock < float(squeeze.until):
			continue
		_open.erase(key)
		if is_instance_valid(squeeze.body) and is_instance_valid(squeeze.other) \
				and float(squeeze.energy_j) >= MIN_ENERGY_J:
			out.append(squeeze)
	return out


## Forget [param body] (it is no longer watched).
func forget(body: Object) -> void:
	forget_id(body.get_instance_id())


## As forget, by the body's instance id: what is left of a body already freed.
func forget_id(id: int) -> void:
	var prefix := "%d:" % id
	_anchors.clear()  # cheap to find again
	for dict: Dictionary in [_open, _offset]:
		for key: String in dict.keys():
			if key.begins_with(prefix):
				dict.erase(key)


## How fast (m/s) [param driver] comes on towards [param holder], what holds the body on its far side,
## along [param normal]: how fast the gap the body is caught in closes. Not towards the body itself: the
## physics lets a driver it cannot stop push it into the ground, at nearly the driver's own speed. Measured
## as the change of where the driver is FROM the holder since the last physics frame -- relative, so the
## planet both ride on, moving at astronomic speed, cancels out. 0 at the first look.
func _press(key: String, holder: Node3D, driver: Node3D, normal: Vector3, delta: float) -> float:
	var frame := Engine.get_physics_frames()
	var last: Array = _offset.get(key, [])
	if not last.is_empty() and int(last[1]) == frame:
		return float(last[2])  # another contact of the same pair this frame: already measured
	var offset := driver.global_position - holder.global_position
	var press := 0.0
	if not last.is_empty() and frame - int(last[1]) <= 2 and delta > 0.0:
		press = (offset - (last[0] as Vector3)).dot(normal) / (delta * float(frame - int(last[1])))
	_offset[key] = [offset, frame, press]
	return press


## What [param driver] hangs from, when it is a rigid body joined to something that moves on its own (a
## Joint3D beside it whose other end is not a dynamic body): the lift's cart, for its platform. Null when
## it hangs from nothing. Found once per driver.
func _anchor_of(driver: Node3D) -> Node3D:
	var id := driver.get_instance_id()
	if _anchors.has(id):
		var known: Variant = _anchors[id]
		return (known as WeakRef).get_ref() as Node3D if known != null else null
	var anchor: Node3D = null
	var parent := driver.get_parent()
	if driver is RigidBody3D and not (driver as RigidBody3D).freeze and parent != null:
		for joint in parent.get_children():
			if not (joint is Joint3D):
				continue
			var a := (joint as Joint3D).get_node_or_null((joint as Joint3D).node_a)
			var b := (joint as Joint3D).get_node_or_null((joint as Joint3D).node_b)
			var other: Node = b if a == driver else (a if b == driver else null)
			if other is Node3D and not (other is RigidBody3D and not (other as RigidBody3D).freeze):
				anchor = other as Node3D
				break
	_anchors[id] = weakref(anchor) if anchor != null else null
	return anchor


## What holds the body on the far side from [param driver] ([param normal]): another body it touches there,
## or null.
static func _holder(state: PhysicsDirectBodyState3D, driver: Object, normal: Vector3) -> Node3D:
	for j in state.get_contact_count():
		var other := state.get_contact_collider_object(j)
		if other != driver and other is Node3D and state.get_contact_local_normal(j).dot(normal) < OPPOSED_DOT:
			return other as Node3D
	return null
