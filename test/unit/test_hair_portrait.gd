extends GutTest
## A head of hair seen from close by (HairPortrait): its hairs in two tables, rooted one by one on that head's own
## scalp, over one mesh shared by every head; shown for the creator, a mirror's double and the few nearest heads.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_hair_portrait.gd -gexit

const PUPPET := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"
const TEXELS: int = 5  # HairPortraitNative.HairTexels, HairsARow
const A_ROW: int = 512
const WAIT_MS: int = 30000


func before_all() -> void:
	HumanBuilder.generate_lods = false
	HumanBuilder.prepare()
	HairPortrait.adopt_native(HairPortrait.native_instance(), HairPortrait.native_instance(HairPortrait.BEARD_NATIVE_PATH))


func after_all() -> void:
	HumanBuilder.generate_lods = true
	HairPortrait.clear()


func _cut(id: String) -> HairCut:
	return HairCut.preset(id)


func _strands_of(cut: HairCut) -> HumanAssetData:
	for asset: HumanAssetData in HairGroom.assets_for(cut):
		if asset != null and asset.style == &"strands":
			return asset
	return null


## Texel [param t] of hair [param h].
func _texel(p: HairPortrait, h: int, t: int) -> Vector4:
	var k: int = (h / A_ROW * A_ROW * TEXELS + h % A_ROW * TEXELS + t) * 4
	return Vector4(p.hair_data[k], p.hair_data[k + 1], p.hair_data[k + 2], p.hair_data[k + 3])


## What the cover of [param p] says of the place [param at] (m, from the skull's centre): how much more light comes from which
## side (xyz), and the share of the ways it may come from that are free (w).
func _cover_at(p: HairPortrait, at: Vector3) -> Vector4:
	var cell := Vector3i((HairHead.shared().centre + at - p.cover_box.position) / p.cover_box.size * Vector3(p.cover_cells))
	cell = cell.clamp(Vector3i.ZERO, p.cover_cells - Vector3i.ONE)
	var k: int = (cell.x + p.cover_cells.x * (cell.y + p.cover_cells.y * cell.z)) * 4
	return Vector4(p.cover_data[k] - 128, p.cover_data[k + 1] - 128, p.cover_data[k + 2] - 128, p.cover_data[k + 3] * 127.0 / 255.0) / 127.0


func test_the_twin_is_there() -> void:
	assert_true(HairPortrait.native_instance() != null, "made in C# alone: without it no head's hair is drawn hair by hair")


func test_every_hair_is_rooted_on_this_heads_own_scalp() -> void:
	var head: HairHead = HairHead.shared()
	var own := PackedVector3Array()
	for p in head.scalp_position:  # a head a tenth larger, 8 mm higher at the back
		own.append(head.centre + (p - head.centre) * 1.1 + Vector3(0.0, 0.008 * clampf((head.centre.z - p.z) / 0.08, 0.0, 1.0), 0.0))
	var cut: HairCut = _cut("side_part")
	var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut), own)
	var far := 0.0
	for h in range(0, p.hairs, 37):
		var t: Vector4 = _texel(p, h, 0)
		var root: Vector3 = head.centre + Vector3(t.x, t.y, t.z)
		var nearest := INF
		for v in own:
			nearest = minf(nearest, v.distance_to(root))
		far = maxf(far, nearest)
	assert_lt(far, 0.012, "no hair starts farther from a point of the scalp than they are from each other")


func test_light_gets_to_the_hair_on_top_from_outside_and_hardly_to_what_it_covers() -> void:
	var cut: HairCut = _cut("long_straight")
	var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
	assert_eq(p.cover_data.size(), p.cover_cells.x * p.cover_cells.y * p.cover_cells.z * 4, "four bytes a cell")
	# (From behind the head to its scalp, at half the skull's height.)
	var skin: float = 0.0
	for v in HairHead.shared().scalp_position:
		var from: Vector3 = v - HairHead.shared().centre
		if absf(from.x) < 0.02 and absf(from.y) < 0.02:
			skin = minf(skin, from.z)
	var top := Vector4.ZERO
	for i in 200:
		var here: Vector4 = _cover_at(p, Vector3(0.0, 0.0, skin - 0.1 + i * 0.0005))
		if here.w < 0.99:
			top = here
			break
	assert_gt(top.w, 0.35, "the hair one sees is lit from half of everywhere, or about")
	assert_lt(top.z, -0.3, "and from behind the head, the side it is on")
	var under: Vector4 = _cover_at(p, Vector3(0.0, 0.0, skin - 0.002))
	assert_lt(under.w, 0.15, "hardly any light gets to the scalp of a head of long hair")


