class_name CsgBake
extends RefCounted
## The machines' CSG blockouts, drawn from meshes baked beside their scenes instead of being worked out
## by Godot every time one is instantiated.
##
## Why: Godot computes a CSG tree's booleans for EVERY instance, on the main thread, from the moment the
## scene is instantiated (in the tree or not), on the client and on the server alike, and shares nothing
## between two copies. A component dispenser is 29 CSG shapes, 13-16 ms; the garage's four dispensers and
## three vehicle terminals were ~90 ms of the frame it arrived in, the town hall's kiosks ~33 ms, the
## changing rooms' tool dispensers ~24 ms (headless probe, Xeon E5-2670, 2026-11-29).
##
## How: the scenes keep their CSG for editing. tools/bake_csg.tscn saves the mesh of each CSG root of the
## scenes in SCENES beside them (<scene>_csg/<node path>.res), with a signature of the CSG it came from.
## swap() is called right after a prop is instantiated (NetworkAgent, Server), before the frame's
## deferred calls run: each CSG root with a baked mesh is replaced by a MeshInstance3D of that mesh, and
## freed, which drops its pending computation. test_csg_bakes_current fails when a CSG changed and its
## mesh was not baked again. A CSG root with collision (use_collision) is left alone.
##
## The brand colour (AresBrand.wear paints the "brand_accent" CSG boxes): the bake keeps those faces in
## surfaces of their own, listed in the mesh's BRAND_META; wear paints those surfaces.

## The scenes baked by tools/bake_csg.tscn, and checked by test_csg_bakes_current.
const SCENES: Array[String] = [
	"res://scenes/_universe/structures/dispenser/component_dispenser.tscn",
	"res://scenes/_universe/structures/dispenser/tool_dispenser.tscn",
	"res://scenes/_universe/structures/dispenser/food_dispenser.tscn",
	"res://scenes/_universe/structures/dispenser/vehicle_terminal.tscn",
	"res://scenes/_universe/structures/missions/mission_kiosk.tscn",
	"res://scenes/_universe/structures/missions/mission_board.tscn",
]
## Meta of a baked mesh: the surfaces drawn in the brand's colour (indices).
const BRAND_META := &"brand_accent_surfaces"
## Meta of a baked mesh: signature() of the CSG it was baked from.
const SIGNATURE_META := &"csg_signature"
## Meta of the MeshInstance3D standing for a baked CSG root.
const BAKED_META := &"csg_baked"
const BRAND_GROUP := &"brand_accent"

## Loaded baked meshes by path, null when none was baked (looked up once).
static var _meshes: Dictionary = {}


## Where the mesh of the CSG root at [param node_path] of [param scene_path] is baked.
static func baked_path(scene_path: String, node_path: String) -> String:
	return "%s_csg/%s.res" % [scene_path.get_basename(), node_path.replace("/", "__")]


## The CSG roots of [param root] that belong to the scene [param root] is the root of (its owner is
## [param root]) and may be baked (bakeable). Those of sub-scenes belong to their own scene.
static func own_roots(root: Node) -> Array[CSGShape3D]:
	var out: Array[CSGShape3D] = []
	for node in root.find_children("*", "CSGShape3D", true, false):
		if node.owner == root and bakeable(node):
			out.append(node)
	return out


## Whether [param csg] is a CSG root that a baked mesh may stand for: not inside another CSG, without
## collision, and not a TerrainPad's footprint box (the pad reads that CSGBox3D, then drops it).
static func bakeable(csg: CSGShape3D) -> bool:
	var parent := csg.get_parent()
	return not (parent is CSGShape3D) and not (parent is TerrainPad) and not csg.use_collision


## Replace every baked CSG root under [param instance] (just instantiated, all its sub-scenes included)
## by a MeshInstance3D of its baked mesh. Call before the frame's deferred calls run: the CSG's own
## computation is queued from the instantiation on, and freeing it is what drops it.
static func swap(instance: Node) -> void:
	if instance == null:
		return
	for node in instance.find_children("*", "CSGShape3D", true, false):
		if not is_instance_valid(node) or not bakeable(node):
			continue
		var csg := node as CSGShape3D
		var scene_root: Node = csg.owner
		if scene_root == null or scene_root.scene_file_path == "":
			continue
		var mesh := _baked_mesh(baked_path(scene_root.scene_file_path, str(scene_root.get_path_to(csg))))
		if mesh != null:
			_replace(csg, mesh)


