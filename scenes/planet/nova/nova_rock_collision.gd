extends RefCounted
## SERVER: the colliders of Nova's scattered rocks — the ones big enough to bump into (NovaScatter.is_solid).
##
## The client draws the scatter and nothing else knows of it; a truck drove through a 40 m outcrop. The
## server lays the same rocks: NovaScatter.lay_chunk is a pure function of the cell hashes and of the
## chunk's grid, and the server's finest collision chunk is built on the very grid the client's finest mesh
## shows (PlanetChunk.generate_collision_shape keeps it as the shape's "nova_grid"). So each colliding rock
## the player sees gets its model's collision where it stands, scaled and turned as drawn: the shapes the
## model's scene carries, else its convex hull (NovaScatter.solid_shapes), one shared Shape3D per model.
## One StaticBody3D per chunk (world layer, mask 0 like every static: ADR 0013), built on a worker, added
## beside the chunk's own body and freed with it (PlanetTerrain's chunk features).
## Loaded by path (PlanetTerrain preloads it): no class_name.

const GlobalsDefs := preload("res://scenes/globals/globals.gd")
const Scars := preload("res://scenes/planet/nova/nova_scars.gd")

## How far from a chunk's middle its colliders can stand, for the crashes that may have felled them (m).
const FELL_M := 2000.0
## The bodies made here, for who has to find them (NovaCrash).
const GROUP := &"nova_rock_bodies"
## Above so many colliders, a chunk's body is cut in pieces this wide (m): the physics engine builds a whole body again when one of
## its shapes changes (7 ms for the 20 000 trunks of a jungle's chunk).
const SPLIT := 600
const PIECE_M := 90.0
## The pieces of a body still to enter the tree (method set_apart), as its meta: an Array of StaticBody3D.
const TO_COME := &"pieces_to_come"
## A body of no more pieces than this enters the tree, and leaves it, whole.
const AT_ONCE := 24
## The pieces to come so near a player (m, to their middle) enter the tree with the body itself: nobody walks or lands through a trunk.
## (Half a piece's diagonal and some steps: the next ones follow within a second.)
const NEAR_M := 100.0
## Which of a body's trunks the great cyclone has thrown down (NovaBlown), as its meta: a PackedByteArray, 1 each. "feet": where its
## colliders stand, "holds": the wind each stands up to (m/s, INF for a rock).
const BLOWN := &"blown"
## What crashes left of a body's trunks (method felled), as its meta: what its colliders are now.
const CUT := &"cut"


## The layers of [param body] that can hold a colliding rock (NovaScatter.layer_descs, models without their
## look), and the collision of each model that can collide made now (NovaScatter.solid_shapes: a hull is tens
## of milliseconds, not for the first chunk's laying to pay). Loads the models: call it on a worker.
static func layer_descs(body: NovaBody, radius: float, default_rock: String) -> Array:
	var descs := NovaScatter.layer_descs(body, radius, default_rock, true).filter(
			func(d: Dictionary) -> bool: return NovaScatter.layer_can_collide(d))
	for d: Dictionary in descs:
		var from: PackedFloat32Array = d.get("solid_scales", PackedFloat32Array())
		for m in mini(from.size(), (d.meshes as Array).size()):
			if from[m] <= float(d.scale_max):
				NovaScatter.solid_shapes(d.meshes[m])
	return descs


## The ground the rocks of chunk ([param nside], [param ipix]) stand on, chunk-local: [its grid, its cells cut finer
## (NovaScatter.Ground.fine)], kept by [param shape] or, for a shape read back from an older disk cache, by a shape
## built again (worker only, the cost of a chunk's collision).
static func chunk_ground(data: PlanetData, nside: int, ipix: int, shape: ConcavePolygonShape3D) -> Array:
	if shape == null or not shape.has_meta("nova_grid") or not shape.has_meta("nova_fine"):
		shape = PlanetChunk.generate_collision_shape_healpix(data, nside, ipix, data.collision_col_res_for(nside))
	if shape == null or not shape.has_meta("nova_grid"):
		return [PackedVector3Array(), []]
	return [shape.get_meta("nova_grid"), shape.get_meta("nova_fine")]


