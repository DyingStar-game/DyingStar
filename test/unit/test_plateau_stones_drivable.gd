extends GutTest
## Tarsis 3's corundum plateau stays open to vehicles: its scattered stones are either small enough to pass under a
## truck (never colliding, NovaScatter.is_solid) or great blocks far enough apart to drive between. The rock fallen from the
## canals' walls lies on the heap at their foot (test_canal_talus.gd: it leaves their middle free), where no truck goes.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_plateau_stones_drivable.gd

const NovaSites := preload("res://scenes/planet/nova/nova_sites.gd")

## The mini truck: its width over the wheels, and how high its body stands over the ground (m).
const TRUCK_WIDTH_M := 1.9
const TRUCK_CLEARANCE_M := 0.3
## How far a truck goes straight ahead before a great block, on average, at least (m).
const OPEN_PLATEAU_M := 400.0
const OPEN_BED_M := 30.0
const SCALE_STEPS := 40

var _layers: Array[Dictionary] = []


func before_all() -> void:
	var profile := load(NovaBody.body_biome_path("tarsis_3", "outcrop-plateau")) as NovaProfile
	for slot in range(1, NovaSchema.SCATTER_SLOTS + 1):
		var key := "scatter/s%d/" % slot
		if profile.own(key + "enabled") == true:
			_layers.append(_measure(profile, key))


func test_a_stone_is_small_or_a_great_block() -> void:
	assert_gt(_layers.size(), 0, "the plateau has its stones")
	for layer in _layers:
		if NovaSites.id_of(layer.site) == "crack/wall_foot":
			continue
		if layer.solid_share == 0.0:
			assert_lte(layer.highest_m, TRUCK_CLEARANCE_M, "%s: small stones pass under a truck" % layer.key)
		else:
			assert_gt(layer.solid_share, 0.5, "%s: a layer that stops a truck is one of great blocks" % layer.key)


func test_a_truck_drives_between_the_great_blocks() -> void:
	assert_gt(_open_run_m(""), OPEN_PLATEAU_M, "on the plateau")
	assert_gt(_open_run_m("crack/bed"), OPEN_BED_M, "in the middle of a canal")


## The mean straight run (m) of a truck among the blocks laid at site [param here].
func _open_run_m(here: String) -> float:
	var met_per_m := 0.0
	for layer in _layers:
		if NovaSites.keeps(layer.site, here):
			met_per_m += layer.per_m2 * layer.solid_share * (TRUCK_WIDTH_M + layer.solid_width_m)
	return 1.0 / met_per_m if met_per_m > 0.0 else INF


## What layer [param key] of [param profile] lays: how many a square metre, how high, and its colliding ones.
func _measure(profile: NovaProfile, key: String) -> Dictionary:
	var cell: float = profile.own(key + "cell_m")
	var sink: float = profile.own(key + "sink")
	var solid := 0
	var width := 0.0
	var highest := 0.0
	var paths: Array = profile.own(key + "meshes")
	for path: String in paths:
		var bounds := NovaScatter.load_mesh(path).get_aabb()
		for i in SCALE_STEPS:
			var scale := lerpf(profile.own(key + "scale_min"), profile.own(key + "scale_max"), (i + 0.5) / SCALE_STEPS)
			highest = maxf(highest, NovaScatter.proud_height(bounds, scale, sink))
			if profile.own(key + "solid") != false and NovaScatter.is_solid(bounds, scale, sink):
				solid += 1
				width += (bounds.size.x + bounds.size.z) * 0.5 * scale
	return {
		"key": key, "site": int(profile.own(key + "site")), "highest_m": highest,
		"per_m2": float(profile.own(key + "density")) * float(profile.own(key + "clump_share")) / (cell * cell),
		"solid_share": float(solid) / (paths.size() * SCALE_STEPS), "solid_width_m": width / maxi(solid, 1),
	}
