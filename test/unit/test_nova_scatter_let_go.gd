extends GutTest
## One body's scatter in memory at a time: the camera on another one, the models of the body left go with their materials
## and pictures (nova_memory.gd, NovaScatter.forget_models). Kept for the whole session, the rocks of tarsis_3 and
## the forests of tarsis_4 together asked 7.1 GB of a card that has 6: 10 images a second (RTX 2060, 2027-01-01).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova_scatter_let_go.gd

const Foliage := preload("res://scenes/planet/nova/foliage/foliage_library.gd")
const Memory := preload("res://scenes/planet/nova/nova_memory.gd")
const ROCK := "res://assets/planets/tarsis_3/environment/rocks/rocky_desert/rocky_block_01.glb"
const PLANT := "res://assets/planets/tarsis_4/environment/jungle/feuilles_0.glb"
const ENVIRONMENTS: Array[String] = ["res://assets/planets/tarsis_3/environment", "res://assets/planets/tarsis_4/environment"]

var _bodies: Array[Array] = []


func before_each() -> void:
	NovaScatter.forget_models()
	_bodies = Memory._held
	Memory._held = []


func after_each() -> void:
	Memory._held = _bodies
	NovaScatter.forget_models()


## A body that laid the models at [param paths], as NovaBody.read_scatter leaves it.
func _body_of(paths: Array[String]) -> NovaBody:
	var body := NovaBody.new()
	var meshes: Array = []
	for path in paths:
		var mesh := NovaScatter.load_mesh(path)
		mesh.set_meta("nova_path", path)
		meshes.append(mesh)
	body._scatter_read([null], 0, [{"meshes": meshes, "riders": []}], false)
	return body


func _named(path: String) -> Mesh:
	var mesh := BoxMesh.new()
	mesh.set_meta("nova_path", path)
	return mesh


func test_the_models_of_the_body_left_go() -> void:
	var left := _body_of([ROCK])
	var here := _body_of([PLANT])
	var rock: WeakRef = weakref(NovaScatter.load_mesh(ROCK))
	assert_not_null(rock.get_ref())
	assert_true(Memory.let_go_others(here))
	assert_true(left.scatter_gone)
	assert_false(here.scatter_gone)
	assert_null(left._scatter_descs)
	assert_null(rock.get_ref(), "nothing holds the rock any more")
	assert_false(NovaScatter._meshes_read.has(ROCK))
	assert_true(NovaScatter._meshes_read.has(PLANT), "the body the camera is on keeps its own")
	assert_true(Foliage._plants.has(PLANT))
	assert_not_null(here._scatter_descs)
	assert_false(Memory.let_go_others(here), "once")


func test_a_model_both_bodies_lay_stays() -> void:
	var left := _body_of([ROCK, PLANT])
	var here := _body_of([PLANT])
	assert_true(Memory.let_go_others(here))
	assert_null(left._scatter_descs)
	assert_false(NovaScatter._meshes_read.has(ROCK))
	assert_true(NovaScatter._meshes_read.has(PLANT))


func test_the_same_models_forget_nothing() -> void:
	var left := _body_of([PLANT])
	var here := _body_of([PLANT])
	assert_true(Memory.let_go_others(here))
	assert_null(left._scatter_descs)
	assert_true(NovaScatter._meshes_read.has(PLANT), "an empty list would have meant every model")


func test_nothing_goes_before_the_body_has_its_own() -> void:
	var left := _body_of([ROCK])
	assert_false(Memory.let_go_others(NovaBody.new()))
	assert_not_null(left._scatter_descs)
	assert_true(NovaScatter._meshes_read.has(ROCK))


func test_a_body_being_read_goes_once_it_is() -> void:
	var left := _body_of([ROCK])
	var here := _body_of([PLANT])
	left._scatter_thread = Thread.new()
	assert_false(Memory.let_go_others(here))
	assert_not_null(left._scatter_descs)
	left._scatter_thread = null
	assert_true(Memory.let_go_others(here))
	assert_null(left._scatter_descs)