## The colliding rocks of one chunk, as NovaScatter.solid_parts gives them (chunk-local), from its
## [param grid] ((res+1)² points) and its cells cut finer ([param fine]: chunk_ground). Pure but for the zones read
## from [param data]; thread-safe like the client's laying. [param cancel]: [false], set to true to stop (an empty answer
## then).
static func lay(descs: Array, data: PlanetData, body: NovaBody, nside: int, ipix: int, grid: PackedVector3Array,
		origin: Vector3, cancel: Array = [], fine: Array = []) -> Array:
	var res := roundi(sqrt(float(grid.size()))) - 1
	if res < 1 or descs.is_empty():
		return []
	var vid := PackedInt32Array()
	vid.resize(grid.size())  # the zones answer (zone_context); the grid's ids are only a fallback
	var zones := NovaScatter.zone_context(data, nside, ipix, body)
	return NovaScatter.solid_parts(NovaScatter.lay_chunk(descs, nside, ipix,
			NovaScatter.Ground.new(res, grid, vid, origin, fine), zones, cancel, true))


## A StaticBody3D at [param origin] holding [param parts] (lay's: [transform, shape, …]), or null when there
## are none. Not in the tree: safe on a worker. A part's transform carries its rock's scale: Jolt scales the
## shared shape (uniformly) instead of a shape being made for each rock.
static func make_body(parts: Array, key: String, origin: Vector3) -> StaticBody3D:
	if parts.is_empty():
		return null
	var body := StaticBody3D.new()
	body.name = key + "_rocks_col"
	body.add_to_group(GROUP)
	body.position = origin
	body.collision_layer = 0
	body.set_collision_layer_value(GlobalsDefs.LAYER_WORLD, true)
	body.collision_mask = 0
	# Shape owners, not CollisionShape3D nodes: a chunk holds a couple of thousand rocks, and each node
	# entering the tree is main-thread time.
	var pieces := {}
	for part: Array in parts:
		var into := body
		if parts.size() > SPLIT:
			var cell := Vector3i(((part[0] as Transform3D).origin / PIECE_M).floor())
			into = pieces.get(cell)
			if into == null:
				into = StaticBody3D.new()
				into.name = "%s_rocks_col" % key if pieces.is_empty() else "%s_%d_rocks_col" % [key, pieces.size()]
				into.collision_layer = body.collision_layer
				into.collision_mask = 0
				into.set_meta(&"middle", (Vector3(cell) + Vector3.ONE * 0.5) * PIECE_M)
				body.add_child(into)
				pieces[cell] = into
		var owner_id := into.create_shape_owner(into)
		into.shape_owner_add_shape(owner_id, part[1])
		into.shape_owner_set_transform(owner_id, part[0])
		var feet: PackedVector3Array = into.get_meta(&"feet", PackedVector3Array())
		feet.append((part[0] as Transform3D).origin)
		into.set_meta(&"feet", feet)
		var holds: PackedFloat32Array = into.get_meta(&"holds", PackedFloat32Array())
		holds.append(part[4] if part.size() > 4 else INF)
		into.set_meta(&"holds", holds)
	# The trunks a crash has felled (NovaScars): there, but no longer in the way.
	var scars := Scars.near("", origin, FELL_M)
	if not scars.is_empty():
		for piece: Array in pieces_near(body, scars):
			set_felled(piece[0], felled(piece[2], piece[1], scars))
	return body


## Takes the pieces of [param body] (make_body's, not in the tree) off it when they are many, for who adds them a few at a time (TO_COME):
## 500 pieces of a jungle's chunk entering the physics together held a frame 40-86 ms. Any thread.
static func set_apart(body: StaticBody3D) -> void:
	if body == null or body.get_child_count() <= AT_ONCE:
		return
	var pieces: Array = []
	for i in range(body.get_child_count() - 1, -1, -1):
		var piece := body.get_child(i)
		body.remove_child(piece)
		pieces.append(piece)
	body.set_meta(TO_COME, pieces)