func test_the_cover_is_where_the_hair_is() -> void:
	for id in ["side_part", "long_straight", "afro"]:
		var cut: HairCut = _cut(id)
		var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
		var out := 0
		var count := 0
		for h in range(0, p.hairs, 53):
			var root: Vector4 = _texel(p, h, 0)
			var guide: int = int(_texel(p, h, 2).x)
			if root.w <= 0.0 or _texel(p, h, 3).x + _texel(p, h, 3).y > 0.05:
				continue  # (one that follows its first guide alone, or nearly: where it is is easily told)
			var k: int = (guide * p.samples + int(root.w * 0.5 * (p.samples - 1))) * 4
			var at := Vector3(root.x + p.guide_data[k], root.y + p.guide_data[k + 1], root.z + p.guide_data[k + 2])
			count += 1
			out += int(_cover_at(p, at).w > 0.995)
		assert_gt(count, 5, "%s: hairs to look at" % id)
		assert_lt(out, count * 0.1 + 1.0, "%s: %d of %d hairs lie where the cover has none" % [id, out, count])


func test_the_tables_hold_what_the_shader_reads() -> void:
	for id in ["side_part", "long_straight", "afro", "ponytail"]:
		var cut: HairCut = _cut(id)
		var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
		assert_eq(p.guide_data.size(), p.guides * p.samples * 4, "%s: a row a guide" % id)
		var bad := 0
		for h in range(0, p.hairs, 11):
			var guides: Vector4 = _texel(p, h, 2)
			var weights: Vector4 = _texel(p, h, 3)
			for g: float in [guides.x, guides.y, guides.z]:
				bad += int(g < 0.0 or g >= p.guides)
			bad += int(weights.x < 0.0 or weights.y < 0.0 or weights.x + weights.y > 1.001)
			bad += int(weights.z < 1.0 or weights.z >= 101.0)
			bad += int(guides.w < 0.0 or guides.w >= 16777216.0)
			bad += int(_texel(p, h, 4).z < 0.0 or _texel(p, h, 4).z >= 16777216.0)
		assert_eq(bad, 0, "%s: guides that exist, weights that are shares, figures a float holds whole" % id)


func test_any_first_share_of_the_hairs_covers_the_head() -> void:
	# The levels of detail draw the first ones of every layer: an eighth of them must be everywhere they all are.
	var cut: HairCut = _cut("side_part")
	var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
	var all: Dictionary = {}
	var first: Dictionary = {}
	var layer: int = p.hairs / HairPortrait.LAYERS
	assert_eq(p.hairs % HairPortrait.HAIRS_STEP, 0, "layers of as many hairs")
	for h in p.hairs:
		var t: Vector4 = _texel(p, h, 0)
		var where := Vector3i(floori(t.x / 0.04), floori(t.y / 0.04), floori(t.z / 0.04))
		all[where] = int(all.get(where, 0)) + 1
		if h % layer < layer / 8:
			first[where] = int(first.get(where, 0)) + 1
	for where: Vector3i in all:
		if all[where] < 400:
			continue
		var share: float = float(first.get(where, 0)) / float(all[where])
		assert_between(share, 0.125 * 0.6, 0.125 * 1.5, "%s has its share" % where)


func test_the_deepest_hairs_are_drawn_first() -> void:
	# The soft edge of a hair drawn before those under it was painted over: dotted black lines between the hairs of a lock.
	for id in ["long_straight", "side_part", "afro"]:
		var cut: HairCut = _cut(id)
		var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
		var out := PackedFloat64Array()  # how far out the middle of the hairs of each quarter of the head's are (m)
		out.resize(4)
		var count := PackedInt32Array()
		count.resize(4)
		for h in range(0, p.hairs, 3):
			var root: Vector4 = _texel(p, h, 0)
			var weights: Vector4 = _texel(p, h, 3)
			if root.w <= 0.0 or weights.x + weights.y > 0.3:
				continue  # (one that follows its first guide: where it is is easily told)
			var k: int = (int(_texel(p, h, 2).x) * p.samples + int(root.w * 0.5 * (p.samples - 1))) * 4
			var at := Vector3(root.x + p.guide_data[k], root.y + p.guide_data[k + 1], root.z + p.guide_data[k + 2])
			out[h * 4 / p.hairs] += Vector3(at.x, maxf(at.y, 0.0), at.z).length()
			count[h * 4 / p.hairs] += 1
		for i in 4:
			out[i] /= maxi(count[i], 1)
		assert_gt(out[1], out[0], "%s: the first ones drawn are the deepest" % id)
		assert_gt(out[3], out[2], "%s: the last ones lie over the others" % id)
		assert_gt(out[3], out[0] + 0.008, "%s: by as much as the hair is thick" % id)


