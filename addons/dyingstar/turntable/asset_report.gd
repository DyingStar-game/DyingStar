@tool
extends RefCounted

## What the TurnTable knows about an asset, read from the node tree it shows: geometry (meshes, surfaces,
## vertices, triangles, size, pivot, scales), materials (shader, PBR values, maps, shared or not), textures
## (size, kind, where they come from), levels of detail, skeletons and animations.
##
## Pure: it reads, never writes, and needs no editor (unit-tested on hand-built nodes). Counts come from the
## mesh resources' own lengths, not from reading their arrays back, so a heavy model is read at once.
## glTF stores triangles only: the polygons an artist modelled are not known any more, and the report says so.

## The StandardMaterial3D / ORMMaterial3D maps a report lists: property, short name, the switch that makes
## the map required ("" when the feature works without one: no albedo map is a plain colour, an emission
## without a map glows in its colour). A required map left empty is listed as missing.
const MAPS := [
	[&"albedo_texture", "albedo", &""],
	[&"orm_texture", "orm", &""],
	[&"metallic_texture", "metallic", &""],
	[&"roughness_texture", "roughness", &""],
	[&"normal_texture", "normal", &"normal_enabled"],
	[&"ao_texture", "ao", &"ao_enabled"],
	[&"emission_texture", "emission", &""],
	[&"heightmap_texture", "height", &"heightmap_enabled"],
	[&"detail_albedo", "detail albedo", &"detail_enabled"],
	[&"detail_normal", "detail normal", &"detail_enabled"],
]
## Shared materials: their names start with this and live in that folder (SharedMaterialResolver's rule).
const SHARED_PREFIX := "mat_"
const SHARED_DIR := "res://assets/_universe/_shared/materials"


## The report of the asset under [param root], positioned as on the stage (its box in [param root]'s parent
## space). Keys: geometry, materials, textures, lods, skeletons, animations, nodes.
static func read(root: Node3D) -> Dictionary:
	var meshes: Array = []
	var materials: Dictionary = {}  # Material -> entry
	var skeletons: Array = []
	var animations: Array = []
	var odd_scales: Array = []
	var ranges: Array = []
	var node_count := 0
	var pending: Array[Node] = [root]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		pending.append_array(node.get_children())
		node_count += 1
		var spatial := node as Node3D
		if spatial != null and not spatial.scale.is_equal_approx(Vector3.ONE) and node != root:
			odd_scales.append({"node": _path(root, node), "scale": spatial.scale})
		var geometry := node as GeometryInstance3D
		if geometry != null and (geometry.visibility_range_begin > 0.0 or geometry.visibility_range_end > 0.0):
			ranges.append({"node": _path(root, node), "begin": geometry.visibility_range_begin,
					"end": geometry.visibility_range_end})
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			meshes.append(_mesh_entry(root, node as MeshInstance3D, materials))
		elif node is MultiMeshInstance3D:
			var multi := (node as MultiMeshInstance3D).multimesh
			if multi != null and multi.mesh != null:
				var entry := _mesh_stats(multi.mesh)
				entry["node"] = _path(root, node)
				entry["instances"] = multi.instance_count
				meshes.append(entry)
		elif node is Skeleton3D:
			skeletons.append({"node": _path(root, node), "bones": (node as Skeleton3D).get_bone_count()})
		elif node is AnimationPlayer:
			for animation_name in (node as AnimationPlayer).get_animation_list():
				var animation := (node as AnimationPlayer).get_animation(animation_name)
				animations.append({"player": _path(root, node), "name": String(animation_name),
						"length": animation.length if animation != null else 0.0})
	var material_list: Array = materials.values()
	var textures := _textures_of(material_list)
	return {
		"geometry": _geometry(root, meshes, odd_scales),
		"meshes": meshes,
		"materials": material_list,
		"textures": textures,
		"lods": _named_lods(meshes),
		"visibility_ranges": ranges,
		"skeletons": skeletons,
		"animations": animations,
		"nodes": node_count,
	}