## Puts the pieces to come of [param body] in order, the nearest to one of [param places] (its own frame) first, and adds at once those
## within NEAR_M. Main thread.
static func nearest_first(body: StaticBody3D, places: PackedVector3Array) -> void:
	var pieces: Array = body.get_meta(TO_COME, [])
	var far: Array = []
	for i in pieces.size():
		var middle: Vector3 = (pieces[i] as Node).get_meta(&"middle", Vector3.ZERO)
		var least := INF
		for place in places:
			least = minf(least, place.distance_squared_to(middle))
		far.append([-least, i])
	far.sort()
	body.set_meta(TO_COME, far.map(func(f: Array) -> Node: return pieces[f[1]]))
	for i in range(far.size() - 1, -1, -1):
		if far[i][0] < -NEAR_M * NEAR_M:
			break
		add_next(body)


## Adds the next of the pieces to come of [param body], its trunks down where a crash has gone by meanwhile (NovaScars). False: none left.
static func add_next(body: StaticBody3D) -> bool:
	var pieces: Array = body.get_meta(TO_COME, [])
	if pieces.is_empty():
		body.remove_meta(TO_COME)
		return false
	var piece: StaticBody3D = pieces.pop_back()
	var scars := Scars.near("", body.position, FELL_M)
	if not scars.is_empty():
		set_felled(piece, felled(piece.get_meta(&"feet", PackedVector3Array()), body.position, scars))
	body.add_child(piece)
	return true


## The bodies of [param body] (make_body's, or its pieces) that [param scars] may have gone through: [[body, where its frame stands on
## the planet, its colliders' feet], ...]. Main thread; what stands or not is then worked out by [method felled] on any.
static func pieces_near(body: StaticBody3D, scars: Array[Dictionary]) -> Array:
	return pieces_of(body).filter(func(one: Array) -> bool:
		var piece: Node = one[0]
		var wide := PIECE_M if piece.has_meta(&"middle") else FELL_M
		var middle := body.position + (piece.get_meta(&"middle", Vector3.ZERO) as Vector3)
		return scars.any(func(s: Dictionary) -> bool:
			return (s.middle as Vector3).distance_to(middle) < float(s.reach) + wide \
					and float(Scars.place(s, middle).off) < float(s.half_m) + wide))


## Every body of [param body] (itself, its pieces, those still to come) that holds colliders, as [method pieces_near] gives them.
static func pieces_of(body: StaticBody3D) -> Array:
	var out: Array = []
	for piece: Node in [body] + body.get_children() + (body.get_meta(TO_COME, []) as Array):
		if piece is StaticBody3D and piece.has_meta(&"feet"):
			out.append([piece, body.position, piece.get_meta(&"feet")])
	return out


## What [param scars] left of the trunks at [param feet] (from [param origin]), a byte each: 0 whole, 1 down, more: a stump that many
## metres high (NovaScars.TRUNK_M at least). Pure, any thread.
static func felled(feet: PackedVector3Array, origin: Vector3, scars: Array[Dictionary]) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(feet.size())
	for i in feet.size():
		out[i] = left_of(Scars.stump_m(scars, origin + feet[i])) if not scars.is_empty() else 0
	return out


## Works out on a worker what is left of every body of [param tree] that [param scar] goes through, and hands each to [param each] (its
## piece, method felled's answer) on the main thread.
static func follow(tree: SceneTree, scar: Dictionary, each: Callable = fell_more) -> void:
	var scars := Scars.near(str(scar.body), scar.middle, FELL_M)
	var through: Array[Dictionary] = [scar]
	var pieces: Array = []
	for node in tree.get_nodes_in_group(GROUP):
		pieces.append_array(pieces_near(node as StaticBody3D, through))
	if pieces.is_empty():
		return
	WorkerThreadPool.add_task(func() -> void:
		for piece: Array in pieces:
			var down := felled(piece[2], piece[1], scars)
			(func() -> void:
				if is_instance_valid(piece[0]) and Scars.holds(scar):  # else it grew meanwhile, and was followed again
					each.call(piece[0], down)).call_deferred())


## Fells those of [param piece]'s trunks that are [param down]. Worked out a moment ago, while a ship may have broken others: it puts
## none back.
static func fell_more(piece: StaticBody3D, down: PackedByteArray) -> void:
	var cut: PackedByteArray = piece.get_meta(CUT, PackedByteArray())
	for i in cut.size():
		if cut[i] != 0 and (down[i] == 0 or cut[i] < down[i]):
			down[i] = cut[i]
	set_felled(piece, down)


