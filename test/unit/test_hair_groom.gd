extends GutTest

## HairGroom grows a head of hair from its settings (HairCut) on the neutral head (HairHead).


func test_a_cut_round_trips_through_its_bytes() -> void:
	var cut := HairCut.preset("bob")
	var back: HairCut = HairCut.from_bytes(cut.to_bytes())
	assert_eq(back.to_bytes(), cut.to_bytes())
	assert_eq(back.part, HairCut.Part.CENTRE)
	assert_eq(cut.to_bytes().size(), HairCut.BYTES)
	cut.low_line = 0.6
	assert_almost_eq(HairCut.from_bytes(cut.to_bytes()).low_line, 0.6, 0.003, "the low hairline")
	assert_eq(HairCut.from_bytes(cut.to_bytes().slice(0, HairCut.V4_BYTES)).low_line, 0.0, "a version 4 cut has none")


func test_every_preset_grows_hair_on_the_scalp_and_out_of_the_head() -> void:
	var head: HairHead = HairHead.shared()
	for id: String in HairCut.PRESETS:
		var started: int = Time.get_ticks_msec()
		var made: Array[HumanAssetData] = HairGroom.new(head).grow(HairCut.preset(id))
		var ms: int = Time.get_ticks_msec() - started
		var cut := HairCut.preset(id)
		assert_eq(made[0].style, &"scalp", "%s: the scalp seen through the hairs first" % id)
		assert_gt(made[0].index.size(), 0, "%s: the shell has triangles" % id)
		if cut.shell_only():
			assert_eq(made.size(), 1, "%s: a stubble is its shell alone" % id)
			continue
		var strands: HumanAssetData = made[1]
		var guides: int = HairStrands.guide_count(strands)
		assert_gt(guides, 450, "%s: guides" % id)
		var inside: int = 0
		var worst: float = 0.0
		for k in range(0, strands.strand_points.size(), 7):
			var d: float = head.surface(strands.strand_points[k])[0]
			worst = minf(worst, d)
			inside += 1 if d < -0.002 else 0
		var share: float = float(inside) / (strands.strand_points.size() / 7.0)
		assert_lt(share, 0.01, "%s: hair stays out of the head (worst %.1f mm)" % [id, worst * 1000.0])
		gut.p("%s: %d guides x %d points, %d ms" % [id, guides, strands.strand_size, ms])


func test_the_styles_past_the_catalogue_grow_and_name_a_style_of_it() -> void:
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var catalogue: Array = []
	for entry: Dictionary in CharacterAppearance.catalogue()["assets"].get("hair", []):
		catalogue.append(String(entry["id"]))
	var creator: GDScript = load("res://ui/character_creator/character_creator.gd")
	var labels: Dictionary = creator.get_script_constant_map()["HAIR_PRESET_LABELS"]
	var seen := {}
	for id: String in HairCut.MORE_PRESETS:
		assert_false(HairCut.PRESETS.has(id), "%s: not a catalogue style's name" % id)
		assert_true(catalogue.has(String(HairCut.MORE_PRESETS[id]["base"])), "%s: stored as a style of the catalogue" % id)
		assert_true(labels.has(id), "%s: the creator names it" % id)
		var cut := HairCut.preset(id)
		assert_false(seen.has(cut.to_bytes().hex_encode()), "%s: a cut of its own" % id)
		seen[cut.to_bytes().hex_encode()] = true
		assert_eq(HairCut.from_bytes(cut.to_bytes()).to_bytes(), cut.to_bytes(), "%s: a look stores it whole" % id)
		var made: Array[HumanAssetData] = HairGroom.new(head).grow(cut)
		assert_eq(made.size(), 2, "%s: a scalp, and strands" % id)
		assert_gt(HairStrands.guide_count(made[1]), 300, "%s: guides" % id)


func test_a_cut_is_the_same_hair_every_time() -> void:
	var head: HairHead = HairHead.shared()
	var a: Array[HumanAssetData] = HairGroom.new(head).grow(HairCut.preset("medium_wavy"))
	var b: Array[HumanAssetData] = HairGroom.new(head).grow(HairCut.preset("medium_wavy"))
	assert_eq(a[1].strand_points, b[1].strand_points)
	assert_same(HairGroom.assets_for(HairCut.preset("bun")), HairGroom.assets_for(HairCut.preset("bun")), "cached")


func test_the_csharp_twin_grows_the_same_hair() -> void:
	HumanBuilder.prepare()  # makes the C# twin on this (main) thread
	assert_true(HairGroom.native_instance() != null, "HairGroomNative.cs must load, or this tests nothing (rebuild the C#)")
	var head: HairHead = HairHead.shared()
	for id in ["short_crop", "medium_wavy", "afro", "ponytail", "bun", "crest", "quiff", "top_bun", "flyaways", "side_parted",
			"long_straight", "side_curtain"]:
		var cut := HairCut.preset({"quiff": "short_crop", "top_bun": "bun", "flyaways": "medium_wavy",
				"side_curtain": "long_straight"}.get(id, id)) if id != "side_parted" else _side_parted(HairCut.Part.LEFT)
		if id == "side_curtain":
			cut.part = HairCut.Part.RIGHT
			cut.volume = 1.0
		if id == "quiff":
			cut.part = HairCut.Part.UP
			cut.volume = 0.8
		elif id == "top_bun":
			cut.tie = HairCut.Tie.TOP_BUN
			cut.flyaways = 0.7
		elif id == "flyaways":
			cut.flyaways = 1.0
		var started: int = Time.get_ticks_usec()
		var fast: Array[HumanAssetData] = HairGroom.new(head).grow(cut, true)
		var fast_ms: float = (Time.get_ticks_usec() - started) / 1000.0
		var slow: Array[HumanAssetData] = HairGroom.new(head).grow(cut, false)
		var a: PackedVector3Array = fast[1].strand_points
		var b: PackedVector3Array = slow[1].strand_points
		assert_eq(a.size(), b.size(), "%s: as many points" % id)
		var off: int = 0
		var n: int = fast[1].strand_size
		for s in mini(a.size(), b.size()) / n:
			for k in n:
				if a[s * n + k].distance_to(b[s * n + k]) > 1e-5:
					off += 1
					break
		assert_lt(float(off) / maxf(a.size() / n, 1), 0.005, "%s: C# and GDScript grow the same strands (%d differ)" % [id, off])
		assert_eq(fast[1].color, slow[1].color, "%s: same guides' colours" % id)
		assert_eq(fast[1].refs, slow[1].refs, "%s: same roots" % id)
		gut.p("%s: C# %.0f ms" % [id, fast_ms])


# Was (2026-12-26): a quiff's hair weighed nothing however long, and stood up to 40 cm above the head.
func test_long_hair_falls_out_of_a_quiff() -> void:
	HumanBuilder.prepare()
	var short: float = _height(HairCut.Part.UP, 0.45)
	gut.p("above the crown: %.1f cm at 15 cm long, %.1f at 20, %.1f at 30, %.1f at 55" % [100.0 * short,
			100.0 * _height(HairCut.Part.UP, 0.55), 100.0 * _height(HairCut.Part.UP, 0.7), 100.0 * _height(HairCut.Part.UP, 1.0)])
	assert_gt(short, _height(HairCut.Part.BACK, 0.45) + 0.02, "a quiff stands over hair combed back")
	for length: float in [0.55, 0.7, 1.0]:
		assert_almost_eq(_height(HairCut.Part.UP, length), _height(HairCut.Part.BACK, length), 0.01, "%.2f long: it lies back" % length)


## How far above the crown (m) the hair of a cut combed [param part]'s way goes, [param length] long.
func _height(part: int, length: float) -> float:
	var cut := HairCut.new()
	cut.part = part
	cut.length = length
	cut.volume = 0.8
	var top: float = -INF
	for point: Vector3 in HairGroom.new(HairHead.shared()).guides(cut, 0.3)[0]:
		top = maxf(top, point.y)
	return top - HairHead.shared().crown.y


# Was (2026-12-26): few strands have the highest layers, and each stood alone up to 12 mm over the outline of long hair; those
# of the whorl sprang up 2 cm from their roots.
func test_long_hair_lies_on_itself_on_top_of_the_head() -> void:
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for part: int in [HairCut.Part.CROWN, HairCut.Part.BACK]:
		var cut := HairCut.new()
		cut.part = part
		cut.length = 0.8
		cut.volume = 0.5
		var got: Array = HairGroom.new(head).guides(cut)
		var on_top := PackedFloat64Array()
		var whorl := PackedFloat64Array()
		for i in got[0].size():
			var point: Vector3 = got[0][i]
			if (point - head.centre).normalized().y < 0.9 or i % int(got[1]) == 0:
				continue
			on_top.append(head.surface(point)[0])
			if point.distance_to(head.crown) < 0.03:
				whorl.append(on_top[-1])
		on_top.sort()
		whorl.sort()
		var most: float = on_top[-1]
		var usual: float = on_top[int(on_top.size() * 0.9)]
		gut.p("combed %d: off the scalp %.1f mm at most, one point in ten over %.1f; round the whorl over %.1f" % [part, 1000.0 * most,
				1000.0 * usual, 1000.0 * whorl[int(whorl.size() * 0.9)]])
		assert_lt(most - usual, 0.0045, "combed %d: no strand stands alone over the others" % part)
		if part == HairCut.Part.CROWN:
			assert_lt(whorl[int(whorl.size() * 0.9)], usual * 0.55, "it lies flat where it whorls")


## The turns (deg) between the consecutive segments of every guide of [param strands], sorted.
func _turns(strands: HumanAssetData) -> Array:
	var n: int = strands.strand_size
	var out: Array = []
	for k in strands.strand_points.size() / n:
		for i in range(1, n - 1):
			var a: Vector3 = strands.strand_points[k * n + i] - strands.strand_points[k * n + i - 1]
			var b: Vector3 = strands.strand_points[k * n + i + 1] - strands.strand_points[k * n + i]
			if a.length() > 1e-5 and b.length() > 1e-5:
				out.append(rad_to_deg(a.angle_to(b)))
	out.sort()
	return out


