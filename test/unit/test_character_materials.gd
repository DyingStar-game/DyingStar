extends GutTest
## Every surface of the character gets a realistic, opaque material, shared between puppets.
##
## The glTF's own materials are alpha BLEND (no depth: dust and other depth-reading effects went through
## the avatar, playtest 2026-11-11) with mirror clear coats on cloth and hair. CharacterMaterials
## replaces them with overrides; these checks pin that no surface is left transparent, that each mesh is
## recognised for what it is, and that two puppets share the same material instances (one per role and
## texture, not one per avatar).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_character_materials.gd -gexit

const CHARACTER_SCENE := "res://assets/_universe/characters/humanoids/man_ddurieux.glb"


func _model() -> Node:
	var model: Node = (load(CHARACTER_SCENE) as PackedScene).instantiate()
	add_child_autofree(model)
	CharacterMaterials.apply(model)
	return model


func _surfaces(model: Node) -> Array:
	var out: Array = []
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var inst := node as MeshInstance3D
		for i in inst.mesh.get_surface_count():
			out.append([inst, i, inst.get_active_material(i)])
	return out


# A colour of ours the mirrors' double was not given: seen in a mirror, we were someone else.
func test_the_mirrors_double_gets_every_colour_of_ours() -> void:
	const SHADERS := "res://assets/_universe/characters/human/shaders/"
	const APART := [&"eye_colour", &"garment_dye"]  # on the head, on the body: never on one mesh, they may share a slot
	var slots: Dictionary = {}
	for file in DirAccess.get_files_at(SHADERS):
		if not file.get_extension() in ["gdshader", "gdshaderinc"]:
			continue
		var text: String = FileAccess.get_file_as_string(SHADERS + file)
		for found in RegEx.create_from_string("instance uniform \\w+ (\\w+)\\s*:\\s*instance_index\\((\\d+)\\)").search_all(text):
			var parameter := StringName(found.get_string(1))
			var slot: int = int(found.get_string(2))
			assert_true(MirrorDouble.INSTANCE_PARAMETERS.has(parameter), "%s (%s)" % [parameter, file])
			var before: StringName = slots.get(slot, parameter)
			assert_true(before == parameter or (before in APART and parameter in APART), "one colour a slot (%d)" % slot)
			assert_lt(slot, 16, "an instance has 16 of them")
			slots[slot] = parameter
	assert_gt(slots.size(), 12)


func test_no_surface_is_alpha_blended() -> void:
	for s in _surfaces(_model()):
		var mat: Material = s[2]
		assert_not_null(mat, "%s has a material" % s[0].name)
		if mat is BaseMaterial3D:
			assert_ne((mat as BaseMaterial3D).transparency, BaseMaterial3D.TRANSPARENCY_ALPHA,
					"%s is in the opaque pass" % s[0].name)
		elif mat is ShaderMaterial:
			assert_false((mat as ShaderMaterial).shader.code.contains("blend_mix") and
					(mat as ShaderMaterial).shader.code.contains("depth_draw_never"), "%s writes depth" % s[0].name)


func test_meshes_are_recognised() -> void:
	assert_eq(CharacterMaterials.role_of("test1_test1_male_muscle_13290"), CharacterMaterials.Role.SKIN)
	assert_eq(CharacterMaterials.role_of("test1_high-poly"), CharacterMaterials.Role.EYE)
	assert_eq(CharacterMaterials.role_of("test1_eyebrow004"), CharacterMaterials.Role.HAIR)
	assert_eq(CharacterMaterials.role_of("test1_short02"), CharacterMaterials.Role.HAIR)
	assert_eq(CharacterMaterials.role_of("test1_teeth"), CharacterMaterials.Role.TEETH)
	assert_eq(CharacterMaterials.role_of("test1_shoes03"), CharacterMaterials.Role.SHOES)
	assert_eq(CharacterMaterials.role_of("test1_male_casualsuit01"), CharacterMaterials.Role.CLOTH)


func test_a_baked_body_wears_the_skin_shaders() -> void:
	var look: CharacterAppearance = CharacterAppearance.preset("default_male")
	var near := CharacterMaterials.human_material(&"Face", look, true) as ShaderMaterial
	var far := CharacterMaterials.human_material(&"Face", look, false) as ShaderMaterial
	assert_eq(near.shader, CharacterMaterials.SKIN_SHADER, "close up: the skin's own lighting")
	assert_eq(far.shader, CharacterMaterials.SKIN_FAR_SHADER, "from afar: the light one")
	assert_same(CharacterMaterials.human_material(&"Face", look, true), near, "shared between avatars")
	assert_not_null((CharacterMaterials.human_material(&"Sclera_Cornea", look, true) as ShaderMaterial).next_pass,
			"wet eyes close up")


func test_two_puppets_share_their_materials() -> void:
	var a: Array = _surfaces(_model())
	var b: Array = _surfaces(_model())
	assert_eq(a.size(), b.size())
	for k in a.size():
		assert_same(a[k][2], b[k][2], "%s: one shared material, not one per avatar" % a[k][0].name)


# The bank's eyebrows and eyelashes (tools/character/hair_groom/groom.py) and the shader have to agree on which strips
# are the shade under the hairs: the first SHADE_STRIPS_BY_KIND ones of each, kept at every level of detail.
func test_brows_and_lashes_begin_with_the_strips_of_their_shade() -> void:
	var seen: Dictionary = {"eyebrows": 0, "eyelashes": 0}
	for asset: HumanAssetData in HumanBuilder.prepare().bank.assets:
		var kind: String = String(asset.kind)
		if not seen.has(kind):
			continue
		var label: String = "%s %d" % [kind, asset.slot]
		seen[kind] += 1
		var mat := ShaderMaterial.new()
		CharacterMaterials._set_face_lod(mat, asset)
		var per_hair: int = mat.get_shader_parameter(&"vertices_per_hair")
		var hairs: int = mat.get_shader_parameter(&"hair_count")
		assert_eq(per_hair * hairs, asset.vertex.size(), "%s: whole hairs" % label)
		var strips: int = CharacterMaterials.SHADE_STRIPS_BY_KIND[kind]
		var alike := true
		var others := 0
		for hair in hairs:
			var shade: bool = is_equal_approx(asset.color[hair * per_hair].g, asset.color[0].g)
			if hair < strips:
				alike = alike and shade
			elif not shade:
				others += 1
		assert_true(alike, "%s: its first %d strips are the shade" % [label, strips])
		assert_gt(others, int((hairs - strips) * 0.9), "%s: the rest are hairs" % label)
		assert_lt(asset.vertex.size(), 33000, "%s: what a face carries in each of its %d shapes"
				% [label, HumanBuilder.LIFE_SHAPES.size()])
		for i in range(1, asset.lods.size(), 2):
			assert_gt(hairs * asset.lods[i], strips * 1.3, "%s: hairs left at every level" % label)
	assert_eq(seen, {"eyebrows": 12, "eyelashes": CharacterAppearance.choice_count("eyelashes")})
