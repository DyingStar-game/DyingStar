extends GutTest
## A character's shader that lights itself (a light() of its own) under a lamp with a surface -- AreaLight3D, the
## ceilings' LED panels and bars. The engine hands such a lamp to a light() only if it asks for it; unasked, it
## lights the material as a plain one: skin under a panel lost its scattering and showed every wrinkle at full
## relief (an old forehead read as corrugated), hair lost its highlights. human_lamp.gdshaderinc asks for it.

const SHADERS := "res://assets/_universe/characters/human/shaders/"

## The shaders whose light() leaves such a lamp to the engine, and why.
const LEFT_TO_THE_ENGINE := {
	"human_eye_wet.gdshader": "a wet eye mirrors the panel's own shape, which the engine draws",
	"human_iris.gdshader": "plain matt light but for a sun's caustic",
}


func test_every_light_of_a_character_takes_the_ceiling_lamps() -> void:
	var seen: int = 0
	for file: String in DirAccess.get_files_at(SHADERS):
		if file.get_extension() not in ["gdshader", "gdshaderinc"]:  # the strands' light() is in the include two share
			continue
		var code: String = FileAccess.get_file_as_string(SHADERS + file)
		if not code.contains("void light()"):
			continue
		seen += 1
		if LEFT_TO_THE_ENGINE.has(file):
			assert_false(code.contains("LIGHT_IS_AREA") or code.contains("lamp_colour("),
					"%s is listed as left to the engine: take it off the list" % file)
			continue
		assert_string_contains(code, "human_lamp.gdshaderinc", "%s includes the lamps" % file)
		assert_string_contains(code, "lamp_colour(LIGHT_COLOR, LIGHT_IS_AREA, LIGHT_AREA_DIFFUSE_MULTIPLIER,",
				"%s takes a lamp's light through lamp_colour" % file)
		var own: String = code.substr(code.find("void light()"))
		assert_false(own.contains("LIGHT_COLOR *") or own.contains("LIGHT_COLOR /"),
				"%s: no light taken straight from LIGHT_COLOR beside it" % file)
	assert_gt(seen, 3, "the character shaders were found")


func test_the_lamps_compile_with_the_shaders() -> void:
	# A light() that names LIGHT_IS_AREA must still be a shader the engine takes: a broken one draws nothing.
	for file: String in ["human_skin.gdshader", "human_hair_strands.gdshader", "human_hair_portrait.gdshader",
			"human_beard_portrait.gdshader", "human_hair_shell.gdshader", "human_hair_scalp.gdshader"]:
		var shader: Shader = load(SHADERS + file)
		assert_not_null(shader, file)
		assert_gt(shader.get_shader_uniform_list().size(), 0, "%s compiles (its uniforms are listed)" % file)
