extends GutTest
## The corundum plateaus' rock (corundum_rock.gdshaderinc): what the ground shader and the scatter read of the canals is
## the carved network itself, and the look moves none of it.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_corundum_rock.gd

const CrackSite := preload("res://scenes/planet/nova/sites/crack_site.gd")
const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")
const CanalTalus := preload("res://scenes/planet/canal_talus.gd")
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
	var heap := CanalTalus.native_for(_data, Vector3.ZERO, 0.0)
	if heap == null:
		pending("no C# assembly")
		return
	var state := [_data, 125.0, false, true, null, heap]
	var seen := {}
	for d in _dirs(3000):
		var into := 125.0 - ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(d, _data.radius, _data.crack_spacing_m,
				_data.crack_width_m, 0.0, _data.crack_noise())
		var here := CrackSite.zone(state, d, 0.0)
		seen[here] = true
		assert_eq(here != "", into > 0.0, "a site in the canals only")
		if into > 0.0 and into < 5.0:
			assert_eq(here, "crack/wall_foot", "against the wall")
		elif into > 60.0:
			assert_eq(here, "crack/bed", "the middle is no wall's foot")
		if here == "crack/wall_foot":
			assert_eq(CrackSite.surface(state, d), heap.Surface(d), "what lies there lies on the heap")
	assert_eq(seen.size(), 3, "each of them met")


## The fallen stones' models tell their edges in their vertex colours; the plateau's older ones have a plain shade there.
func test_only_the_fallen_stones_have_their_edges_drawn() -> void:
	var body := NovaBody.new()
	body.planet_name = "tarsis_3"
	body.variants = [NovaBody._variant(1, NovaBody.DEFAULT_KEY, {})] as Array[Dictionary]
	for told: Array in [["res://assets/planets/tarsis_3/environment/rocks/corundum_scree/corundum_scree_block_1.glb", true],
			["res://assets/planets/tarsis_3/environment/rocks/corundum_scree/corundum_scree_stones_1.glb", true],
			["res://scenes/planet/nova/assets/rock_corundum/corundum_outcrop_01.glb", false]]:
		var mesh := NovaScatter.dressed(NovaScatter.load_mesh(told[0]), body, 1, null, 0.0, "", 0.0, true)
		var worn := mesh.surface_get_material(0) as ShaderMaterial
		assert_true(worn.get_shader_parameter("raw_corundum"), told[0])
		assert_eq(worn.get_shader_parameter("raw_stones"), told[1], told[0])


func test_a_layer_kept_off_the_canyons_still_lies_in_the_canals() -> void:
	var off := NovaSites.SITES.find(["!canyon", "Hors des canyons"])
	assert_true(NovaSites.keeps(off, "crack/bed"))
	var foot := NovaSites.SITES.find(["crack/wall_foot", "Canal du plateau : pied des parois"])
	assert_true(NovaSites.keeps(foot, "crack/wall_foot"))
	assert_false(NovaSites.keeps(foot, "crack/bed"))