## Every trunk [param scar] goes through becomes at once what the scars say: for one that is over, or gone (its trees stand again).
static func settle(tree: SceneTree, scar: Dictionary) -> void:
	var left := Scars.near(str(scar.body), scar.middle, FELL_M)
	var through: Array[Dictionary] = [scar]
	for node in tree.get_nodes_in_group(GROUP):
		for piece: Array in pieces_near(node as StaticBody3D, through):
			var down := felled(piece[2], piece[1], left)
			(func() -> void:
				if is_instance_valid(piece[0]):  # else its ground went away meanwhile
					set_felled(piece[0], down)).call_deferred()


## A trunk broken [param stump_m] up (NovaScars.stump_m) as [method felled] says it.
static func left_of(stump_m: float) -> int:
	return 0 if stump_m == INF else clampi(floori(stump_m), 1, 255)


## Puts out of the way the colliders of [param piece] that are [param down] (felled's) or that the wind has thrown down (BLOWN), cuts
## short those a stump is left of, and puts back the others; a rock stays where it is. Returns how many changed.
static func set_felled(piece: StaticBody3D, down: PackedByteArray) -> int:
	var turned: Array[int] = []
	var owners := piece.get_shape_owners()
	var blown: PackedByteArray = piece.get_meta(BLOWN, PackedByteArray())
	var cut: PackedByteArray = piece.get_meta(CUT, PackedByteArray())
	cut.resize(owners.size())
	var short: Array[int] = []
	var holds: PackedFloat32Array = piece.get_meta(&"holds", PackedFloat32Array())
	for i in mini(owners.size(), down.size()):
		if i < holds.size() and holds[i] == INF:
			continue
		if (down[i] == 1 or (i < blown.size() and blown[i] == 1)) != piece.is_shape_owner_disabled(owners[i]):
			turned.append(owners[i])
		if maxi(down[i], 1) != maxi(cut[i], 1):
			short.append(i)
		cut[i] = down[i]
	piece.set_meta(CUT, cut)
	if turned.is_empty() and short.is_empty():
		return 0
	# Out of the world meanwhile: it is built again once, not once a shape.
	var parent := piece.get_parent() if piece.is_inside_tree() else null
	if parent != null:
		parent.remove_child(piece)
	for owner_id in turned:
		piece.shape_owner_set_disabled(owner_id, not piece.is_shape_owner_disabled(owner_id))
	for i in short:
		_shorten(piece, owners[i], cut[i])
	if parent != null:
		parent.add_child(piece)
	return turned.size() + short.size()


## Leaves [param high] (m) of the trunk of [param owner_id], or all of it (under 2). Its shape is shared: its place is pressed down.
static func _shorten(piece: StaticBody3D, owner_id: int, high: int) -> void:
	var at := piece.shape_owner_get_transform(owner_id)
	var wide := at.basis.x.length()
	var tall := high_of(piece.shape_owner_get_shape(owner_id, 0)) * wide
	at.basis.y = at.basis.y.normalized() * wide * (clampf(high / maxf(tall, 0.1), 0.01, 1.0) if high > 1 else 1.0)
	piece.shape_owner_set_transform(owner_id, at)


## How high a trunk's [param shape] goes over its foot (m, at scale 1), and [method half_wide] half its width.
static func high_of(shape: Shape3D) -> float:
	return _measured(shape).y


static func half_wide(shape: Shape3D) -> float:
	return _measured(shape).x


## [half its width, its top], measured once per shape. Any thread.
static func _measured(shape: Shape3D) -> Vector2:
	if shape.has_meta(&"trunk_size"):
		return shape.get_meta(&"trunk_size")
	var size := Vector2(0.3, 1.0)
	if shape is ConvexPolygonShape3D:
		size = Vector2.ZERO
		for p in (shape as ConvexPolygonShape3D).points:
			size = Vector2(maxf(size.x, maxf(absf(p.x), absf(p.z))), maxf(size.y, p.y))
	elif shape is CylinderShape3D or shape is CapsuleShape3D:
		size = Vector2(shape.radius, shape.height * 0.5)
	shape.set_meta(&"trunk_size", size)
	return size
