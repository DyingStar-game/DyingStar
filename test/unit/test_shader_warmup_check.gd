extends GutTest
## The check that no shader is left out of the warm-up (tools/ci/shader_warmup_check.gd) says so when one is. The check itself
## runs as a job of its own, on the whole project.

const Check := preload("res://tools/ci/shader_warmup_check.gd")
const PREPARED := {"res://a.gdshader": true}


func test_a_shader_left_out_is_named_with_where_it_goes() -> void:
	var found: Array[String] = ["res://a.gdshader", "res://b.gdshader", "res://c.glsl", "res://d.gd"]
	var faults := Check.faults_of(found, PREPARED, {})
	assert_eq(faults.size(), 3)
	assert_string_contains(faults[0], "res://b.gdshader")
	assert_string_contains(faults[0], "BY_FORMAT")
	assert_string_contains(faults[1], "COMPUTE")
	assert_string_contains(faults[2], "IN_CODE")


func test_a_shader_left_out_on_purpose_passes() -> void:
	var found: Array[String] = ["res://a.gdshader", "res://b.gdshader"]
	assert_eq(Check.faults_of(found, PREPARED, {"res://b.gdshader": "a tool's"}), [] as Array[String])


func test_an_exemption_with_no_use_is_a_fault() -> void:
	var found: Array[String] = ["res://a.gdshader"]
	var faults := Check.faults_of(found, PREPARED, {"res://a.gdshader": "warmed since", "res://gone.gdshader": "deleted"})
	assert_eq(faults.size(), 2)


func test_a_shader_written_in_a_script_is_seen() -> void:
	assert_true(Check.holds_shader('const S := """shader_type spatial;\nvoid fragment() {}"""'))
	assert_true(Check.holds_shader('const S := """\nshader_type canvas_item;\n"""'))
	assert_true(Check.holds_shader('const S := """\n#version 450\n"""'))
	assert_false(Check.holds_shader('code.replace("shader_type spatial;", "x")'), "a text that only names it")
	assert_false(Check.holds_shader("## shader_type spatial; in a comment"))


## Every exemption is a shader of the project: deleted, its line goes too.
func test_the_exemptions_are_shaders_of_the_game() -> void:
	for path: String in Check.EXEMPT:
		assert_true(ResourceLoader.exists(path), path)