func test_long_and_curly_hair_is_drawn_round() -> void:
	# Drawn with the points it was grown with, long hair fell in 3 cm straight lines with corners (a turn in ten over
	# 20 degrees) and a curl was 4 or 5 segments a turn: squares.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for id: String in ["long_straight", "medium_wavy", "curly", "bob", "long_curly", "long_wavy", "afro"]:
		var cut := HairCut.preset(id)
		var style: Dictionary = HairGroom.style_of(cut)
		var strands: HumanAssetData = HairGroom.new(head).grow(cut)[1]
		var drawn: int = strands.strand_size - 1
		assert_eq(drawn, int(style["draw_seg"]), "%s: drawn with its style's segments" % id)
		assert_gt(drawn, int(style["strand_seg"]), "%s: more points than it is grown with" % id)
		assert_eq(drawn % 4, 0, "%s: the far levels of detail draw every second and fourth point" % id)
		assert_lte(drawn, HairGroom.MAX_DRAW_SEGMENTS, "%s: within the budget" % id)
		var turns: Array = _turns(strands)
		var p90: float = turns[int(turns.size() * 0.9)]
		gut.p("%s: %d -> %d segments, turns p50 %.1f p90 %.1f deg" % [id, int(style["strand_seg"]), drawn,
				turns[turns.size() / 2], p90])
		if cut.curl < 0.15:
			assert_lt(p90, 16.0, "%s: straight hair bends a little at a time (%.1f deg)" % [id, p90])
		elif id == "curly":
			assert_lt(p90, 40.0, "%s: a curl is many short turns (%.1f deg)" % [id, p90])
		else:
			# At 32 segments at most a long curl was 4.6 to 5.7 points a turn: a zigzag from the side.
			var a_turn: float = float(drawn) * float(style["pitch"]) / float(style["top"])
			assert_gte(a_turn, HairGroom.MIN_CURL_POINTS, "%s: %.1f points a turn of its curl" % [id, a_turn])
			if id != "afro":  # a coil's corners are its frizz (0.9 of a step's direction), not its curl's
				assert_lt(p90, 45.0, "%s: a long curl is round too (%.1f deg)" % [id, p90])
		# More points a hair, fewer hairs: the vertices of straight hair. Short hair has more hairs, of few points.
		var straight: float = HairGroom.GUIDES * lerpf(0.6, 1.4, cut.density) * HairGroom.BUDGET_DRAW_SEGMENTS
		assert_lte(float(int(style["guides"]) * drawn), straight + drawn, "%s: no more vertices than straight hair" % id)
		if float(style["top"]) >= HairGroom.SHORT_BELOW.y:
			assert_lte(int(style["guides"]), roundi(HairGroom.GUIDES * lerpf(0.6, 1.4, cut.density)), "%s: no more guides" % id)
	# A short cut is left as it is grown: its points are close enough.
	var crop: Dictionary = HairGroom.style_of(HairCut.preset("short_crop"))
	assert_eq(int(crop["draw_seg"]), int(crop["strand_seg"]), "a short crop needs no more points")


func test_a_curl_too_tight_to_draw_is_opened() -> void:
	# A coil grown long, or tied flat (12 segments): turns of 2 or 3 points were noise, not curls.
	for tie: int in [HairCut.Tie.LOOSE, HairCut.Tie.BUN, HairCut.Tie.PONYTAIL]:
		var cut := HairCut.preset("afro")
		cut.length = 0.9
		cut.tie = tie as HairCut.Tie
		var style: Dictionary = HairGroom.style_of(cut)
		var a_turn: float = float(style["draw_seg"]) * float(style["pitch"]) / float(style["top"])
		assert_gte(a_turn, HairGroom.MIN_CURL_POINTS - 1e-6, "tie %d: %.1f points a turn" % [tie, a_turn])


func test_a_curl_stays_round_where_a_hair_hangs_straight() -> void:
	# What a curl winds around was taken at each point from the path and the vertical: on a hair hanging (or
	# standing) almost straight it spun round from one point to the next, and the curl had corners everywhere.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var groom := HairGroom.new(head)
	groom._seed(PackedByteArray([1, 2, 3]))
	var strand := PackedVector3Array()
	var from: Vector3 = head.centre + Vector3(0.5, 0.5, 0.0)  # clear of the head and of the shoulders
	for k in 65:
		# Down, swaying a third of a millimetre round the vertical.
		strand.append(from + Vector3(0.0003 * sin(k * 0.9), -0.004 * k, 0.0003 * cos(k * 1.3)))
	var style := {"pitch": 0.04, "curl": 0.006}
	var curled: PackedVector3Array = groom._curl(strand, style, 0.002)
	var worst: float = 0.0
	for k in range(9, 64):  # past the root, where the curl opens
		worst = maxf(worst, rad_to_deg((curled[k] - curled[k - 1]).angle_to(curled[k + 1] - curled[k])))
	# 10 points a turn at most (pitch 4 cm x 0.8, 4 mm apart): turns of some 40 degrees.
	assert_lt(worst, 60.0, "no corner in a hanging curl (%.1f deg)" % worst)


func test_a_smoothed_strand_goes_through_the_points_it_was_grown_with() -> void:
	var grown := PackedVector3Array([Vector3.ZERO, Vector3(0.0, 0.03, 0.0), Vector3(0.02, 0.05, 0.0), Vector3(0.05, 0.05, 0.01),
			Vector3(0.07, 0.03, 0.02)])
	var fine: PackedVector3Array = HairGroom._smoothed(grown, 17)
	assert_eq(fine.size(), 17)
	for i in grown.size():
		assert_almost_eq(fine[i * 4], grown[i], Vector3.ONE * 1e-9, "its own point %d is on the curve" % i)
	# Between them, on the outside of the corner: the curve does not cut it as the chord did.
	var chord: Vector3 = (grown[1] + grown[2]) * 0.5
	assert_gt(fine[6].distance_to(chord), 0.001, "a curve between two points, not their chord")
	assert_lt(fine[6].distance_to(chord), 0.01, "and near it")
	assert_same(HairGroom._smoothed(grown, 5), grown, "as many points: itself")


func test_every_beard_preset_grows_on_the_face() -> void:
	var head: HairHead = HairHead.shared()
	for id: String in BeardCut.PRESETS:
		var cut := BeardCut.preset(id)
		var made: BeardGroom.Grown = BeardGroom.new(head).grow(cut)
		assert_between(made.covers, 0.01, 1.0, "%s: some of the beard's skin" % id)
		assert_gt(made.colours.size(), 20, "%s: strands" % id)
		assert_eq(made.strands.size(), made.colours.size() * BeardGroom.POINTS, "%s: each its points" % id)
		assert_eq(made.roots.size(), made.colours.size() * 3, "%s: on a triangle of skin" % id)
		var off: float = 0.0
		for s in made.colours.size():
			var at := Vector3.ZERO
			for k in 3:
				at += head.beard_position[made.roots[s * 3 + k]] * made.weights[s][k]
			off = maxf(off, at.distance_to(made.strands[s * BeardGroom.POINTS]))
		assert_lt(off, 1e-5, "%s: rooted in it" % id)
		if cut.is_stubble():
			assert_null(made.hairs, "%s: a stubble is the skin's shade, no mesh" % id)
			assert_eq(BeardGroom.assets_for(cut).size(), 0)
			continue
		var hairs: HumanAssetData = made.hairs
		assert_eq(hairs.style, &"hairs")
		assert_eq(hairs.refs.size(), hairs.vertex.size() * 3, "%s: every vertex rides the skin" % id)
		assert_eq(hairs.color.size(), hairs.vertex.size())
		assert_gt(hairs.index.size(), 600, "%s: hairs" % id)
	var moustache: BeardGroom.Grown = BeardGroom.new(head).grow(BeardCut.preset("moustache"))
	var full: BeardGroom.Grown = BeardGroom.new(head).grow(BeardCut.preset("full"))
	assert_lt(moustache.hairs.index.size(), full.hairs.index.size(), "a moustache is less hair than a full beard")
	assert_lt(moustache.covers, full.covers * 0.5)


## How much of the skin the hair of [param cut] hides, 0..1 (its shell's colour), over the places of the scalp where
## [param there] (their direction from the skull's centre) is true: [the least, the most].
func _hidden(cut: HairCut, there: Callable) -> Vector2:
	var head: HairHead = HairHead.shared()
	var shell: HumanAssetData = HairGroom.new(head).grow(cut)[0]
	var out := Vector2(1.0, 0.0)
	for r in head.shell_vertex.size():
		var rel: Vector3 = (head.scalp_position[head.shell_vertex[r]] - head.centre).normalized()
		if shell.color[r].a > 0.9 and bool(there.call(rel)):
			out = Vector2(minf(out.x, shell.color[r].b), maxf(out.y, shell.color[r].b))
	return out


## A buzz cut is not a cap painted on the skull: the shorter the hair, the more skin shows between it.
func test_a_buzz_cut_shows_more_skin_the_shorter_it_is() -> void:
	var shaved := HairCut.preset("buzz")
	shaved.length = 0.0
	var grown := HairCut.preset("buzz")
	grown.length = 0.075
	assert_true(grown.shell_only(), "11 mm: still the shell alone")
	var on_top := func(rel: Vector3) -> bool: return rel.y > 0.9
	var hidden: Array = [shaved, HairCut.preset("buzz"), grown].map(func(cut: HairCut) -> float: return _hidden(cut, on_top).y)
	assert_between(hidden[0], 0.5, 0.65, "the shortest cut (4 mm): the skin, darkened")
	assert_between(hidden[1], 0.65, 0.85, "a buzz cut (6 mm): most of it hidden")
	assert_gt(hidden[2], 0.88, "longer (11 mm): a full head")
	assert_gt(_hidden(HairCut.preset("medium_wavy"), on_top).x, 0.99, "and under long hair, all of it")


