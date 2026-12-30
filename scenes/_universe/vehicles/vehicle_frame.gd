class_name VehicleFrame
extends RefCounted
## Charpy, the frame, on a vehicle: a blow strong enough crushes the body (CharpyCrash, where the physics runs), the shape
## goes into the "damage" key (VehicleDamage.bend), and on both sides everything the body is made of follows it: its collision,
## its wheels, its seats, its lamps, its cameras. Its metal is drawn by CharpyDents.
##
## The collision stays convex pieces, as a moving body needs: a piece the blow made hollow (a cab wrapped round a pole) is cut
## in two, and again, until each half follows the metal (split).

## On whatever follows the frame: where it was as built (Transform3D), or the points of a hull (PackedVector3Array).
const REST_META := &"charpy_rest"
## On a door's collision: its hull as built.
const HULL_META := &"charpy_hull"
## On a collision piece cut out of another: gone when the body is straight again.
const PIECE_META := &"charpy_piece"
## A collision piece is cut where the metal goes this far (m) from its hull, at most MAX_CUTS times over, never under LEAST_M.
const HOLLOW_M := 0.07
const MAX_CUTS := 4
const LEAST_M := 0.25
## A mount turned by more than this (deg) turns no further: a wheel leans, it does not lie down.
const MAX_LEAN_DEG := 22.0

var _vehicle: Vehicle
var _crash: CharpyCrash = null
var _struck: Dictionary = {}  # instance id of what we hit (0 = nobody) -> whether the frame took the blow
var _before: CharpyFrame = null  # the shape before the last blow: where it hit is read on it
var _zones: PackedStringArray = []  # the zone of each shape index when it struck: the shapes are made anew since
var _moving: Array[Array] = []  # what is on its way: [node, from, to] (a wheel: its mount)
var _gone: float = 0.0  # since when (s)
var _shown: CharpyFrame = null  # the shape the parts follow now
var _spin_now: Vector3 = Vector3.ZERO
var _spin_before: Vector3 = Vector3.ZERO  # one physics step earlier: a blow is seen once it has turned the body


func _init(vehicle: Vehicle) -> void:
	_vehicle = vehicle


# ------------------------------------------------------------------------------
# The blow (where the physics runs)
# ------------------------------------------------------------------------------

## The lattices of the models met so far, not bent: model key -> CharpyFrame.
static var _blank: Dictionary = {}


## The lattice of the vehicle's model, made ready for its first blow (once per model, off the main thread).
func learn() -> void:
	if not CharpyCrash.available() or _blank.has(_key()):
		return
	var metal: Array[Array] = []
	var points := PackedVector3Array()
	for mi in _vehicle.dent_targets():
		for i in mi.mesh.get_surface_count():
			var material := mi.get_active_material(i)
			if not CharpyDents.is_pane(material):
				metal.append(CharpyCrash.sheet(mi.mesh.surface_get_arrays(i), material, LocalFrame.of(mi, _vehicle)))
				points.append_array(metal[-1][0])
	if metal.is_empty():
		return
	var shape := CharpyFrame.over(Vehicle.points_box(points), CharpyCrash.CELL_M)
	_blank[_key()] = shape
	CharpyCrash.learn(_key(), metal, shape, _vehicle.mass, _vehicle.damage_crush_force_n)


func _key() -> String:
	return "%s|%d|%d" % [_vehicle.scene_file_path, roundi(_vehicle.mass), roundi(_vehicle.damage_crush_force_n)]


## Every physics step: the body's spin, so that a blow finds the one from before it.
func note_spin(spin: Vector3) -> void:
	_spin_before = _spin_now
	_spin_now = spin


## The first tick of [param blow] (CharpyWatch): worked out from here when it is strong enough and nothing else is.
func struck(blow: Dictionary) -> void:
	var other: Object = blow.other
	var id := other.get_instance_id() if other != null else 0
	_struck[id] = false
	if is_crashing() or not _blank.has(_key()) or other is CharacterBody3D:
		return
	var normal: Vector3 = blow.normal
	var velocity: Vector3 = blow.velocity
	var drift: Vector3 = blow.drift
	var mass := (other as RigidBody3D).mass if other is RigidBody3D and not (other as RigidBody3D).freeze else INF
	var closing := maxf((drift - velocity).dot(normal), 0.0)
	if 0.5 * closing * closing / (1.0 / _vehicle.mass + 1.0 / mass) < CharpyCrash.LEAST_J:
		return
	_before = _vehicle.damage.frame()
	_zones.clear()
	for i in _vehicle.shape_count():
		_zones.append(_vehicle.charpy_zone(i))
	_crash = CharpyCrash.new(_vehicle)
	_crash.begin(_key(), _before if _before != null else _blank[_key()], velocity, _spin_before, drift, normal, blow.points,
			mass, _yields(other, blow.point), _own_bodies())
	_struck[id] = true