func test_hair_too_short_for_strands_is_hairs_too() -> void:
	var cut: HairCut = _cut("buzz")
	assert_null(_strands_of(cut), "all shell from farther off")
	var p: HairPortrait = HairPortrait.of_cut(cut, null)
	assert_not_null(p, "drawn hair by hair")
	var longest := 0.0
	for g in p.guides:
		longest = maxf(longest, p.guide_data[g * p.samples * 4 + 3])
	assert_between(longest, 0.001, HairCut.SHELL_ONLY_BELOW * 1.5, "of a few millimetres")
	assert_between(p.bounds.size.y, 0.05, 0.4, "round the skull")


func test_shaved_sides_leave_the_strands_as_they_were() -> void:
	var cut: HairCut = _cut("undercut")
	var asset: HumanAssetData = _strands_of(cut)
	var before: PackedVector3Array = asset.strand_points.duplicate()
	HairPortrait.of_cut(cut, asset)
	assert_eq(asset.strand_points, before, "the guides of the short hair are the portrait's alone")


func test_a_parting_is_no_wider_than_a_few_millimetres() -> void:
	# Hairs are rooted right up to it from both sides, finer and more of them: bare skin was 8 mm wide there.
	var cut: HairCut = _cut("long_straight")
	var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
	var bins: Dictionary = {}
	for h in p.hairs:
		var t: Vector4 = _texel(p, h, 0)
		if t.z > 0.02 and t.z < 0.05 and t.y > 0.06 and absf(t.x) < 0.012:
			var at: int = floori(t.x / 0.002)
			bins[at] = int(bins.get(at, 0)) + 1
	for at in range(-6, 6):
		assert_gt(int(bins.get(at, 0)), 8, "hairs from %d mm of the middle" % (at * 2))


func test_hair_leaves_a_parting_on_its_own_side() -> void:
	# Going with the nearest guides, a hair crossed the line or not as their roots fell: a stair of bare squares a centimetre wide.
	for part: int in [HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.RIGHT]:
		var cut: HairCut = _cut("long_straight")
		cut.part = part
		var line: Vector2 = HairGroom.parting_of(HairGroom.style_of(cut), HairHead.shared())
		assert_almost_eq(line.x, [0.0, 0.0, 0.028, -0.028][part], 1e-6, "part %d: where the line is" % part)
		var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
		var near: int = 0
		var wrong: int = 0
		var at_line: int = 0
		var crossing: int = 0
		for h in p.hairs:
			var root: Vector4 = _texel(p, h, 0)
			var off: float = root.x - line.x
			if root.z < line.y + 0.02 or root.z > 0.05 or root.y < 0.05 or absf(off) > 0.012:
				continue
			var guide: int = int(_texel(p, h, 2).x)
			var over: bool = signf(p.guide_data[(guide * p.samples + 2) * 4]) != signf(off)
			if absf(off) > 0.0065:  # (HairPortraitNative.PartCrossed, and how far the line strays)
				near += 1
				wrong += 1 if over else 0
			elif absf(off) < 0.003:
				at_line += 1
				crossing += 1 if over else 0
		gut.p("part %d: %d of %d hairs by the line go over it, %d of %d on it" % [part, wrong, near, crossing, at_line])
		assert_gt(near, 200, "part %d: hairs to measure" % part)
		# (None over 35 heads of 36: a guide that strays takes ten with it.)
		assert_lt(wrong * 25, near, "part %d: hair by a parting goes away from it" % part)
		assert_between(float(crossing) / at_line, 0.1, 0.5, "part %d: some of the line's own cross it, or it is a bare stripe" % part)
	assert_eq(HairGroom.parting_of(HairGroom.style_of(_cut("short_crop")), HairHead.shared()), Vector2.INF, "no parting: nowhere")


func test_hair_drawn_straight_from_point_to_point_stays_over_the_skin() -> void:
	# A hair of a bob is drawn in 2 cm segments: they cut into the round of the skull, and one hair in three on the top of the
	# head dived under the skin a few millimetres from its root.
	var cut: HairCut = _cut("bob")
	cut.volume = 0.2
	var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
	var head: HairHead = HairHead.shared()
	var under: int = 0
	var seen: int = 0
	for h in range(0, p.hairs, 11):
		var root: Vector4 = _texel(p, h, 0)
		if root.y < 0.09:
			continue
		var guide: int = int(_texel(p, h, 2).x) * p.samples
		var from := Vector3(root.x, root.y, root.z)
		# Its first segment: two of the guide's points.
		var to: Vector3 = from + Vector3(p.guide_data[(guide + 2) * 4], p.guide_data[(guide + 2) * 4 + 1], p.guide_data[(guide + 2) * 4 + 2])
		for s in [0.3, 0.5, 0.7]:
			seen += 1
			var at: Vector3 = from.lerp(to, s)
			if at.length() < _skull_at(head, at):
				under += 1
	gut.p("%d of %d places under the skin, segments of %d a hair" % [under, seen, p.segments])
	assert_gt(seen, 1000, "hairs to measure")
	assert_lt(under * 20, seen, "hair lies on the skin")


