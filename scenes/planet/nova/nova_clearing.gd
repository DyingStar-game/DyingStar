extends Node
## SERVER: what a hull in flight does to the trees on its way. It breaks those it has the energy for, pays each of them with its own
## speed, and is stopped by the first that is stronger than it: that one is an ordinary contact, and Charpy's blow.
##
## The way it opens is a scar (NovaScars), told as it grows by [signal grown]: a few points, from which every machine works out the same
## trees, the same stumps and the same falls. Nothing else about the trees is ever sent.
## One in the tree, made by [method of] when the first hull asks for it. Loaded by path (no class_name).

const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Rocks := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const GlobalsDefs := preload("res://scenes/globals/globals.gd")
const META := &"nova_clearing"

## What it takes to break a living tree, struck near its foot (J): BREAK_J times its thickness (cm) to the power BREAK_POWER. Measured by
## throwing rocks at firs: Dorren and Berger, 2006, "Stem breakage of trees and energy dissipation during rockfall impacts", Tree
## Physiology 26. Other woods take more or less than a fir does; no value was found for a jungle's.
const BREAK_J := 38.7
const BREAK_POWER := 2.31
## How far a trunk is pushed before it breaks (m), an estimate: how hard it pushes back is its energy over that, and the hull's own metal
## gives under the same push.
const GIVES_M := 1.0
## Under this speed (m/s) a hull only leans on what it meets.
const LEAST_MS := 5.0
## No tree is so tall (m over the ground): above, nothing is looked for.
const TALLEST_M := 90.0
## The ground is looked for from this much (m) over a place: it can rise before the hull.
const LIFT_M := 3.0
## A trunk this far (m) from the hull's side is still in its way: half its own thickness, and the branches that hold the two together.
const BESIDE_M := 0.5
## How many physics steps ahead of its nose the trees break: the hull never meets the collider of a tree it goes through.
const STEPS_AHEAD := 2.0
## A stump shortened by less than this (m) costs nothing: the hull only brushes its splintered tip.
const TIP_M := 2.0
## How far past the last tree it broke its way goes on (m).
const ON_M := 12.0
## A way is told again after so many metres, and its points stand this far apart.
const TELL_M := 4.0
const POINT_M := 8.0
## Trees met in one step at most.
const MOST_MET := 64

## [param scar] of [param planet] begins, or has grown; [param done]: it will not any more. [param body]: whose way it is.
signal grown(planet: Planet, scar: Dictionary, done: bool, body: RigidBody3D)
## [param body] went through a trunk [param radius_m] thick (half its width): what it lost in it (J), where (global).
signal broke(body: RigidBody3D, radius_m: float, energy_j: float, at: Vector3)

## How long the broken trees lie (s, 0: for good) and how long the forest takes to grow again (s).
var keep_s := 0.0
var regrow_s := 600.0
## How hard the trees are to break: 1, as measured on real ones; less, and a ship goes through more of them.
var toughness := 1.0

static var _ray := ReusableRay.new()

var _hulls := {}  # instance id -> {body, box (AABB, its frame), scar, points...: the way it is opening, when it is}
var _query := PhysicsShapeQueryParameters3D.new()
var _met := PhysicsIntersectShapeResult3D.new()
var _box := BoxShape3D.new()


## The scene tree's own, made (and added to the root) on first use.
static func of(tree: SceneTree) -> Node:
	var found: Variant = tree.root.get_meta(META) if tree.root.has_meta(META) else null
	if is_instance_valid(found):
		return found
	var made: Node = load("res://scenes/planet/nova/nova_clearing.gd").new()
	made.name = "NovaClearing"
	tree.root.set_meta(META, made)
	tree.root.add_child.call_deferred(made)
	return made


## The energy (J) that breaks a tree whose trunk is [param radius_m] thick (half its width). Pure.
static func break_j(radius_m: float) -> float:
	return BREAK_J * pow(200.0 * radius_m, BREAK_POWER)


## What of a blow that breaks a tree of [param energy] (J) goes in the metal of a hull [param stiffness] stiff (N, Charpy's), besides. Pure.
static func hull_j(energy: float, stiffness: float) -> float:
	return energy * energy / GIVES_M / stiffness


func _init() -> void:
	_query.shape = _box
	_query.collision_mask = 1 << (GlobalsDefs.LAYER_WORLD - 1)
	_met.max_intersections = MOST_MET


## Has [param body], whose hull fills [param box] (its frame), go through the trees from now on.
func watch(body: RigidBody3D, box: AABB) -> void:
	_hulls[body.get_instance_id()] = {"body": body, "box": box, "scar": {}}