func test_a_body_freed_with_its_planet_leaves_nothing() -> void:
	var left := _body_of([ROCK])
	var here := _body_of([PLANT])
	left = null
	assert_true(NovaScatter._meshes_read.has(ROCK), "read once per session: freeing the body does not let it go")
	assert_true(Memory.let_go_others(here))
	assert_false(NovaScatter._meshes_read.has(ROCK))


func test_the_plants_of_a_piece_go_with_it() -> void:
	var rider := BoxMesh.new()
	rider.set_meta(Foliage.PLANT_META, "res://plant.glb")
	var laid := NovaScatter.models_of([{"meshes": [_named("res://tower.glb")], "riders": [[[rider, PackedFloat32Array(), 0, INF]]]},
			{"meshes": [_named("res://stone.glb"), BoxMesh.new()]}])
	assert_eq(laid, {"res://tower.glb": true, "res://plant.glb": true, "res://stone.glb": true})


func test_a_folder_keeps_its_pictures_while_a_plant_lives_there() -> void:
	Foliage._plants = {"res://a/one.glb": {"path": "res://a/one.glb"}, "res://a/two.glb": {"path": "res://a/two.glb"},
			"res://b/one.glb": {"path": "res://b/one.glb"}, "res://b/stone.glb": {}}
	Foliage._materials = {"res://a": {}, "res://b": {}}
	Foliage._undressed = {"res://a": [], "res://b": []}
	Foliage.forget({"res://a/one.glb": true, "res://b/one.glb": true})
	assert_eq(Foliage._plants.keys(), ["res://a/two.glb", "res://b/stone.glb"])
	assert_eq(Foliage._materials.keys(), ["res://a"])
	assert_eq(Foliage._undressed.keys(), ["res://a"])
	Foliage.forget()
	assert_eq(Foliage._plants.size() + Foliage._materials.size() + Foliage._undressed.size(), 0)


func test_the_terrain_left_holds_nothing_and_asks_again() -> void:
	var terrain: PlanetTerrain = autofree(PlanetTerrain.new())
	var body := _body_of([ROCK])
	var here := _body_of([PLANT])
	terrain.planet_data = PlanetData.new()
	terrain.planet_data.nova = body
	terrain._nova_descs = body._scatter_descs
	terrain._nova_owed[1] = [0, [NovaScatter.load_mesh(ROCK), 0, 0.0, 0], AABB(), 0.0, 0]
	Memory.follow(terrain, body)
	var rock: WeakRef = weakref(NovaScatter.load_mesh(ROCK))
	var gen := terrain._nova_scatter_gen
	Memory.let_go_others(here)
	assert_true(body.scatter_gone)
	assert_null(rock.get_ref(), "the terrain holds none of it")
	assert_true(terrain._nova_descs.is_empty())
	assert_gt(terrain._nova_scatter_gen, gen, "what is being laid is dropped")
	Memory.arrived(terrain)  # the camera comes back
	assert_false(body.scatter_gone)
	assert_not_null(body._scatter_thread, "read again")
	await wait_until(func() -> bool: return body._scatter_thread == null, 5.0)
	assert_not_null(body._scatter_descs)


func test_the_pictures_of_the_rocks_are_compressed() -> void:
	# Lossless, a picture of 2048 px takes 21 MB of the card instead of 5 or less: 135 of tarsis_3's took 2.1 GB.
	var seen := 0
	for root in ENVIRONMENTS:
		for file in _pictures_under(root):
			var import := ConfigFile.new()
			assert_eq(import.load(file), OK, file)
			seen += 1
			if int(import.get_value("params", "compress/mode", -1)) != 2:
				fail_test("%s: Compress > Mode should be VRAM Compressed" % file)
	assert_gt(seen, 200)


func _pictures_under(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for sub in DirAccess.get_directories_at(dir):
		if sub != "ground":  # its layers are packed into arrays, NovaBody reads their pixels
			out.append_array(_pictures_under(dir.path_join(sub)))
	for file in DirAccess.get_files_at(dir):
		for kind: String in ["_basecolor.png.import", "_normal.png.import", "_orm.png.import"]:
			if file.ends_with(kind):
				out.append(dir.path_join(file))
	return out