## How far from the skull's centre the scalp is towards [param way] (m): on its triangle there.
func _skull_at(head: HairHead, way: Vector3) -> float:
	for t in head.scalp_triangles.size() / 3:
		var a: Vector3 = head.scalp_position[head.scalp_triangles[t * 3]] - head.centre
		if a.normalized().dot(way.normalized()) < 0.97:
			continue
		var hit: Variant = Geometry3D.ray_intersects_triangle(Vector3.ZERO, way.normalized(), a,
				head.scalp_position[head.scalp_triangles[t * 3 + 1]] - head.centre, head.scalp_position[head.scalp_triangles[t * 3 + 2]] - head.centre)
		if hit != null:
			return (hit as Vector3).length()
	return 0.0


func test_wavy_guides_do_not_wind_into_springs() -> void:
	# The sway's own way along a guide was read off the points it had just moved: hair hardly wavy, whose points are 3 mm
	# apart, was wound into springs of a centimetre -- crimped lengths, braided fringes.
	for curl: float in [0.0, 0.18, 0.25]:
		var cut := HairCut.new()
		cut.length = 0.68
		cut.sides = 0.68
		cut.volume = 0.3
		cut.curl = curl
		cut.part = HairCut.Part.RIGHT
		var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
		var turns := PackedFloat32Array()
		for g in range(0, p.guides, 3):
			var before := Vector3.ZERO
			for i in range(1, p.samples):
				var k: int = (g * p.samples + i) * 4
				var step := Vector3(p.guide_data[k] - p.guide_data[k - 4], p.guide_data[k + 1] - p.guide_data[k - 3],
						p.guide_data[k + 2] - p.guide_data[k - 2])
				if before.length() > 1e-6 and step.length() > 1e-6:
					turns.append(rad_to_deg(before.angle_to(step)))
				before = step
		turns.sort()
		gut.p("curl %.2f: %d points a guide, it turns %.1f deg a point (median), %.1f (9 in 10)" % [curl, p.samples,
				turns[turns.size() / 2], turns[turns.size() * 9 / 10]])
		assert_lt(turns[turns.size() * 9 / 10], 15.0, "curl %.2f: guides are smooth" % curl)  # (73 when they wound)


func test_coily_hairs_wind_in_coils_of_their_own() -> void:
	for id: String in ["afro", "short_coils", "curly", "long_straight"]:
		var p: HairPortrait = HairPortrait.of_cut(_cut(id), _strands_of(_cut(id)))
		var coil: Vector3 = p.material(ShaderMaterial.new()).get_shader_parameter(&"coil")
		gut.p("%s: coils %.1f mm wide, %.0f mm long, %.1f a hair at most" % [id, coil.x * 2000.0, coil.y * 1000.0, coil.z])
		assert_eq(coil.x > 0.0, id == "afro" or id == "short_coils", "%s" % id)
		assert_gte(p.segments / coil.z, 6.0, "%s: a turn is drawn with points enough to be round" % id)


func test_hairs_keep_whole_edges_where_the_view_smooths_them() -> void:
	var view := SubViewport.new()
	autofree(view)
	assert_false(HairPortrait.smooths(null), "no view: soft edges")
	assert_false(HairPortrait.smooths(view), "nothing smooths them")
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	assert_false(HairPortrait.smooths(view), "nor does a filter over the picture")
	view.msaa_3d = Viewport.MSAA_2X
	assert_true(HairPortrait.smooths(view), "MSAA does, sample by sample")
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.use_taa = true
	assert_true(HairPortrait.smooths(view), "and TAA, frame after frame")