func unwatch(body: RigidBody3D) -> void:
	var hull: Dictionary = _hulls.get(body.get_instance_id(), {})
	if not hull.is_empty():
		_end(hull)
		_hulls.erase(body.get_instance_id())


func _physics_process(delta: float) -> void:
	Scars.tick(Globals.reference_time())
	for id: int in _hulls.keys():
		if not is_instance_id_valid(id):
			_hulls.erase(id)
			continue
		_advance(_hulls[id], delta)


func _advance(hull: Dictionary, delta: float) -> void:
	var body: RigidBody3D = hull.body
	var speed := body.linear_velocity.length()
	var planet := Planet.of(body) if body.is_inside_tree() and not body.freeze else null
	if planet == null or speed < LEAST_MS:
		_end(hull)
		return
	var up := planet.global_position.direction_to(body.global_position)
	if _over_ground(body, planet, body.global_position, up) > TALLEST_M:
		_end(hull)
		return
	var ahead := body.linear_velocity / speed
	if absf(ahead.dot(up)) > 0.98:  # straight down: it lands on a tree, it goes through none
		return
	var way := _way_of(body, hull.box, ahead, up)
	var step := speed * delta * STEPS_AHEAD
	# The scar's edge is not a line: where it is the narrowest it still holds all the hull touches.
	var half: float = (way.half + BESIDE_M) / Scars.EDGES.x if hull.scar.is_empty() else hull.scar.half_m
	var met := _ahead(body, planet, way, half, step)
	if met.is_empty():
		if not hull.scar.is_empty():
			if hull.on_m + speed * delta > ON_M:
				_end(hull)
			else:
				hull.on_m += speed * delta
				_grow(hull, planet, way, step, speed, false)
		return
	_go_through(hull, planet, way, half, step, met)


## The hull of [param body] seen along its way: {body, frame (its middle, -Z ahead, global), nose, half, low, top (m from there: how
## far it goes ahead, aside, down and up)}.
static func _way_of(body: RigidBody3D, box: AABB, ahead: Vector3, up: Vector3) -> Dictionary:
	var frame := Transform3D(Basis.looking_at(ahead, up), body.global_transform * box.get_center())
	var to_way := frame.affine_inverse() * body.global_transform
	var seen := AABB(to_way * box.get_endpoint(0), Vector3.ZERO)
	for i in range(1, 8):
		seen = seen.expand(to_way * box.get_endpoint(i))
	return {"body": body, "frame": frame, "nose": -seen.position.z, "half": maxf(seen.end.x, -seen.position.x), "low": -seen.position.y,
			"top": seen.end.y}


## What stands before the nose, over the whole width of the way: [{piece, at (its place in it), foot (the planet's frame), radius (m),
## ahead, aside (m from the hull's middle), stands (Rocks.CUT's byte: over 1, a stump that high)}], nearest first.
func _ahead(body: RigidBody3D, planet: Planet, way: Dictionary, half: float, step: float) -> Array[Dictionary]:
	var frame: Transform3D = way.frame
	var wide := half * Scars.EDGES.y
	var far: float = way.nose + step + wide  # a way ends round
	_box.size = Vector3(2.0 * wide, maxf(way.low + way.top, 0.2), far)
	_query.transform = frame * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5 * (way.top - way.low), -0.5 * far))
	_query.exclude = [body.get_rid()]
	var out: Array[Dictionary] = []
	var space := body.get_world_3d().direct_space_state
	if not space.intersect_shape_into(_query, _met):
		return out
	var to_way := frame.affine_inverse()
	for i in _met.get_intersection_count():
		var piece := _met.get_collider(i) as StaticBody3D
		if piece == null or not piece.has_meta(&"feet"):
			continue
		var owner_id := piece.shape_find_owner(_met.get_collider_shape(i))
		var at := piece.get_shape_owners().find(owner_id)
		var holds: PackedFloat32Array = piece.get_meta(&"holds", PackedFloat32Array())
		if at < 0 or at >= holds.size() or holds[at] == INF:
			continue  # a rock: nothing breaks it
		var cut: PackedByteArray = piece.get_meta(Rocks.CUT, PackedByteArray())
		var trunk := piece.shape_owner_get_transform(owner_id)
		var foot := piece.global_transform * trunk.origin
		var seen := to_way * foot
		out.append({"piece": piece, "at": at, "foot": planet.to_local(foot), "ahead": -seen.z, "aside": seen.x,
				"stands": cut[at] if at < cut.size() else 0,
				"radius": Rocks.half_wide(piece.shape_owner_get_shape(owner_id, 0)) * trunk.basis.x.length()})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.ahead < b.ahead)
	return out


