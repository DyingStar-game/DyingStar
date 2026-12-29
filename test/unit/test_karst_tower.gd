extends GutTest
## The limestone towers of Tarsis IV and the plants they carry (karst_tower.gd).

const KarstTower := preload("res://scenes/planet/nova/karst_tower.gd")
const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")
const DIR := "res://assets/planets/tarsis_4/environment/karst/"


func _pieces() -> PackedStringArray:
	var profile: NovaProfile = load("res://nova/bodies/tarsis_4/forest-tropical_forest.tres")
	return PackedStringArray(profile.values["scatter/s8/meshes"])


func test_every_piece_carries_plants_of_every_group() -> void:
	assert_eq(_pieces().size(), 10)
	for path in _pieces():
		var mesh := NovaScatter.load_mesh(path)
		assert_not_null(mesh, path)
		var on := KarstTower.riders(path, mesh)
		assert_true(mesh.has_meta(KarstTower.TOWER_META), path)
		for tier in KarstTower.VIEWS_M.size():
			assert_true(on.any(func(r: Array) -> bool: return r[2] == tier), "%s, group %d" % [path, tier])
		var box := mesh.get_aabb().grow(3.0)
		for r: Array in on:
			var places: PackedFloat32Array = r[1]
			assert_eq(places.size() % KarstTower.STEP, 0)
			for at in range(0, places.size(), KarstTower.STEP * 7):
				if not box.has_point(Vector3(places[at], places[at + 1], places[at + 2])):
					fail_test("%s: a plant off the piece" % path)
					return


func test_an_ordinary_model_carries_none() -> void:
	assert_eq(KarstTower.riders("res://assets/planets/tarsis_4/environment/jungle/dome_1.glb", BoxMesh.new()), [])


func test_the_server_lays_the_trunks_the_players_see() -> void:
	var path := _pieces()[3]
	var mesh := NovaScatter.load_mesh(path)
	var on := KarstTower.riders(path, mesh)
	var up := Vector3(0.3, 0.8, -0.2).normalized()
	var piece := Transform3D(Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, 1.1) * Basis.from_scale(Vector3.ONE * 1.2),
			Vector3(400, -20, 90))
	var key := [mesh, 5, 16000.0, 8]
	var client := {}
	for tier in KarstTower.VIEWS_M.size():
		KarstTower.lay(on, piece, up, key, 8.0, tier, false, client)
	var server := {}
	KarstTower.lay(on, piece, up, key, 8.0, -1, true, server)
	var trunks := func(laid: Dictionary) -> Array:
		var out: Array = []
		for k: Array in laid:
			var rows: PackedFloat32Array = laid[k]
			for at in range(0, rows.size(), NovaScatter.ROW):
				if rows[at + 15] > 0.0:
					out.append(rows.slice(at, at + NovaScatter.ROW))
		return out
	var seen: Array = trunks.call(client)
	assert_gt(seen.size(), 50)
	assert_eq(trunks.call(server), seen)
	for rows: PackedFloat32Array in seen.slice(0, 20):
		assert_almost_eq(NovaScatter.row_transform(rows, 0).basis.y.normalized().dot(up), 1.0, 1e-4, "a tree stands upright")


func test_the_plants_have_layers_of_their_own() -> void:
	var path := _pieces()[0]
	var mesh := NovaScatter.load_mesh(path)
	var d := {"riders": [KarstTower.riders(path, mesh)], "meshes": [mesh], "view_m": 16000.0, "seed": 4}
	var more := KarstTower.tiers(d)
	assert_eq(more.map(func(t: Dictionary) -> float: return t.view_m), KarstTower.VIEWS_M)
	for t: Dictionary in more:
		assert_eq(t.seed, 4)
		assert_false(NovaScatter.layer_can_collide(t.merged({"scale_max": 1.0})), "the server asks them of the pieces' own layer")
	assert_eq(KarstTower.tiers({"riders": [[]], "meshes": [mesh], "view_m": 100.0}), [])


func test_the_body_left_lets_the_rocks_go() -> void:
	var path := _pieces()[0]
	KarstTower.riders(path, NovaScatter.load_mesh(path))
	assert_gt(KarstTower.wearers().size(), 0)
	NovaScatter.forget_models()
	assert_eq(KarstTower.wearers().size(), 0)


func test_the_site_of_the_towers() -> void:
	assert_eq(NovaSites.id_of(NovaSites.TOWER), "massif/tower")
	assert_true(NovaSites.climbs(NovaSites.TOWER))
	assert_true(NovaSites.keeps(NovaSites.TOWER, "massif/slope"))
	assert_false(NovaSites.keeps(NovaSites.TOWER, ""))
	assert_eq(NovaSites.towers_at([], Vector3.UP), 0.0)
