extends GutTest
## WallVeil: what the dust walls let through between the eye and an effect drawn after them. A crater's glow and
## the streaks of its bombs were laid crisp over a wall that hid the volcano (PROD report, 2026-12).

## A wall 8 km long, 1.5 km high and 3 km deep, its box centred on the origin, its front toward +z.
const SIZE := Vector3(8000.0, 1500.0, 3000.0)


func _form() -> Dictionary:
	return {"size": SIZE, "deep": 0.4 * SIZE.z, "top_m": 1000.0, "extinction": 0.012, "open_air": 1.0,
		"front_margin": 0.85, "bow": 0.0, "tail_fall": 0.9, "tail_dust": 0.03}


func _box() -> Transform3D:
	return Transform3D(Basis.from_scale(SIZE), Vector3.ZERO)


## The front's place along z, in metres: size.z / 2 - deep * front_margin.
func _front_m() -> float:
	return SIZE.z * 0.5 - 0.4 * SIZE.z * 0.85


func test_no_dust_ahead_of_the_front_whole_dust_just_behind_it() -> void:
	var ahead := Vector3(0.0, -0.3, (_front_m() + 50.0) / SIZE.z)
	var behind := Vector3(0.0, -0.3, (_front_m() - 50.0) / SIZE.z)
	assert_eq(WallVeil.density_at(ahead, _form()), 0.0, "clear air ahead of the front")
	assert_gt(WallVeil.density_at(behind, _form()), 0.5 * WallVeil.EATEN, "the wall's body just behind it")


func test_no_dust_over_its_height_nor_out_of_its_box() -> void:
	var z := (_front_m() - 50.0) / SIZE.z
	assert_eq(WallVeil.density_at(Vector3(0.0, 0.45, z), _form()), 0.0, "over the wall's height")
	assert_eq(WallVeil.density_at(Vector3(0.6, -0.3, z), _form()), 0.0, "out of the box")


func test_the_dust_falls_off_over_its_tail() -> void:
	var near := WallVeil.density_at(Vector3(0.0, -0.3, (_front_m() - 100.0) / SIZE.z), _form())
	var far := WallVeil.density_at(Vector3(0.0, -0.3, -0.45), _form())
	assert_lt(far, near, "thinner toward the back")
	assert_gte(far, 0.03 * WallVeil.EATEN, "never below the tail's dust")


func test_a_glow_across_the_wall_is_hidden_and_one_beside_it_is_not() -> void:
	# The eye ahead of the front, the glow behind the wall's body, both low.
	var eye := Vector3(0.0, -300.0, 2500.0)
	var glow := Vector3(0.0, -300.0, -1000.0)
	var depth := WallVeil.optical_depth(eye, glow, _box(), _form())
	assert_lt(exp(-depth), 0.01, "a kilometre of a wall's body hides it")
	var beside := Vector3(6000.0, -300.0, 2000.0)
	assert_eq(WallVeil.optical_depth(eye, beside, _box(), _form()), 0.0, "a view that misses the box: nothing")


func test_the_eye_inside_the_wall_sees_a_near_thing_better_than_a_far_one() -> void:
	var eye := Vector3(0.0, -300.0, _front_m() - 100.0)
	var near := exp(-WallVeil.optical_depth(eye, eye + Vector3(50.0, 0.0, 0.0), _box(), _form()))
	var far := exp(-WallVeil.optical_depth(eye, eye + Vector3(2000.0, 0.0, 0.0), _box(), _form()))
	assert_gt(near, 0.5, "50 m in the dust: still seen")
	assert_lt(far, near, "2 km in the dust: less")


func test_under_a_roof_the_wall_hides_nothing() -> void:
	var form := _form()
	form["open_air"] = 0.0
	var eye := Vector3(0.0, -300.0, 2500.0)
	assert_eq(WallVeil.optical_depth(eye, Vector3(0.0, -300.0, -1000.0), _box(), form), 0.0)


func test_a_registered_effect_gets_its_veil_and_back_to_one_without_walls() -> void:
	var kept: Array = WallVeil._users
	WallVeil._users = []
	var material := ShaderMaterial.new()
	var anchor: Node3D = autofree(Node3D.new())
	WallVeil.veil(material, anchor)
	WallVeil.veil(material, anchor)
	assert_eq(WallVeil._users.size(), 1, "registered once")
	# Out of the tree its place is unknown: nothing in the way.
	var none: Array[Node3D] = []
	WallVeil.feed(Vector3.ZERO, none)
	assert_null(material.get_shader_parameter("wall_veil"), "nothing to send: 1 is the shader's default")
	WallVeil._users[0][2] = 0.2  # as if a wall hid it last frame
	WallVeil.feed(Vector3.ZERO, none)
	assert_eq(material.get_shader_parameter("wall_veil"), 1.0, "the wall gone: seen whole again")
	WallVeil._users = kept


func test_every_effect_drawn_after_the_walls_registers() -> void:
	for path: String in ["res://scenes/planet/volcano/volcano_vent_glow.gd", "res://scenes/planet/volcano/volcano_stone_field.gd",
			"res://scenes/planet/weather/weather_phenomena.gd"]:
		assert_string_contains(FileAccess.get_file_as_string(path), "WallVeil.veil(", path.get_file())
	var include := FileAccess.get_file_as_string("res://scenes/planet/weather/dust_sea_light.gdshaderinc")
	assert_string_contains(include, "* wall_veil;", "sea_fog carries the veil")
