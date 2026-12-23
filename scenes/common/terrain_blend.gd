## Tells the ground fringe where the ground is.
##
## One half of a pair, the split SurfaceProbe/SurfaceSounds already uses here: this side answers
## "where is the ground under this object, and what colour is it"; terrain_blend.gdshader answers
## "how do I paint a fringe". They meet on three per-instance values and nothing else. This file
## never computes a colour ramp and the shader never hears the word "planet".
##
## Client-only: the fringe is visual, so a dedicated server returns immediately and keeps its frame
## for the simulation.
##
## Costs NOTHING per frame. Both callbacks are switched off in _ready(), and the work happens only
## at the transitions -- prop_sync.gd:78-80 measured that with many props "even an early-return per
## prop per frame is measurable in the profiler".
class_name TerrainBlend
extends Node

## Height of the fringe in metres, measured up from the ground: its mean, the noise of the material
## (blend_noise_strength, terrain_blend.tres) swings it by that share around it. Higher = the ground's
## texture climbs further up the walls; at 0.9 it reached a third of a home's wall (2026-11-28).
@export var height: float = 0.4

## Hard ceiling on the fringe as a FRACTION of the object's own height along the planetary up.
##
## Without it, `height` swallows anything shorter than itself: a 0.4 m band on a 0.3 m crate covers
## the whole thing, and crates, pallets and small rocks came out as solid blocks of ground texture.
## A wall gets the full band; a crate gets one proportionate to it.
@export var max_height_ratio: float = 0.3

## Above this clearance the object is not resting on the ground, so it gets no fringe: a carried
## crate, one riding a truck bed, a rock knocked loose. Measured from the object's LOWEST point.
@export var grounded_clearance: float = 0.6

## Used when the biome cannot be sampled. Deliberately the same value planet_data.sample_biome_at()
## falls back to, so a missing sample looks like the terrain's own default rather than a stray tint.
@export var fallback_color: Color = Color(0.45, 0.35, 0.25)



# The fringe material for the ground under this object, resolved on each refresh.
var _mat: ShaderMaterial = null
var _band: float = 0.0
var _enabled: bool = true
## Which re-measure chain is the live one (_refresh_when_posed): an older one stops at its next step.
var _measure_chain: int = 0
## A measure came due while the object slept far from the camera (PropDormancy): made when it wakes.
var owed: bool = false
## Measured again this long (s) after the first measure: the terrain tiles under a building stream in
## after it appears, and its pad is re-seated when a neighbour's level changes. Measured once, a
## building that arrived first kept no fringe, or one painted up its wall (2026-10-13).
const REMEASURE_S: Array[float] = [2.0, 10.0]
## client.ini debug_fringe_probe=true: one "[FringeProbe]" line per measure (object, clearance over
## the drawn ground and over the raw relief, band, outcome).
static var _probe_on: bool = ClientConfig.get_bool("debug_fringe_probe", false)
var _grounded: bool = false
var _targets: Array[GeometryInstance3D] = []


func _enter_tree() -> void:
	# A reparent (carry / drop / bed-settle) takes the whole prop out of the tree and back in, so
	# this fires exactly when "is it still on the ground" may have changed. Same mechanism
	# prop_sync.gd:65-73 relies on -- which is why PropSync needs no knowledge of this component.
	if Engine.is_editor_hint():
		return
	_targets.clear()
	_refresh_when_posed()


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	set_process(false)
	set_physics_process(false)