## A barber's fade: over clipped sides the hair is longer and longer up the head, and hides the skin more and more.
func test_clipped_sides_fade_into_the_top() -> void:
	var cut := HairCut.preset("short_crop")
	cut.sides = 0.0
	var last: float = 0.0
	for k in 5:
		var low: float = -0.1 + 0.2 * k
		var ring := func(rel: Vector3) -> bool: return rel.z < -0.2 and rel.y > low and rel.y < low + 0.1
		var here: Vector2 = _hidden(cut, ring)
		assert_gt((here.x + here.y) * 0.5, last - 0.001, "higher up the back (%.1f), no lighter" % low)
		last = (here.x + here.y) * 0.5
	assert_between(_hidden(cut, func(rel: Vector3) -> bool: return rel.y < 0.15).y, 0.4, 0.6, "over the ears, clipped at 3 mm")
	assert_gt(last, 0.95, "near the top, all hidden")


## The top of a head is as full as its sides: far over a hairline that falls steeply at the temples, how near it was came from
## its slope, and two patches of the skull were half bare under a cut of a few millimetres.
func test_the_top_of_the_head_has_no_bare_patch() -> void:
	var head: HairHead = HairHead.shared()
	for round_line: bool in [false, true]:
		var cut := HairCut.preset("buzz")
		cut.round_line = round_line
		var density: PackedFloat32Array = HairGroom.new(head).root_weights(cut)[1]
		var barest: float = 1.0
		for v in density.size():
			var rel: Vector3 = (head.scalp_position[v] - head.centre).normalized()
			if rel.y > 0.9 and rel.z < 0.38:
				barest = minf(barest, density[v])
		# (A man's corners come within the 32 mm over which hair drawn hair by hair fills in behind the line.)
		assert_gt(barest, 0.85, "round hairline %s" % round_line)


## The shell's own square is the scalp in metres: on the skin's, four times narrower behind the head, its tufts were dashes.
func test_the_shell_is_laid_out_in_metres() -> void:
	var shell: HumanAssetData = HairGroom.new(HairHead.shared()).grow(HairCut.preset("buzz"))[0]
	var head: HairHead = HairHead.shared()
	var ratios: Array[float] = []
	for t in range(0, shell.index.size(), 3):
		for j in 3:
			var a: int = shell.index[t + j]
			var b: int = shell.index[t + (j + 1) % 3]
			var apart: float = head.scalp_position[head.shell_vertex[a]].distance_to(head.scalp_position[head.shell_vertex[b]])
			if apart > 0.002:
				ratios.append(shell.uv[a].distance_to(shell.uv[b]) / apart)
	ratios.sort()
	assert_between(ratios[ratios.size() / 2], 0.8, 1.4, "a metre is a metre")
	assert_gt(ratios[ratios.size() / 50], 0.5, "nowhere half of one")
	assert_lt(ratios[ratios.size() * 49 / 50], 2.6, "nor three (the nape, farthest from the middle)")


## A beard has no volume to shade its hairs from each other: the light through them crosses several hairs' pigment
## (the strands shader's through_hairs), or a black beard turns white on the side a lamp grazes.
func test_the_light_through_a_beard_crosses_several_hairs() -> void:
	var beard: HumanAssetData = BeardGroom.new(HairHead.shared()).grow(BeardCut.preset("full")).hairs
	var mat := CharacterMaterials.human_material(beard, null) as ShaderMaterial
	var uniforms: Array = mat.shader.get_shader_uniform_list().map(func(u: Dictionary) -> String: return u["name"])
	assert_has(uniforms, "through_hairs", "the strands shader takes it")
	assert_gt(float(mat.get_shader_parameter(&"through_hairs")), 1.5, "a beard's hairs stop each other's glow")


## Under a fringe, every hair cut to the fringe's length falls over the forehead, whichever side the rest is combed
## to: with a parting, those behind the hairline's thin edge lay aside along it -- a few strands across a bare forehead.
func test_a_short_top_is_a_full_head_of_hair() -> void:
	# A top of 13 mm lost every hair drawn shorter than 12 (four in ten), and had the guides of long hair, which
	# lies on itself: sparse bristles over the skull (2026-12-12).
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var cut := HairCut.new()
	cut.length = 0.09
	cut.sides = 1.0
	cut.curl = 0.0
	assert_between(cut.top_length(), 0.0125, 0.014, "a top just over what the shell alone draws")
	var style: Dictionary = HairGroom.style_of(cut)
	var plain: int = roundi(HairGroom.GUIDES * lerpf(0.6, 1.4, cut.density))
	assert_gt(int(style["guides"]), plain * 3 / 2, "a short top has more guides than long hair")
	assert_lte(int(style["guides"]) * int(style["draw_seg"]), plain * HairGroom.BUDGET_DRAW_SEGMENTS, "within its vertices")
	for native: bool in [true, false]:
		var started: int = Time.get_ticks_msec()
		var made: Array[HumanAssetData] = HairGroom.new(head).grow(cut, native)
		gut.p("C# %s: %d guides x %d points, %d ms" % [native, HairStrands.guide_count(made[1]), made[1].strand_size,
				Time.get_ticks_msec() - started])
		assert_eq(HairStrands.guide_count(made[1]), int(style["guides"]), "no hair of it is dropped (C# %s)" % native)
	# Shaved sides are still the shell's: fewer strands, none of them low on the head.
	cut.sides = 0.3
	assert_lt(cut.side_length(), HairCut.SHELL_ONLY_BELOW)
	var shaved: HumanAssetData = HairGroom.new(head).grow(cut)[1]
	var kept: int = HairStrands.guide_count(shaved)
	assert_between(kept, int(style["guides"]) / 20, int(style["guides"]) * 2 / 3, "the top alone has strands")
	for k in kept:
		var rel: Vector3 = shaved.strand_points[k * shaved.strand_size] - head.centre
		if rel.normalized().y < 0.25:
			fail_test("a strand rooted on a shaved side (%s)" % rel)
			break
	cut.length = 0.5
	cut.sides = 1.0
	assert_eq(int(HairGroom.style_of(cut)["guides"]), plain, "long hair keeps its guides")


func test_sides_long_enough_to_see_have_strands_over_their_shell() -> void:
	var cut := HairCut.new()
	cut.length = 0.09
	cut.curl = 0.9
	cut.sides = 0.9
	assert_between(cut.side_length(), HairCut.SHAVED_BELOW * 1.1, HairCut.SHELL_ONLY_BELOW, "shorter than a head of strands")
	for native: bool in [true, false]:
		var made: Array[HumanAssetData] = HairGroom.new(HairHead.shared()).grow(cut, native)
		var low: int = 0
		for k in HairStrands.guide_count(made[1]):
			low += int((made[1].strand_points[k * made[1].strand_size] - HairHead.shared().centre).normalized().y < 0.25)
		assert_gt(low, HairStrands.guide_count(made[1]) / 5, "with strands on the sides (C# %s): a white veil beside a full top" % native)


func test_a_short_cut_loses_no_long_hair() -> void:
	var cut := HairCut.new()
	cut.length = 0.09
	cut.flyaways = 1.0
	assert_lte(float(HairGroom.style_of(cut)["loose_len"]), cut.top_length() * 1.5 + 1e-6, "springs of 5 cm stood out of a cut of 1.5")
	cut.tie = HairCut.Tie.BUN
	assert_almost_eq(float(HairGroom.style_of(cut)["loose_len"]), HairGroom.LOOSE_LEAST, 1e-6, "a tied head's wisps are as long as ever")
	cut.tie = HairCut.Tie.LOOSE
	cut.length = 0.5
	assert_almost_eq(float(HairGroom.style_of(cut)["loose_len"]), cut.top_length(), 1e-6, "and long hair's")


func test_baldness_takes_the_front_before_it_leaves_a_horseshoe() -> void:
	var head: HairHead = HairHead.shared()
	var groom := HairGroom.new(head)
	# From the skull's centre: the middle of the head, 2 cm behind the forehead's hair; over the ear; the crown.
	var front := Vector3(0.0, 0.094, 0.042)
	var side := Vector3(0.079, 0.0132, -0.0292)
	var crown: Vector3 = head.crown - head.centre
	var before: float = 2.0
	for bald: float in [0.0, 0.3, 0.6, 0.9]:
		var cut := HairCut.preset("short_crop")
		cut.crown_bald = bald
		var density: PackedFloat32Array = groom._scalp_density(cut)
		var there: float = _density_at(density, head, front)
		assert_lte(there, before, "at %.1f, no more in front than before" % bald)
		before = there
		assert_gt(_density_at(density, head, side), 0.8, "at %.1f, the sides keep theirs" % bald)
		if bald == 0.3:
			assert_gt(there, 0.9, "a bald spot leaves the front alone")
			assert_lt(_density_at(density, head, crown), 0.1, "and is on the crown")
	assert_lt(before, 0.05, "bald to the forehead: no band of hair along it")


func test_a_little_baldness_thins_the_crown_before_it_bares_it() -> void:
	var head: HairHead = HairHead.shared()
	var groom := HairGroom.new(head)
	var crown: Vector3 = head.crown - head.centre
	var before: float = 1.01
	for bald: float in [0.0, 0.03, 0.08, 0.15, 0.22, 0.3]:
		var cut := HairCut.preset("short_crop")
		cut.crown_bald = bald
		var there: float = _density_at(groom._scalp_density(cut), head, crown)
		gut.p("crown_bald %.2f: %.2f of the hair" % [bald, there])
		assert_lt(there, before, "at %.2f, less hair than with less of it" % bald)
		before = there
		if bald <= 0.03:
			assert_gt(there, 0.9, "at %.2f nobody sees it" % bald)
		elif bald <= 0.15:
			assert_between(there, 0.3, 0.95, "at %.2f it is thin, not a hole" % bald)


## The angle (deg) at which hair without a parting leaves at [param d] m from the whorl, against straight away from it, on
## average round it.
func _turned(groom: HairGroom, head: HairHead, style: Dictionary, d: float) -> float:
	var up: Vector3 = (head.crown - head.centre).normalized()
	var side: Vector3 = up.cross(Vector3.RIGHT).normalized()
	var sum: float = 0.0
	for i in 12:
		var round_it: float = TAU * i / 12.0
		var p: Vector3 = head.crown + (Vector3.RIGHT * cos(round_it) + side * sin(round_it)) * d
		var out: Vector3 = p - head.crown
		var normal: Vector3 = (p - head.centre).normalized()
		out = (out - normal * out.dot(normal)).normalized()
		var goes: Vector3 = groom._flow("crown", p, style)
		sum += rad_to_deg((goes - normal * goes.dot(normal)).normalized().angle_to(out))
	return sum / 12.0


