extends GutTest
## A dusty body seen from an orbit (OrbitView): its maps are there for the body that has them, the shaders declare what it
## sends, and near the ground nothing of it shows.

const Orbit := preload("res://scenes/weather/orbit_view.gd")
const PASS := "res://scenes/_universe/environment/aerial_perspective.gdshader"
const NOVA_GROUND := "res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader"


func _uniforms(path: String) -> Dictionary:
	var names := {}
	for uniform: Dictionary in (load(path) as Shader).get_shader_uniform_list():
		names[String(uniform["name"])] = true
	return names


func test_the_pass_declares_what_is_sent() -> void:
	var names := _uniforms(PASS)
	for param: StringName in Orbit.LOOK:
		assert_true(names.has(String(param)), "%s is a uniform of the aerial pass" % param)
	for param: String in ["orbit_on", "orbit_currents", "orbit_haze", "orbit_bounce"]:
		assert_true(names.has(param), "%s is a uniform of the aerial pass" % param)


func test_the_ground_declares_what_is_sent() -> void:
	var names := _uniforms(NOVA_GROUND)
	for param: String in ["orbit_colours", "orbit_ground_map", "orbit_pixel_rad"]:
		assert_true(names.has(param), "%s is a uniform of Nova's ground" % param)


## A body without maps is sent nothing: the shaders' own values must leave it as it was.
func test_off_by_default() -> void:
	var off := {"orbit_on": ["orbit_view", "0.0"], "orbit_haze": ["atmosphere_common", "1.0"], "orbit_bounce": ["atmosphere_common", "1.0"]}
	for param: String in off:
		_assert_default("res://scenes/_universe/environment/%s.gdshaderinc" % off[param][0], param, off[param][1])
	_assert_default("res://assets/_universe/environment/terrain/orbit_colours.gdshaderinc", "orbit_colours", "0.0")


func _assert_default(path: String, param: String, value: String) -> void:
	var line := RegEx.create_from_string("uniform float %s\\b[^;]*= %s;" % [param, value.replace(".", "\\.")])
	assert_not_null(line.search(FileAccess.get_file_as_string(path)), "%s is %s until it is sent" % [param, value])


func test_tarsis_3_has_its_maps() -> void:
	for file: String in [Orbit.CURRENTS, Orbit.COLOURS]:
		var map := load(Orbit.MAPS_DIR % "tarsis_3" + file) as Texture2D
		assert_not_null(map, file)
		assert_eq(map.get_width(), map.get_height() * 2, "%s covers the whole body, longitude by latitude" % file)


func test_the_ground_near_the_eye_keeps_its_own_colours() -> void:
	assert_eq(Orbit.ground_share(0.0), 0.0)
	assert_eq(Orbit.ground_share(Orbit.GROUND_FROM_M), 0.0)
	assert_eq(Orbit.ground_share(Orbit.GROUND_FULL_M), 1.0)
	assert_eq(Orbit.ground_share(1800000.0), 1.0)