## Re-measure the ground under this object and push the result to the renderer.
func refresh() -> void:
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	if _is_server():
		return
	# The ablation clears rather than just skipping, so a component declared in a scene is silenced
	# too -- otherwise the measurement would still carry the fringes nobody asked to keep.
	if _ablated():
		_clear()
		return
	# A mesh of the list gone since it was collected: the object changed its own meshes (a mined rock swaps
	# its CSG for a MeshInstance3D and back on each cut), so the list is collected again, new meshes and all.
	if _targets.is_empty() or _lost_a_target():
		_collect_targets()
	var planet: Planet = _planet()
	if planet == null or _targets.is_empty():
		_clear()
		return

	var up: Vector3 = _up_at(planet, _targets[0].global_position)
	# ONE pass over the bounds. The lowest corner and the object's height used to be two separate
	# walks over the same boxes.
	var b: Dictionary = _bounds_along(up)
	var low: Vector3 = b["point"]
	# The band never swallows its object: whichever is smaller of the wanted height and a fraction
	# of the object's own height. A 0.4 m band on a 0.3 m crate covers the whole thing.
	_band = minf(height, maxf(b["high"] - b["low"], 0.0) * max_height_ratio)

	# Measured from the object's LOWEST point, never its origin: a rock's origin sits at its centre,
	# so measuring from there would call a resting rock airborne. Over the ground as DRAWN: the pad a
	# building is seated on and the road beds (carved_surface_dist), not the raw relief, which sits
	# metres above or below a pad: no fringe on a raised pad, a band up the wall on a cut one.
	if planet.planet_data == null:  # the planet's data not assigned yet: nothing to measure against
		_clear()
		return
	var drawn_r: float = planet.planet_data.carved_surface_dist(planet.local_dir_of(low))
	var clearance: float = planet.global_position.distance_to(low) - drawn_r
	if _probe_on:
		print("[FringeProbe] %s clearance %.2f m over the drawn ground (%.2f over the raw relief), band %.2f m -> %s" % [
			get_parent().name, clearance, planet.surface_altitude_of(low), _band,
			"fringe" if _enabled and clearance <= grounded_clearance and _band > 0.0 else "none"])
	if not _enabled or clearance > grounded_clearance or _band <= 0.0:
		_clear()
		return

	var ground: Vector3 = low - up * clearance
	# A terrain sample can be far off -- a tile not yet streamed, a LOD approximation. If it puts
	# the ground ABOVE the top of the object, it is simply wrong, and believing it would read every
	# vertex as below ground and paint the whole object in sand. Its own lowest point is never absurd.
	if ground.dot(up) > b["high"]:
		ground = low

	# ONE conversion for the whole refresh. local_dir_of documents itself as THE single conversion
	# -- it was once written at three call sites with two different formulas -- and it was being run
	# three times here on the same point.
	var dir: Vector3 = planet.local_dir_of(ground)
	# With the ground point's distance from the centre: on a Nova ground, the patch of gravel or regolith
	# lying right there is the one the band copies.
	_apply(planet, _up_at(planet, ground), ground,
			GroundLook.at(planet.planet_data, dir, fallback_color, planet.global_position.distance_to(ground)))


## Turn the fringe on or off for this object without removing the component.
func set_enabled(on: bool) -> void:
	if _enabled == on:
		return
	_enabled = on
	refresh()


## True while the object is close enough to the ground to wear a fringe.
func is_grounded() -> bool:
	return _grounded


## Autoloads reached through the tree rather than by name.
##
## Naming them directly (GameOrchestrator, ClientPerf) is what the rest of the project does, and it
## reads better -- but it makes this file fail to COMPILE wherever the autoloads are absent, which
## includes the headless runner GUT uses. A class that does not compile has no static methods, so
## every test of this file failed before running a single assert, and gdlint is blind to it.
static func _is_server() -> bool:
	var go: Node = _autoload("GameOrchestrator")
	return go != null and go.is_server()


static func _ablated() -> bool:
	var perf: Node = _autoload("ClientPerf")
	return perf != null and perf.ablate_ground_fringe


static func _autoload(singleton: String) -> Node:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null or loop.root == null:
		return null
	return loop.root.get_node_or_null(NodePath(singleton))


## The ground plane a mesh's shader needs, expressed in that mesh's MODEL space, so that
## dot(VERTEX, xyz) + w is the height of a vertex above the ground IN WORLD METRES.
##
## xyz is the TRANSPOSE of the basis applied to up, not the normalised inverse. The height of a
## vertex is up . (B.v + t - ground), whose derivative in v is exactly B-transpose . up -- and that
## form stays correct under a NON-UNIFORM scale, where the intuitive "normalised inverse, then
## multiply by the scale along up" is not. With B = diag(1, 2, 1) and up = (1, 1, 0)/sqrt(2) the
## exact plane normal is (0.707, 1.414, 0) and the intuitive one gives (1.131, 0.566, 0): a factor
## 2.5 out on one component, which is a rock stretched for variety. The basis already carries the
## scale, so the shader has no factor left to apply and never needs MODEL_MATRIX at all.
##
## Static and pure on purpose. This is the half that can be wrong in a way nothing would ever
## report -- a bad plane does not raise, it paints the fringe in the wrong place or paints a whole
## wall. Keeping it free of Planet, of the tree and of the GPU is what lets a test pin this
## arithmetic against the shader's own, which is the only way the two stay in agreement.
static func plane_for(xform: Transform3D, up_world: Vector3, ground_world: Vector3) -> Vector4:
	var n: Vector3 = xform.basis.transposed() * up_world
	var base_local: Vector3 = xform.affine_inverse() * ground_world
	return Vector4(n.x, n.y, n.z, -base_local.dot(n))


