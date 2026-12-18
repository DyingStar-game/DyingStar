class_name PropDormancy
extends RefCounted
## Client: networked props far from the camera sleep. A sleeping prop stays in the tree, in props_list,
## under its parent, and replicates as before; only what costs is set aside:
##   - its body and areas leave the physics space (at 8e10 m every query of a monitoring area walks every
##     object in the space, whatever its layers: a depot's crates were 150 ms of physics a frame,
##     2026-10-23; see Shelf._client_set_in_space, which does it for stored crates within 4 m);
##   - its meshes are hidden (out of the renderer's culling) and drawn instead by a PropBatch, one
##     MultiMesh per mesh per place, shared with its sleeping neighbours (kind.batch_meshes);
##   - its id labels are hidden.
## It wakes when the camera comes within kind.near_m, when it moves (a replicated pose, a carry), when it
## leaves the tree (a reparent), and sleeps again past near_m + margin_m.
##
## Measured cause (2026-11-29, preprod base imported locally): 650 hauling crates, 216 mine rocks and 193
## shelves streaming into a village took the client from 22-35 to 8-12 fps; 4 078 Label3D, 796 bodies,
## 932 areas in the space.
##
## Which props: those whose PropSync names a PropDormancyKind (dormancy). Registered by NetworkAgent
## (server/client.gd) when it creates the prop, forgotten when it retires it.

## Every tracked prop is looked at once per VISIT_PERIOD_MS, a slice of them a frame.
const VISIT_PERIOD_MS := 500.0
## At most this much main-thread time (µs) a frame for the visits (a sleep or a wake is ~50-100 µs).
const BUDGET_USEC := 1500
## Side (m) of the cells a parent's sleeping props are batched by: a prop straight under the planet sits
## millions of metres from its origin, where a single-precision instance transform is off by metres; a
## holder at the cell's corner keeps them small, and a batch's bounds tight for culling.
const CELL_M := 64.0
## A prop that moved by more than this (m) while asleep is woken (its pose changed).
const MOVED_M := 0.01
const HOLDER_META := &"prop_dormancy_holder"

## One tracked prop.
class Entry:
	extends RefCounted
	## Untyped: a freed prop must be readable to be found freed.
	var prop = null
	var kind: PropDormancyKind = null
	var asleep: bool = false
	## While asleep: its pose and parent when it fell asleep, the meshes hidden, the slots drawing them,
	## the bodies and areas taken out of the space.
	var xform := Transform3D.IDENTITY
	var parent_id: int = 0
	var hidden: Array = []
	var slots: Array[PropBatch.Slot] = []
	var out_of_space: Array = []
	var on_exit: Callable
	## show_near_detail was called (the camera came within near_m once).
	var detailed: bool = false
	## Looked at once by the loop: until then nobody knows whether it will sleep.
	var visited: bool = false

static var _entries: Array[Entry] = []
static var _by_id: Dictionary = {}
## hash(holder instance id, mesh, material, shadow, layers, ranges) -> PropBatch.
static var _batches: Dictionary = {}
## (parent instance id, cell) -> holder Node3D.
static var _holders: Dictionary = {}
static var _cursor: int = 0
static var _running: bool = false
static var _last_ms: int = 0


## Track [param prop] if its PropSync names a dormancy kind. Client only; no-op on the server.
static func track(prop: Node) -> void:
	if not (prop is Node3D) or _is_server() or _by_id.has(prop.get_instance_id()):
		return
	var sync := PropSync.of(prop)
	if sync == null or sync.dormancy == null:
		return
	var entry := Entry.new()
	entry.prop = prop
	entry.kind = sync.dormancy
	if prop.has_method("hold_near_detail"):
		prop.hold_near_detail()  # its id labels written when the camera first comes near
	_entries.append(entry)
	_by_id[prop.get_instance_id()] = entry
	if not _running:
		_running = true
		_last_ms = Time.get_ticks_msec()
		PerfTasks.deferred("prop_dormancy:run", _run)


