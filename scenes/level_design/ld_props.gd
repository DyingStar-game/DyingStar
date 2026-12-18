class_name LdProps
extends RefCounted
## The game's own networked objects standing in the sandbox — a crate, a truck from the spawn catalogue —
## as the level designers' tools see them: something to aim at (and delete), and a footprint on the map
## and on a plan's capture.
##
## Why not a physics ray: the sandbox stands at 1.5e11 m, where the client's physics rounds to
## kilometres, so a ray never met the truck in front of you. Here each prop is a box — its meshes'
## bounds, in its own frame — and the beam meets it analytically (LdAim), in the block's frame.

## Where a prop's box is kept once measured (its meshes do not change).
const BOX_META := &"ld_prop_box"
## The box of a prop with no mesh yet (still loading): a metre cube standing on its origin.
const FALLBACK_BOX := AABB(Vector3(-0.5, 0.0, -0.5), Vector3.ONE)


## The game's props standing in [param sandbox]: its networked children that are not the sandbox's own
## (plans, prefabs) nor a player.
static func of_sandbox(sandbox: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	if sandbox == null:
		return out
	for child in sandbox.get_children():
		if child is Node3D and is_game_prop(child):
			out.append(child as Node3D)
	return out


## True when [param node] is a networked object of the game, not one of the sandbox's own pieces.
static func is_game_prop(node: Node) -> bool:
	if node is LdPlan or node is LdPrefab or node is LdVolume or node is LdSandbox or node is Player:
		return false
	var sync := PropSync.of(node)
	return sync != null and sync.uuid != ""


## The box [param prop]'s meshes fill, in its own frame; measured once, then kept.
static func box_of(prop: Node3D) -> AABB:
	if prop.has_meta(BOX_META):
		return prop.get_meta(BOX_META)
	var box := AABB()
	var found := false
	var inv: Transform3D = prop.global_transform.affine_inverse()
	for node in prop.find_children("*", "MeshInstance3D", true, false):
		var mesh_node := node as MeshInstance3D
		if mesh_node.mesh == null:
			continue
		var b: AABB = (inv * mesh_node.global_transform) * mesh_node.get_aabb()
		box = b if not found else box.merge(b)
		found = true
	if not found:
		return FALLBACK_BOX
	prop.set_meta(BOX_META, box)
	return box


## What the beam can meet among [param sandbox]'s props, as LdAim.cast takes it: [{node, transform
## (block-local, centred on the box), size}].
static func aimables(sandbox: Node) -> Array:
	var out: Array = []
	for prop in of_sandbox(sandbox):
		var box: AABB = box_of(prop)
		out.append({"node": prop, "transform": prop.transform * Transform3D(Basis(), box.get_center()), "size": box.size})
	return out


## [param prop]'s outline on the floor, block-local metres (XZ): the hull of its box's corners.
static func footprint(prop: Node3D) -> PackedVector2Array:
	var box: AABB = box_of(prop)
	return LdShapes.hull_xz(prop.transform, box.get_center(), box.size)


## A short name for [param prop]: its spawn-catalogue label when it has one, else its node's.
static func name_of(prop: Node3D) -> String:
	var path: String = prop.scene_file_path
	for key in SpawnCatalog.ENTRIES:
		var entry: Dictionary = SpawnCatalog.ENTRIES[key]
		if str(entry.get("scene", "")) == path:
			return TranslationServer.translate(str(entry.get("label", key)))
	return str(prop.name)