## Physics tick: the shape taken as soon as it is worked out, then the body carried on through the blow.
func tick(delta: float) -> void:
	if _crash == null or not _crash.is_running():
		return
	var shape := _crash.take()
	if shape != null:
		_vehicle.damage.bend(shape)
		_strain_doors(shape)
		show()
		_vehicle.sleeping = false
	_crash.carry(delta)


## The doors and hatches worn by how far [param shape] pulls each out of its own: jammed, or off their hinges.
func _strain_doors(shape: CharpyFrame) -> void:
	for col in _vehicle.door_collisions():
		var hull := col.get_meta(HULL_META, col.shape) as ConvexPolygonShape3D  # as new
		var points: PackedVector3Array = (col.get_meta(REST_META) as Transform3D) * hull.points
		var middle := Vector3.ZERO
		for p in points:
			middle += shape.at(p) / points.size()
		var bent := 0.0
		for p in points:
			bent = maxf(bent, shape.at(p).distance_to(middle))
		var id := str(col.get_meta(Vehicle.CHARPY_ZONE_META))
		var lost := _vehicle.failures.door_strain(bent) - (1.0 - _vehicle.damage.health(id))
		if bent > HOLLOW_M and lost > 0.0:
			_vehicle.damage.wear(id, lost * _vehicle.damage.zone_energy_j)
			print("[Charpy] %s %s: %.2f m out of shape, %d %% left" % [_vehicle.name, id, bent, roundi(_vehicle.damage.health(id) * 100.0)])


## Whether the body is still going through a blow.
func is_crashing() -> bool:
	return _crash != null and _crash.is_running()


## The velocity (m/s, global) the body has, or leaves the blow it is going through with.
func velocity() -> Vector3:
	return _crash.velocity_after() if is_crashing() and _crash.is_known() else _vehicle.linear_velocity


## Whether the frame took the blow of [param other] that CharpyWatch now reports (asked once per blow).
func took(other: Object) -> bool:
	var id := other.get_instance_id() if other != null else 0
	var framed: bool = _struck.get(id, false)
	_struck.erase(id)
	return framed


## The zone that took the last blow, on its shape [param index] then, or the nearest to [param local] when that is unknown.
func zone_before(index: int, local: Vector3) -> String:
	return _zones[index] if index >= 0 and index < _zones.size() else _vehicle.charpy_zone(-1, local)


## Where the metal hit at [param local] (the vehicle's frame) was on the body as new.
func rest_of(local: Vector3) -> Vector3:
	return _before.rest_of(local) if _before != null else local


## The pressure (Pa) under which [param other] gives way at [param point] (global): its own crush force over the face it shows when it
## tells one, else what it is made of there: a hollow shell for what moves (a barrel), a full block for what does not (rock, a wall).
func _yields(other: Object, point: Vector3) -> float:
	var taker := CharpyWatch.receiver(other)
	if taker == null or not taker.has_method(&"charpy_stiffness"):
		if not other is Node3D:
			return INF
		var made := CharpyMaterial.of_family(SurfaceProbe.family_at(other as Node3D, point))
		if not other is RigidBody3D:
			return made.crush_pa()
		var box := Globals.collision_aabb(other as Node3D, Transform3D.IDENTITY).size
		return made.hollow_pa((other as RigidBody3D).mass, box.x * box.y * box.z)
	var face: AABB = (_blank[_key()] as CharpyFrame).box()
	return float(taker.call(&"charpy_stiffness")) / (face.size.x * face.size.y)