## Give `prop` a ground fringe, unless it already has one or is something that should not wear one.
##
## Called from the ONE place every networked prop is instantiated (server/client.gd), so a prop
## added to the registry tomorrow inherits the fringe with no code change at all -- where putting a
## node in each scene would mean editing dozens of .tscn and still missing every future one.
##
## A scene may carry its OWN TerrainBlend node when it wants different settings: that one is found
## here and left untouched, so the automatic path never overrides a deliberate one.
static func attach_to(prop: Node) -> void:
	if prop == null or Engine.is_editor_hint():
		return
	if _is_server() or _ablated():
		return
	if not wants_fringe(prop):
		return
	for child in prop.get_children():
		if child is TerrainBlend:
			return
	var tb := TerrainBlend.new()
	tb.name = "TerrainBlend"
	prop.add_child(tb)


## Whether an object should wear a fringe at all.
##
## Vehicles are out: they DRIVE, and the band is measured when an object settles rather than every
## frame, so a truck would carry a strip of sand from wherever it was last parked. Carried crates
## need no such rule -- leaving the ground already removes their fringe (see refresh()), and they
## get it back when they come to rest.
static func wants_fringe(prop: Node) -> bool:
	# Planets are networked props too -- measured: the component attached to Tarsis3 itself and
	# walked 413 meshes to conclude it was "off the ground" by 308 570 km. A celestial body is the
	# thing others rest ON; it can never rest on anything.
	if prop is Planet:
		return false
	# Players and NPCs are never fringed: they walk. Reached here only if something attaches one
	# directly -- the tree-walk above already refuses to cross into them.
	if prop is Player:
		return false
	# A shelf stands on the floor of a hall, where a fringe of ground has no business, and a depot has 193
	# of them: measured three times each (carved_surface_dist, ~2 ms), they were 10-20 ms of every frame
	# of the wave when a depot came within reach, and went on for 12 s after it (2026-11-06).
	if prop is Shelf:
		return false
	# Vehicles DRIVE, and the band is measured when an object settles rather than every frame, so a
	# truck would carry a strip of sand from wherever it was last parked. Carried crates need no
	# such rule: leaving the ground already removes their fringe, and it returns when they settle.
	return not (prop is Vehicle)


# -- internals ----------------------------------------------------------------------------------

func _refresh_when_posed() -> void:
	# The object has NO pose yet at _enter_tree. PropSync applies spawn_position in _ready, and a
	# networked prop usually receives its transform through client_channel_data_update BEFORE it is
	# ever added to the tree -- the trap that once spawned the depot crate under the screen. Measure
	# now and we would read the parent's origin, find a huge clearance, and call a resting object
	# airborne. Two frames is empirical: it is after _ready and after the first replication pass.
	# One chain at a time: entering the tree again (a reparent) starts a new one and ends the old.
	_measure_chain += 1
	if _held_off_ground():
		_clear()  # stored on a shelf, riding a vehicle, in someone's hands: no ground under it to meet
		return
	_schedule_measure(0.0, 0, Engine.get_process_frames() + 2)


## Whether the object is held by something that keeps it off the ground: a shelf (a depot stores
## hundreds of crates, each measured three times as it streamed in: 218 live Timers and 10-28 ms frames
## in the 2026-11-29 preprod log), a vehicle's bed, a carrier. Its fringe returns when it is set down.
func _held_off_ground() -> bool:
	var prop := get_parent()
	var n: Node = prop.get_parent() if prop != null else null
	while n != null and not (n is Planet):
		if n is Shelf or n is Vehicle or n is Player:
			return true
		n = n.get_parent()
	return false


