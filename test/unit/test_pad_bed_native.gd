extends GutTest
## PadBedNative, the C# twin of PadBed.apply on a cell's pads (GradeBed.apply in a village chunk), gives the
## GDScript's bits: dense villages whose aprons and taluses overlap, two pads sharing an edge (the uuid
## decides), notches, and through GradeBed.apply's per-cell index with the twin on and off.

const RADIUS := 6356000.0
const MPD := RADIUS * PI / 180.0
const LON := -39.53
const LAT := 24.69


func _pad(uuid: String, east_m: float, north_m: float, hx: float, hy: float, apron: float, z: float,
		talus: float, yaw: float) -> Dictionary:
	var rec := PadBed.record(uuid, LON + east_m / (MPD * cos(deg_to_rad(LAT))), LAT + north_m / MPD,
			yaw, hx, hy, apron, 0.0)
	rec["z"] = z
	rec["talus_m"] = talus
	return rec


func _village(with_notches: bool) -> Array:
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 1130
	for i in 80:
		out.append(_pad("prop:%02d" % ((i * 37) % 80), rng.randf_range(-150.0, 150.0), rng.randf_range(-150.0, 150.0),
				rng.randf_range(0.6, 30.0), rng.randf_range(0.6, 30.0), rng.randf_range(0.0, 8.0),
				100.0 + rng.randf_range(-4.0, 4.0), rng.randf_range(0.0, 120.0), rng.randf_range(-PI, PI)))
	out.append(_pad("prop:zz", 0.0, 0.0, 5.0, 5.0, 2.0, 101.0, 10.0, 0.0))
	out.append(_pad("prop:aa", 10.0, 0.0, 5.0, 5.0, 2.0, 99.0, 10.0, 0.0))
	if with_notches:
		for k in 3:
			out.append(PadBed.notch_record("notch|prop:lift%d" % k, LON + (k * 40.0 - 40.0) / (MPD * cos(deg_to_rad(LAT))),
					LAT + 20.0 / MPD, 0.4 * k, 6.0, 4.0, 95.0))
	return out


func _native(pads: Array) -> Array:
	var indexed := PadBed.cells_and_frames_of(pads, MPD)
	var native := PadBed.make_native(pads, indexed, MPD)
	return [native, indexed]


func _assert_twin(pads: Array, seed_value: int) -> void:
	var made := _native(pads)
	var native: RefCounted = made[0]
	assert_true(native != null, "the C# twin is built (DyingStar.dll current)")
	if native == null:
		return
	var cells: Dictionary = made[1][0]
	var cell_frames: Dictionary = made[1][1]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var moved := 0
	var differ := 0
	for i in 8000:
		var ll := Vector2(LON + rng.randf_range(-220.0, 220.0) / (MPD * cos(deg_to_rad(LAT))),
				LAT + rng.randf_range(-220.0, 220.0) / MPD)
		var h := 100.0 + rng.randf_range(-20.0, 20.0)
		var cell := PadBed.cell_of(ll, MPD)
		var want := PadBed.apply(h, ll, cells.get(cell, []), MPD, cell_frames.get(cell, []))
		var got: float = native.call("Apply", h, ll)
		if got != want:
			differ += 1
		moved += int(want != h)
	assert_eq(differ, 0, "bit for bit")
	assert_gt(moved, 2000, "the sample stands on pads, aprons, taluses")


func test_the_twin_gives_the_gdscript_bits() -> void:
	_assert_twin(_village(false), 31)


func test_with_notches_too() -> void:
	_assert_twin(_village(true), 32)


func test_the_shared_edge_goes_to_the_lower_uuid() -> void:
	var pads := _village(false)
	var made := _native(pads)
	if made[0] == null:
		fail_test("no C# twin")
		return
	var ll := Vector2(LON + 5.0 / (MPD * cos(deg_to_rad(LAT))), LAT)
	var cell := PadBed.cell_of(ll, MPD)
	for h: float in [90.0, 100.0, 110.0]:
		assert_eq((made[0] as RefCounted).call("Apply", h, ll),
				PadBed.apply(h, ll, made[1][0].get(cell, []), MPD, made[1][1].get(cell, [])))


func test_grade_bed_apply_is_the_same_with_and_without_the_twin() -> void:
	var pads := _village(true)
	var ctx_of := func(native_on: bool) -> Dictionary:
		PadBed.use_native = native_on
		var indexed := PadBed.cells_and_frames_of(pads, MPD)
		var ctx := {"pads": pads, "m_per_deg": MPD, "pad_cells": indexed[0], "pad_cell_frames": indexed[1]}
		var n := PadBed.make_native(pads, indexed, MPD)
		if n != null:
			ctx["pad_native"] = n
		return ctx
	var with_twin: Dictionary = ctx_of.call(true)
	var without: Dictionary = ctx_of.call(false)
	PadBed.use_native = true
	assert_true(with_twin.has("pad_native"))
	assert_false(without.has("pad_native"))
	var rng := RandomNumberGenerator.new()
	rng.seed = 33
	var differ := 0
	for i in 4000:
		var ll := Vector2(LON + rng.randf_range(-220.0, 220.0) / (MPD * cos(deg_to_rad(LAT))),
				LAT + rng.randf_range(-220.0, 220.0) / MPD)
		var h := 100.0 + rng.randf_range(-20.0, 20.0)
		differ += int(GradeBed.apply(h, ll, with_twin) != GradeBed.apply(h, ll, without))
	assert_eq(differ, 0)
