extends GutTest
## The pack canyons' surface (CanyonPackSetNative, CanyonLines.RELIEF) has no vertical step: across any section, two
## points half a metre apart are never tens of metres apart in height. A step is not a cliff (a cliff has a width the
## mesh can draw): the mesh draws it as a row of spikes and saw-teeth one cell wide, along the whole canyon.
## 2026-12-07: hundreds of them on every size of canyon (the two walls' noises meeting on the line's axis, which an
## inner canyon leaves; the side features' walls jumping a bench's width; talus cones cut at the walls' foot and under
## their cliffs; a deep canyon's ravines dropped at a cell's edge; the inner canyon's wander sliding).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_pack_canyons_no_step.gd

const Lines := preload("res://scenes/planet/canyon/canyon_lines.gd")
const Writer := preload("res://test/unit/test_pack_canyons.gd")

## Canyons of every size the map holds: [depth, width_top, width_bottom] (m).
const SIZES := [[200.0, 1000.0, 250.0], [300.0, 1500.0, 400.0], [450.0, 2400.0, 500.0], [914.0, 4574.0, 1026.0],
		[1200.0, 7000.0, 2000.0], [150.0, 3000.0, 1200.0]]
## The highest step allowed between two samples STEP_M apart (m). The steepest cliffs stay under it (a cliff is
## never narrower than 12 m); the steps this test was written for were 15 to 470 m.
const MAX_STEP_M := 15.0
const STEP_M := 0.5
## Sections across each canyon, SECTION_EVERY_M apart along it.
const SECTIONS := 24
const SECTION_EVERY_M := 777.0


func test_no_vertical_step_across_any_canyon() -> void:
	var w = Writer.new()
	for size: Array in SIZES:
		var records := [w._record(1, w._line(-20000, 20000, 2500), 5, size[0], size[1], size[2], 0, 40000, 40000)]
		var s: RefCounted = Lines.build_set(Lines.lines_from_records(w._decoded(records), Writer.MPD), Writer.MPD)
		assert_true(s != null and bool(s.ReliefOn()), "the set builds with its relief")
		if s == null:
			break
		var worst := 0.0
		var where := ""
		var steps := 0
		var half: float = 0.75 * float(size[1])
		var n := int(2.0 * half / STEP_M)
		for k in SECTIONS:
			var x := -9000.0 + k * SECTION_EVERY_M
			var last := 0.0
			for j in n + 1:
				var y := -half + j * STEP_M
				var z := float(s.Offset(w._dir(x, y), 3380.0, 0.0))
				if j > 0 and absf(z - last) > MAX_STEP_M:
					steps += 1
					if absf(z - last) > worst:
						worst = absf(z - last)
						where = "x %.0f y %.1f: %.1f -> %.1f" % [x, y, last, z]
				last = z
		assert_eq(steps, 0, "canyon %s: %d steps over %.0f m in %.1f m, the worst %.1f m at %s" % [
				str(size), steps, MAX_STEP_M, STEP_M, worst, where])
	w.free()
