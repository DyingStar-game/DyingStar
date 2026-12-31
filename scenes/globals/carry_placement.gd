class_name CarryPlacement
extends RefCounted

## Where a carried crate would be PUT DOWN right now — the single source of truth behind both the
## white placement disc the owner sees (drawn client-side every physics frame so it has no network
## latency) and the server's authoritative drop. GDScript statics, no state, like PropNet: the client
## and the server run the exact same resolution on their own copy of the world, so what the player
## aims at is what the server places.
##
## The resolved `position` is where the crate's UNDERSIDE lands (its footprint centre), so a caller
## only has to lift the body by its own half-height along `normal`.
##
## Resolution always succeeds: the aim ray either hits a surface within RAY_LENGTH, or the disc hangs
## flat in mid-air at the end of the ray (`on_surface` false) and the dropped crate simply falls from
## there. There is no "nothing to aim at" case, so E always drops and the player can never be stuck
## holding a crate.
##
## A load is put down on what it can stand on: aimed at a wall (or a ceiling), the disc goes to the
## floor at the foot of it instead of lying flat against it. Only a body in the WALL_MOUNTABLE_GROUP (a
## poster, a sign) keeps any surface the aim meets.

## How far ahead of the eye the placement ray reaches (m). Short on purpose: you place things at
## arm's length, you don't fling them across the room.
const RAY_LENGTH := 2.0
## Attract tolerance (m): a candidate feature (top face of another crate, a side-by-side neighbour, a
## free shelf slot) this close to the raw hit swallows the disc, so crates stack and line up cleanly
## instead of landing at whatever arbitrary point the crosshair happened to be on.
const SNAP_DIST := 0.30
## Only crates whose origin is within this distance (m) of the raw hit are considered for snapping —
## keeps the per-frame candidate scan to the handful of props actually around the aim point.
const SNAP_SEARCH := 1.5
## Steepest surface (degrees from the player's up) a load is put down on. Anything steeper is a wall or
## a ceiling: the load goes to the floor at its foot instead.
const MAX_SLOPE_DEG := 45.0
## How far (m) below the point aimed at on a wall the foot-of-wall ray looks for a floor.
const FOOT_REACH := 3.0
## Gap (m) kept between a wall and a load put down at its foot.
const WALL_GAP := 0.02
## Bodies that may be put down against a wall or a ceiling (a poster, a sign).
const WALL_MOUNTABLE_GROUP := &"wall_mountable"
## Vehicles whose origin is further than this (m) from the eye are not looked at for a bay to aim into.
const BAY_SEARCH_M := 12.0

## The aim ray and the foot-of-wall ray, every physics frame while carrying (client and server).
static var _ray := ReusableRay.new()

## Resolve the placement under the crosshair. [param eye] is the camera pivot's global transform
## (-Z = gaze), [param up] the player's up_direction, [param exclude] the RIDs to ignore (the player
## and the crate it holds), [param held] the carried body (its footprint drives the neighbour snap;
## may be null). Must be called from the physics step — direct_space_state is null outside it.
##
## Returns {position: Vector3, normal: Vector3, on_surface: bool, snapped: bool, shelf: Node} (and
## `collider` when a surface was hit, `along`, a Basis, when it lines up with another load).
static func resolve(space: PhysicsDirectSpaceState3D, eye: Transform3D, up: Vector3,
		exclude: Array[RID], tree: SceneTree, held: Node3D) -> Dictionary:
	var from: Vector3 = eye.origin
	var to: Vector3 = from - eye.basis.z * RAY_LENGTH
	# Default = the free-air end of the ray, lying flat. Every early-out below keeps this.
	var result: Dictionary = {
		"position": to, "normal": up, "on_surface": false, "snapped": false, "shelf": null,
	}
	if space == null:
		return result
	var hit: bool = _ray.cast(space, from, to, Globals.MASK_OBSTACLE, exclude)
	# Float32 artefact guard (same reason as PropSpawn.ground_point): at this project's astronomic
	# coordinates the ray origin is imprecise in Jolt's narrowphase, so a ray can "catch" a collider
	# far away. A hit well beyond the ray's own length is nonsense — treat it as a miss.
	if hit and _ray.hit.position.distance_to(from) > RAY_LENGTH * 1.5:
		hit = false
	# Copied now: the foot-of-wall ray below reuses the result.
	var pos: Vector3 = _ray.hit.position if hit else to
	var normal: Vector3 = _ray.hit.normal.normalized() if hit else up
	var collider: Object = _ray.hit.collider if hit else null
	var bay: Node = _bay_on_aim(tree, from, pos, held)
	if bay != null:
		result["position"] = (bay as Node3D).global_position
		result["on_surface"] = true
		result["snapped"] = true
		result["bay"] = bay
		return result
	if not hit:
		return result
	if not stands_on(normal, up) and not wall_mountable(held):
		return _foot_of_wall(result, space, pos, normal, up, exclude, tree, held)
	result["position"] = pos
	result["normal"] = normal
	result["on_surface"] = true
	result["collider"] = collider
	_snap(result, tree, held, up)
	return result