## Breaks the trees of [param met] that stand in the way, as far as the hull's energy goes.
func _go_through(hull: Dictionary, planet: Planet, way: Dictionary, half: float, step: float, met: Array[Dictionary]) -> void:
	var body: RigidBody3D = hull.body
	var speed := body.linear_velocity.length()
	var left := 0.5 * body.mass * speed * speed
	var stiffness: float = body.call(&"charpy_stiffness") if body.has_method(&"charpy_stiffness") else INF
	var tried: Array[Dictionary] = [_grown(hull, planet, way, half, step, speed)]
	var fallen: Array[Dictionary] = []
	var brushed: Array[Dictionary] = []
	for tree in met:
		tree.stump = Scars.stump_m(tried, tree.foot)
		if tree.stump == INF:
			continue  # beside the way
		if tree.stands > 1 and tree.stands - maxf(tree.stump, 1.0) < TIP_M:
			if tree.stands > Rocks.left_of(tree.stump):
				brushed.append(tree)
			continue  # broken already, here or a little higher
		tree.energy = toughness * break_j(tree.radius)
		tree.dent = hull_j(tree.energy, stiffness)
		tree.energy += tree.dent
		if tree.energy >= left:
			# Stronger than the hull: the way stops before it, with what is broken on the way there, and the hull against it.
			var short: float = tree.ahead - way.nose - half * Scars.EDGES.y - 0.01
			if short > 0.5 * step:
				_go_through(hull, planet, way, half, short, met.slice(0, met.find(tree)))
			else:
				_end(hull)  # its way is already that far
			return
		if float(Scars.place(tried[0], tree.foot).along) >= tried[0].along[-1]:
			continue  # past the end of the way: whether it is in it is known once the way goes on beside it
		left -= tree.energy
		fallen.append(tree)
	if fallen.is_empty() and brushed.is_empty():
		return
	hull.on_m = 0.0
	hull.scar = tried[0]
	_cut(fallen + brushed)
	var ahead := body.linear_velocity / speed
	for tree in fallen:
		# What each takes is a push back where it stands: one met on a side turns the hull as well.
		var after := sqrt(maxf(speed * speed - 2.0 * tree.energy / body.mass, 0.0))
		var point: Vector3 = (way.frame as Transform3D) * Vector3(clampf(tree.aside, -way.half, way.half), 0.0, -way.nose)
		body.apply_impulse(-ahead * body.mass * (speed - after), point - body.global_position)
		if body.has_method(&"charpy_impact"):  # as CharpyWatch tells a blow: this one had no contact to read
			body.call(&"charpy_impact", {"energy_j": tree.energy, "share_j": tree.dent, "point": point, "normal": -ahead, "shape": -1,
					"closing_ms": speed, "kind": "static", "other": null, "slide": Vector3.ZERO,
					"patch": {"major": way.low + way.top, "minor": 2.0 * tree.radius, "axis": (way.frame as Transform3D).basis.y}})
		speed = after
		broke.emit(body, tree.radius, tree.energy, point)
	_tell(hull, planet, not fallen.is_empty())


## The scar of [param hull] gone on to [param step] metres before its nose: a new one when it opens none yet. Not added to NovaScars.
func _grown(hull: Dictionary, planet: Planet, way: Dictionary, half: float, step: float, speed: float) -> Dictionary:
	var frame: Transform3D = way.frame
	var now := Scars.clock
	var points := PackedVector3Array()
	var belly := PackedFloat32Array()
	var at := PackedFloat32Array()
	var scar: Dictionary = hull.scar
	if scar.is_empty():
		scar = {"id": Scars.new_id(), "body": str(planet.planet_data.planet_name), "half_m": snappedf(half, 0.01), "keep_s": keep_s,
				"regrow_s": regrow_s, "start": now, "number": snappedf(randf() * TAU, 0.0001), "burn": 0.0, "burn_from": 0.0}
		var first := _spot(planet, frame, way, way.nose + step - 1.0)
		points.append(first.ground)
		belly.append(first.belly)
		at.append((step - 1.0) / speed)
	else:
		points = (scar.points as PackedVector3Array).duplicate()
		belly = (scar.belly as PackedFloat32Array).duplicate()
		at = (scar.at as PackedFloat32Array).duplicate()
	var here := _spot(planet, frame, way, way.nose + step)
	var when := now - float(scar.start) + step / speed
	if points.size() > 1 and points[-2].distance_to(here.ground) < POINT_M:
		points.resize(points.size() - 1)
		belly.resize(points.size())
		at.resize(points.size())
	points.append(here.ground)
	belly.append(here.belly)
	at.append(when)
	var out := scar.duplicate()
	out.merge({"points": points, "belly": belly, "at": at}, true)
	return Scars.measured(Scars.from_data(Scars.to_data(out)))  # judged here as the others will read it