func test_hair_goes_round_its_whorl_before_it_leaves_it() -> void:
	var head: HairHead = HairHead.shared()
	var groom := HairGroom.new(head)
	var style: Dictionary = HairGroom.style_of(HairCut.preset("short_crop"))
	assert_eq(style["flow"], "crown", "a cut without a parting")
	assert_gt(_turned(groom, head, style, 0.01), 55.0, "beside its middle, hair goes round it")
	assert_lt(_turned(groom, head, style, 0.055), 25.0, "farther, away from it")
	assert_lt(_turned(groom, head, style, 0.03), _turned(groom, head, style, 0.02), "less and less of the one")


func test_hair_combed_back_falls_straight_down_the_nape() -> void:
	var head: HairHead = HairHead.shared()
	for id: String in ["swept_back", "long_swept_back"]:
		var made: HumanAssetData = HairGroom.new(head).grow(HairCut.preset(id))[1]
		var roots: float = 0.0
		var tips: float = 0.0
		var count: int = 0
		for g in HairStrands.guide_count(made):
			var root: Vector3 = made.strand_points[g * made.strand_size] - head.centre
			if root.z > -0.05 or root.y > 0.03:
				continue
			count += 1
			roots += absf(root.x)
			tips += absf(made.strand_points[(g + 1) * made.strand_size - 1].x - head.centre.x)
		assert_gt(count, 50, "%s: hair behind the head" % id)
		gut.p("%s: %.1f mm from the middle at the root, %.1f at the tip" % [id, roots / count * 1000.0, tips / count * 1000.0])
		assert_gt(tips, roots * 0.75, "%s: it does not gather in the middle of the nape, like a tail" % id)


## The guides of [param made] past its tie, and those of the scalp combed to it, each as its points.
func _past_and_before_the_tie(made: HumanAssetData) -> Array:
	var past: Array = []
	var before: Array = []
	for g in HairStrands.guide_count(made):
		var points: PackedVector3Array = made.strand_points.slice(g * made.strand_size, (g + 1) * made.strand_size)
		if is_equal_approx(made.strand_free[g], HairMotionBinding.TAIL_FIXED):
			past.append(points)
		elif made.strand_free[g] >= HairMotionBinding.RIGID:
			before.append(points)
	return [past, before]


func test_tied_hair_ends_at_its_tie() -> void:
	var head: HairHead = HairHead.shared()
	for id: String in ["ponytail", "bun", "top_bun"]:
		var cut := HairCut.preset(id)
		cut.curl = 0.0
		var tie: Vector3 = head.centre + HairGroom._tie_point(cut.tie)
		var before: Array = _past_and_before_the_tie(HairGroom.new(head).grow(cut)[1])[1]
		assert_gt(before.size(), 300, "%s: the scalp's hairs" % id)
		var past_it: int = 0
		for points: PackedVector3Array in before:
			var least: float = INF
			for p in points:
				least = minf(least, p.distance_to(tie))
			past_it += 1 if points[points.size() - 1].distance_to(tie) > least + 0.003 else 0
		assert_lt(past_it, before.size() / 50, "%s: they do not go on round it, in a knot" % id)


func test_a_ponytail_is_gathered_then_full_then_thins_out() -> void:
	var head: HairHead = HairHead.shared()
	for curl: float in [0.0, 0.45]:
		var cut := HairCut.preset("ponytail")
		cut.curl = curl
		var past: Array = _past_and_before_the_tie(HairGroom.new(head).grow(cut)[1])[0]
		var longest: float = 0.0
		for points: PackedVector3Array in past:
			var length: float = 0.0
			for i in range(1, points.size()):
				length += points[i].distance_to(points[i - 1])
			longest = maxf(longest, length)
		# How far its hairs are from their middle, and how many of them are left, so far down it.
		var wide := {}
		var left := {}
		for at: float in [0.02, 0.4, 0.9]:
			var there: Array[Vector3] = []
			for points: PackedVector3Array in past:
				var run: float = 0.0
				for i in range(1, points.size()):
					var step: float = points[i].distance_to(points[i - 1])
					if run + step >= at * longest:
						there.append(points[i - 1].lerp(points[i], (at * longest - run) / step))
						break
					run += step
			var middle := Vector3.ZERO
			for p in there:
				middle += p / there.size()
			var sum: float = 0.0
			for p in there:
				sum += p.distance_to(middle) / there.size()
			wide[at] = sum
			left[at] = float(there.size()) / past.size()
		gut.p("curl %.2f: %s of the hairs, %.1f, %.1f and %.1f mm from their middle" % [curl, left.values(),
				wide[0.02] * 1000.0, wide[0.4] * 1000.0, wide[0.9] * 1000.0])
		assert_lt(wide[0.02], 0.012, "gathered at its tie")
		assert_gt(wide[0.4], wide[0.02] * 1.4, "full past it")
		assert_lt(left[0.9], 0.45, "thinning out to its tip, not cut square")
		assert_gt(left[0.4], 0.95)


func test_tied_coils_are_a_puff_not_a_tail() -> void:
	var head: HairHead = HairHead.shared()
	var cut := HairCut.preset("ponytail")
	cut.length = 0.6
	var drop := {}
	for curl: float in [0.1, 1.0]:
		cut.curl = curl
		var lowest: float = 0.0
		var past: Array = _past_and_before_the_tie(HairGroom.new(head).grow(cut)[1])[0]
		for points: PackedVector3Array in past:
			lowest += (points[points.size() - 1].y - points[0].y) / past.size()
		drop[curl] = lowest
	gut.p("the tips are %s m over the tie" % [drop.values()])
	assert_lt(drop[0.1], -0.1, "straight hair hangs from its tie")
	assert_gt(drop[1.0], -0.02, "coils stand round it")


func test_a_flyaway_is_a_wisp_not_a_zigzag() -> void:
	# A hair escaping the cut was grown with a random push at every step (FLYAWAY_FRIZZ), each drawn anew: on a
	# tied head (7 steps of over a centimetre) a broken line across the forehead, like a crack (2026-12-12).
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for tie: int in [HairCut.Tie.BUN, HairCut.Tie.TOP_BUN]:
		var cut := HairCut.preset("bun")
		cut.tie = tie
		cut.flyaways = 1.0
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			var n: int = made.strand_size
			var turns: Array[float] = []
			var loose: int = 0
			for k in HairStrands.guide_count(made):
				if made.color[k].r < 0.5:
					continue  # tied: only a flyaway is loose on this head
				loose += 1
				for i in range(1, n - 1):
					var a: Vector3 = made.strand_points[k * n + i] - made.strand_points[k * n + i - 1]
					var b: Vector3 = made.strand_points[k * n + i + 1] - made.strand_points[k * n + i]
					if a.length() > 1e-5 and b.length() > 1e-5:
						turns.append(rad_to_deg(a.angle_to(b)))
			turns.sort()
			assert_gt(loose, 20, "tie %d: flyaways to measure" % tie)
			if turns.is_empty():
				continue
			var p90: float = turns[turns.size() * 9 / 10]
			gut.p("tie %d C# %s: %d flyaways x %d points, turns p50 %.1f p90 %.1f max %.1f deg" % [tie, native, loose, n,
					turns[turns.size() / 2], p90, turns[-1]])
			# 39 degrees with a push drawn anew at each step.
			assert_lt(p90, 27.0, "tie %d: a flyaway bends a little at a time (%.1f deg)" % [tie, p90])
			# And above the forehead it is a wisp, not a strand down to the brows (at the temples, a little longer: it is
			# drawn aside off the face).
			for k in HairStrands.guide_count(made):
				var rel: Vector3 = made.strand_points[k * n] - head.centre
				if made.color[k].r < 0.5 or rel.z <= 0.03 or absf(rel.x) >= 0.07:
					continue
				var length: float = 0.0
				for i in n - 1:
					length += made.strand_points[k * n + i].distance_to(made.strand_points[k * n + i + 1])
				if length > HairGroom.FLYAWAY_FRONT.y * 1.2:
					fail_test("tie %d: a flyaway of %.0f mm above the forehead" % [tie, length * 1000.0])
					break


## How far hairs lying together go different ways: the angles (deg) between the directions of two guides of
## [param strands] passing through the same 4 mm of space, past their first third, sorted.
func _crossings(strands: HumanAssetData) -> Array:
	var n: int = strands.strand_size
	var cells: Dictionary = {}
	var out: Array = []
	for k in HairStrands.guide_count(strands):
		for i in range(n / 3, n - 1):
			var p: Vector3 = strands.strand_points[k * n + i]
			var d: Vector3 = strands.strand_points[k * n + i + 1] - p
			if d.length() < 1e-5:
				continue
			var cell := Vector3i((p / 0.004).floor())
			if not cells.has(cell):
				cells[cell] = [k, d]
			elif cells[cell][0] != k:
				out.append(rad_to_deg(d.angle_to(cells[cell][1])))
	out.sort()
	return out


func test_wavy_hairs_lying_together_wave_together() -> void:
	# A hair's wave was counted along it from its root, with a phase and a pitch of its own: two wavy hairs through
	# the same place were out of step there and crossed -- a lattice of ropes, the forehead showing through a fringe
	# (2026-12-12).
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var straight: Array = _crossings(HairGroom.new(head).grow(HairCut.preset("long_straight"))[1])
	gut.p("long_straight: %d crossings, p50 %.1f p90 %.1f deg" % [straight.size(), straight[straight.size() / 2],
			straight[straight.size() * 9 / 10]])
	for id: String in ["medium_wavy", "long_wavy"]:
		var cut := HairCut.preset(id)
		cut.fringe = 0.5
		assert_lt(cut.curl, HairGroom.CURL_TOGETHER.y, "%s: a wave, not a curl" % id)
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			var got: Array = _crossings(made)
			assert_gt(got.size(), 2000, "%s: hairs lying together to measure" % id)
			var p50: float = got[got.size() / 2]
			var p90: float = got[got.size() * 9 / 10]
			gut.p("%s C# %s: %d crossings, p50 %.1f p90 %.1f deg" % [id, native, got.size(), p50, p90])
			# 28 to 32 degrees between two neighbours (one in ten over 50) with a wave of each hair's own; straight
			# hair: 2.3.
			assert_lt(p50, 22.0, "%s: wavy hairs side by side go the same way (%.1f deg)" % [id, p50])
			assert_lt(p90, 44.0, "%s: few wavy hairs cross (%.1f deg)" % [id, p90])
	# A curl coils by itself: nothing of its place in it.
	assert_eq(float(HairGroom.style_of(HairCut.preset("afro"))["curl_together"]), 0.0, "a coil is each hair's own")


