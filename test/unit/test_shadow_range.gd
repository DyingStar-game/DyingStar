extends GutTest
## ShadowRange: a mesh's shadow cut off at a distance (a SHADOWS_ONLY twin, its child, up to it), the mesh
## drawn as before -- container doors past the stand-in's box, bollards and lamp posts past a few tens of
## metres (2026-11-30, [CPerfR]: the sun's cascades drew ~1 300 casters arriving at a village).


func _mesh() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	return mi


func test_a_mesh_casts_through_its_twin_up_to_the_distance() -> void:
	var mi := _mesh()
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	add_child_autofree(mi)
	ShadowRange.limit(mi, 40.0)
	assert_eq(mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "the mesh itself casts no more")
	var twins := mi.get_children().filter(func(c: Node) -> bool: return c.has_meta(ShadowRange.TWIN_META))
	assert_eq(twins.size(), 1)
	var twin: MeshInstance3D = twins[0]
	assert_eq(twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	assert_eq(twin.visibility_range_end, 40.0)
	assert_same(twin.mesh, mi.mesh)
	assert_same(twin.get_surface_override_material(0), mi.get_surface_override_material(0))
	assert_eq(twin.transform, Transform3D.IDENTITY, "where the mesh is, moving with it")
	ShadowRange.limit(mi, 40.0)
	assert_eq(mi.get_child_count(), 1, "idempotent: one twin")


func test_meshes_already_near_or_shadowless_are_left_alone() -> void:
	var near := _mesh()
	near.visibility_range_end = 20.0
	var dark := _mesh()
	dark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var far := _mesh()
	far.visibility_range_begin = 80.0
	for mi: MeshInstance3D in [near, dark, far]:
		add_child_autofree(mi)
		ShadowRange.limit_one(mi, 40.0)
		assert_eq(mi.get_child_count(), 0)
	assert_eq(near.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "drawn no farther than 40 m anyway")
	assert_eq(far.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "drawn only past 40 m: no shadow")


func test_a_csg_root_casts_through_a_twin_of_its_mesh() -> void:
	var csg := CSGCombiner3D.new()
	var cyl := CSGCylinder3D.new()
	csg.add_child(cyl)
	add_child_autofree(csg)
	await get_tree().process_frame
	assert_true(ShadowRange.limit_csg(csg, 40.0), "its mesh worked out by now")
	assert_eq(csg.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	var twin: MeshInstance3D = csg.get_children().filter(func(c: Node) -> bool: return c.has_meta(ShadowRange.TWIN_META))[0]
	assert_not_null(twin.mesh)
	assert_eq(twin.visibility_range_end, 40.0)


func test_the_lamp_post_and_the_bollards_limit_their_shadows() -> void:
	for path: String in ["res://scenes/_universe/props/furniture/furn_lamppost_outdoor_3.4m.tscn",
			"res://scenes/_universe/structures/urban/streets/bollard_row_6m.tscn"]:
		var prop: Node3D = (load(path) as PackedScene).instantiate()
		add_child_autofree(prop)
		for i in 3:
			await get_tree().process_frame
		var twins := prop.find_children("*", "MeshInstance3D", true, false).filter(
				func(c: Node) -> bool: return c.has_meta(ShadowRange.TWIN_META))
		assert_gt(twins.size(), 0, "%s: its shadows limited" % path.get_file())
		var end_m: float = (prop.find_child("ShadowRangeLimit", false, false) as ShadowRangeLimit).end_m
		for geo: GeometryInstance3D in prop.find_children("*", "GeometryInstance3D", true, false):
			if geo.has_meta(ShadowRange.TWIN_META) or geo is Label3D or not geo.is_visible_in_tree():
				continue
			if geo.visibility_range_end > 0.0 and geo.visibility_range_end <= end_m:
				continue  # a near LOD: drawn no farther than the limit, it keeps its own shadow
			if geo is CSGShape3D and geo.get_parent() is CSGShape3D:
				continue
			assert_eq(geo.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
					"%s: %s casts only through its twin" % [path.get_file(), geo.name])
