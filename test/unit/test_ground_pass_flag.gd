extends GutTest
## The Nova ground works out its rock once a frame: its shader leaves it out of the depth pass of the view GroundPassFlag
## names, and of that view only. A mirror, a reflection probe or the server must never be taken for it: their ground would
## come out without its rock.

const GroundPassFlagScript := preload("res://scenes/planet/ground_pass_flag.gd")
const SHADER := "res://assets/_universe/environment/terrain/terrain_biome.gdshaderinc"


func _key(euler_deg: Vector3, fov: float, at := Vector3.ZERO) -> Color:
	var basis := Basis.from_euler(euler_deg * (PI / 180.0))
	return GroundPassFlagScript.key_of(Transform3D(basis, at), Projection.create_perspective(fov, 16.0 / 9.0, 0.05, 1.0e7))


func _same(a: Color, b: Color) -> bool:  # in_depth_pass, in the shader
	return Vector3(a.r, a.g, a.b).distance_to(Vector3(b.r, b.g, b.b)) < 1e-4 and absf(a.a - b.a) < 1e-3


func test_a_view_is_known_by_its_direction_and_its_angle() -> void:
	var game := _key(Vector3(-20.0, 135.0, 0.0), 75.0)
	assert_gt(game.a, 0.0, "a view that is named is not nobody")
	assert_true(_same(game, _key(Vector3(-20.0, 135.0, 0.0), 75.0, Vector3(6.0e10, -2.0e9, 4.0))), "wherever it stands")
	assert_false(_same(game, _key(Vector3(-20.0, 135.1, 0.0), 75.0)), "a tenth of a degree away is another view")
	assert_false(_same(game, _key(Vector3(20.0, 135.0, 0.0), 75.0)), "a mirror looks the other way")
	assert_false(_same(_key(Vector3.ZERO, 75.0), _key(Vector3.ZERO, 90.0)), "a reflection probe's face, straight along the view")
	assert_false(_same(game, GroundPassFlagScript.NOBODY), "nobody is no one's view")


func test_only_the_effects_that_draw_the_ground_twice_ask_for_it() -> void:
	assert_false(GroundPassFlagScript.wanted(null))
	var environment := Environment.new()
	assert_false(GroundPassFlagScript.wanted(environment), "Low and Medium: one pass already")
	for effect: String in ["ssao_enabled", "ssil_enabled", "ssr_enabled"]:
		environment.set(effect, true)
		assert_true(GroundPassFlagScript.wanted(environment), effect)
		environment.set(effect, false)


func test_the_shader_draws_everything_unless_it_is_named() -> void:
	var text: String = FileAccess.get_file_as_string(SHADER)
	assert_string_contains(text,
			"uniform sampler2D %s : filter_nearest, repeat_disable, hint_default_transparent;" % GroundPassFlagScript.PARAM)
	assert_string_contains(text, "return view.w > 0.0 && ")
	assert_eq(text.count("in_depth_pass("), 2, "declared once, asked once: the rock's share")


func test_it_stays_out_of_a_run_without_a_graphics_card() -> void:
	if RenderingServer.get_rendering_device() != null:
		pass_test("this run has one")
		return
	var flag: Node = GroundPassFlagScript.new()
	add_child_autofree(flag)
	assert_null(flag.get("_mark"))
	RenderingServer.frame_pre_draw.emit()
	remove_child(flag)
	add_child(flag)
	assert_null(flag.get("_mark"), "nor when the player changes frame")