func test_a_fringe_falls_over_the_forehead_under_a_parting() -> void:
	HumanBuilder.prepare()  # makes the C# twin on this (main) thread
	var head: HairHead = HairHead.shared()
	for part: int in [HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.RIGHT]:
		var cut: HairCut = HairCut.preset("bob")
		cut.part = part
		cut.fringe = 0.7
		var slow: HumanAssetData = HairGroom.new(head).grow(cut, false)[1]
		var fast: HumanAssetData = HairGroom.new(head).grow(cut, true)[1]
		assert_eq(fast.strand_points.size(), slow.strand_points.size(), "part %d: the C# twin grows as many" % part)
		var differ: int = 0
		for k in mini(fast.strand_points.size(), slow.strand_points.size()):
			differ += 1 if fast.strand_points[k].distance_to(slow.strand_points[k]) > 1e-5 else 0
		assert_lt(differ, slow.strand_points.size() / 100, "part %d: and the same fringe (%d points differ)" % [part, differ])
		if part != HairCut.Part.CENTRE:
			continue  # combed over the forehead instead: test_a_fringe_is_swept_from_a_side_parting
		var n: int = slow.strand_size
		var cut_short: int = 0
		var forward: int = 0
		var longest: float = 0.0
		for k in slow.strand_points.size() / n:
			var root: Vector3 = slow.strand_points[k * n] - head.centre
			if root.z < HairGroom.FRINGE_FROM + 0.001 or absf(root.x) > 0.055:
				continue
			cut_short += 1
			var tip: Vector3 = slow.strand_points[k * n + n - 1] - head.centre
			forward += 1 if tip.z > root.z + 0.01 and absf(tip.x - root.x) < 0.02 else 0
			longest = maxf(longest, root.y - tip.y)
		gut.p("part %d: %d hairs in the fringe, %d forward, longest fall %.3f m" % [part, cut_short, forward, longest])
		assert_lt(longest, 0.12, "part %d: all cut at the fringe's level, none hanging down the face" % part)
		assert_gt(cut_short, 50, "part %d: the hairs of a fringe, more than the hairline's edge" % part)
		assert_gt(float(forward) / cut_short, 0.8, "part %d: they fall forward, not aside (%d of %d)" % [part, forward, cut_short])


## Of the forehead (a grid over it, down to the brows), the share [param made]'s hair covers.
func _forehead_covered(made: HumanAssetData, head: HairHead) -> float:
	var cells: Dictionary = {}
	for k in made.strand_points.size() - 1:
		for t: float in [0.0, 0.25, 0.5, 0.75]:
			var at: Vector3 = made.strand_points[k].lerp(made.strand_points[k + 1], t) - head.centre
			if at.z > 0.05 and absf(at.x) < 0.05 and at.y > 0.02 and at.y < 0.06:
				cells[Vector2i(floori((at.x + 0.05) / 0.005), floori((at.y - 0.02) / 0.005))] = true
	return cells.size() / 160.0


func test_a_fringe_is_swept_from_a_side_parting() -> void:
	# Cut straight across under a side parting, a fringe of long hair was a lock of half the forehead's width with a square
	# end in the middle of it: on photos it goes over the forehead from the parting and ends beside the face.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for part: int in [HairCut.Part.LEFT, HairCut.Part.RIGHT]:
		var line: float = HairGroom.PARTINGS[HairGroom.style_of(_side_parted(part))["flow"]]
		var covered: Array[float] = []
		for fringe: float in [0.0, 0.35, 1.0]:
			var cut: HairCut = HairCut.preset("bob")
			cut.part = part
			cut.fringe = fringe
			var made: HumanAssetData = HairGroom.new(head).grow(cut, true)[1]
			var n: int = made.strand_size
			var aside: int = 0
			var all: int = 0
			for k in HairStrands.guide_count(made):
				var root: Vector3 = made.strand_points[k * n] - head.centre
				if root.z < HairGroom.FRINGE_FROM + 0.001 or (root.x - line) * line > 0.0 or absf(root.x - line) > 0.05:
					continue
				all += 1
				aside += 1 if absf(made.strand_points[k * n + n - 1].x - head.centre.x) > 0.75 * HairGroom.FACE_HALF_WIDTH else 0
			covered.append(_forehead_covered(made, head))
			gut.p("part %d fringe %.2f: %d of %d hairs from the wide side end beside the face, forehead covered %.2f"
					% [part, fringe, aside, all, covered[-1]])
			assert_gt(all, 25, "part %d: hairs to measure" % part)
			# (The fullest comes down steeper, to the brows.)
			assert_gt(float(aside) / all, 0.8 if fringe < 0.5 else 0.4,
					"part %d fringe %.2f: it goes over the forehead and ends beside the face" % [part, fringe])
		assert_gt(covered[1], covered[0], "part %d: a fringe comes lower over the forehead" % part)
		assert_gt(covered[2], covered[1] + 0.05, "part %d: and the more of it the lower" % part)


## Greying hair is white hairs among coloured ones. A head's drawn hairs each stand for several real ones (the
## strands shader's hairs_per_strand) and take their mean; a beard's and a brow's are seen one by one, each white
## or coloured.
func test_a_fringe_takes_a_tenth_of_the_guides() -> void:
	# A fringe hangs over bare skin: rooted by its section's area alone it was 1 to 3 guides in a hundred (23 to
	# 76), the teeth of a rake down the forehead (2026-12-12).
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for spec: Array in [["medium_wavy", 0.22, 0.0], ["long_straight", 0.45, 0.0], ["medium_wavy", 0.85, 0.3]]:
		var cut := HairCut.preset(spec[0])
		var plain: int = HairStrands.guide_count(HairGroom.new(head).grow(cut)[1])
		cut.fringe = spec[1]
		cut.recession = spec[2]
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			var n: int = made.strand_size
			var total: int = HairStrands.guide_count(made)
			var section: int = 0
			for k in total:
				var rel: Vector3 = made.strand_points[k * n] - head.centre
				if rel.z > HairGroom.FRINGE_FROM and absf(rel.x) < 0.06:
					section += 1
			var share: float = float(section) / total
			gut.p("%s fringe %.2f recession %.1f C# %s: %d of %d guides in the fringe (%.1f %%)" % [spec[0], spec[1], spec[2],
					native, section, total, share * 100.0])
			assert_eq(total, plain, "%s: a fringe is taken from the cut's guides, not added to them" % spec[0])
			# A hairline receded to the fringe's section leaves little to root in: FRINGE_GAIN_MAX holds it.
			assert_gt(share, 0.085 if spec[2] == 0.0 else 0.05, "%s: its fringe's share of the guides" % spec[0])
			assert_lt(share, HairGroom.FRINGE_SHARE * 1.25, "%s: and the rest of the head keeps its hair" % spec[0])


func test_a_hair_cut_above_the_eyes_keeps_its_points_along_it() -> void:
	# A hair falling over the forehead is cut where it would cross the eyes. Its points were left where they were, the
	# rest heaped on the cut: what goes by a hair's points (HairMotion, the shorter hairs around a guide) took the
	# whole hair for its root -- under a fringe, strands stiff as a comb in the wind with a tick at their very tip,
	# every lock cut square (2026-12-12).
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for id: String in ["bob", "long_fringe"]:
		var cut := HairCut.preset(id)
		cut.part = HairCut.Part.CROWN if id == "bob" else cut.part  # (under its parting it is swept aside, not cut)
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			var n: int = made.strand_size
			var over: int = 0
			var heaped: int = 0
			for k in HairStrands.guide_count(made):
				var shortest: float = INF
				var longest: float = 0.0
				for i in n - 1:
					var step: float = made.strand_points[k * n + i].distance_to(made.strand_points[k * n + i + 1])
					shortest = minf(shortest, step)
					longest = maxf(longest, step)
				if longest < 1e-6:
					continue  # cut at its root: no hair
				heaped += 1 if shortest < 1e-6 else 0
				var tip: Vector3 = made.strand_points[k * n + n - 1] - head.centre
				over += 1 if tip.z > 0.04 and absf(tip.x) < HairGroom.FACE_HALF_WIDTH else 0
			gut.p("%s C# %s: %d guides end over the forehead, %d with points heaped" % [id, native, over, heaped])
			assert_gt(over, 100, "%s: hairs over the forehead to measure" % id)
			assert_eq(heaped, 0, "%s: no hair has two points in one place" % id)


