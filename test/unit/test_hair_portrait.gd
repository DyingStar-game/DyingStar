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
	# The levels of detail draw the first ones: an eighth of them must be everywhere they all are.
	var cut: HairCut = _cut("side_part")
	var p: HairPortrait = HairPortrait.of_cut(cut, _strands_of(cut))
	var all: Dictionary = {}
	var first: Dictionary = {}
	for h in p.hairs:
		var t: Vector4 = _texel(p, h, 0)
		var where := Vector3i(floori(t.x / 0.04), floori(t.y / 0.04), floori(t.z / 0.04))
		all[where] = int(all.get(where, 0)) + 1
		if h < p.hairs / 8:
			first[where] = int(first.get(where, 0)) + 1
	for where: Vector3i in all:
		if all[where] < 400:
			continue
		var share: float = float(first.get(where, 0)) / float(all[where])
		assert_between(share, 0.125 * 0.6, 0.125 * 1.5, "%s has its share" % where)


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


func test_the_shared_mesh_is_an_order_of_triangles() -> void:
	var mesh: ArrayMesh = HairPortrait.mesh_of(8, 1600)
	assert_same(HairPortrait.mesh_of(8, 1600), mesh, "one for every head")
	assert_eq(mesh.surface_get_array_len(0), 1600 * 9 * 2, "two vertices a point")
	assert_eq(mesh.surface_get_array_index_len(0), 1600 * 8 * 6)
	var half: ArrayMesh = HairPortrait.mesh_of(8, 1600, 0.5)
	assert_eq(half.surface_get_array_index_len(0), 800 * 8 * 6, "the world's heads: half of them at most")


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


func _look_with(cut: HairCut) -> CharacterAppearance:
	var look: CharacterAppearance = CharacterAppearance.random(61)
	look.hair = 1
	look.cut = cut
	look.hair_length = 1.0
	return look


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
	assert_eq(portrait.transform, shared.transform, "where the shared mesh sits")
	assert_eq(portrait.get_instance_shader_parameter(&"hair_colour"), shared.get_instance_shader_parameter(&"hair_colour"), "in its colour")
	assert_eq(shared.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, "which only casts the shadow")
	looks.set_hair_portrait(false)
	assert_null(looks.portrait_mesh(), "gone when it moves away")
	assert_eq(shared.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "the shared mesh back in sight")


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
