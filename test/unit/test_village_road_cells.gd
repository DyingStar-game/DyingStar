extends GutTest
## VillageRoadBed's per-cell index (cells_of, read by GradeBed.apply through make_ctx): the ground of a
## village's roads keeps its bits with the cell's own segments and pad areas instead of every segment of
## every road and a filter of the pads at each sub-vertex (~170 µs each in a 114-pad village, 2026-11-29).

const RADIUS := 6356000.0
const MPD := RADIUS * PI / 180.0


func _bed() -> Dictionary:
	var bed := VillageBed.record("village:v", 10.0, 45.0, 0.3, 300.0, 300.0)
	bed["z0"] = 100.0
	bed["gx"] = 0.02
	bed["gy"] = -0.01
	return bed


## Winding roads every way across the bed, of three widths.
func _zones(bed: Dictionary) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var roads: Array = []
	for r in 6:
		var pts := PackedVector2Array()
		var p := Vector2(rng.randf_range(-250.0, 250.0), rng.randf_range(-250.0, 250.0))
		var heading := rng.randf_range(0.0, TAU)
		for i in 30:
			pts.append(p)
			heading += rng.randf_range(-0.5, 0.5)
			p += Vector2(cos(heading), sin(heading)) * 15.0
		roads.append({"road_type": ["road", "path", "avenue"][r % 3], "width": [12.0, 4.0, 18.0][r % 3],
				"points": pts})
	var zones: Array = LayoutRoads.to_zones(roads, bed, Vector2.ZERO, MPD)
	for z: Dictionary in zones:
		z["_bbox"] = VillageRoadBed.bbox_of(z, MPD)
	return zones


func _pads(bed: Dictionary) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var out: Array = []
	for i in 30:
		var ll := HEALPix.vec2lonlat(PadBed.dir_at(bed, rng.randf_range(-250.0, 250.0), rng.randf_range(-250.0, 250.0), MPD))
		var rec := PadBed.record("prop:%02d" % i, ll.x, ll.y, rng.randf_range(-PI, PI), rng.randf_range(2.0, 20.0),
				rng.randf_range(2.0, 20.0), rng.randf_range(0.0, 6.0), 0.0)
		rec["z"] = 100.0 + rng.randf_range(-3.0, 3.0)
		rec["talus_m"] = rng.randf_range(0.0, 30.0)
		out.append(rec)
	var here := HEALPix.vec2lonlat(PadBed.dir_at(bed, 0.0, 0.0, MPD))
	var yard := PadBed.record("village:v%syard" % LayoutPads.UUID_TAG, here.x, here.y, 0.0, 60.0, 40.0, 2.0, 0.0)
	yard["z"] = 102.0
	yard["talus_m"] = 8.0
	out.append(yard)
	return out


func _points(bed: Dictionary, n: int, seed_value: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var out: Array = []
	for i in n:
		out.append(HEALPix.vec2lonlat(PadBed.dir_at(bed, rng.randf_range(-280.0, 280.0), rng.randf_range(-280.0, 280.0), MPD)))
	return out


func test_a_cell_s_segments_give_the_full_walk_s_answer() -> void:
	var bed := _bed()
	var zones := _zones(bed)
	var cells := VillageRoadBed.cells_of(zones, MPD)
	var on_band := 0
	for ll: Vector2 in _points(bed, 6000, 1):
		var full := VillageRoadBed.distance_out_m(ll, zones, MPD)
		var listed := VillageRoadBed.distance_out_listed_m(ll, cells.get(PadBed.cell_of(ll, MPD), []), MPD)
		if full < VillageRoadBed.BAND_M:
			assert_eq(listed, full)
			on_band += 1
		else:
			assert_true(listed >= VillageRoadBed.BAND_M, "off the band both ways")
	assert_gt(on_band, 500, "the sample crosses the roads")


func test_the_indexed_ground_keeps_its_bits() -> void:
	var bed := _bed()
	var zones := _zones(bed)
	var pads := _pads(bed)
	var plain := {"pads": pads, "villages": [bed], "village_roads": zones, "m_per_deg": MPD}
	var indexed := plain.duplicate()
	var both := PadBed.cells_and_frames_of(pads, MPD)
	indexed["pad_cells"] = both[0]
	indexed["pad_cell_frames"] = both[1]
	var areas := {}
	for cell: Vector2i in both[0]:
		areas[cell] = VillageRoadBed.areas_of(both[0][cell])
	indexed["pad_cell_areas"] = areas
	indexed["village_road_cells"] = VillageRoadBed.cells_of(zones, MPD)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2
	var moved := 0
	for ll: Vector2 in _points(bed, 4000, 3):
		var h := 100.0 + rng.randf_range(-10.0, 10.0)
		var want := GradeBed.apply(h, ll, plain)
		assert_eq(GradeBed.apply(h, ll, indexed), want)
		moved += int(want != h)
	assert_gt(moved, 1000)