func test_mid_length_hair_falls_beside_the_head() -> void:
	# The comb held a hair to its tip up to 18 cm of length, and over its first third past that: a mid-length cut
	# with a parting was combed sideways all along and stood out from the head in wings at the jaw, where the same
	# cut 1 cm longer fell. Its comb spent, a hair from further back also went on forward and hung over a forehead
	# worn bare (2026-12-12).
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for part: int in [HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.CROWN, HairCut.Part.BACK]:
		var cut := HairCut.new()
		cut.length = 0.5
		cut.sides = 0.6
		cut.part = part
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			var n: int = made.strand_size
			var falls: Array = []
			var widths: Array = []
			var over: int = 0
			for k in HairStrands.guide_count(made):
				var tip: Vector3 = made.strand_points[k * n + n - 1] - head.centre
				over += 1 if tip.z > 0.04 and absf(tip.x) < HairGroom.FACE_HALF_WIDTH and tip.y < 0.08 else 0
				if tip.y > -0.02 or tip.z > 0.04:
					continue  # ends on the head, or in front of the face
				var from: Vector3 = made.strand_points[k * n + n - 1 - n / 4] - head.centre
				falls.append(-(tip - from).normalized().y)
				widths.append(Vector2(tip.x, tip.z).length())
			falls.sort()
			widths.sort()
			var steep: float = falls[falls.size() / 4]
			var wide: float = widths[widths.size() * 9 / 10]
			gut.p("parting %d C# %s: %d hairs hang, a quarter fall less steeply than %.2f, a tenth end over %.3f m from the "
					% [part, native, falls.size(), steep, wide] + "head's axis, %d end over the forehead" % over)
			assert_gt(falls.size(), 300, "hairs hanging beside the head to measure")
			assert_gt(steep, 0.96, "parting %d: the tips hang down" % part)
			assert_lt(wide, 0.137, "parting %d: the hair stays by the head" % part)
			assert_lt(over, 40, "parting %d: the forehead is bare" % part)
	# Long hair worn without a fringe: the tuft that hung on one side of the forehead, cut square above the eyes.
	var parted := HairCut.preset("long_wavy")
	parted.length = 0.64
	parted.sides = 0.55
	parted.volume = 0.3
	parted.recession = 0.25
	for part: int in [HairCut.Part.LEFT, HairCut.Part.RIGHT, HairCut.Part.CENTRE]:
		parted.part = part
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(parted, native)[1]
			var n: int = made.strand_size
			var over: int = 0
			var low: int = 0
			var ends: int = 0
			for k in HairStrands.guide_count(made):
				var tip: Vector3 = made.strand_points[k * n + n - 1] - head.centre
				ends += 1 if tip.z > 0.04 and absf(tip.x) < 0.06 and tip.y < 0.08 else 0
				var seen: int = 0
				for i in n:
					var at: Vector3 = made.strand_points[k * n + i] - head.centre
					if at.z > 0.06 and absf(at.x) < 0.045 and at.y > HairGroom.FACE_TOP_FROM_CENTRE and at.y < 0.07:
						seen |= 1
						if at.y < HairGroom.FACE_TOP_FROM_CENTRE + 0.02:
							seen |= 2
				over += seen & 1
				low += seen >> 1
			gut.p("long hair, parting %d C# %s: %d hairs pass in front of the forehead, %d low, %d end there" % [part, native, over, low, ends])
			# A curtain (HairGroom.CURTAIN_LENGTH): a side parting's hair sweeps across the forehead's top to the far
			# temple, none hangs down its middle nor ends there; a centre parting's leaves the middle bare.
			assert_lt(over, 4 if part == HairCut.Part.CENTRE else 40, "parting %d: the forehead is bare" % part)
			assert_lt(low, 5, "parting %d: no hair hangs down to the brows" % part)
			assert_lt(ends, 8, "parting %d: no tuft ends over the forehead" % part)
	# No step at a length: a cut a little longer is combed nearly as far.
	var shorter := HairCut.new()
	var longer := HairCut.new()
	shorter.set_top_length(HairGroom.COMB_HELD_BELOW - 0.002)
	longer.set_top_length(HairGroom.COMB_HELD_BELOW + 0.002)
	var reach := func(cut: HairCut) -> float: return float(HairGroom.style_of(cut)["comb_reach"]) * cut.top_length()
	assert_almost_eq(float(reach.call(shorter)), float(reach.call(longer)), 0.005, "as far along the hair, either side of 18 cm")
	# A quiff and a crest are held to the tip, as they were.
	for id: String in ["quiff", "crest", "mohawk"]:
		assert_eq(float(HairGroom.style_of(HairCut.preset(id))["comb_reach"]), HairGroom.COMB_REACH_MAX, "%s is combed to its tip" % id)


func test_a_greying_beard_is_white_hairs_among_dark_ones() -> void:
	var head: HairHead = HairHead.shared()
	var beard: HumanAssetData = BeardGroom.new(head).grow(BeardCut.preset("full")).hairs
	var mat := CharacterMaterials.human_material(beard, null) as ShaderMaterial
	var uniforms: Array = mat.shader.get_shader_uniform_list().map(func(u: Dictionary) -> String: return u["name"])
	assert_has(uniforms, "hairs_per_strand", "the strands shader takes it")
	assert_eq(float(mat.get_shader_parameter(&"hairs_per_strand")), 1.0, "a beard's hair is one hair")
	var hair: HumanAssetData = HairGroom.new(head).grow(HairCut.preset("medium_wavy"))[1]
	assert_ne(hair.style, &"scalp")
	var hair_mat := CharacterMaterials.human_material(hair, null) as ShaderMaterial
	assert_null(hair_mat.get_shader_parameter(&"hairs_per_strand"), "a head's drawn hair is the shader's several: no stripes")


## A moustache is trimmed along the lip: grown their whole length, a long beard's lay across the mouth. A hair
## rooted over the mouth ends at the lip's edge (its copies stray a few millimetres); past the corners it goes down.
func test_a_moustache_stops_at_the_lip() -> void:
	var head: HairHead = HairHead.shared()
	assert_almost_eq(BeardGroom._above_lip(Vector3(0.0, 1.5735, 0.08)), 0.0, 0.0025, "the lip's edge under the nose")
	assert_gt(BeardGroom._above_lip(Vector3(0.024, 1.5735, 0.07)), 0.006, "lower towards the mouth's corners")
	var long_beard := BeardCut.preset("full")
	long_beard.length = 0.6
	for cut: BeardCut in [BeardCut.preset("full"), BeardCut.preset("moustache"), long_beard]:
		var made: BeardGroom.Grown = BeardGroom.new(head).grow(cut)
		var over_the_mouth: int = 0
		var lowest: float = 1.0
		for s in made.colours.size():
			var root: Vector3 = made.strands[s * BeardGroom.POINTS]
			if absf(root.x) > BeardGroom.MOUTH_HALF - 0.002 or BeardGroom._above_lip(root) <= 0.0:
				continue
			over_the_mouth += 1
			for k in range(1, BeardGroom.POINTS):
				var p: Vector3 = made.strands[s * BeardGroom.POINTS + k]
				if absf(p.x) < BeardGroom.MOUTH_HALF - 0.003:
					lowest = minf(lowest, BeardGroom._above_lip(p))
		assert_gt(over_the_mouth, 40, "%s: a moustache over the mouth" % cut.key())
		assert_gt(lowest, -0.004, "%s: none of it across the lips" % cut.key())
		# The hairs of the mesh stray a little from their strand, and follow it.
		var hairs: HumanAssetData = made.hairs
		var place: Dictionary = {}
		for v in head.beard_vertex.size():
			place[head.beard_vertex[v]] = head.beard_position[v]
		lowest = 1.0
		for v in hairs.vertex.size():
			var root := Vector3.ZERO
			for k in 3:
				root += (place[hairs.refs[v * 3 + k]] as Vector3) * hairs.weights[v * 3 + k]
			var p: Vector3 = root + hairs.offsets[v]
			if absf(root.x) < BeardGroom.MOUTH_HALF - 0.004 and BeardGroom._above_lip(root) > 0.0 and absf(p.x) < BeardGroom.MOUTH_HALF - 0.004:
				lowest = minf(lowest, BeardGroom._above_lip(p))
		assert_gt(lowest, -0.008, "%s: nor of the mesh's" % cut.key())


## Under the jaw and down the neck the skin follows the neck's bones as well as the head's: a beard hung on the head
## alone parted from the skin there (bare patches with torn edges from the ear down).
func test_a_beard_follows_the_bones_of_the_skin_under_it() -> void:
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var worn: HumanAssetData = BeardGroom.new(head).grow(BeardCut.preset("full")).hairs
	var sums_off: int = 0
	var neck: int = 0
	for r in worn.vertex.size():
		var sum: float = 0.0
		for k in 4:
			sum += worn.bone_weights[r * 4 + k]
			if worn.bones[r * 4 + k] != head.head_bone and worn.bone_weights[r * 4 + k] > 0.2:
				neck += 1
		if absf(sum - 1.0) > 1e-4:
			sums_off += 1
	assert_eq(sums_off, 0, "weights that sum to one")
	assert_gt(neck, 10, "where it grows down the neck, it follows the neck")


## The cheeks' zone ran back under the ear, to the jaw's angle: a stubble dotted the lobe and the tragus. And it began 4 mm
## under the nose, at a straight line: a moustache grows from the nostrils' sill. On the cheek it goes up into the hair.
func test_a_beard_keeps_off_the_ear_and_reaches_the_nose() -> void:
	var head: HairHead = HairHead.shared()
	var cut := BeardCut.preset("stubble")
	cut.neck = 1.0
	var amounts: Vector4 = BeardGroom.zone_amounts(cut)
	var most: Dictionary = {}
	var ear: int = 0
	for v in head.beard_vertex.size():
		var p: Vector3 = head.beard_position[v]
		var grown: float = BeardGroom.thickness(Vector4(head.beard_zones[v * 4], head.beard_zones[v * 4 + 1],
				head.beard_zones[v * 4 + 2], head.beard_zones[v * 4 + 3]), amounts, cut.connect)
		var place := ""
		# What stands out of the head's side is the ear and nothing else.
		if absf(p.x) > 0.081 and p.z < -0.015 and p.y > 1.578:
			place = "ear"
			ear += 1
		elif p.z > 0.0 and p.z < 0.03 and p.y > 1.54 and p.y < 1.58:
			place = "cheek"
		elif p.z > -0.012 and p.z < 0.004 and p.y > 1.61 and p.y < 1.64:
			place = "sideburn"
		elif absf(p.x) < 0.012 and p.y > 1.576 and p.y < 1.583 and p.z > 0.05:
			place = "under the nose"
		elif absf(p.x) < 0.02 and absf(p.y - 1.56) < 0.004 and p.z > 0.05:
			place = "lips"
		if place != "":
			most[place] = maxf(float(most.get(place, 0.0)), grown)
	assert_gt(ear, 3, "the head's beard vertices reach the ear")
	assert_almost_eq(float(most["ear"]), 0.0, 0.02, "no beard on the ear")
	assert_eq(float(most.get("lips", 0.0)), 0.0, "nor on the lips")
	for place: String in ["cheek", "sideburn", "under the nose"]:
		assert_gt(float(most.get(place, 0.0)), 0.6, "%s: bearded" % place)


