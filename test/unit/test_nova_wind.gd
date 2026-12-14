extends GutTest
## NovaWind: the prevailing wind the scatter turns its objects by, and NovaScatter's basis facing it.

const NovaWind := preload("res://scenes/planet/nova/nova_wind.gd")


func _dir(lat_deg: float, lon_deg: float) -> Vector3:
	var lat := deg_to_rad(lat_deg)
	var lon := deg_to_rad(lon_deg)
	return Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))


func test_wind_is_a_unit_tangent_everywhere() -> void:
	for lat in range(-90, 91, 5):
		for lon in range(0, 360, 45):
			var up := _dir(lat, lon)
			var w := NovaWind.prevailing(up)
			assert_almost_eq(w.length(), 1.0, 1e-5, "unit at %d, %d" % [lat, lon])
			assert_almost_eq(w.dot(up), 0.0, 1e-4, "tangent at %d, %d" % [lat, lon])


func test_belts_blow_west_then_east_then_west() -> void:
	for lon in [0.0, 80.0, 200.0]:
		for sign in [1.0, -1.0]:
			var up := _dir(0.0, lon)
			var east := Vector3(up.z, 0.0, -up.x).normalized()
			assert_lt(NovaWind.prevailing(up).dot(east), -0.9, "trades blow west at the equator")
			up = _dir(45.0 * sign, lon)
			east = Vector3(up.z, 0.0, -up.x).normalized()
			assert_gt(NovaWind.prevailing(up).dot(east), 0.9, "westerlies blow east at 45 degrees")
			up = _dir(80.0 * sign, lon)
			east = Vector3(up.z, 0.0, -up.x).normalized()
			assert_lt(NovaWind.prevailing(up).dot(east), 0.0, "polar easterlies blow west")


func test_same_wind_twice() -> void:
	var up := _dir(23.0, 131.0)
	assert_eq(NovaWind.prevailing(up), NovaWind.prevailing(up))


func test_basis_faces_the_wind() -> void:
	var up := _dir(-25.68, -99.08)
	var w := NovaWind.prevailing(up)
	var b := NovaScatter._basis_to_wind(up, w, 0.0)
	assert_almost_eq(b.x.dot(w), 1.0, 1e-4, "+X along the wind")
	assert_almost_eq(b.y.dot(up), 1.0, 1e-5, "+Y up")
	assert_almost_eq(b.determinant(), 1.0, 1e-4, "no mirror")
	var turned := NovaScatter._basis_to_wind(up, w, PI * 0.5)
	assert_almost_eq(turned.x.dot(w), 0.0, 1e-4, "a quarter turn off the wind")