func test_the_shared_mesh_is_an_order_of_triangles() -> void:
	var mesh: ArrayMesh = HairPortrait.mesh_of(8, 1600)
	assert_same(HairPortrait.mesh_of(8, 1600), mesh, "one for every head")
	assert_gt(mesh.surface_get_array_len(0), 65536, "more vertices than a 16-bit index tells apart: its indices are 32-bit")
	assert_gte(HairPortrait.mesh_of(8, 8000).surface_get_array_len(0), 8000 * 9 * 2, "two vertices a point")
	assert_eq(mesh.surface_get_array_index_len(0), 1600 * 8 * 6)
	var half: ArrayMesh = HairPortrait.mesh_of(8, 1600, 0.5)
	assert_eq(half.surface_get_array_index_len(0), 800 * 8 * 6, "the world's heads: half of them at most")
	var index: PackedInt32Array = half.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	var layer: int = 1600 / HairPortrait.LAYERS
	assert_eq(index[0] / 18, 0, "the first hairs of the first layer")
	assert_eq(index[(layer / 2) * 8 * 6] / 18, layer, "then those of the next")


func test_a_mesh_no_portrait_has_any_more_is_let_go() -> void:
	var held: ArrayMesh = HairPortrait.mesh_of(8, 1600)
	var unused: WeakRef = weakref(HairPortrait.mesh_of(12, 1600))
	assert_not_null(unused.get_ref(), "kept for the portrait that asks next")
	HairPortrait._drop_unused_meshes()
	assert_null(unused.get_ref(), "15 to 30 MiB of video memory")
	assert_same(HairPortrait.mesh_of(8, 1600), held, "one that is drawn stays")


func test_the_warm_up_draws_hairs_at_every_level_of_detail() -> void:
	assert_eq(Warmup.portrait_surfaces().size(), 2, "a head of hair and a beard")
	for pair: Array in Warmup.portrait_surfaces():
		var mesh: ArrayMesh = pair[0]
		var levels: Array = (mesh.get(&"_surfaces") as Array)[0]["lods"]
		assert_eq(levels.size(), HairPortrait.LODS.size() * 2, "[error, triangles] each")
		for i in range(1, levels.size(), 2):
			assert_gt((levels[i] as PackedByteArray).size(), 0, "the engine makes no buffer of nothing")


func test_the_few_nearest_heads_have_a_seat() -> void:
	HairPortrait.clear()
	for id in [1, 2, 3, 4]:
		assert_true(HairPortrait.seat(id, 1.0 + 0.4 * id, 0), "head %d" % id)
	assert_false(HairPortrait.seat(5, 2.9, 0), "no seat left")
	assert_false(HairPortrait.seat(5, 2.4, 0), "a little nearer than the farthest: it keeps its own")
	assert_true(HairPortrait.seat(5, 1.0, 0), "much nearer than the farthest: it takes its seat")
	assert_false(HairPortrait.seat(4, 2.6, 0), "which has none any more")
	assert_true(HairPortrait.seat(1, HairPortrait.SEAT_EXIT - 0.1, 0), "one keeps its seat a little farther than it got it")
	assert_false(HairPortrait.seat(1, HairPortrait.SEAT_EXIT + 0.1, 0), "but no farther")
	assert_true(HairPortrait.seat(6, 2.9, HairPortrait.SEAT_KEPT_MS * 2), "heads that no longer ask leave theirs")
	HairPortrait.clear()


func _puppet(look: CharacterAppearance) -> HumanAppearance:
	var puppet: Node3D = (load(PUPPET) as PackedScene).instantiate()
	add_child_autofree(puppet)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	looks.use_lods = false  # none are made here (before_all): a body asked for with them would never come
	looks.set_appearance_now(look)
	return looks


## Let frames pass until [param done] says so, for WAIT_MS at most.
func _until(done: Callable) -> void:
	var from: int = Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - from < WAIT_MS:
		await get_tree().process_frame


func _wait_for_portrait(looks: HumanAppearance) -> void:
	await _until(func() -> bool: return looks.portrait_mesh() != null)


## Until [param looks]' portraits have the shared meshes' place, or have given it back.
func _wait_for_turns(looks: HumanAppearance) -> void:
	await _until(func() -> bool: return not looks.is_processing())


func _look_with(cut: HairCut) -> CharacterAppearance:
	var look: CharacterAppearance = CharacterAppearance.random(61)
	look.hair = 1
	look.cut = cut
	return look


## Is [param of]'s material one that AtmosphereRenderer sends the air, the wind's dust and the dust sea to?
func _in_the_air(of: MeshInstance3D) -> bool:
	return (AtmosphereRenderer._air_users + AtmosphereRenderer._air_new).any(
			func(ref: WeakRef) -> bool: return ref.get_ref() == of.material_override)