static func _baked_mesh(path: String) -> Mesh:
	if not _meshes.has(path):
		_meshes[path] = load(path) as Mesh if ResourceLoader.exists(path) else null
	return _meshes[path]


static func _replace(csg: CSGShape3D, mesh: Mesh) -> void:
	var parent := csg.get_parent()
	var stand_in := MeshInstance3D.new()
	var own_name := csg.name
	csg.name = "%s_csg" % own_name  # its name is the stand-in's: a NodePath to the blockout still finds it
	stand_in.name = own_name
	stand_in.mesh = mesh
	stand_in.transform = csg.transform
	stand_in.visible = csg.visible
	stand_in.layers = csg.layers
	stand_in.cast_shadow = csg.cast_shadow
	stand_in.material_override = csg.material_override
	stand_in.visibility_range_begin = csg.visibility_range_begin
	stand_in.visibility_range_end = csg.visibility_range_end
	stand_in.visibility_range_begin_margin = csg.visibility_range_begin_margin
	stand_in.visibility_range_end_margin = csg.visibility_range_end_margin
	stand_in.visibility_range_fade_mode = csg.visibility_range_fade_mode
	stand_in.set_meta(BAKED_META, true)
	for group in csg.get_groups():
		stand_in.add_to_group(group, true)
	parent.add_child(stand_in)
	parent.move_child(stand_in, csg.get_index())
	stand_in.owner = csg.owner
	# Whatever hangs inside the blockout and is not CSG (a logo placeholder, a light) moves over, where it
	# stood: its transform taken from the blockout's root down.
	for child in csg.find_children("*", "Node3D", true, false):
		if child is CSGShape3D or not (child.get_parent() is CSGShape3D):
			continue
		var at := Transform3D.IDENTITY
		var n: Node = child.get_parent()
		while n != csg:
			at = (n as Node3D).transform * at
			n = n.get_parent()
		var keep_owner: Node = child.owner
		var placed := at * (child as Node3D).transform
		child.get_parent().remove_child(child)
		stand_in.add_child(child)
		(child as Node3D).transform = placed
		child.owner = keep_owner
	parent.remove_child(csg)
	csg.free()


## Paint [param accent] on the brand surfaces of every baked blockout under [param root] (AresBrand.wear).
static func wear_brand(root: Node, accent: Material) -> void:
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if not mi.has_meta(BAKED_META) or mi.mesh == null or not mi.mesh.has_meta(BRAND_META):
			continue
		for surface: int in mi.mesh.get_meta(BRAND_META):
			if surface < mi.get_surface_override_material_count():
				mi.set_surface_override_material(surface, accent)


## What the CSG tree [param csg] is made of, as text hashed: every CSG node under it (itself included),
## its path, class, groups and stored properties. Two trees with the same signature bake the same mesh.
static func signature(csg: CSGShape3D) -> String:
	var lines := PackedStringArray()
	var nodes: Array[Node] = [csg]
	nodes.append_array(csg.find_children("*", "CSGShape3D", true, false))
	for node in nodes:
		var groups := PackedStringArray()
		for g in node.get_groups():
			if not str(g).begins_with("_"):
				groups.append(str(g))
		groups.sort()
		var line := "%s:%s:[%s]" % [csg.get_path_to(node), node.get_class(), ",".join(groups)]
		for prop: Dictionary in node.get_property_list():
			if not (int(prop["usage"]) & PROPERTY_USAGE_STORAGE) or str(prop["name"]) in ["script", "owner"]:
				continue
			line += "|%s=%s" % [prop["name"], _value_text(node.get(prop["name"]))]
		lines.append(line)
	lines.sort()
	return "\n".join(lines).md5_text()


static func _value_text(value: Variant) -> String:
	if value is Resource:
		var res := value as Resource
		if res.resource_path != "" and not res.resource_path.contains("::"):
			return res.resource_path
		var parts := PackedStringArray([res.get_class()])
		for prop: Dictionary in res.get_property_list():
			if int(prop["usage"]) & PROPERTY_USAGE_STORAGE and str(prop["name"]) != "resource_local_to_scene":
				var v: Variant = res.get(prop["name"])
				parts.append("%s=%s" % [prop["name"], v.resource_path if v is Resource else var_to_str(v)])
		return "{%s}" % ";".join(parts)
	if value is Object:
		return "<object>"
	return var_to_str(value)
