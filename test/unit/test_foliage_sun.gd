extends GutTest
## Which light the forest is lit by (FoliageField._light): a moon stands in for the sun while a storm, or the night, puts it out,
## and the sun is taken back once it shines again (2027-01-01: the forest stayed black after a storm, for as long as a moon was up).

const Field := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
const SUN := 2.0
const MOON := 0.02

var _field: Node3D
var _sun: DirectionalLight3D
var _moon: DirectionalLight3D


func before_each() -> void:
	_sun = DirectionalLight3D.new()
	add_child_autofree(_sun)
	_sun.light_energy = SUN
	var moons := MoonLights.new()
	add_child_autofree(moons)
	_moon = moons._light_for(autofree(Node3D.new()))  # the light the game gives a moon
	_moon.light_energy = MOON
	for lamp: DirectionalLight3D in [_sun, _moon]:
		lamp.rotation.x = -PI * 0.5  # straight overhead
	_field = Field.new()
	_field._near_mats.append(ShaderMaterial.new())
	add_child_autofree(_field)


## The light on the crowns, [param later] ms after the last look for the sun.
func _crowns(later: int = DayLight.SUN_EVERY_MS) -> float:
	_field._sun_look_msec = Time.get_ticks_msec() - later
	_field._light(Transform3D.IDENTITY, Vector3.ZERO)
	return (_field._near_mats[0].get_shader_parameter("day_light") as Vector3).x


func test_the_sun_comes_back_after_a_storm() -> void:
	var fair := _crowns()
	assert_gt(fair, 1.0, "the sun lights the crowns")
	_sun.visible = false
	assert_lt(_crowns(), 0.1, "the storm puts the sun out")
	assert_eq(_field.sun, _moon, "the moon stands in for it")
	_sun.visible = true
	assert_almost_eq(_crowns(), fair, 1e-5, "the storm over, the forest is lit as before")
	assert_eq(_field.sun, _sun)


func test_through_a_night() -> void:
	_crowns()
	_sun.light_energy = MOON * 0.1
	_crowns()
	assert_eq(_field.sun, _sun, "sunset: the sun is kept for as long as it gives light")
	_sun.visible = false
	_crowns()
	assert_eq(_field.sun, _moon, "night")
	_moon.visible = false
	assert_almost_eq(_crowns(), 0.0, 1e-5, "the moon has set: only the sky's light, none here")
	assert_null(_field.sun)
	_moon.visible = true
	_crowns()
	assert_eq(_field.sun, _moon, "another moon rises")
	_sun.visible = true
	_crowns()
	assert_eq(_field.sun, _moon, "dawn: the sun gives less than the moon yet")
	_sun.light_energy = SUN
	_crowns()
	assert_eq(_field.sun, _sun, "morning, with the moon still up")


func test_the_scene_is_looked_through_once_a_second_and_never_in_the_sun() -> void:
	_crowns()
	var last: int = Time.get_ticks_msec() - 60000
	_field._sun_look_msec = last
	_field._light(Transform3D.IDENTITY, Vector3.ZERO)
	assert_eq(_field._sun_look_msec, last, "no look while the sun shines, a minute after the last one")
	_sun.visible = false
	_crowns()
	_sun.visible = true
	_crowns(300)
	assert_eq(_field.sun, _moon, "no look yet")
	_crowns()
	assert_eq(_field.sun, _sun, "a second after the last one")