## Stop tracking [param prop] (retired: hidden, about to be freed): its batch instances go at once.
static func forget(prop: Node) -> void:
	if prop == null:
		return
	var entry: Entry = _by_id.get(prop.get_instance_id(), null)
	if entry == null:
		return
	_release(entry)
	_by_id.erase(prop.get_instance_id())
	_entries.erase(entry)


## Whether [param prop]'s near detail waits (its ground fringe, TerrainBlend): tracked, and asleep or not
## looked at yet. Paid when it is found awake (_visit).
static func defers_detail(prop: Node) -> bool:
	var entry: Entry = _by_id.get(prop.get_instance_id(), null) if prop != null else null
	return entry != null and (entry.asleep or not entry.visited)


static func is_asleep(prop: Node) -> bool:
	var entry: Entry = _by_id.get(prop.get_instance_id(), null) if prop != null else null
	return entry != null and entry.asleep


## How many props are tracked, and how many sleep.
static func counts() -> Vector2i:
	var asleep := 0
	for entry in _entries:
		if entry.asleep:
			asleep += 1
	return Vector2i(_entries.size(), asleep)


static func _is_server() -> bool:
	return OS.has_feature("dedicated_server") or GameOrchestrator.is_server()


static func _run() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	while tree != null and not _entries.is_empty():
		await tree.process_frame
		var tok: int = ClientPerf.scope_begin()
		var camera: Camera3D = tree.root.get_camera_3d()
		var now := Time.get_ticks_msec()
		var count := clampi(ceili(_entries.size() * (now - _last_ms) / VISIT_PERIOD_MS), 1, _entries.size())
		_last_ms = now
		if camera != null:
			visit_some(count, camera.global_position, Time.get_ticks_usec() + BUDGET_USEC)
		ClientPerf.scope_end("dorm:loop", tok)
		if ClientPerf.enabled and Engine.get_process_frames() % 60 == 0:
			var c := counts()
			ClientPerf.gauge("dorm_tracked", c.x)
			ClientPerf.gauge("dorm_asleep", c.y)
			ClientPerf.gauge("dorm_batches", _batches.size())
	_running = false
	_cursor = 0


## Look at up to [param count] tracked props from the camera at [param eye], until [param deadline_usec].
## Public for the tests, which drive it by hand.
static func visit_some(count: int, eye: Vector3, deadline_usec: int = 0) -> void:
	for _i in count:
		if _entries.is_empty():
			return
		if _cursor >= _entries.size():
			_cursor = 0
		var entry := _entries[_cursor]
		if not is_instance_valid(entry.prop):
			_release(entry)
			_entries.remove_at(_cursor)
			_by_id.erase(_by_id.find_key(entry))
			continue
		_cursor += 1
		_visit(entry, eye)
		if deadline_usec > 0 and Time.get_ticks_usec() > deadline_usec:
			return


static func _visit(entry: Entry, eye: Vector3) -> void:
	var prop := entry.prop as Node3D
	if not prop.is_inside_tree():
		return
	entry.visited = true
	var d := prop.global_position.distance_to(eye)
	if d < entry.kind.near_m and not entry.detailed and prop.has_method("show_near_detail"):
		entry.detailed = true
		prop.show_near_detail()
	if entry.asleep:
		var parent := prop.get_parent()
		if d < entry.kind.near_m or parent == null or parent.get_instance_id() != entry.parent_id \
				or prop.transform.origin.distance_to(entry.xform.origin) > MOVED_M \
				or not prop.transform.basis.is_equal_approx(entry.xform.basis):
			_wake(entry)
	elif d > entry.kind.near_m + entry.kind.margin_m and _may_sleep(prop):
		_sleep(entry)
	if not entry.asleep:
		var fringe := prop.get_node_or_null(^"TerrainBlend") as TerrainBlend
		if fringe != null and fringe.owed:
			fringe.measure_owed()  # put off while it slept (TerrainBlend._run_schedule)


## Whether [param prop] may sleep: shown (a retired prop is hidden), held by no player, and still (its
## PropSync processes while it is carried, rides, glides or watches a landing).
static func _may_sleep(prop: Node3D) -> bool:
	if not prop.visible or prop.get_parent() is Player:
		return false
	var sync := PropSync.of(prop)
	return sync == null or not sync.is_processing()


