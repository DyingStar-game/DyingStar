extends GutTest
## The ground of a chunk that stands in for the finer ones being built (StandInGround): a shader of its own, so that the
## one every chunk wears has no `discard`; the same settings as the ground's; and the chunk's own dress back afterwards.

const GROUNDS: PackedStringArray = ["res://assets/_universe/environment/terrain/terrain_biome.gdshader",
		"res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader",
		"res://assets/_universe/environment/terrain/rocky_ground.gdshader",
		"res://assets/_universe/environment/terrain/terrain_far_flat.gdshader",
		"res://scenes/planet/planet_surface.gdshader"]
## The define of a stand-in's ground, and that of a ground a wreck has dug (NovaCrashPlain).
const OURS: PackedStringArray = ["#ifdef GROUND_STAND_IN", "#ifdef GROUND_CUT"]


## A `discard`, reached or not, doubles or triples what the ground costs (2026-12-30).
func test_only_a_stand_in_s_ground_discards() -> void:
	for path in GROUNDS:
		assert_eq(_discards(path, false, {}), PackedStringArray(), "%s: behind a define of ours" % path)
		assert_gt(_discards(path, true, {}).size(), 0, "%s: a stand-in's does" % path)


func test_a_stand_in_s_shader_is_the_ground_s_with_its_define() -> void:
	var ground := load(GROUNDS[1]) as Shader
	var made := StandInGround.shader_of(ground)
	assert_string_contains(made.code, StandInGround.DEFINE)
	assert_eq(made.code.replace(StandInGround.DEFINE + "\n", ""), ground.code)
	assert_same(StandInGround.shader_of(ground), made, "made once")


func test_a_chunk_wears_it_whole_and_gets_its_own_dress_back() -> void:
	var chunk := _chunk()
	var worn := chunk.get_surface_override_material(0)
	var terrain := PlanetTerrain.new()
	terrain._active_chunks["a"] = {"mesh_instance": chunk}
	var stale: Array[String] = ["a"]
	terrain._mark_stand_ins(stale, {})
	var twin := chunk.get_active_material(1) as ShaderMaterial
	assert_same(chunk.get_active_material(0), twin, "every surface")
	assert_same(twin.shader, StandInGround.shader_of((worn as ShaderMaterial).shader))
	assert_same(StandInGround.ground_of(chunk), worn, "what is hung on it wears the ground")
	stale.clear()
	terrain._mark_stand_ins(stale, {"a": true})
	assert_same(chunk.get_active_material(0), worn)
	assert_ne(chunk.get_active_material(1), twin)
	assert_true(terrain._stand_ins.is_empty())
	terrain.free()


func test_it_follows_the_settings_of_the_ground() -> void:
	var ground := ShaderMaterial.new()
	ground.shader = load(GROUNDS[3])
	ground.set_shader_parameter(&"far_albedo", Vector3(0.1, 0.2, 0.3))
	var twin := StandInGround.material_of(ground) as ShaderMaterial
	assert_eq(twin.get_shader_parameter(&"far_albedo"), Vector3(0.1, 0.2, 0.3))
	ground.set_shader_parameter(&"far_albedo", Vector3(0.4, 0.5, 0.6))
	StandInGround.follow_grounds()
	assert_eq(twin.get_shader_parameter(&"far_albedo"), Vector3(0.4, 0.5, 0.6))
	assert_same(StandInGround.material_of(ground), twin, "one for all its chunks")
	var id := ground.get_instance_id()
	ground = null
	StandInGround.follow_grounds()
	assert_false(StandInGround._twins.has(id), "gone with its ground")


func test_a_plain_material_is_its_own() -> void:
	var plain := StandardMaterial3D.new()
	assert_same(StandInGround.material_of(plain), plain)


## Two surfaces, the first under an override as on a Nova body.
func _chunk() -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	for surface in 2:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(surface, StandardMaterial3D.new())
	var chunk: MeshInstance3D = add_child_autofree(MeshInstance3D.new())
	chunk.mesh = mesh
	var ground := ShaderMaterial.new()
	ground.shader = load(GROUNDS[3])
	chunk.set_surface_override_material(0, ground)
	return chunk


## The lines of [param path] and of all it includes that discard, those behind a define of OURS or the others.
func _discards(path: String, behind: bool, seen: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if path in seen:
		return out
	seen[path] = true
	var word := RegEx.create_from_string("\\bdiscard\\b")
	var open: Array[bool] = []  # one per #if around the line: is it ours
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var code := line.split("//")[0].strip_edges()
		if code.begins_with("#if"):
			open.append(code in OURS)
		elif code.begins_with("#endif"):
			open.pop_back()
		elif line.strip_edges().begins_with("#include"):
			out.append_array(_discards(line.get_slice("\"", 1), behind, seen))
		elif word.search(code) != null and open.has(true) == behind:
			out.append("%s: %s" % [path.get_file(), code])
	return out