## What the rays looking ahead go through: the vehicle, its load, its parts, the people aboard.
func _own_bodies() -> Array[RID]:
	var own: Array[RID] = [_vehicle.get_rid()]
	for body in _vehicle.get_collision_exceptions():
		own.append(body.get_rid())
	for n in _vehicle.find_children("*", "CollisionObject3D", true, false):
		own.append((n as CollisionObject3D).get_rid())
	return own


# ------------------------------------------------------------------------------
# What follows (both sides)
# ------------------------------------------------------------------------------

## Everything the body carries sent where its shape has it now: the collision at once (what was hit is already there), the
## rest over the time the blow takes (settle), or at once when we only learn of a blow long past. Nothing to do while the
## shape is the same.
func show(live: bool = true) -> void:
	var shape := _vehicle.damage.frame()
	if shape == _shown:
		return
	_shown = shape
	_bend_collision(shape)
	_bend_doors(shape)
	_moving.clear()
	for part in _followers():
		if not part.has_meta(REST_META):
			part.set_meta(REST_META, part.transform)
		var goal: Transform3D = part.get_meta(REST_META)
		if shape != null:
			var frame := LocalFrame.of(part.get_parent(), _vehicle)
			goal = frame.affine_inverse() * _leaning(frame * goal, shape.carried(frame * goal))
		if not goal.is_equal_approx(part.transform):
			_moving.append([part, part.transform, goal])
	for wheel in _vehicle.hung_wheels():
		var mount := _vehicle.wheel_mount(wheel)
		if not wheel.has_meta(REST_META):
			wheel.set_meta(REST_META, mount)
		var goal := _mount(wheel.get_meta(REST_META), wheel.wheel_rest_length, shape)
		if not goal.is_equal_approx(mount):
			_moving.append([wheel, mount, goal])
	_gone = 0.0
	settle(0.0 if live and shape != null else INF)


## The parts on their way to their new place, [param delta] (s) further.
func settle(delta: float) -> void:
	if _moving.is_empty():
		return
	_gone += delta
	var share := clampf(_gone / CharpyDents.CRUSH_S, 0.0, 1.0)
	for move: Array in _moving:
		if not is_instance_valid(move[0]):
			continue
		var pose := (move[1] as Transform3D).interpolate_with(move[2], share)
		if move[0] is VehicleWheel3D:
			_vehicle.set_wheel_mount(move[0], pose)
		else:
			(move[0] as Node3D).transform = pose
	if share >= 1.0:
		_moving.clear()


## What is fixed to the body besides its metal: seats, handles, lamps, cameras, bays, plates, the steering wheel.
func _followers() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for child in _vehicle.get_children():
		if child is Area3D or child is Light3D or child is Marker3D or child is Label3D or child is RearCamera:
			out.append(child as Node3D)
		elif child.get_class() == "Node3D":  # a plain group (the lamps')
			for lamp in child.find_children("*", "Light3D", true, false):
				out.append(lamp as Node3D)
	out.append_array(_vehicle.steering_parts())
	return out


## Where a wheel's mount of rest pose [param rest] is on [param shape]: its hub goes with the metal around it, and leans with it.
func _mount(rest: Transform3D, hang: float, shape: CharpyFrame) -> Transform3D:
	if shape == null:
		return rest
	var hub := Transform3D(rest.basis, rest * (Vector3.DOWN * hang))
	var now := _leaning(hub, shape.carried(hub, 0.25))
	now.origin = now * (Vector3.UP * hang)
	return now


## [param now], turned from [param rest] by MAX_LEAN_DEG at most.
static func _leaning(rest: Transform3D, now: Transform3D) -> Transform3D:
	var from := rest.basis.orthonormalized().get_rotation_quaternion()
	var to := now.basis.orthonormalized().get_rotation_quaternion()
	var angle := from.angle_to(to)
	var most := deg_to_rad(MAX_LEAN_DEG)
	if angle > most:
		to = from.slerp(to, most / angle)
	return Transform3D(Basis(to) * Basis.from_scale(rest.basis.get_scale()), now.origin)