func test_a_head_seen_close_shows_its_hairs_and_the_shared_mesh_its_shadow() -> void:
	var looks: HumanAppearance = _puppet(_look_with(_cut("side_part")))
	var shared: MeshInstance3D = looks.hair_mesh()
	assert_null(looks.portrait_mesh(), "not asked for")
	looks.set_hair_portrait(true)
	await _wait_for_portrait(looks)
	var portrait: MeshInstance3D = looks.portrait_mesh()
	assert_not_null(portrait, "built on a worker, then shown")
	if portrait == null:
		return
	assert_true(portrait.visible)
	# Was (2026-12-29): a copy of the material that the air is sent to was drawn, and the nearest heads stayed crisp in a storm.
	assert_true(_in_the_air(portrait), "the storm and the dust sea lie over it")
	assert_eq(portrait.transform, shared.transform, "where the shared mesh sits")
	var colour := func(of: MeshInstance3D) -> Vector4: return of.get_instance_shader_parameter(&"hair_colour")
	assert_eq(shared.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "still in sight at first")
	assert_lt(colour.call(portrait).w, 1.0, "its hairs come in one after the other")
	assert_eq(colour.call(shared).w, 1.0, "over the shared mesh's")
	await _wait_for_turns(looks)
	assert_eq(colour.call(portrait).w, 1.0, "then all of them")
	assert_eq(Vector4(colour.call(portrait)) * Vector4(1, 1, 1, 0), Vector4(colour.call(shared)) * Vector4(1, 1, 1, 0), "in its colour")
	assert_eq(shared.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, "which only casts the shadow")
	looks.set_hair_portrait(false)
	assert_not_null(looks.portrait_mesh(), "and give it back likewise")
	assert_eq(shared.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	await _wait_for_turns(looks)
	assert_null(looks.portrait_mesh(), "gone when it moves away")
	assert_eq(shared.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "the shared mesh back in sight")
	assert_eq(colour.call(shared).w, 1.0, "all of it")


func test_a_face_slider_keeps_the_hairs_and_another_cut_does_not() -> void:
	var look: CharacterAppearance = _look_with(_cut("side_part"))
	var looks: HumanAppearance = _puppet(look)
	looks.set_hair_portrait(true)
	await _wait_for_portrait(looks)
	var portrait: MeshInstance3D = looks.portrait_mesh()
	var older: CharacterAppearance = CharacterAppearance.decode(look.encode())
	older.macros["age"] = 0.8
	await _wear(looks, older)
	assert_same(looks.portrait_mesh(), portrait, "the same hairs, until this head's own are built")
	assert_eq(looks.portrait_mesh().transform, looks.hair_mesh().transform, "on the new head")
	var kept: int = portrait.get_instance_id()  # (freed when replaced)
	await _until(func() -> bool: return looks.portrait_mesh().get_instance_id() != kept)
	assert_ne(looks.portrait_mesh().get_instance_id(), kept, "then its own")
	await _wear(looks, _look_with(_cut("buzz")))
	assert_null(looks.portrait_mesh(), "never another cut's")


## Wear [param look] as the game does, baked on a worker, up to the frame its body shows.
func _wear(looks: HumanAppearance, look: CharacterAppearance) -> void:
	var body: int = looks.body_mesh().get_instance_id()
	looks.set_appearance(look)
	await _until(func() -> bool: return looks.body_mesh().get_instance_id() != body)


# ── Beards ──────────────────────────────────────────────────────────────────────────────────────────

## Texel [param t] of hair [param h] of a beard.
func _beard_texel(p: HairPortrait, h: int, t: int) -> Vector4:
	var k: int = (h / A_ROW * A_ROW * HairPortrait.BEARD_TEXELS + h % A_ROW * HairPortrait.BEARD_TEXELS + t) * 4
	return Vector4(p.hair_data[k], p.hair_data[k + 1], p.hair_data[k + 2], p.hair_data[k + 3])


## The three skin vertices hair [param h] grows between, and their weights: [PackedInt32Array, Vector3].
func _skin_of(p: HairPortrait, h: int) -> Array:
	var t: Vector4 = _beard_texel(p, h, 5)
	var at := PackedInt32Array([int(t.x) & 4095, int(t.x) >> 12, int(t.y) & 4095])
	var second: float = float(int(t.y) >> 12) / 4095.0
	return [at, Vector3(1.0 - second - t.z, second, t.z)]


func _beard(id: String) -> BeardCut:
	return BeardCut.preset(id)


func test_every_hair_of_a_beard_is_rooted_in_this_heads_own_skin() -> void:
	var head: HairHead = HairHead.shared()
	var own := PackedVector3Array()
	for p in head.beard_position:  # a longer, wider jaw
		own.append(p + Vector3(p.x * 0.08, -0.006 * smoothstep(1.56, 1.5, p.y), 0.0))
	for id in ["stubble", "goatee", "full"]:
		var p: HairPortrait = HairPortrait.of_beard(_beard(id), own)
		assert_not_null(p, "%s: drawn hair by hair" % id)
		var off := 0.0
		var drawn := 0
		var bad := 0
		for h in range(0, p.hairs, 7):
			if _beard_texel(p, h, 0).w <= 0.0:
				continue  # one left out: it fell where none grows
			drawn += 1
			var grows: Array = _skin_of(p, h)
			var at: PackedInt32Array = grows[0]
			var share: Vector3 = grows[1]
			bad += int(at[0] >= own.size() or at[1] >= own.size() or at[2] >= own.size() or share.x < -0.001)
			var t: Vector4 = _beard_texel(p, h, 0)
			var there: Vector3 = own[at[0]] * share.x + own[at[1]] * share.y + own[at[2]] * share.z
			off = maxf(off, there.distance_to(head.centre + Vector3(t.x, t.y, t.z)))
		assert_eq(bad, 0, "%s: vertices that exist" % id)
		assert_lt(off, 0.0002, "%s: in its triangle" % id)
		assert_gt(drawn, p.hairs / 7 * 0.9, "%s: nearly all of them grow" % id)
		assert_eq(p.skin, own, "%s: the skin it was made on" % id)


func test_a_beard_grows_where_its_cut_wears_it() -> void:
	var head: HairHead = HairHead.shared()
	var on := func(p: HairPortrait, where: Callable) -> float:
		var here := 0
		var all := 0
		for h in p.hairs:
			var t: Vector4 = _beard_texel(p, h, 0)
			if t.w > 0.0:
				all += 1
				here += int(where.call(head.centre + Vector3(t.x, t.y, t.z)))
		return float(here) / all
	var cheeks := func(p: Vector3) -> bool: return absf(p.x) > 0.055 and p.z < 0.05
	var lips := func(p: Vector3) -> bool: return absf(p.x) < 0.02 and p.y > 1.555 and p.y < 1.564 and p.z > 0.06
	var moustache: HairPortrait = HairPortrait.of_beard(_beard("moustache"), head.beard_position)
	assert_lt(float(on.call(moustache, cheeks)), 0.01, "a moustache: none on the cheeks")
	var full: HairPortrait = HairPortrait.of_beard(_beard("full"), head.beard_position)
	assert_gt(float(on.call(full, cheeks)), 0.2, "a full beard: many")
	assert_eq(float(on.call(full, lips)), 0.0, "none on the lips")


func test_a_beard_goes_where_the_skin_goes() -> void:
	var script: Script = NativeScript.load_usable(BeardFollower.NATIVE_PATH, ["Setup", "Update", "Texels", "Shapes"])
	assert_true(script != null, "in C# alone")
	if script == null:
		return
	var skin: Object = script.new()
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	var opens := PackedVector3Array([Vector3.DOWN * 0.02, Vector3.DOWN * 0.02, Vector3.ZERO])
	skin.call("Setup", rest, rest, [PackedVector3Array(), opens], PackedFloat32Array([0.0, 0.0, 0.5]))
	assert_eq(skin.call("Shapes"), PackedInt32Array([1]), "the shapes that move it")
	var still: Array[Transform3D] = [Transform3D.IDENTITY]
	assert_false(skin.call("Update", PackedFloat64Array([0.0]), still), "nothing moved: nothing to send")
	assert_true(skin.call("Update", PackedFloat64Array([0.5]), still))
	assert_false(skin.call("Update", PackedFloat64Array([0.5]), still), "said once")
	var texels: PackedFloat32Array = (skin.call("Texels") as PackedByteArray).to_float32_array()
	assert_almost_eq(texels[3 * 4 + 1], -0.01, 1e-6, "half open: half way")
	assert_almost_eq(texels[1], 0.0, 1e-6, "the skin it was made on stays")
	var turned: Array[Transform3D] = [Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.1))]
	assert_true(skin.call("Update", PackedFloat64Array([0.0]), turned), "the neck turns under it")
	texels = (skin.call("Texels") as PackedByteArray).to_float32_array()
	assert_almost_eq(texels[5 * 4 + 2], 0.05, 1e-6, "as much as the bone carries it")
	assert_almost_eq(texels[3 * 4 + 1], 0.0, 1e-6, "the mouth shut again")