func test_a_beard_round_trips_through_its_bytes() -> void:
	var cut := BeardCut.preset("goatee")
	cut.shape = BeardCut.Shape.POINTED
	assert_eq(BeardCut.from_bytes(cut.to_bytes()).to_bytes(), cut.to_bytes())


## A shoulder-length cut parted on one side, a short fringe, straight: its hairs combed over the parting fall by the face.
func _side_parted(part: int) -> HairCut:
	var cut := HairCut.preset("long_straight")
	cut.part = part
	cut.length = 0.57
	cut.sides = 0.4
	cut.fringe = 0.08
	cut.curl = 0.0
	return cut


func test_hair_combed_over_a_side_parting_never_crosses_the_face() -> void:
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for part: int in [HairCut.Part.LEFT, HairCut.Part.RIGHT]:
		for native: bool in [true, false]:
			var strands: HumanAssetData = HairGroom.new(head).grow(_side_parted(part), native)[1]
			var n: int = strands.strand_size
			var points: PackedVector3Array = strands.strand_points
			var across: int = 0
			for s in points.size() / n:
				for k in range(1, n):
					var a: Vector3 = points[s * n + k - 1] - head.centre
					var b: Vector3 = points[s * n + k] - head.centre
					# from one side of the face to the other, in front of it
					if a.x * b.x < 0.0 and absf(a.x - b.x) > HairGroom.FACE_HALF_WIDTH and maxf(a.z, b.z) > 0.04:
						across += 1
			assert_eq(across, 0, "part %d, %s: no hair segment goes from one cheek to the other" % [part, "C#" if native else "GDScript"])


## How many of [param made]'s guides pass in front of the forehead's corners: 5 to 7 cm from the middle, up to
## 3 cm over the brows, in front of the temples' own hair (looked for every quarter of a segment).
func _over_the_corners(made: HumanAssetData, head: HairHead) -> int:
	var n: int = made.strand_size
	var count: int = 0
	for k in HairStrands.guide_count(made):
		var passes := false
		for i in range(1, n):
			for part in 4:
				var at: Vector3 = made.strand_points[k * n + i - 1].lerp(made.strand_points[k * n + i], part / 4.0) - head.centre
				passes = passes or (at.z > 0.045 and absf(at.x) > 0.05 and absf(at.x) < 0.07
						and at.y > HairGroom.FACE_TOP_FROM_CENTRE and at.y < HairGroom.FACE_TOP_FROM_CENTRE + 0.03)
		count += 1 if passes else 0
	return count


func test_long_parted_hair_falls_from_its_parting_over_the_foreheads_corners() -> void:
	# Combed back off the whole forehead as short hair is, long hair with a parting bared a rectangle as wide as
	# the face: on ten photos of women wearing one (2026-12-13) the hair covers the forehead's corners, bare 0.21 of
	# half a face's height at 5.2 cm from the middle where our renders showed 0.45.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for part: int in [HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.RIGHT]:
		var cut := HairCut.preset("long_straight")
		cut.part = part
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			var n: int = made.strand_size
			var across: int = 0
			for k in HairStrands.guide_count(made):
				for i in range(1, n):
					var at: Vector3 = made.strand_points[k * n + i] - head.centre
					var half: float = HairGroom.FACE_HALF_WIDTH - HairGroom.CURTAIN_COVER
					if at.z > 0.04 and at.y < HairGroom.FACE_TOP_FROM_CENTRE and at.y > -0.1 and absf(at.x) < half - 0.002:
						across += 1
						break
			var corners: int = _over_the_corners(made, head)
			gut.p("parting %d C# %s: %d guides of %d over the forehead's corners, %d in front of the face"
					% [part, native, corners, HairStrands.guide_count(made), across])
			# (36 to 78 of them over 36 heads of hair that differ by a hair's breadth.)
			assert_gt(corners, 30, "parting %d: the hair falls over the forehead's corners" % part)
			assert_eq(across, 0, "parting %d: no hair hangs in front of the face" % part)
	# Not what is combed back, short, or worn with a fringe (which falls over the forehead its own way).
	var back := HairCut.preset("long_straight")
	back.part = HairCut.Part.BACK
	var bare: int = _over_the_corners(HairGroom.new(head).grow(back, true)[1], head)
	gut.p("combed back: %d guides over the forehead's corners" % bare)
	assert_lt(bare, 10, "combed back: the corners are bare")
	assert_eq(float(HairGroom.style_of(back)["curtain"]), 0.0, "combed back: no curtain")
	var short := HairCut.preset("short_crop")
	short.part = HairCut.Part.LEFT
	assert_eq(float(HairGroom.style_of(short)["curtain"]), 0.0, "short hair does not reach from the parting to the temple")
	assert_eq(float(HairGroom.style_of(HairCut.preset("long_fringe"))["curtain"]), 0.0, "a fringe: no curtain")
	var tied := HairCut.preset("long_straight")
	tied.tie = HairCut.Tie.PONYTAIL
	assert_eq(float(HairGroom.style_of(tied)["curtain"]), 0.0, "tied back: no curtain")


## How high a head of hair stands over the skull's centre and how far from the axis it is at the ears (its outline: past the
## strays, one guide in twenty).
func _top_and_width(cut: HairCut, head: HairHead) -> Vector2:
	var made: HumanAssetData = HairGroom.new(head).grow(cut, true)[1]
	var top: float = 0.0
	var aside: Array[float] = []
	for p: Vector3 in made.strand_points:
		var at: Vector3 = p - head.centre
		top = maxf(top, at.y)
		if absf(at.y) < 0.02 and absf(at.z) < 0.03:
			aside.append(absf(at.x))
	aside.sort()
	return Vector2(top, aside[int(aside.size() * 0.95)])


func test_long_hair_stands_off_the_top_of_the_head() -> void:
	# Laid as close on top as on the sides, a head of long hair was the skull's own height: 1.08 of half a face's
	# height over the brows where 30 FFHQ women's loose hair stands 1.16 (2026-12-13), and its volume moved it 4 mm.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var skull: float = 0.0
	for p: Vector3 in head.scalp_position:
		skull = maxf(skull, p.y - head.centre.y)
	var flat := HairCut.preset("long_straight")
	flat.volume = 0.0
	var full := HairCut.preset("long_straight")
	full.volume = 1.0
	# (The highest hair of one head stands up to 4 mm higher or lower than another's, by chance: the mean of six.)
	var low := Vector2.ZERO
	var high := Vector2.ZERO
	for k in 6:
		flat.density = 0.5 + 0.004 * k
		full.density = flat.density
		low += _top_and_width(flat, head) / 6.0
		high += _top_and_width(full, head) / 6.0
	gut.p("skull %.3f m over its centre; hair %.3f at no volume, %.3f at the most; at the ears %.3f and %.3f from the axis"
			% [skull, low.x, high.x, low.y, high.y])
	assert_gt(low.x - skull, 0.003, "long hair stands off the top of the head, even flat")
	assert_gt(high.x - low.x, 0.008, "and by its volume")
	assert_lt(high.x - skull, 0.045, "not a helmet")
	assert_lt(high.y - low.y, high.x - low.x, "its volume lifts the top more than it widens the sides")
	var short := HairCut.preset("short_crop")
	assert_lt(float(HairGroom.style_of(short)["top_volume"]), 0.001, "short hair stands by itself")


func test_long_hair_without_a_parting_lies_on_the_head() -> void:
	# Combed away from the whorl, a long hair went on level past the skull's side, up to 6 cm off the head before
	# it fell: arches of stiff hairs standing over the top (2026-12-14; one hair in twenty over 4 cm off it).
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var cut := HairCut.new()
	cut.set_top_length(0.45)
	cut.sides = 0.5
	cut.volume = 0.7
	cut.curl = 0.2
	cut.part = HairCut.Part.CROWN
	for native: bool in [true, false]:
		var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
		var n: int = made.strand_size
		var count: int = HairStrands.guide_count(made)
		var standing: int = 0
		for k in count:
			for i in n:
				var p: Vector3 = made.strand_points[k * n + i]
				if p.y < head.centre.y + 0.06:
					continue
				var s: Array = head.surface(p)
				if (s[1] as Vector3).y > 0.5 and float(s[0]) > 0.04:
					standing += 1
					break
		gut.p("C# %s: %d of %d hairs over 4 cm off the top of the head" % [native, standing, count])
		assert_gt(count, 500, "hairs to measure")
		assert_lt(standing * 100, count * 3 / 2, "long hair lies on the head, not in arches over it")


func test_long_hair_without_a_parting_goes_back_all_over_the_top() -> void:
	# Combed forward from the whorl and back from the forehead, long hair met itself in a ridge across the top of the head.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var cut := HairCut.new()
	cut.set_top_length(0.4)
	cut.sides = 0.6
	cut.volume = 0.8
	cut.part = HairCut.Part.CROWN
	for native: bool in [true, false]:
		var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
		var n: int = made.strand_size
		var top: int = 0
		var forward: int = 0
		for k in HairStrands.guide_count(made):
			var root: Vector3 = made.strand_points[k * n] - head.centre
			if root.y < 0.09 or root.z < 0.0 or absf(root.x) > 0.05:
				continue
			top += 1
			forward += 1 if made.strand_points[k * n + 3].z - head.centre.z > root.z + 0.005 else 0
		gut.p("C# %s: %d of %d hairs of the top go forward" % [native, forward, top])
		assert_gt(top, 50, "hairs to measure")
		assert_lt(forward * 20, top, "they go back")


func test_a_flyaway_keeps_by_the_head() -> void:
	# One out of a cut of 40 cm stood in a loop 5 cm over the head.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var cut := HairCut.preset("long_straight")
	cut.flyaways = 1.0
	for native: bool in [true, false]:
		var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
		var n: int = made.strand_size
		var far: float = 0.0
		for k in HairStrands.guide_count(made):
			for i in n:
				var p: Vector3 = made.strand_points[k * n + i]
				if p.y > head.centre.y + 0.04:
					far = maxf(far, float(head.surface(p)[0]))
		gut.p("C# %s: the farthest hair over the brows is %.0f mm off the head" % [native, far * 1000.0])
		assert_lt(far, 0.045, "no loop over the head")