## The vehicle bay a held vehicle part ([param held], one with a `spec`) is aimed into, from [param from] to
## [param to] (the ray's hit, or its end): the disc goes to the bay itself, so the drop fits the part
## (VehicleComponentBays.slot_on_aim). Null for anything else, or with no free, open bay on the aim.
static func _bay_on_aim(tree: SceneTree, from: Vector3, to: Vector3, held: Node3D) -> Node:
	if tree == null or held == null or not ("spec" in held) or held.get("spec") == null:
		return null
	for v in tree.get_nodes_in_group(&"vehicle"):
		if not (v is Node3D) or not ("bays" in v) or v.get("bays") == null \
				or (v as Node3D).global_position.distance_to(from) > BAY_SEARCH_M:
			continue
		var slot: Node = v.bays.slot_on_aim(from, to, held.spec)
		if slot != null:
			return slot
	return null

## True when a load can stand on a surface of this [param normal]: no steeper than MAX_SLOPE_DEG from
## [param up]. A wall, an overhang or a ceiling is not.
static func stands_on(normal: Vector3, up: Vector3) -> bool:
	return normal.normalized().dot(up.normalized()) >= cos(deg_to_rad(MAX_SLOPE_DEG))

## True when [param held] may be put down against a wall or a ceiling (WALL_MOUNTABLE_GROUP).
static func wall_mountable(held: Node3D) -> bool:
	return held != null and held.is_in_group(WALL_MOUNTABLE_GROUP)

## The aim met a wall at [param pos] (or a ceiling): put the load down on the floor at its foot, out
## from the wall by the load's own footprint and straight down along [param up]. No floor within
## FOOT_REACH (a cliff, a truck's tailgate over a drop): it hangs there, clear of the wall, and falls.
static func _foot_of_wall(result: Dictionary, space: PhysicsDirectSpaceState3D, pos: Vector3,
		normal: Vector3, up: Vector3, exclude: Array[RID], tree: SceneTree, held: Node3D) -> Dictionary:
	var start: Vector3 = pos + normal * WALL_GAP
	var away: Vector3 = normal - up * normal.dot(up)  # out of the wall, level; zero under a ceiling
	if away.length_squared() > 1e-6:
		start += away.normalized() * disc_radius(held)
	result["position"] = start
	result["normal"] = up
	if not _ray.cast(space, start, start - up * FOOT_REACH, Globals.MASK_OBSTACLE, exclude):
		return result
	var floor_pos: Vector3 = _ray.hit.position
	var floor_normal: Vector3 = _ray.hit.normal.normalized()
	# Same float32 guard as the aim ray; and a floor too steep to stand on is no floor either.
	if floor_pos.distance_to(start) > FOOT_REACH * 1.5 or not stands_on(floor_normal, up):
		return result
	result["position"] = floor_pos
	result["normal"] = floor_normal
	result["on_surface"] = true
	result["collider"] = _ray.hit.collider
	_snap(result, tree, held, up)
	return result

