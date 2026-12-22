extends GutTest
## A chunk out of every rock layer's reach is left alone when the camera moves (330 chunks looked at every 30 m).


func test_a_chunk_past_the_longest_view_is_skipped_and_wanted_nothing() -> void:
	var terrain := PlanetTerrain.new()
	var data := PlanetData.new()
	data.radius = 1_000_000.0
	terrain.planet_data = data
	terrain._nova_descs_read([{"view_m": 60.0, "view_limit": 0.0}, {"view_m": 900.0, "view_limit": 0.0}], 0)
	assert_eq(terrain._nova_farthest_m, 900.0)
	terrain._last_local_cam = Vector3(0.0, 0.0, data.radius)
	var mesh := ArrayMesh.new()
	mesh.set_meta("nova_grid", PackedVector3Array())
	var skipped := 0
	for m: float in [900.0, 1500.0, 4000.0, 20_000.0, 80_000.0]:
		var info := {"nside": 2048, "ipix": 0, "center": Vector3(0.0, 0.0, data.radius).rotated(Vector3.UP, m / data.radius)}
		var mi := MeshInstance3D.new()
		if terrain._nova_away(info) > terrain._nova_farthest_m + PlanetTerrain.NOVA_RELAY_STEP_M:
			skipped += 1
			terrain._nova_scatter_chunk(info, mesh, mi)
			assert_false(mi.has_meta("nova_asked"), "%d m: not looked into" % m)
			assert_eq(terrain._nova_wanted_blocks(info, mi, PackedInt64Array()), PackedInt64Array([0, 0]), "nothing wanted")
		mi.free()
	assert_between(skipped, 2, 4, "the near ones are looked at")
	terrain.free()