## The ground under the way [param far] metres ahead of the hull's middle, in the planet's frame, and how high the hull's belly is over it.
static func _spot(planet: Planet, frame: Transform3D, way: Dictionary, far: float) -> Dictionary:
	var at := frame * Vector3(0.0, -float(way.low), -far)
	var high := _over_ground(way.body, planet, at, planet.global_position.direction_to(at))
	var local := planet.to_local(at)
	return {"ground": local - local.normalized() * high, "belly": maxf(high, 0.0)}


## How high [param at] (global) is over the ground, [param up] there. The solid ground, when there is one: the fine reliefs of the massifs
## stand up to hundreds of metres over the plain Planet.surface_altitude_of knows, and their trees on them.
static func _over_ground(body: RigidBody3D, planet: Planet, at: Vector3, up: Vector3) -> float:
	var space := planet.get_world_3d().direct_space_state
	var aside: Array[RID] = [body.get_rid()]
	for i in MOST_MET:
		if not _ray.cast(space, at + up * LIFT_M, at - up * TALLEST_M, 1 << (GlobalsDefs.LAYER_WORLD - 1), aside):
			break
		if not (_ray.hit.collider as Node).has_meta(&"feet"):
			return (at - _ray.hit.position).dot(up)
		aside.append(_ray.hit.collider_rid)  # trees and rocks
	return planet.surface_altitude_of(at)


func _grow(hull: Dictionary, planet: Planet, way: Dictionary, step: float, speed: float, at_once: bool) -> void:
	hull.scar = _grown(hull, planet, way, hull.scar.half_m, step, speed)
	_tell(hull, planet, at_once)


## Lays the scar of [param hull] as it is now, for this machine and for the others.
func _tell(hull: Dictionary, planet: Planet, at_once: bool) -> void:
	var long: float = (hull.scar.along as PackedFloat32Array)[-1]
	if not at_once and long - float(hull.get("told_m", 0.0)) < TELL_M:
		return
	hull.told_m = long
	hull.planet = planet
	Scars.add(hull.scar)
	grown.emit(planet, hull.scar, false, hull.body)


## The way of [param hull], if it was opening one, goes no further.
func _end(hull: Dictionary) -> void:
	if hull.scar.is_empty():
		return
	var scar: Dictionary = hull.scar
	hull.scar = {}
	hull.told_m = 0.0
	if is_inside_tree():  # not as the game closes
		var light := Scars.thinned(scar)
		if _same_trees(scar, light):
			scar = light
	Scars.add(scar)
	if is_inside_tree():
		Rocks.settle(get_tree(), scar)  # those the hull did not meet too, and all as the others will read it
	if is_instance_valid(hull.get("planet")):
		grown.emit(hull.planet, scar, true, hull.body)


## Whether [param a] and [param b], two tellings of one way, leave every trunk alike.
func _same_trees(a: Dictionary, b: Dictionary) -> bool:
	for node in get_tree().get_nodes_in_group(Rocks.GROUP):
		for piece: Array in Rocks.pieces_near(node as StaticBody3D, [a] as Array[Dictionary]):
			if Rocks.felled(piece[2], piece[1], [a] as Array[Dictionary]) != Rocks.felled(piece[2], piece[1], [b] as Array[Dictionary]):
				return false
	return true


## Takes the trunks of [param trees] out of the hull's way, or leaves their stumps.
static func _cut(trees: Array[Dictionary]) -> void:
	var pieces := {}
	for tree in trees:
		var piece: StaticBody3D = tree.piece
		if not pieces.has(piece):
			var left: PackedByteArray = piece.get_meta(Rocks.CUT, PackedByteArray())
			left.resize((piece.get_meta(&"feet") as PackedVector3Array).size())
			pieces[piece] = left
		pieces[piece][tree.at] = Rocks.left_of(tree.stump)
	for piece: StaticBody3D in pieces:
		Rocks.set_felled(piece, pieces[piece])