## Whether the object lies in a mine's air, deep enough to see no sky: the planet's ground is hundreds of
## metres over it. That reads as a clearance far UNDER grounded_clearance, so refresh() took it for an object
## sunk in the ground and painted the surface's soil on it, a second pass on each of its meshes: a mine's
## ~400 blocks, three measures of 0.8 ms each, were 4-5 ms of every frame for 30 s (prod log 2026-12-22).
func _down_a_mine() -> bool:
	var prop := get_parent() as Node3D
	return prop != null and MineSite.underground_at(prop.global_position) > 0.5


## PropDormancy, the object awake again: the measure put off while it slept, and its re-measures.
func measure_owed() -> void:
	owed = false
	_refresh_when_posed()


## Due measures of every TerrainBlend, sorted by due time: [due msec, earliest frame, blend, chain,
## step]. ONE loop runs them, under MEASURE_BUDGET_USEC a frame, instead of a coroutine and two child
## Timers per object. Untyped: a freed blend is dropped when met.
static var _schedule: Array = []
static var _scheduling: bool = false
## At most this much main-thread time (µs) a frame for the measures due (carved_surface_dist is ~2 ms
## each on a village's ground): a wave of props is measured over a few frames, not in one.
const MEASURE_BUDGET_USEC := 2500


## Measure in [param delay_s] seconds, no earlier than [param frame]: step [param step] of the chain.
func _schedule_measure(delay_s: float, step: int, frame: int) -> void:
	var entry: Array = [Time.get_ticks_msec() + int(delay_s * 1000.0), frame, self, _measure_chain, step]
	var at: int = _schedule.bsearch_custom(entry, func(a: Array, b: Array) -> bool: return a[0] < b[0], false)
	_schedule.insert(at, entry)
	if not _scheduling:
		_scheduling = true
		PerfTasks.deferred("terrain_blend:schedule", _run_schedule)


static func _run_schedule() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	while tree != null and not _schedule.is_empty():
		await tree.process_frame
		var tok: int = ClientPerf.scope_begin()
		var start: int = Time.get_ticks_usec()
		var now: int = Time.get_ticks_msec()
		var frame: int = Engine.get_process_frames()
		var i := 0
		while i < _schedule.size():
			var entry: Array = _schedule[i]
			if entry[0] > now:
				break
			if entry[1] > frame:
				i += 1  # due, but not two frames old yet
				continue
			_schedule.remove_at(i)
			var blend = entry[2]
			if not is_instance_valid(blend):
				continue
			var tb := blend as TerrainBlend
			if tb._measure_chain != entry[3] or not tb.is_inside_tree():
				continue  # a newer chain (reparent) replaced this one, or it left
			if PropDormancy.defers_detail(tb.get_parent()):
				# Asleep far off, drawn by a batch that wears no fringe: measured when it wakes. A depot's
				# crates and a mine's blocks took the whole budget of every frame as they streamed in.
				tb.owed = true
				continue
			if tb._down_a_mine():
				tb._clear()  # and no re-measure: brought up again, it is reparented and starts a new chain
				continue
			var one: int = ClientPerf.scope_begin()
			tb.refresh()
			ClientPerf.scope_end("fringe:refresh", one)  # one per measure: the hit count is the count
			var step: int = entry[4]
			if step < REMEASURE_S.size():
				tb._schedule_measure(REMEASURE_S[step], step + 1, 0)
			if Time.get_ticks_usec() - start > MEASURE_BUDGET_USEC:
				break
		ClientPerf.scope_end("fringe:measure", tok)
	_scheduling = false


## Take the fringe off every mesh. Dropping the overlay rather than leaving it at zero height is
## what makes an ungrounded object cost NOTHING: no overlay is no extra pass at all.
func _clear() -> void:
	_grounded = false
	for gi in _targets:
		if is_instance_valid(gi) and GroundLook.is_ours(gi.material_overlay):
			gi.material_overlay = null


