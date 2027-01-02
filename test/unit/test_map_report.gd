extends GutTest

const MapReport := preload("res://server/map_report.gd")


func test_zones_say_their_planet() -> void:
	var bounds := {"min_x": 0.0, "max_x": 1.0, "min_y": 0.0, "max_y": 1.0, "min_z": 0.0, "max_z": 1.0}
	assert_eq(MapReport.zones_of([
		{"world": "planet", "planet_name": "tarsis_3", "bounds": bounds},
		{"world": "space"},
	]), [{"planet": "tarsis_3", "bounds": bounds}, {"planet": null, "bounds": null}])


func test_a_cave_plan_stands_on_its_planet() -> void:
	var catalog: Resource = load("res://assets/planets/tarsis_4/rivers/tarsis_4_caves.tres")
	var site: CavePlacement = catalog.sites[0]
	var plan: Dictionary = MapReport.plan_of(CaveLayoutV8.layout(site.profile.snapshot(site.seed)), site.cave_transform())
	assert_false(plan["rooms"].is_empty())
	assert_false(plan["galleries"].is_empty())
	var at: Array = plan["rooms"][0]["at"]
	assert_almost_eq(Vector3(at[0], at[1], at[2]).length(), site.planet_radius_m, 5000.0)
