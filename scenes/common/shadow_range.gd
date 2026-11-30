class_name ShadowRange
extends RefCounted
## A mesh's shadow cut off at a distance, the mesh itself drawn as before: Godot has no shadow distance per
## instance, so the mesh stops casting and a twin of it (the same mesh and materials, SHADOWS_ONLY, a child so
## that it moves with it) casts up to the distance. Near, the same shadow; past it, none.
##
## Why: the sun's cascades draw every caster within its shadow distance (235 m), seen or not. Arriving at a
## village, ~1 300 shadow surfaces against ~170 in view, and the small and many things among them -- doors,
## bollards, lamp posts -- cast shadows nobody makes out at a hundred metres (2026-11-30, [CPerfR]).

const TWIN_META := &"shadow_range_twin"


## Every MeshInstance3D under [param root] (itself included) casting a shadow: its shadow limited to
## [param end_m] (m), [param margin_m] of fade band. A mesh already drawn no farther than that is left as it is;
## one drawn only from farther (a far LOD) stops casting. Idempotent.
static func limit(root: Node, end_m: float, margin_m: float = 2.0) -> void:
	var nodes: Array = [root] if root is MeshInstance3D else []
	nodes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	for node: Node in nodes:
		limit_one(node as MeshInstance3D, end_m, margin_m)


## [param csg] (a CSG root, already worked out: its mesh exists) stops casting; a twin of its mesh casts up to
## [param end_m]. Returns false while its mesh is not there yet (the CSG computes it at the frame's flush).
static func limit_csg(csg: CSGShape3D, end_m: float, margin_m: float = 2.0) -> bool:
	if csg == null or csg.has_meta(TWIN_META) or csg.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
		return true
	var made: Array = csg.get_meshes()
	if made.size() < 2 or made[1] == null:
		return false
	var twin := MeshInstance3D.new()
	twin.name = "%sShadow" % csg.name
	twin.set_meta(TWIN_META, true)
	twin.mesh = made[1]  # in the root's own frame: the twin, its child, stands where it does
	twin.layers = csg.layers
	twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	twin.visibility_range_end = end_m
	twin.visibility_range_end_margin = margin_m
	csg.add_child(twin)
	csg.set_meta(TWIN_META, true)
	csg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return true


## [method limit] for [param mesh] alone.
static func limit_one(mesh: MeshInstance3D, end_m: float, margin_m: float = 2.0) -> void:
	if mesh == null or mesh.mesh == null or mesh.has_meta(TWIN_META):
		return
	if mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
			or mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return
	if mesh.visibility_range_end > 0.0 and mesh.visibility_range_end <= end_m:
		return
	if mesh.visibility_range_begin >= end_m:
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		return
	var twin := MeshInstance3D.new()
	twin.name = "%sShadow" % mesh.name
	twin.set_meta(TWIN_META, true)
	twin.mesh = mesh.mesh
	twin.material_override = mesh.material_override
	for i in mesh.get_surface_override_material_count():
		twin.set_surface_override_material(i, mesh.get_surface_override_material(i))
	twin.skin = mesh.skin
	twin.layers = mesh.layers
	twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	twin.visibility_range_begin = mesh.visibility_range_begin
	twin.visibility_range_begin_margin = mesh.visibility_range_begin_margin
	twin.visibility_range_end = end_m
	twin.visibility_range_end_margin = margin_m
	twin.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	mesh.add_child(twin)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