## Pull the disc onto the nearest snap candidate within SNAP_DIST of the raw hit, in place. Only runs
## for a hit on a real surface — there is nothing to line up against in mid-air.
## A crate or a shelf tipped too far from [param up] to stand on offers no candidate.
static func _snap(result: Dictionary, tree: SceneTree, held: Node3D, up: Vector3) -> void:
	if tree == null:
		return
	var any_surface: bool = wall_mountable(held)
	var raw: Vector3 = result["position"]
	var best: Vector3 = raw
	var best_normal: Vector3 = result["normal"]
	var best_dist: float = SNAP_DIST
	var best_shelf: Node = null
	var best_along: Variant = null
	# The held crate's own footprint: how far to the side a neighbour candidate sits, and how far
	# below a shelf slot's centre its underside is.
	var held_size := Vector3.ZERO
	if held != null:
		held_size = Globals.collision_aabb(held, Transform3D.IDENTITY).size

	# Candidate set 1 — other crates: their TOP FACE (stack on it) and the four SIDE-BY-SIDE spots on
	# the plane the crate itself rests on (line up next to it).
	for node in tree.get_nodes_in_group("carriable"):
		if node == held or not (node is Node3D) or not is_instance_valid(node):
			continue
		var body := node as Node3D
		if body.global_position.distance_to(raw) > SNAP_SEARCH:
			continue
		var bounds := Globals.collision_aabb(body, Transform3D.IDENTITY)
		if bounds.size == Vector3.ZERO:
			continue
		var xform: Transform3D = body.global_transform
		if not any_surface and not stands_on(xform.basis.y, up):
			continue
		var mid: Vector3 = bounds.get_center()
		var top: Vector3 = xform * Vector3(mid.x, bounds.end.y, mid.z)
		var base: Vector3 = xform * Vector3(mid.x, bounds.position.y, mid.z)
		var step_x: float = (bounds.size.x + (held_size.x if held_size.x > 0.0 else bounds.size.x)) * 0.5
		var step_z: float = (bounds.size.z + (held_size.z if held_size.z > 0.0 else bounds.size.z)) * 0.5
		var candidates: Array[Vector3] = [
			top,
			base + xform.basis.x * step_x, base - xform.basis.x * step_x,
			base + xform.basis.z * step_z, base - xform.basis.z * step_z,
		]
		for point in candidates:
			var dist: float = point.distance_to(raw)
			if dist < best_dist:
				best_dist = dist
				best = point
				best_normal = xform.basis.y.normalized()  # sit the same way up as the crate we align to
				best_shelf = null
				best_along = xform.basis

	# Candidate set 2 — free shelf slots. A slot marks the crate's CENTRE (see shelf.store_at_nearest_slot),
	# so lower it by half the held crate to keep `position` meaning "where the underside lands".
	for node in tree.get_nodes_in_group("shelf"):
		if not (node is Node3D) or not is_instance_valid(node) or not ("shelf_slots" in node):
			continue
		var shelf := node as Node3D
		var slots: Array = shelf.shelf_slots
		var occupied: Array = shelf.shelf_slots_occupied if "shelf_slots_occupied" in shelf else []
		var shelf_up: Vector3 = shelf.global_basis.y.normalized()
		if not any_surface and not stands_on(shelf_up, up):
			continue
		for i in slots.size():
			if i < occupied.size() and bool(occupied[i]):
				continue
			var point: Vector3 = shelf.to_global(slots[i]) - shelf_up * (held_size.y * 0.5)
			var dist: float = point.distance_to(raw)
			if dist < best_dist:
				best_dist = dist
				best = point
				best_normal = shelf_up
				best_shelf = shelf
				best_along = null

	result["position"] = best
	result["normal"] = best_normal
	result["snapped"] = best != raw
	result["shelf"] = best_shelf
	if best_along != null:
		result["along"] = best_along