func _apply(planet: Planet, up: Vector3, ground: Vector3, look: GroundLook) -> void:
	_grounded = true
	if look.material == null:
		_clear()
		return
	# The box each mesh is judged against, in its holder's frame (box_owner_of): what tells an outer wall
	# from an inner one (blend_box_x).
	var root := get_parent() as Node3D
	var holders: Array[Node3D] = []
	for gi in _targets:
		holders.append(box_owner_of(gi, root) if is_instance_valid(gi) else null)
	var boxes: Dictionary = _boxes(holders)
	# The local frame the textures are read along, anchored to the planet (blend_tan1).
	var bp: Basis = planet.global_basis.orthonormalized()
	var up_p: Vector3 = (bp.inverse() * up).normalized()
	var tangents: Array[Vector3] = local_tangents(up_p)
	for i in _targets.size():
		var gi: GeometryInstance3D = _targets[i]
		if not is_instance_valid(gi):
			continue
		# Expressed in this instance's MODEL space, where coordinates are small and float32 is
		# exact. Nothing crossing to the GPU is a world position: the planet sits ~1e11 m from the
		# origin on the client, which a shader float cannot hold.
		var plane: Vector4 = plane_for(gi.global_transform, up, ground)
		if _lowest_height(gi, plane) > _band:
			# Entirely above the band -- a roof, an upper floor, a window. Skipping it removes a
			# whole transparent draw call, and on a building most meshes are in this case.
			if GroundLook.is_ours(gi.material_overlay):
				gi.material_overlay = null
			continue
		gi.material_overlay = look.material
		gi.set_instance_shader_parameter(&"blend_plane", plane)
		gi.set_instance_shader_parameter(
				&"blend_ground_color", Vector3(look.tint.r, look.tint.g, look.tint.b))
		gi.set_instance_shader_parameter(&"blend_height", _band)
		gi.set_instance_shader_parameter(&"blend_detail_uv", look.detail)
		gi.set_instance_shader_parameter(&"blend_nova_where", look.nova_where)
		var holder_xf: Transform3D = holders[i].global_transform
		var box: AABB = boxes[holders[i]]
		var box_x: Vector3 = holder_xf.basis.x
		var box_z: Vector3 = holder_xf.basis.z
		gi.set_instance_shader_parameter(&"blend_center", gi.to_local(holder_xf * box.get_center()))
		var inv: Basis = gi.global_basis.inverse()
		gi.set_instance_shader_parameter(&"blend_box_x", box_axis(inv, box_x, box.size.x * 0.5 * box_x.length()))
		gi.set_instance_shader_parameter(&"blend_box_z", box_axis(inv, box_z, box.size.z * 0.5 * box_z.length()))
		var origin_p: Vector3 = bp.inverse() * (gi.global_position - planet.global_position)
		gi.set_instance_shader_parameter(&"blend_tan1", anchor_row(gi.global_basis, bp * tangents[0], tangents[0], origin_p))
		gi.set_instance_shader_parameter(&"blend_tan2", anchor_row(gi.global_basis, bp * tangents[1], tangents[1], origin_p))
		gi.set_instance_shader_parameter(&"blend_up_anchor", fposmod(up_p.dot(origin_p), ANCHOR_WRAP_M))


## Two tangents of the local frame around [param up_p] (the planet's frame), a pure function of it: the same
## object measured twice reads its textures along the same axes, whatever the planet's spin did meanwhile.
static func local_tangents(up_p: Vector3) -> Array[Vector3]:
	var ref := Vector3.UP if absf(up_p.y) < 0.9 else Vector3.RIGHT
	var t1: Vector3 = ref.cross(up_p).normalized()
	return [t1, up_p.cross(t1).normalized()]


## The texture coordinate along one axis of the local frame, for a mesh of world basis [param basis] whose
## origin is [param origin_p] in the planet's frame: xyz = transpose(basis) * the axis in world space (so
## dot(VERTEX, xyz) is metres along it, like plane_for's), w = the origin's place along the axis in the planet's
## frame, wrapped every ANCHOR_WRAP_M -- the planet-anchored part, small enough for a shader's float32.
static func anchor_row(basis: Basis, axis_world: Vector3, axis_planet: Vector3, origin_p: Vector3) -> Vector4:
	var n: Vector3 = basis.transposed() * axis_world
	return Vector4(n.x, n.y, n.z, fposmod(axis_planet.dot(origin_p), ANCHOR_WRAP_M))


