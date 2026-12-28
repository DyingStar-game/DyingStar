extends GutTest
## Subsurface scattering off (the option skin_sss) only frees its memory when NOTHING asks for it: one material left
## and the engine loads the advanced variants of every shader again. So whatever asks must go through subsurface.gd.

const Subsurface := preload("res://scenes/globals/subsurface.gd")
const ROOTS: Array[String] = ["res://assets", "res://scenes", "res://levels", "res://ui", "res://server", "res://xr"]


func test_every_shader_that_scatters_is_in_the_list() -> void:
	var writes := RegEx.create_from_string("(?m)^[^/\\n]*SSS_STRENGTH\\s*=")
	var found: Array[String] = []
	for path: String in _files([".gdshader", ".gdshaderinc"]):
		if writes.search(FileAccess.get_file_as_string(path)) != null:
			found.append(path)
	found.sort()
	var listed: Array[String] = Subsurface.SHADERS.duplicate()
	listed.sort()
	assert_eq(found, listed, "list the shader in subsurface.gd, or its SSS stays on with the option off")


func test_a_stripped_shader_asks_for_nothing_and_keeps_the_rest() -> void:
	for path: String in Subsurface.SHADERS:
		var code: String = FileAccess.get_file_as_string(path)
		var stripped: String = Subsurface.without_sss(code)
		assert_false(stripped.contains("SSS_STRENGTH"), "%s asks for no scattering" % path.get_file())
		assert_eq(stripped.split("\n").size(), code.split("\n").size(), "%s: that line only" % path.get_file())
		assert_eq(stripped.count("SSS_TRANSMITTANCE"), code.count("SSS_TRANSMITTANCE"), "thin parts still let light through")
		# (A shader that does not compile has no parameters: a statement written over two lines once lost its first only.)
		assert_eq(_parameters(stripped, path), _parameters(code, path), "%s still compiles" % path.get_file())


func test_no_material_asks_on_its_own() -> void:
	var asks := RegEx.create_from_string("subsurf_scatter_enabled\\s*=\\s*true")
	var offenders: Array[String] = []
	for path: String in _files([".gd", ".tres", ".tscn"]):
		if asks.search(FileAccess.get_file_as_string(path)) != null:
			offenders.append(path)
	assert_eq(offenders, [] as Array[String], "set it from Subsurface.on, in a script")


func test_the_low_and_medium_presets_turn_it_off() -> void:
	var option: Dictionary = GraphicsOptions.find(Subsurface.OPTION)
	assert_eq(option["default"], true, "a player who never chose keeps the picture they had")
	assert_eq(option["presets"], [false, false, true, true])


func test_the_materials_follow_the_session() -> void:
	var was: bool = Subsurface.on
	for on: bool in [true, false]:
		Subsurface.on = on
		var tooth: StandardMaterial3D = CharacterMaterials._mouth_material(CharacterMaterials.Role.TEETH, null)
		assert_eq(tooth.subsurf_scatter_enabled, on, "teeth scatter only with the option on")
	Subsurface.on = was


## How many parameters the shader [param code] has, as the file [param path] would.
func _parameters(code: String, path: String) -> int:
	var shader := Shader.new()
	shader.code = code.replace("#include \"human_", "#include \"%s/human_" % path.get_base_dir())
	return shader.get_shader_uniform_list().size()


func _files(endings: Array[String]) -> Array[String]:
	var out: Array[String] = []
	var dirs: Array[String] = ROOTS.duplicate()
	while not dirs.is_empty():
		var dir: String = dirs.pop_back()
		for sub: String in DirAccess.get_directories_at(dir):
			dirs.append(dir.path_join(sub))
		for file: String in DirAccess.get_files_at(dir):
			if endings.any(func(ending: String) -> bool: return file.ends_with(ending)):
				out.append(dir.path_join(file))
	return out