static func _sleep(entry: Entry) -> void:
	var prop := entry.prop as Node3D
	var tok: int = ClientPerf.scope_begin()
	entry.asleep = true
	entry.xform = prop.transform
	entry.parent_id = prop.get_parent().get_instance_id()
	entry.hidden.clear()
	entry.slots.clear()
	entry.out_of_space.clear()
	var holder: Node3D = null  # made on the first mesh a batch draws: one per prop, not per mesh
	for gi in own_geometry(prop):
		if not gi.is_visible_in_tree():
			continue  # nothing shown, nothing to stand for
		if gi is Label3D:
			_hide(entry, gi)  # an id label, readable within arm's reach only
			continue
		if not entry.kind.batch_meshes:
			continue
		var draw := _draw_of(prop, gi)
		if draw.is_empty():
			continue  # its own mesh keeps drawing it
		if holder == null:
			holder = _holder_for(prop)
		var batch := _batch_for(holder, gi, draw)
		entry.slots.append(batch.add_instance(batch.global_transform.affine_inverse() * gi.global_transform))
		_hide(entry, gi)
	for body in own_bodies(prop):
		if PhysicsServer3D.body_get_space(body.get_rid()).is_valid() if body is PhysicsBody3D \
				else PhysicsServer3D.area_get_space(body.get_rid()).is_valid():
			_set_space(body, RID())
			entry.out_of_space.append(body)
	entry.on_exit = _on_tree_exiting.bind(entry)
	prop.tree_exiting.connect(entry.on_exit)
	ClientPerf.scope_end("dorm:sleep", tok)


static func _wake(entry: Entry) -> void:
	var tok: int = ClientPerf.scope_begin()
	var prop := entry.prop as Node3D
	var space: RID = prop.get_world_3d().space if prop.is_inside_tree() else RID()
	for body in entry.out_of_space:
		if is_instance_valid(body) and (body as Node).is_inside_tree():
			_set_space(body, space)
	_release(entry)
	ClientPerf.scope_end("dorm:wake", tok)


## Leaving the tree (a reparent, a carry, the end): awake at once, so its next parent gets a normal prop.
## Entering the tree again puts its bodies back in the space on its own.
static func _on_tree_exiting(entry: Entry) -> void:
	entry.out_of_space.clear()
	_release(entry)


## Show the hidden meshes, give back the slots, forget the sleep.
static func _release(entry: Entry) -> void:
	for gi in entry.hidden:
		if is_instance_valid(gi) and (gi as GeometryInstance3D).is_inside_tree():
			RenderingServer.instance_set_visible((gi as GeometryInstance3D).get_instance(), (gi as GeometryInstance3D).is_visible_in_tree())
	entry.hidden.clear()
	for slot in entry.slots:
		if is_instance_valid(slot.batch):
			var batch := slot.batch
			batch.remove_instance(slot)
			if batch.count() == 0:
				_batches.erase(_batches.find_key(batch))
	entry.slots.clear()
	entry.out_of_space.clear()
	if entry.on_exit.is_valid() and is_instance_valid(entry.prop) and (entry.prop as Node).tree_exiting.is_connected(entry.on_exit):
		(entry.prop as Node).tree_exiting.disconnect(entry.on_exit)
	entry.on_exit = Callable()
	entry.asleep = false


## Hidden from the renderer only: the node's own visible flag is left alone, so whatever owns it (a plate
## shown with its content, a shelf dressing its crates' labels) keeps its say when the prop wakes.
static func _hide(entry: Entry, gi: GeometryInstance3D) -> void:
	RenderingServer.instance_set_visible(gi.get_instance(), false)
	entry.hidden.append(gi)


static func _set_space(body: CollisionObject3D, space: RID) -> void:
	if body is PhysicsBody3D:
		PhysicsServer3D.body_set_space(body.get_rid(), space)
	else:
		PhysicsServer3D.area_set_space(body.get_rid(), space)


## The meshes of [param prop] itself: below it, never into another networked prop (a shelf's crates)
## nor into a batch holder.
static func own_geometry(prop: Node) -> Array[GeometryInstance3D]:
	var out: Array[GeometryInstance3D] = []
	_collect_own(prop, out, true)
	return out