func test_coily_hair_is_cut_to_a_dome() -> void:
	# As long as the hair and bent at random, its guides were loops of 2 to 3 cm, some twice as far off the head as the others.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for length: float in [0.36, 0.6, 0.8]:
		var cut: HairCut = HairCut.preset("afro")
		cut.length = length
		var style: Dictionary = HairGroom.style_of(cut)
		assert_almost_eq(float(style["top"]), cut.top_length() * HairGroom.COIL_SHRINK, 1e-6, "the rest of its length is in its coils")
		for native: bool in [true, false]:
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			var n: int = made.strand_size
			var far: Array[float] = []
			for k in range(0, HairStrands.guide_count(made), 3):
				if made.strand_points[k * n].y - head.centre.y > 0.07:
					far.append(float(head.surface(made.strand_points[k * n + n - 1])[0]))
			far.sort()
			gut.p("length %.2f C# %s: its tips %.0f mm off the head, one in twenty past %.0f, dome %.0f" % [length, native,
					far[far.size() / 2] * 1000.0, far[int(far.size() * 0.95)] * 1000.0, float(style["dome"]) * 1000.0])
			assert_lt(far[int(far.size() * 0.95)], float(style["dome"]) + 0.012, "none stands out of the others")
			assert_gt(far[far.size() / 2], 0.5 * float(style["dome"]), "and most reach near them")
	assert_eq(float(HairGroom.style_of(HairCut.preset("curly"))["domed"]), 0.0, "curls fall as they did")
	var tied: HairCut = HairCut.preset("bun")
	tied.curl = 1.0
	assert_eq(float(HairGroom.style_of(tied)["coily"]), 0.0, "pulled to a tie, it lies straight")


# A parting was a stripe of orange skin 8 mm wide (the cap's vertices are that far apart), then a ruler's line.
func test_the_scalp_is_seen_along_a_parting() -> void:
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	var cap := func(cut: HairCut) -> PackedColorArray:
		var made: HumanAssetData = HairGroom.new(head).grow(cut)[0]
		assert_eq(made.style, &"scalp")
		return made.color
	var cut: HairCut = HairCut.preset("long_straight")
	var on_it: int = 0
	for c: Color in cap.call(cut):
		on_it += 1 if absf(c.r - 0.5) < 0.25 and c.g > 0.12 else 0
	assert_gt(on_it, 10, "the cap knows where the line is")
	cut.curl = 1.0
	for c: Color in cap.call(cut):
		assert_eq(c.g, 0.0, "coily hair closes over it")
	var shader: String = FileAccess.get_file_as_string("res://assets/_universe/characters/human/shaders/human_hair_scalp.gdshader")
	var native: String = FileAccess.get_file_as_string(HairPortrait.NATIVE_PATH)
	var number := func(text: String, name: String) -> float:
		return float(RegEx.create_from_string(name + " = ([0-9.]+)").search(text).get_string(1))
	assert_eq(number.call(shader, "PART_STRAY"), number.call(native, "PartStray"), "the hairs leave the line the scalp shows along")
	assert_eq(number.call(shader, "PART_WAVE"), number.call(native, "PartWave"))
	assert_string_contains(shader, "PART_TOLD = vec2(%s, %s)" % [HairGroom.PART_TOLD.x, HairGroom.PART_TOLD.y])


## Drawn hair by hair, a hairline fades as on photos, by the light it lets the skin keep: over the forehead its hairs come to be as many
## as behind over twice the width the shared mesh's take, half way where theirs are; and no two places along it are alike.
func test_hair_drawn_hair_by_hair_has_a_soft_uneven_hairline() -> void:
	var head: HairHead = HairHead.shared()
	var groom := HairGroom.new(head)
	var cut := HairCut.preset("bun")
	cut.round_line = true
	var coarse: PackedFloat32Array = groom._scalp_density(cut)
	var fine: PackedFloat32Array = groom._scalp_density(cut, true)
	assert_eq(groom.root_weights(cut)[1], fine, "HairPortrait's roots are the fine ones")
	var width := func(density: PackedFloat32Array, x: float) -> Vector2:
		# Up the middle of the forehead's hair: the heights (m) where a fifth and four fifths of the hair grow.
		var from: float = NAN
		for k in 120:
			var up: float = 0.05 + 0.0005 * k
			var at := Vector3(x, up, sqrt(maxf(0.0112 - up * up - x * x, 0.0)))
			var there: float = _density_at(density, head, at)
			if is_nan(from) and there > 0.2:
				from = up
			if there > 0.8:
				return Vector2(from, up)
		return Vector2(NAN, NAN)
	var soft := Vector2.ZERO  # (of the five places together: the scalp's points are 6 mm apart)
	var sharp := Vector2.ZERO
	var uneven: float = 0.0
	for x: float in [-0.03, -0.015, 0.0, 0.015, 0.03]:
		soft += width.call(fine, x) / 5.0
		sharp += width.call(coarse, x) / 5.0
		for up: float in [0.075, 0.08, 0.085, 0.09]:
			var at := Vector3(absf(x), up, sqrt(0.0112 - up * up - x * x))
			uneven = maxf(uneven, absf(_density_at(fine, head, at) - _density_at(fine, head, at * Vector3(-1.0, 1.0, 1.0))))
	gut.p("%.1f mm hair by hair, %.1f in the shared mesh; as much as %.2f from one side to the other"
			% [(soft.y - soft.x) * 1000.0, (sharp.y - sharp.x) * 1000.0, uneven])
	assert_gt(soft.y - soft.x, 1.5 * (sharp.y - sharp.x), "it fades over more")
	assert_almost_eq((soft.x + soft.y) * 0.5, (sharp.x + sharp.y) * 0.5, 0.004, "about the same line")
	assert_gt(uneven, 0.05, "a hairline is not the same on both sides")


func test_the_hairline_is_where_photos_put_it() -> void:
	# The temples were bare 9 cm up, and a hand's width of skin showed over the ears: on 3,850 FFHQ portraits of people
	# with short hair (2026-12-24) it begins 0.955 (men) and 0.926 (women) of half a face's width from the middle at
	# the brows' height, 0.87 and 0.73 2.5 cm above them.
	var head: HairHead = HairHead.shared()
	var groom := HairGroom.new(head)
	for round_line: bool in [false, true]:
		var cut := HairCut.preset("short_crop")
		cut.round_line = round_line
		var density: PackedFloat32Array = groom._scalp_density(cut)
		var name: String = "a woman's line" if round_line else "a man's line"
		assert_gt(_density_at(density, head, Vector3(0.0, 0.1, 0.03)), 0.9, "%s: hair on the top" % name)
		assert_lt(_density_at(density, head, Vector3(0.0, 0.07, 0.065)), 0.1, "%s: a bare forehead" % name)
		assert_gt(_density_at(density, head, Vector3(0.074, 0.036, 0.005)), 0.9, "%s: hair on the temples" % name)
		assert_gt(_density_at(density, head, Vector3(0.07, 0.034, 0.026)), 0.35, "%s: hair in front of them" % name)
		# Over the ear, on the skull: whole; on the ear, none.
		for over: Vector3 in [Vector3(0.079, 0.0132, -0.0292), Vector3(0.078, 0.0088, -0.0181), Vector3(0.079, 0.0161, -0.0188)]:
			assert_gt(_density_at(density, head, over), 0.8, "%s: hair right over the ear" % name)
		for on: Vector3 in [Vector3(0.0795, 0.0005, -0.0201), Vector3(0.0800, -0.0072, -0.0126), Vector3(0.0739, -0.0190, -0.0180)]:
			assert_lt(_density_at(density, head, on), 0.05, "%s: none on the ear" % name)
	# A man's line is square: level to the temples' corners, where a woman's is already well down.
	assert_almost_eq(HairGroom._front_line(0.6, false), HairGroom._front_line(0.0, false), 0.05, "a man's line is level")
	assert_lt(HairGroom._front_line(0.6, true), HairGroom._front_line(0.0, true) - 0.05, "a woman's curves down")


## The density at the scalp's vertex nearest [param at] (m, from the skull's centre).
func _density_at(density: PackedFloat32Array, head: HairHead, at: Vector3) -> float:
	var best: int = 0
	for v in head.scalp_position.size():
		if head.scalp_position[v].distance_squared_to(head.centre + at) < head.scalp_position[best].distance_squared_to(head.centre + at):
			best = v
	return density[best]


func test_a_parting_does_not_split_the_heads_outline() -> void:
	# Parted all along the flat top of the skull, a head of hair showed its parting in its outline: two humps and a
	# valley up to 17 mm deep, the top of a heart (2026-12-24). Photos of parted hair show a dome.
	HumanBuilder.prepare()
	var head: HairHead = HairHead.shared()
	for part: int in [HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.RIGHT]:
		for native: bool in [true, false]:
			var cut := HairCut.preset("long_straight")
			cut.part = part
			var made: HumanAssetData = HairGroom.new(head).grow(cut, native)[1]
			# The outline from the front: the highest hair in each centimetre from side to side, 6 cm either way.
			var tops := PackedFloat32Array()
			tops.resize(12)
			tops.fill(-1.0)
			var n: int = made.strand_size
			for k in HairStrands.guide_count(made):
				for i in range(1, n):
					var a: Vector3 = made.strand_points[k * n + i - 1] - head.centre
					var b: Vector3 = made.strand_points[k * n + i] - head.centre
					for s in 4:
						var at: Vector3 = a.lerp(b, s / 4.0)
						var column: int = floori(at.x / 0.01) + 6
						if column >= 0 and column < tops.size():
							tops[column] = maxf(tops[column], at.y)
			var deepest: float = 0.0
			for c in range(1, tops.size() - 1):
				var left: float = 0.0
				var right: float = 0.0
				for o in c:
					left = maxf(left, tops[o])
				for o in range(c + 1, tops.size()):
					right = maxf(right, tops[o])
				deepest = maxf(deepest, minf(left, right) - tops[c])
			gut.p("parting %d C# %s: the deepest valley in the outline is %.1f mm" % [part, native, deepest * 1000.0])
			assert_lt(deepest, 0.004, "parting %d: a dome, not a heart" % part)
