extends GutTest

const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"


func _crowd(count: int) -> CrowdSnapshot:
	var out := CrowdSnapshot.new()
	out.identity_seed = "parts"
	out.size = count
	out.draw_cap = count
	out.day_s = 90000.0
	return out


func test_a_big_crowd_worked_out_in_parts_is_the_same_as_in_one_go() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var routes := CrowdPlaces.routes_of_scene(VILLAGE)
	var n := CrowdScene.PART * 3
	var fresh := _crowd(n)
	var ready := _crowd(n)
	CrowdScene.prepare(ready, places, routes)
	assert_false(fresh.has_days(places, routes))
	assert_true(ready.has_days(places, routes))
	var viewer := [routes.node_at(3, 0.0)]
	assert_eq(CrowdScene.positions(fresh, places, routes, 19.5, viewer, PackedVector3Array(), PackedInt32Array([5]), viewer),
			CrowdScene.positions(ready, places, routes, 19.5, viewer, PackedVector3Array(), PackedInt32Array([5]), viewer))