## One horizontal axis of the object's box in a mesh's model space ([param inv]: the inverse of its world
## basis): xyz the unit direction, w the half extent in model units along it ([param half_m] metres).
static func box_axis(inv: Basis, axis_world: Vector3, half_m: float) -> Vector4:
	var a: Vector3 = inv * axis_world.normalized()
	var l: float = a.length()
	if l < 1e-9:
		return Vector4.ZERO
	return Vector4(a.x / l, a.y / l, a.z / l, half_m * l)


## The node whose box tells the outer walls of [param node] from its inner ones (blend_box_x): [param node]
## or its nearest ancestor in BOX_GROUP, below [param root]; [param root] itself (the object's own root) when
## there is none. A building made of a row of containers is ONE object: judged against the whole building's
## box, the wall a container shares with its neighbour looked out of the building's nearest side, a facade's,
## and wore the band inside the home (2026-11-28). Pure.
static func box_owner_of(node: Node, root: Node3D) -> Node3D:
	var walk: Node = node
	while walk != null and walk != root:
		if walk is Node3D and walk.is_in_group(BOX_GROUP):
			return walk as Node3D
		walk = walk.get_parent()
	return root


## The bounds of the meshes each holder owns ([param holders]: one per target, box_owner_of), corners and
## all, in that holder's own frame: {holder: AABB}.
func _boxes(holders: Array[Node3D]) -> Dictionary:
	var boxes: Dictionary = {}
	for i in _targets.size():
		var gi: GeometryInstance3D = _targets[i]
		if not is_instance_valid(gi):
			continue
		var holder: Node3D = holders[i]
		var aabb: AABB = gi.get_aabb()
		var xf: Transform3D = holder.global_transform.affine_inverse() * gi.global_transform
		var box: AABB = boxes.get(holder, AABB(xf * aabb.position, Vector3.ZERO))
		for k in 8:
			box = box.expand(xf * aabb.get_endpoint(k))
		boxes[holder] = box
	return boxes


## Height above the ground of the lowest corner of `gi`, in metres. The height is affine in the
## vertex, so the AABB's support point along -n IS the minimum: this is exact, not a bound.
static func _lowest_height(gi: GeometryInstance3D, plane: Vector4) -> float:
	var n := Vector3(plane.x, plane.y, plane.z)
	var ab: AABB = gi.get_aabb()
	return n.dot(ab.position) + plane.w \
			+ minf(n.x * ab.size.x, 0.0) \
			+ minf(n.y * ab.size.y, 0.0) \
			+ minf(n.z * ab.size.z, 0.0)








## The object's bounds along the planetary up, in ONE walk over the meshes:
## `point` is its lowest corner, `low`/`high` its extent projected on `up`.
func _bounds_along(up: Vector3) -> Dictionary:
	var lo: float = INF
	var hi: float = -INF
	var point: Vector3 = Vector3.ZERO
	var box := AABB()
	var first := true
	for gi in _targets:
		if not is_instance_valid(gi):
			continue
		var aabb: AABB = gi.get_aabb()
		var xf: Transform3D = gi.global_transform
		for i in 8:
			var corner: Vector3 = xf * aabb.get_endpoint(i)
			var d: float = corner.dot(up)
			if d < lo:
				lo = d
				point = corner
			hi = maxf(hi, d)
			if first:
				box = AABB(corner, Vector3.ZERO)
				first = false
			else:
				box = box.expand(corner)
	if lo == INF:
		return {"point": Vector3.ZERO, "low": 0.0, "high": 0.0, "center": Vector3.ZERO}
	# The centre of the WHOLE object, which is what tells an outer wall from an inner one. A mesh's
	# own centre says nothing: an inner wall is perfectly centred on itself.
	return {"point": point, "low": lo, "high": hi, "center": box.get_center()}


func _up_at(planet: Planet, world_pos: Vector3) -> Vector3:
	# World-space radial. NOT local_dir_of(), which is the body-FIXED direction the heightmap is
	# keyed by: that one is right for sampling, and wrong as an up vector once the planet spins.
	var to_pos: Vector3 = world_pos - planet.global_position
	if to_pos.length() < 0.001:
		return Vector3.UP
	return to_pos.normalized()






