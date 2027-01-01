extends GutTest
## The shaders compiled ahead by world_surfaces.gd are put out in the vertex formats the game draws them in: compared with the
## meshes its own code builds, and with the models. A format off, and the pipeline is another one, compiled in the game.

const Surfaces := preload("res://scenes/globals/world_surfaces.gd")
const Formats := preload("res://scenes/globals/surface_formats.gd")
const Foliage := preload("res://scenes/planet/nova/foliage/foliage_library.gd")
const Grass := preload("res://scenes/planet/nova/grass/grass_field.gd")
## What a pipeline does not depend on: the version of Godot that packed the mesh, and whether it has an index.
const ASIDE := (0xff << 35) | Mesh.ARRAY_FORMAT_INDEX
const VOLCANO := "res://scenes/planet/volcano/"
const NOVA := "res://scenes/planet/nova/"


## [param format] is among those [param shader] is put out in. Tangents apart: the engine gives them to a mesh with normals.
func _assert_put_out(shader: String, mesh: Mesh, what: String) -> void:
	for surface in mesh.get_surface_count():
		var format: int = mesh.surface_get_format(surface) & ~ASIDE
		if format & Mesh.ARRAY_FORMAT_NORMAL:
			format |= Mesh.ARRAY_FORMAT_TANGENT
		var listed: Array = Surfaces.BY_FORMAT[shader].map(func(one: int) -> int: return one & ~ASIDE)
		assert_has(listed, format, "%s (%s)" % [what, shader.get_file()])


func _triangle() -> Array:
	return Formats.mesh_of(Formats.V).surface_get_arrays(0)


func _coloured() -> Array:
	return Formats.mesh_of(Formats.VC).surface_get_arrays(0)


func test_every_shader_is_put_out_or_used() -> void:
	for path in Surfaces.paths():
		var loaded := load(path)
		assert_not_null(loaded, path)
		assert_has(Warmup.wanted(), path)
		var made := Surfaces.surfaces_of(path, loaded).size() + Surfaces.by_use_of(path, loaded).size() \
				+ Surfaces.compute_of(path, loaded).size()
		assert_gt(made, 0, "%s does something" % path)


func test_they_are_for_the_first_launch_alone() -> void:
	var rest := Warmup.each_launch()
	for path in Warmup.first_launch_only():
		assert_has(Surfaces.paths(), path)
		assert_does_not_have(rest, path, "what the menu loads at every launch is not let go of")
	assert_has(Warmup.first_launch_only(), VOLCANO + "dm_massif.gdshader")


func test_a_mesh_comes_in_its_format_in_triangles_and_in_lines() -> void:
	for path: String in Surfaces.BY_FORMAT:
		for format: int in Surfaces.BY_FORMAT[path]:
			assert_eq(Formats.mesh_of(format).surface_get_format(0) & ~(0xff << 35), format, path)
	var lines := Formats.mesh_of(Surfaces.POINTS_COLOURED, Mesh.PRIMITIVE_LINES)
	assert_eq(lines.surface_get_primitive_type(0), Mesh.PRIMITIVE_LINES)


func test_a_massif_s_tiles() -> void:
	var look := PackedColorArray()
	look.resize(Formats.POINTS)
	# As DmFineField._build_tile and its joins make them (seen drawn on tarsis_3's massif and tarsis_4's karst, 2027-01-01).
	for shader: String in ["dm_massif.gdshader", "shore_wall.gdshader", "shore_cliff.gdshader"]:
		_assert_put_out(VOLCANO + shader, DmFineField._mesh(_coloured(), look), "a tile")
		_assert_put_out(VOLCANO + shader, DmFineField._mesh(_coloured(), PackedColorArray()), "a tile without its look")
		_assert_put_out(VOLCANO + shader, DmFineField._mesh(_triangle(), PackedColorArray()), "a join without its look")
	_assert_put_out(VOLCANO + "dm_earth.gdshader", DmFineField._mesh(_coloured(), look, [look, look]), "a tile with its earth")


func test_the_grass_the_sea_s_patch_and_the_crystals() -> void:
	_assert_put_out(NOVA + "grass/grass_blade.gdshader", Grass._ribbon(3, "ear", 1), "a tuft")
	_assert_put_out(Surfaces.TERRAIN + "sea_surface.gdshader", SeaNearPatch.build_mesh(8, 0.5, 2), "the near patch")
	for kind: String in ["floor", "wall", "ceiling"]:
		_assert_put_out(Surfaces.CAVES + "cave_crystal.gdshader", CaveCrystalMesh.cluster(kind, 1), "a cave's crystals")


## The models a planet's own shaders are given to, by the folder of their shader.
func test_the_planets_models() -> void:
	for folder: Array in [["karst", "karst_rock"], ["kopjes", "kopje_rock"], ["scree", "scree_rock"]]:
		var dir: String = Surfaces.TARSIS_4 + folder[0] + "/"
		var models := 0
		for file in ResourceLoader.list_directory(dir):
			if file.get_extension() != "glb":
				continue
			models += 1
			for entry: Array in Warmup.meshes_of(load(dir + file)):
				if entry[0] is ArrayMesh:
					_assert_put_out(dir + folder[1] + ".gdshader", entry[0], file)
		assert_gt(models, 0, dir)


func test_the_plants_models() -> void:
	for dir: String in ["coast/", "jungle/", "temperate/", "marsh/"]:
		var seen := 0
		for file in ResourceLoader.list_directory(Surfaces.TARSIS_4 + dir):
			if not Foliage.is_plant(Surfaces.TARSIS_4 + dir + file) or seen >= 3:
				continue
			seen += 1
			for entry: Array in Warmup.meshes_of(load(Surfaces.TARSIS_4 + dir + file)):
				if entry[0] is ArrayMesh:
					_assert_put_out(NOVA + "foliage/foliage.gdshader", entry[0], file)


func test_the_shaders_written_in_a_script_are_there() -> void:
	for path: String in Surfaces.IN_CODE:
		for entry: Array in Surfaces.IN_CODE[path]:
			assert_string_contains(Formats.shader_in(load(path), entry[0]).code, "shader_type", path)


func test_the_compute_shaders_come_with_their_code() -> void:
	for path in Surfaces.COMPUTE:
		var file := load(path) as RDShaderFile
		assert_eq(file.base_error, "", path)
		assert_not_null(file.get_spirv(), path)
	var written := DustSeaFlow.compute_shaders()
	assert_eq(written.size(), 7)
	for called: String in written:
		assert_false(str(written[called]).contains("#include"), "%s is whole" % called)


func test_the_export_sees_every_shader() -> void:
	var held := FileAccess.get_file_as_string("res://scenes/globals/shader_bake.tres")
	for path: String in Surfaces.BY_FORMAT.keys() + Surfaces.BY_PRIMITIVE.keys() + Surfaces.BY_USE:
		assert_string_contains(held, '"%s"' % path)