## Size and placement of the whole asset. [code]bounds[/code] is the box of what it draws in its parent's space;
## [code]pivot_offset[/code] goes from the middle of the box's base to the asset's origin.
static func _geometry(root: Node3D, meshes: Array, odd_scales: Array) -> Dictionary:
	var bounds := bounds_of(root)
	var base := Vector3(bounds.get_center().x, bounds.position.y, bounds.get_center().z)
	var origin := root.position
	var totals := {"vertices": 0, "triangles": 0, "surfaces": 0}
	for mesh: Dictionary in meshes:
		var times: int = mesh.get("instances", 1)
		for key: String in totals:
			totals[key] += int(mesh[key]) * times
	return {
		"mesh_count": meshes.size(),
		"surfaces": totals["surfaces"],
		"vertices": totals["vertices"],
		"triangles": totals["triangles"],
		"polygons": -1,  # unknown: glTF keeps triangles only
		"bounds": bounds,
		"size": bounds.size,
		"pivot": origin,
		"pivot_offset": origin - base,
		"root_scale": root.scale,
		"odd_scales": odd_scales,
	}


## The box around everything [param root] draws, in its parent's space (geometry only).
static func bounds_of(root: Node3D) -> AABB:
	var to_parent := root.transform
	var bounds := AABB()
	var found := false
	var pending: Array = [[root, Transform3D.IDENTITY]]
	while not pending.is_empty():
		var item: Array = pending.pop_back()
		var node: Node = item[0]
		var local: Transform3D = item[1]
		for child in node.get_children():
			var child_local: Transform3D = local * (child.transform if child is Node3D else Transform3D.IDENTITY)
			pending.append([child, child_local])
		var visual := node as GeometryInstance3D
		if visual == null:
			continue
		var box: AABB = to_parent * local * visual.get_aabb()
		if box.size == Vector3.ZERO:
			continue
		bounds = box if not found else bounds.merge(box)
		found = true
	return bounds


static func _mesh_entry(root: Node3D, instance: MeshInstance3D, materials: Dictionary) -> Dictionary:
	var entry := _mesh_stats(instance.mesh)
	entry["node"] = _path(root, instance)
	entry["skinned"] = instance.skin != null or not instance.skeleton.is_empty()
	var used: Array = []
	for surface in instance.mesh.get_surface_count():
		var material := instance.get_active_material(surface)
		if material == null:
			used.append("")
			continue
		if not materials.has(material):
			materials[material] = material_entry(material)
		materials[material]["surfaces"] += 1
		used.append(materials[material]["name"])
	entry["materials"] = used
	return entry


static func _mesh_stats(mesh: Mesh) -> Dictionary:
	var vertices := 0
	var triangles := 0
	var array_mesh := mesh as ArrayMesh
	for surface in mesh.get_surface_count():
		var length := 0
		var index_length := 0
		if array_mesh != null:  # an imported mesh: the lengths it stores, nothing read back
			length = array_mesh.surface_get_array_len(surface)
			index_length = array_mesh.surface_get_array_index_len(surface)
		else:  # a primitive (a box, a sphere): its arrays, small by nature
			var arrays := mesh.surface_get_arrays(surface)
			length = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			if arrays[Mesh.ARRAY_INDEX] != null:
				index_length = (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
		vertices += length
		triangles += (index_length if index_length > 0 else length) / 3
	return {"name": mesh.resource_name, "path": mesh.resource_path, "surfaces": mesh.get_surface_count(),
			"vertices": vertices, "triangles": triangles}


## What a report says of one material: name, kind of shader, PBR values, maps, shared or not.
static func material_entry(material: Material) -> Dictionary:
	var entry := {
		"material": material,
		"name": material.resource_name if material.resource_name != "" else material.resource_path.get_file(),
		"path": material.resource_path,
		"shader": _shader_kind(material),
		"shared": is_shared(material),
		"surfaces": 0,
		"pbr": {},
		"maps": {},
	}
	if material.resource_name == "":
		# A material left unnamed in Blender: the model file gives it an id ("model.glb::StandardMaterial3D_ab12c").
		var path: String = material.resource_path
		entry["name"] = "(unnamed) %s" % (path.get_slice("::", 1) if "::" in path else material.get_class())
	var base := material as BaseMaterial3D
	if base != null:
		entry["pbr"] = {
			"albedo": base.albedo_color,
			"metallic": base.metallic,
			"roughness": base.roughness,
			"normal": base.normal_enabled,
			"normal_scale": base.normal_scale,
			"ao": base.ao_enabled,
			"emission": base.emission if base.emission_enabled else Color.BLACK,
			"emission_energy": base.emission_energy_multiplier if base.emission_enabled else 0.0,
			"transparency": base.transparency,
			"cull": base.cull_mode,
			"uv1_scale": base.uv1_scale,
			"uv1_triplanar": base.uv1_triplanar,
		}
		for map: Array in MAPS:
			if not map[0] in base:
				continue
			var texture: Texture2D = base.get(map[0])
			var switch: StringName = map[2]
			var wanted: bool = switch == &"" or bool(base.get(switch))
			if texture != null or (wanted and switch != &""):
				entry["maps"][map[1]] = texture
	var shader_material := material as ShaderMaterial
	if shader_material != null and shader_material.shader != null:
		for uniform: Dictionary in shader_material.shader.get_shader_uniform_list():
			var value: Variant = shader_material.get_shader_parameter(uniform["name"])
			if value is Texture2D:
				entry["maps"][String(uniform["name"])] = value
			elif typeof(value) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL, TYPE_COLOR, TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR4]:
				entry["pbr"][String(uniform["name"])] = value
	return entry


