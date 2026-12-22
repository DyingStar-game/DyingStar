extends GutTest
## The corundum plateaus' rock (corundum_rock.gdshaderinc): what the ground shader and the scatter read of the canals is
## the carved network itself, and the look moves none of it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_corundum_rock.gd

const CrackSite := preload("res://scenes/planet/nova/sites/crack_site.gd")
const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")
const FOOT := ArideDesertCorundumPlateauTerrain.CRACK_FOOT_INSET_M

var _data: PlanetData


func before_each() -> void:
	_data = PlanetData.new()
	_data.corundum_default_biome = true
	_data.radius = 6356000.0
	_data.crack_spacing_m = 4000.0
	_data.crack_width_m = 250.0
	_data.crack_depth_m = 180.0
	_data.crack_noise_seed = 3
	_data.crack_meander_amp_m = 80.0
	_data.crack_meander_wavelength_m = 500.0
	_data.crack_rim_amp_m = 20.0


func _dirs(count: int) -> PackedVector3Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var out := PackedVector3Array()
	for i in count:
		out.append(Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized())
	return out


func test_the_distance_the_shader_reads_is_the_carve_s_own() -> void:
	var native: RefCounted = _data.crack_noise().native
	if native == null:
		pending("no C# assembly")
		return
	var dirs := _dirs(400)
	var verts := PackedVector3Array()
	var offs := PackedFloat32Array()
	offs.resize(dirs.size() * 3)
	for d in dirs:
		verts.append(d * _data.radius)
	var got: PackedFloat32Array = native.RimDistances(verts, offs, Vector3.ZERO, _data.radius, _data.crack_spacing_m,
			_data.crack_width_m, 24.8, FOOT)
	var inside := 0
	for i in dirs.size():
		var at := verts[i].normalized()
		var edge := ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(at, _data.radius, _data.crack_spacing_m,
				_data.crack_width_m, 24.8, _data.crack_noise())
		var want := clampf(edge - 125.0, -1000.0, 1000.0)
		assert_almost_eq(float(got[i]), want, 0.6, "vertex %d" % i)
		if want < -1.0:
			inside += 1
			assert_lt(float(got[i]), 0.0, "in the canal")
	assert_gt(inside, 20, "some of them are in a canal")


func test_a_snapped_vertex_reads_the_rim_or_the_foot_exactly() -> void:
	var native: RefCounted = _data.crack_noise().native
	if native == null:
		pending("no C# assembly")
		return
	var rims := 0
	var feet := 0
	for d in _dirs(6000):
		var s := ArideDesertCorundumPlateauTerrain.crack_rim_snap(d, _data.radius, _data.crack_spacing_m,
				_data.crack_width_m, 24.8, 40.0, _data.crack_noise())
		var w: PackedFloat32Array = native.RimDistances(PackedVector3Array([Vector3(s.x, s.y, s.z) * _data.radius]),
				PackedFloat32Array([0, 0, 0]), Vector3.ZERO, _data.radius, _data.crack_spacing_m, _data.crack_width_m, 24.8, FOOT)
		if s.w == 125.0:
			rims += 1
			assert_eq(w[0], 0.0, "on the rim")
		elif s.w == 125.0 - FOOT:
			feet += 1
			assert_almost_eq(float(w[0]), -FOOT, 1e-6, "at the foot")
	assert_gt(rims, 5)
	assert_gt(feet, 5)


func test_the_stones_know_the_foot_of_the_walls() -> void:
	assert_eq(CrackSite.crack_zone(5.0), "crack/wall_foot")
	assert_eq(CrackSite.crack_zone(120.0), "crack/bed")
	var state := [_data, 125.0, false, true, null]
	for d in _dirs(200):
		var edge := ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(d, _data.radius, _data.crack_spacing_m,
				_data.crack_width_m, 0.0, _data.crack_noise())
		assert_eq(CrackSite.zone(state, d, 0.0) != "", edge < 125.0, "a site in the canals only")


func test_a_layer_kept_off_the_canyons_still_lies_in_the_canals() -> void:
	var off := NovaSites.SITES.find(["!canyon", "Hors des canyons"])
	assert_true(NovaSites.keeps(off, "crack/bed"))
	var foot := NovaSites.SITES.find(["crack/wall_foot", "Canal du plateau : pied des parois"])
	assert_true(NovaSites.keeps(foot, "crack/wall_foot"))
	assert_false(NovaSites.keeps(foot, "crack/bed"))