## The col_* pieces on [param shape]: each hull's corners moved, cut where the metal goes hollow.
func _bend_collision(shape: CharpyFrame) -> void:
	for child in _vehicle.get_children():
		var col := child as CollisionShape3D
		if col == null or not col.has_meta(Vehicle.CHARPY_ZONE_META) or col.name.begins_with("DoorCollision_"):
			continue
		if col.has_meta(PIECE_META):
			_vehicle.remove_child(col)
			col.queue_free()
			continue
		var hull := col.shape as ConvexPolygonShape3D
		if col.has_meta(REST_META):
			hull = col.get_meta(REST_META)
		if hull == null:
			continue
		if shape == null:
			col.shape = hull
			col.remove_meta(REST_META)
			continue
		col.set_meta(REST_META, hull)
		var pieces := split(col.transform * hull.points, shape)
		for i in pieces.size():
			var part := col
			if i > 0:
				part = CollisionShape3D.new()
				part.set_meta(Vehicle.GENERATED, true)
				part.set_meta(PIECE_META, true)
				part.set_meta(Vehicle.CHARPY_ZONE_META, col.get_meta(Vehicle.CHARPY_ZONE_META))
				part.transform = col.transform
			var bent := ConvexPolygonShape3D.new()
			bent.points = moved(pieces[i], shape, col.transform)
			part.shape = bent
			if i > 0:
				_vehicle.add_child(part)


## Each door's hull on [param shape], as it is shut; it swings from there.
func _bend_doors(shape: CharpyFrame) -> void:
	for col in _vehicle.door_collisions():
		if not col.has_meta(HULL_META):
			col.set_meta(HULL_META, col.shape)
		var hull: ConvexPolygonShape3D = col.get_meta(HULL_META)
		if shape == null:
			col.shape = hull
			continue
		var rest: Transform3D = col.get_meta(REST_META)
		var bent := ConvexPolygonShape3D.new()
		bent.points = moved(rest * hull.points, shape, rest)
		col.shape = bent


## [param points] (the vehicle's frame, as new) gone with [param shape], in the frame of [param pose].
static func moved(points: PackedVector3Array, shape: CharpyFrame, pose: Transform3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for p in points:
		out.append(p + shape.at(p))
	return pose.affine_inverse() * out


## The convex pieces of the hull of [param points] whose corners alone follow [param shape] closely enough: the hull itself, or
## its halves, and theirs.
static func split(points: PackedVector3Array, shape: CharpyFrame, cuts: int = MAX_CUTS) -> Array[PackedVector3Array]:
	var worst := HOLLOW_M
	var axis := -1
	var place := 0.0
	var gone := PackedVector3Array()
	for p in points:
		gone.append(shape.at(p))
	for i in points.size():
		for j in range(i + 1, points.size()):
			for share: float in [0.5, 0.25, 0.75]:
				var p := points[i].lerp(points[j], share)
				var off := shape.at(p).distance_to(gone[i].lerp(gone[j], share))
				if off > worst:
					var span := (points[j] - points[i]).abs()
					var along := span.max_axis_index()
					if span[along] >= 2.0 * LEAST_M:
						worst = off
						axis = along
						place = clampf(p[along], minf(points[i][along], points[j][along]) + LEAST_M,
								maxf(points[i][along], points[j][along]) - LEAST_M)
	if axis < 0 or cuts <= 0:
		return [points]
	var out: Array[PackedVector3Array] = []
	for side: float in [-1.0, 1.0]:
		var half := cut(points, axis, place, side)
		if half.size() >= 4:
			out.append_array(split(half, shape, cuts - 1))
	return out


## The part of the hull of [param points] on one [param side] (-1 or 1) of the plane at [param place] along [param axis].
static func cut(points: PackedVector3Array, axis: int, place: float, side: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var flat := PackedVector2Array()  # the cut's own corners, in its plane
	var u := (axis + 1) % 3
	var v := (axis + 2) % 3
	for i in points.size():
		var a := (points[i][axis] - place) * side
		if a >= -1e-5:
			out.append(points[i])
		for j in range(i + 1, points.size()):
			var b := (points[j][axis] - place) * side
			if (a > 1e-5 and b < -1e-5) or (a < -1e-5 and b > 1e-5):
				var p := points[i].lerp(points[j], a / (a - b))
				flat.append(Vector2(p[u], p[v]))
	if flat.size() >= 3:
		var ring := Geometry2D.convex_hull(flat)
		for i in ring.size() - 1:  # closed: its last point is its first
			var p := Vector3.ZERO
			p[axis] = place
			p[u] = ring[i].x
			p[v] = ring[i].y
			out.append(p)
	return out