## A last-resort guard against something absurd, NOT a size policy. It was briefly set to 64 and
## that was wrong: habitation buildings legitimately carry 113 to 253 meshes, and the cap silently
## took their fringe away. What actually keeps the cost down is elsewhere -- celestial bodies are
## refused by type, and every mesh whose bounds sit above the band is dropped before it is ever
## overlaid. The count of meshes FOUND buys one walk, once; only the meshes PAINTED cost per frame.
const MAX_MESHES: int = 512
## The planet-anchored texture coordinates wrap every this many metres: the tiling grid of the ground
## shaders (WRAP), which every tile size divides, so the wrap shows no seam.
const ANCHOR_WRAP_M: float = 8192.0
## A part of an object that never meets the ground -- the furniture inside a home -- is left out of
## the fringe, with all below it: each mesh the fringe dresses takes 16 slots of the shared instance
## uniform buffer, and a bed, a wardrobe and a bedside table in each of a village's 124 containers
## overflowed it ("Too many instances using shader instance variables", 2026-10-20).
const NO_FRINGE_GROUP := &"no_ground_fringe"
## A part of an object that is a box of its own -- one container of a row of homes -- is in this group: its
## meshes tell their outer walls from their inner ones against ITS box, not the whole object's (box_owner_of).
const BOX_GROUP := &"ground_fringe_box"


## Whether a mesh of the list was freed, or taken out of the object, since it was collected.
func _lost_a_target() -> bool:
	for gi in _targets:
		if not is_instance_valid(gi) or not gi.is_inside_tree():
			return true
	return false


func _collect_targets() -> void:
	_targets.clear()
	var body: Node3D = get_parent() as Node3D
	if body != null:
		_gather(body)
	if _targets.size() > MAX_MESHES:
		_targets.clear()


## Descend by hand rather than with find_children, because the walk has to STOP at a nested prop.
## A hangar standing on the capital's slab is its own object with its own TerrainBlend, and it needs
## its OWN ground plane: inheriting the city's would put its fringe at the terrain level, metres
## below the slab it actually rests on. Same for a crate sitting in a truck's bed.
func _gather(node: Node) -> void:
	for child in node.get_children():
		if child is TerrainBlend or child.is_in_group(NO_FRINGE_GROUP):
			continue
		# STOP at anything that is ANOTHER OBJECT -- not at anything that merely has a body.
		#
		# The rule exists because the frame is DERIVED FROM THE TREE here: a player standing in a
		# building is reparented under it, so without a stop the building's fringe walked into the
		# player and painted their legs, and the NPCs'. surface_probe.gd:299 learned the same
		# lesson and phrases it as "never cross into another physics body".
		#
		# But "any CollisionObject3D" is too wide, and briefly took the fringe off the spawn
		# habitations: their walls live in sub-scenes that carry bodies of their own. Those are
		# PIECES of the building, not other objects. What marks a genuine other object is that it
		# walks (a player, a vehicle) or that it is separately networked (its own PropSync).
		if child is Player or child is Vehicle or child is CharacterBody3D:
			continue
		if PropSync.of(child) != null:
			continue
		# GeometryInstance3D, not MeshInstance3D: rocks are CSGMesh3D and the city's ground and
		# roads are CSGBox3D, and CSGShape3D derives from GeometryInstance3D just the same.
		var gi := child as GeometryInstance3D
		if gi != null and _may_take(gi):
			var csg := gi as CSGShape3D
			# In a CSG tree only the ROOT is rendered; the children are brushes, so an overlay on
			# one of them would draw nothing at all.
			if csg == null or csg.is_root_shape():
				_targets.append(gi)
		_gather(child)


## A mesh that ALREADY wears an overlay is left strictly alone -- not claimed, and so never cleared
## either. There is only one overlay slot, and taking it would silently undo somebody's work: the
## cargo depot's floor (cargo_depot.tscn:120) gets its concrete that way, and so does
## crusher.tscn. Losing the fringe on two meshes is a much smaller price than a floor that quietly
## loses its material.
##
## For the depot floor this is the right answer anyway: a slab is the thing others rest ON, it has
## no business wearing a contact band across its whole surface.
func _may_take(gi: GeometryInstance3D) -> bool:
	return gi.material_overlay == null or GroundLook.is_ours(gi.material_overlay)


func _planet() -> Planet:
	var walk: Node = get_parent()
	while walk != null:
		if walk is Planet:
			return walk as Planet
		walk = walk.get_parent()
	return null