## Whether [param material] is one of the shared library's (a name it holds, resolved to its .tres).
static func is_shared(material: Material) -> bool:
	var material_name := material.resource_name.strip_edges()
	if not material_name.begins_with(SHARED_PREFIX):
		return false
	return material.resource_path == "%s/%s/%s.tres" % [SHARED_DIR, material_name, material_name]


static func _shader_kind(material: Material) -> String:
	if material is ORMMaterial3D:
		return "ORMMaterial3D"
	if material is StandardMaterial3D:
		return "StandardMaterial3D"
	var shader_material := material as ShaderMaterial
	if shader_material != null:
		var shader := shader_material.shader
		return "ShaderMaterial (%s)" % (shader.resource_path.get_file() if shader != null and shader.resource_path != "" else "inline")
	return material.get_class()


## Every texture the materials use, once: size, class, where it comes from, which materials and maps use it.
static func _textures_of(materials: Array) -> Array:
	var found: Dictionary = {}  # Texture2D or a missing key -> entry
	for material: Dictionary in materials:
		for map_name: String in material["maps"]:
			var texture: Texture2D = material["maps"][map_name]
			var key: Variant = texture if texture != null else "missing:%s:%s" % [material["name"], map_name]
			if not found.has(key):
				found[key] = texture_entry(texture)
			found[key]["uses"].append("%s · %s" % [material["name"], map_name])
	return found.values()


## What a report says of one texture; [param texture] null is a map switched on with no texture.
static func texture_entry(texture: Texture2D) -> Dictionary:
	if texture == null:
		return {"texture": null, "missing": true, "name": "(missing)", "path": "", "size": Vector2i.ZERO,
				"class": "", "embedded": false, "uses": []}
	var path := texture.resource_path
	return {
		"texture": texture,
		"missing": false,
		"name": path.get_file() if path != "" else texture.resource_name,
		"path": path,
		"size": Vector2i(texture.get_width(), texture.get_height()),
		"class": texture.get_class(),
		# A texture inside the model file (glTF embedded image): "model.glb::..." or no file of its own.
		"embedded": path == "" or "::" in path,
		"uses": [],
	}


## The levels of detail named in the model (_LOD0 … _LOD3, the art guide's rule): level -> triangles.
static func _named_lods(meshes: Array) -> Dictionary:
	var lods: Dictionary = {}
	var pattern := RegEx.new()
	pattern.compile("(?i)_lod(\\d+)")
	for mesh: Dictionary in meshes:
		var hit := pattern.search(String(mesh["node"]))
		if hit == null:
			continue
		var level := int(hit.get_string(1))
		lods[level] = int(lods.get(level, 0)) + int(mesh["triangles"])
	return lods


static func _path(root: Node, node: Node) -> String:
	return "." if node == root else String(root.get_path_to(node)) if root.is_inside_tree() else _relative(root, node)


## The path from [param root] to [param node] when the tree is not live (unit tests).
static func _relative(root: Node, node: Node) -> String:
	var names: PackedStringArray = []
	var current := node
	while current != null and current != root:
		names.insert(0, current.name)
		current = current.get_parent()
	return "/".join(names)
