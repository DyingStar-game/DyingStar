class_name WeatherMasks
extends Node
## The buildings around the camera as boxes the weather stays out of (client side): the dust layer
## skips its steps inside them (aerial_perspective.gdshader, dust_mask). So from outside a building is
## clear inside, and from inside the windows and doors still show the dust.
##
## A building is found by the physics: every static body on the world and prop layers within
## SCAN_RADIUS_M (the client has no terrain collision, so these are the props), grouped by its prop
## root (the node under the planet), boxed once by its collision shapes in the root's own frame.
## Named simplification: the box of a building is its bounding box, so an L-shaped building also
## masks the corner of its L.

## How far around the camera buildings are looked for (m), how often (physics frames), how many boxes
## the dust layer takes (nearest first), and the smallest building boxed (m³ and m of height).
const SCAN_RADIUS_M: float = 160.0
const SCAN_EVERY_FRAMES: int = 30
const MAX_MASKS: int = 16
const MIN_VOLUME_M3: float = 20.0
const MIN_HEIGHT_M: float = 2.0
## Larger than this on any side (m), a box is not a building but a whole set (the menu's outpost is one
## node over every piece of it, and a shape not yet placed stretched its box to 6e10 m: the dust gone
## from the whole stage, 2026-10-09). Never masked. The largest building in play, a cargo depot, is 95 m.
const MAX_SIDE_M: float = 200.0
const MASK_LAYERS: int = (1 << 0) | (1 << 3)
const META: StringName = &"weather_mask_aabb"
## A building once found stays masked until it is this far (m): the scan's hits vary from one pass to
## the next (props streamed, a result list cut short), and a mask that came and went every few seconds
## made the dust in that building pop in and out (DustProbe: "masks 4 -> 6" every 4 s).
const FORGET_M: float = 400.0
## Time a scan gives to boxing buildings it has not boxed yet (ms); the others wait for the next scan. The
## first scan after a village arrived boxed all of its buildings at once: one physics step of 858 ms
## (2026-11-28).
const BOX_BUDGET_MS: float = 2.0

var _player: Node3D = null
## The prop roots in reach, with their box (root-local AABB).
var _roots: Array[Node3D] = []
## The scan's query and result, made once: only the sphere's centre changes from one scan to the next.
var _scan_params := PhysicsShapeQueryParameters3D.new()
var _scan_hits := PhysicsIntersectShapeResult3D.new()


func _init(player: Node3D) -> void:
	_player = player
	name = "WeatherMasks"
	var sphere := SphereShape3D.new()
	sphere.radius = SCAN_RADIUS_M
	_scan_params.shape = sphere
	_scan_params.collision_mask = MASK_LAYERS
	_scan_params.collide_with_areas = false
	_scan_hits.max_intersections = 256
	# Effects that are not drawn by the renderer (the volcanoes' falling ash) ask it from this group.
	add_to_group(&"weather_masks")


func _physics_process(_delta: float) -> void:
	if Engine.get_physics_frames() % SCAN_EVERY_FRAMES != 0 or not is_instance_valid(_player):
		return
	_scan()


## The boxes for the dust layer: for each building in reach (nearest first, MAX_MASKS at most), the
## inverse of its unit box in CAMERA-RELATIVE world space, as a Projection (a shader mat4).
func masks_for(camera_pos: Vector3) -> Array[Projection]:
	var near: Array = []
	for root: Node3D in _roots:
		if not is_instance_valid(root) or not root.is_inside_tree():
			continue
		var box: AABB = root.get_meta(META)
		var centre: Vector3 = root.global_transform * box.get_center()
		near.append([centre.distance_squared_to(camera_pos), root, box, centre])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var out: Array[Projection] = []
	for entry: Array in near.slice(0, MAX_MASKS):
		var root: Node3D = entry[1]
		var box: AABB = entry[2]
		var basis: Basis = root.global_basis * Basis.from_scale(box.size)
		out.append(Projection(Transform3D(basis, (entry[3] as Vector3) - camera_pos).affine_inverse()))
	return out


## Is [param world_pos] inside one of the buildings in reach?
func inside(world_pos: Vector3) -> bool:
	for root: Node3D in _roots:
		if is_instance_valid(root) and root.is_inside_tree():
			var box: AABB = root.get_meta(META)
			if box.has_point(root.global_transform.affine_inverse() * world_pos):
				return true
	return false


func _scan() -> void:
	var space: PhysicsDirectSpaceState3D = _player.get_world_3d().direct_space_state
	if space == null:
		return
	_scan_params.transform = Transform3D(Basis.IDENTITY, _player.global_position)
	var count: int = _scan_hits.get_intersection_count() if space.intersect_shape_into(_scan_params, _scan_hits) else 0
	var found: Dictionary = {}
	var here: Vector3 = _player.global_position
	for root: Node3D in _roots:
		if is_instance_valid(root) and root.is_inside_tree() \
				and root.global_position.distance_to(here) < FORGET_M:
			found[root] = true
	var box_until: int = Time.get_ticks_usec() + int(BOX_BUDGET_MS * 1000.0)
	for i in count:
		var body := _scan_hits.get_collider(i) as StaticBody3D
		if body == null:
			continue
		var root: Node3D = prop_root(body)
		if root == null or found.has(root):
			continue
		if not root.has_meta(META):
			if Time.get_ticks_usec() > box_until:
				continue  # boxed by a later scan
			_box(root)
		if (root.get_meta(META) as AABB).size != Vector3.ZERO:
			found[root] = true
	_roots.clear()
	for root: Node3D in found:
		_roots.append(root)


## The node under the planet that holds [param body]: the prop (building, container) it belongs to.
## Null for what the terrain lays itself (bridge decks, village fences, rails, gem caves): their root
## would be the whole PlanetTerrain, and boxing it walked every static body of the planet, a debug
## mesh built for each deck and cave — 177 ms in one physics step the first time the scan met a deck,
## mid-bridge (2026-12-20). Its box was over MAX_SIDE_M and thrown away anyway.
static func prop_root(body: Node) -> Node3D:
	var walk: Node = body
	while walk != null and walk.get_parent() != null and not (walk.get_parent() is Planet):
		walk = walk.get_parent()
	if walk == null or walk.get_parent() == null or walk is Player or walk is PlanetTerrain:
		return null
	return walk as Node3D


## Box [param root] once by the collision of its static bodies (Globals.collision_aabb: box and polygon
## shapes alike), in its own frame. Too small or too flat to be a building: a zero box, never masked.
static func _box(root: Node3D) -> void:
	var to_root: Transform3D = root.global_transform.affine_inverse()
	var box := AABB()
	var first := true
	var bodies: Array[Node] = root.find_children("*", "StaticBody3D", true, false)
	if root is StaticBody3D:
		bodies.append(root)
	for node: Node in bodies:
		var body := node as StaticBody3D
		var placed: AABB = Globals.collision_aabb(body, to_root * body.global_transform)
		if placed.size == Vector3.ZERO:
			continue
		box = placed if first else box.merge(placed)
		first = false
	var widest: float = maxf(box.size.x, maxf(box.size.y, box.size.z))
	if first or box.size.x * box.size.y * box.size.z < MIN_VOLUME_M3 or box.size.y < MIN_HEIGHT_M or widest > MAX_SIDE_M:
		root.set_meta(META, AABB())
		return
	root.set_meta(META, box)