func _bearded(cut: BeardCut) -> CharacterAppearance:
	var look: CharacterAppearance = _look_with(_cut("buzz"))
	look.macros["gender"] = 0.95
	look.beard = 1
	look.beard_cut = cut
	return look


func test_a_beard_seen_close_shows_its_hairs_and_the_heads_its_shadow() -> void:
	var looks: HumanAppearance = _puppet(_bearded(_beard("full")))
	var shown := func(parameter: StringName) -> Variant:
		var head: MeshInstance3D = looks.head_mesh()
		for s in head.mesh.get_surface_count():
			var mat := head.get_surface_override_material(s) as ShaderMaterial
			if mat != null and mat.get_shader_parameter(&"is_beard") == 1.0:
				return mat.get_shader_parameter(parameter)
		return null
	assert_true(shown.call(&"shadow_only") in [null, 0.0], "the head's own hairs")
	looks.set_hair_portrait(true)
	await _until(func() -> bool: return looks.beard_mesh() != null)
	var beard: MeshInstance3D = looks.beard_mesh()
	assert_not_null(beard, "built on a worker, then shown")
	if beard == null:
		return
	await _wait_for_turns(looks)
	assert_eq(shown.call(&"shadow_only"), 1.0, "which only cast the shadow")
	var colour: Vector4 = looks.head_mesh().get_instance_shader_parameter(&"hair_colour")
	colour.w = 1.0
	assert_eq(beard.get_instance_shader_parameter(&"hair_colour"), colour, "in their colour")
	assert_true(_in_the_air(beard), "the storm and the dust sea lie over them")
	assert_not_null((beard.material_override as ShaderMaterial).get_shader_parameter(&"portrait_skin"), "on the skin of the head")
	looks.set_hair_portrait(false)
	await _wait_for_turns(looks)
	assert_null(looks.beard_mesh(), "gone when it moves away")
	assert_true(shown.call(&"shadow_only") in [null, 0.0], "the head's own back in sight")


