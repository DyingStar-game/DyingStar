extends GutTest
## The far carpet's pieces end with their forest (NovaScatter.sheet_cover).

const HALF := 1.0e-5  # half a piece's side, seen from the planet's centre
const JUNGLE := 7
const SAND := 3

var _up := Vector3(0.3, 0.5, 0.8).normalized()


func test_a_piece_inside_its_forest_is_whole() -> void:
	assert_eq(NovaScatter.sheet_cover(func(_dir: Vector3) -> int: return JUNGLE, JUNGLE, _up, 0.7, HALF), NovaScatter.SHEET_WHOLE)


func test_a_piece_out_of_its_forest_is_not_laid() -> void:
	assert_eq(NovaScatter.sheet_cover(func(_dir: Vector3) -> int: return SAND, JUNGLE, _up, 0.7, HALF), 0)


## Whatever way the piece is turned, each point answers for the ground under it: the row of bits is its own axes'.
func test_a_piece_across_the_frontier_keeps_the_points_inside() -> void:
	for yaw: float in [0.0, 0.7, 2.0, 4.4]:
		var frame := NovaScatter._basis_on(_up, yaw)
		var variant_at := func(dir: Vector3) -> int:
			return JUNGLE if (dir - _up).dot(frame.x) < -0.5 * HALF else SAND
		assert_eq(NovaScatter.sheet_cover(variant_at, JUNGLE, _up, yaw, HALF), 0b001001001, "turned by %.1f" % yaw)
		variant_at = func(dir: Vector3) -> int:
			return JUNGLE if (dir - _up).dot(frame.z) > 0.5 * HALF else SAND
		assert_eq(NovaScatter.sheet_cover(variant_at, JUNGLE, _up, yaw, HALF), 0b111000000, "turned by %.1f" % yaw)


func test_only_the_far_carpet_is_a_sheet() -> void:
	var dir := "res://assets/planets/tarsis_4/environment/jungle/"
	assert_true(NovaScatter.Foliage.is_sheet(dir + "canopee_1.glb"))
	assert_true(NovaScatter.Foliage.is_sheet(dir + "horizon_1.glb"))
	assert_false(NovaScatter.Foliage.is_sheet(dir + "dome_1.glb"))
	assert_false(NovaScatter.Foliage.is_sheet(dir + "nothing_of_the_kind.glb"))


## A piece follows the clumps point by point: the same answer as a tree's of the same forest standing there (NovaScatter.clump_weight).
func test_a_piece_over_a_clearing_keeps_the_points_in_the_clump() -> void:
	const NSIDE := 32768
	var d := {"nside": NSIDE, "clump_seed": 5, "clump_cells": 3, "clump_share": 0.5}
	var half := 0.5 * HEALPix.pixel_side_length(NSIDE, 1.0)
	var some := 0
	for k in 60:
		var ipix := 4 * NSIDE * NSIDE + 7919 * k
		var at := HEALPix.pix2face_xy(NSIDE, ipix)
		var up := HEALPix.pix2vec_nest(NSIDE, ipix)
		var frame := NovaScatter._basis_on(up, 0.3 * k)
		var cover := NovaScatter.clump_cover(d, at.face, at.ix + 0.5, at.iy + 0.5, up, 0.3 * k, half)
		for i in 9:
			var there := (up + (frame.x * (i % 3 - 1) + frame.z * (i / 3 - 1)) * half).normalized()
			var cell := HEALPix._vec_to_face_xy(there, at.face, NSIDE)
			var kept := NovaScatter.clump_weight(d.clump_seed, at.face, cell.x, cell.y, d.clump_cells, d.clump_share)
			if absf(kept - 0.5) > 0.02:
				assert_eq(bool(cover >> i & 1), kept > 0.5, "piece %d, point %d" % [k, i])
		some += int(cover != 0 and cover != NovaScatter.SHEET_WHOLE)
	assert_gt(some, 5, "some pieces are cut")