## The bodies and areas of [param prop] itself (the prop when it is one, and those below it), never
## another networked prop's.
static func own_bodies(prop: Node) -> Array[CollisionObject3D]:
	var out: Array[CollisionObject3D] = []
	if prop is CollisionObject3D:
		out.append(prop)
	_collect_own(prop, out, false)
	return out


static func _collect_own(node: Node, out: Array, geometry: bool) -> void:
	for child in node.get_children():
		if child.has_meta(HOLDER_META) or PropSync.of(child) != null:
			continue
		if geometry and child is GeometryInstance3D and not (child is PropBatch):
			out.append(child)
		elif not geometry and child is CollisionObject3D:
			out.append(child)
		_collect_own(child, out, geometry)


## What a batch draws for [param gi] of [param prop]: {mesh, material}, or {} when it cannot stand for it
## (no mesh, a material of its own on one surface, a CSG the prop does not offer to draw).
static func _draw_of(prop: Node, gi: GeometryInstance3D) -> Dictionary:
	if prop.has_method("dormancy_draw"):
		var offered: Dictionary = prop.dormancy_draw(gi)  # a rock: its far look, shared by its kind
		if not offered.is_empty():
			return offered
	if gi is MeshInstance3D:
		var mi := gi as MeshInstance3D
		if mi.mesh == null or mi.skeleton != NodePath("") and mi.get_node_or_null(mi.skeleton) is Skeleton3D:
			return {}
		for i in mi.get_surface_override_material_count():
			if mi.get_surface_override_material(i) != null:
				return {}
		return {"mesh": mi.mesh, "material": mi.material_override}
	return {}


## The batch of [param holder] (a prop's place, _holder_for) for [param gi]'s mesh and look, made on first
## use. Keyed by a hash of what makes the look: ~1 000 meshes to batch as a depot's crates fall asleep.
static func _batch_for(holder: Node3D, gi: GeometryInstance3D, draw: Dictionary) -> PropBatch:
	var material: Material = draw.get("material")
	var pair: Array = CratePlate.paper_pair(material)
	var look: Material = pair[0] if not pair.is_empty() else material
	var what := [holder.get_instance_id(), (draw["mesh"] as Mesh).get_instance_id(),
		look.get_instance_id() if look != null else 0, gi.cast_shadow, gi.layers,
		gi.visibility_range_begin, gi.visibility_range_end]
	var key := hash(what)
	var batch = _batches.get(key)
	while is_instance_valid(batch) and not (batch as PropBatch).is_queued_for_deletion():
		if (batch as PropBatch).look == what:
			return batch
		key = hash([key])  # another look with the same hash: the next slot
		batch = _batches.get(key)
	var made := PropBatch.new()
	made.name = "Batch%d" % holder.get_child_count()
	made.dress(draw["mesh"], look, gi)  # a plate's batch: the blank paper, switched by its Photocell
	made.look = what
	holder.add_child(made)
	if not pair.is_empty():
		made.pair = pair
		made.add_child(Photocell.new())  # backlit at dusk, like the plates it stands for
	_batches[key] = made
	return made


## The holder of [param prop]'s parent's cell: a plain Node3D at the cell's corner, in the parent's frame.
static func _holder_for(prop: Node3D) -> Node3D:
	var parent := prop.get_parent() as Node3D
	var cell := Vector3i((prop.position / CELL_M).floor())
	var key := "%d|%s" % [parent.get_instance_id(), cell]
	var holder = _holders.get(key)
	if is_instance_valid(holder) and not (holder as Node).is_queued_for_deletion():
		return holder
	var made := Node3D.new()
	made.name = "PropBatches_%d_%d_%d" % [cell.x, cell.y, cell.z]
	made.set_meta(HOLDER_META, true)
	made.add_to_group(TerrainBlend.NO_FRINGE_GROUP)  # the parent's fringe is for its own walls
	made.position = Vector3(cell) * CELL_M
	parent.add_child(made)
	_holders[key] = made
	return made