## Orthonormal basis standing on a surface: +Y along `normal`, facing where `spin` (the carry
## orientation) was pointing. Same convention as Globals.align_with_y, but it also survives the case
## that one degenerates on — a normal parallel to the reference facing, i.e. any wall.
static func surface_basis(spin: Basis, normal: Vector3) -> Basis:
	var y: Vector3 = normal.normalized()
	if y.length_squared() < 0.5:
		y = Vector3.UP
	# The facing to keep. Against a wall it ends up parallel to the normal and says nothing about the
	# spin around it, so fall back to the crate's own up — never parallel to its own -Z.
	var facing: Vector3 = spin.z
	if absf(facing.dot(y)) > 0.99:
		facing = spin.y
	var x: Vector3 = (-facing.cross(y)).normalized()
	return Basis(x, y, x.cross(y))

## Seat a body so its underside rests on a resolved placement, turned as it is held in the world
## ([param held]): a box flat on the face it is held with nearest down, and square to the load it lines
## up with; a rock or a wheel, which has no such face, just as it is. Returns the transform to assign to
## the body's global_transform. In mid-air (`on_surface` false) the body is CENTRED on the point instead
## and simply falls from there.
static func seat(body: Node3D, result: Dictionary, held: Basis) -> Transform3D:
	var normal: Vector3 = (result["normal"] as Vector3).normalized()
	var turned: Basis = held.orthonormalized()
	if wall_mountable(body):
		turned = surface_basis(turned, normal)
	elif is_a_box(body):
		turned = _flat(turned, normal, result.get("along"))
	var frame: Basis = surface_basis(turned, normal)
	var bounds := Globals.collision_aabb(body, Transform3D(frame.inverse() * turned, Vector3.ZERO))
	var mid: Vector3 = bounds.get_center()
	var seat_local := Vector3(mid.x, bounds.position.y if bool(result["on_surface"]) else mid.y, mid.z)
	return Transform3D(turned, (result["position"] as Vector3) - frame * seat_local)

## A box held as [param held], turned by the least that lays the face it has nearest down on a surface
## of that [param normal]; and square to [param along], the basis of the box it lines up with, if any.
static func _flat(held: Basis, normal: Vector3, along: Variant) -> Basis:
	var up: Vector3 = nearest_axis(held.inverse() * normal)
	var flat := Basis(Quaternion((held * up).normalized(), normal)) * held
	if along == null:
		return flat
	var side: Vector3 = flat * Vector3(up.z, up.x, up.y)  # another of its axes: level
	var theirs: Vector3 = (along as Basis).x.slide(normal)
	if theirs.length_squared() < 0.25:
		theirs = (along as Basis).z.slide(normal)
	var askew: float = theirs.normalized().signed_angle_to(side, normal)
	return Basis(normal, snappedf(askew, PI * 0.5) - askew) * flat

## The axis (a unit vector along x, y or z, either way) nearest to [param to]; [param not_this] one aside.
static func nearest_axis(to: Vector3, not_this: Vector3 = Vector3.ZERO) -> Vector3:
	var free: Vector3 = to * (Vector3.ONE - not_this.abs())
	var out := Vector3.ZERO
	var axis: int = free.abs().max_axis_index()
	out[axis] = signf(free[axis]) if free[axis] != 0.0 else 1.0
	return out

## Whether [param body] is a box, with faces and edges, not a rock or a wheel.
static func is_a_box(body: Node3D) -> bool:
	return body.get_children().any(func(part: Node) -> bool: return part is CollisionShape3D and part.shape is BoxShape3D)

## Radius (m) of the placement disc for [param body]: half its WIDEST footprint side, i.e. the circle
## INSCRIBED in the crate's footprint — the disc is then as wide as the crate itself. (Using the
## half-diagonal instead circumscribes it and the disc visibly overhangs all four corners.) Falls back
## to a sane default for a shapeless body.
static func disc_radius(body: Node3D) -> float:
	if body == null:
		return 0.2
	var size := Globals.collision_aabb(body, Transform3D.IDENTITY).size
	if size == Vector3.ZERO:
		return 0.2
	return maxf(size.x, size.z) * 0.5