# ── What moves them ─────────────────────────────────────────────────────────────────────────────────

## A HairMotion that follows [param looks] (the game's own needs a display), an eye 2 m in front of the face.
func _motion_of(looks: HumanAppearance) -> HairMotion:
	var eye := Camera3D.new()
	add_child_autofree(eye)
	eye.global_position = looks.skeleton().global_transform * Vector3(0.0, 1.6, 2.0)
	eye.current = true
	var motion := HairMotion.new()
	add_child_autofree(motion)
	motion.set_process(false)
	motion.track(looks)
	return motion


## The hair_motion [param of] was last told.
func _told(of: MeshInstance3D) -> Vector4:
	var value: Variant = of.get_instance_shader_parameter(&"hair_motion")
	return value if value != null else Vector4.ZERO


func test_hairs_drawn_one_by_one_follow_the_strands_of_the_shared_mesh() -> void:
	var looks: HumanAppearance = _puppet(_look_with(_cut("long_straight")))
	var motion: HairMotion = _motion_of(looks)
	for frame in 30:
		motion.step(1.0 / 60.0)
	looks.set_hair_portrait(true)
	await _wait_for_portrait(looks)
	var row: float = _told(looks.hair_mesh()).x
	assert_gt(row, 0.5, "its strands are simulated: a row of their texture")
	assert_eq(_told(looks.portrait_mesh()).x, row, "the same row from its first frame")
	motion.track(looks)  # as each time a look is applied: a colour, a garment
	for frame in 30:
		motion.step(1.0 / 60.0)
	assert_ne(_told(looks.hair_mesh()).x, row, "another row now")
	assert_eq(_told(looks.portrait_mesh()), _told(looks.hair_mesh()), "and there too: the old one is nobody's, or someone else's")


func test_a_long_beard_drawn_hair_by_hair_swings_as_the_heads_own() -> void:
	var cut: BeardCut = _beard("full")
	cut.length = 0.9
	var looks: HumanAppearance = _puppet(_bearded(cut))
	var motion: HairMotion = _motion_of(looks)
	motion.step(1.0 / 60.0)
	looks.set_hair_portrait(true)
	await _until(func() -> bool: return looks.beard_mesh() != null)
	motion.steer_at_once()  # (HumanAppearance does, where there is a HairMotion)
	var puppet := looks.get_parent() as Node3D
	puppet.rotation.y = 0.7
	for frame in 20:
		puppet.position.x += 0.004 * frame  # it sets off
		motion.step(1.0 / 60.0)
	var beard: Vector4 = _told(looks.beard_mesh())
	var head: Vector4 = _told(looks.head_mesh())
	assert_gt(Vector3(beard.x, beard.y, beard.z).length(), 0.005, "it lags behind")
	assert_almost_eq(beard.w, looks.beard_length(), 1e-5, "of its length")
	var apart: Vector3 = looks.beard_mesh().global_basis * Vector3(beard.x, beard.y, beard.z) \
			- looks.head_mesh().global_basis * Vector3(head.x, head.y, head.z)
	assert_almost_eq(apart.length(), 0.0, 1e-4, "the same way, each in its own axes")
