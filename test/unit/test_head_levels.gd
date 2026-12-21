extends GutTest
## A head is drawn with the surfaces that can be seen, no more: each one is a draw, and one more per shadow
## cascade. The inside of the mouth is the live head's alone -- the others' lips are shut, and the skin is
## closed behind them -- and an avatar seen from afar wears the far head: the skin, the brows, the lashes,
## the beard, without the eyeballs.
## HumanAppearance swaps the three on one node, PlayerClient by distance and by the screen's height.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_head_levels.gd -gexit

const PUPPET := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"


func before_all() -> void:
	HumanBuilder.generate_lods = false  # most of a bake's time, and not what is tested here


func after_all() -> void:
	HumanBuilder.generate_lods = true


func _puppet(look: CharacterAppearance) -> HumanAppearance:
	var puppet: Node3D = (load(PUPPET) as PackedScene).instantiate()
	add_child_autofree(puppet)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	looks.set_appearance_now(look)
	return looks


## What a head surface shows, as text: its zone, or the kind of the asset worn.
func _shown(what: Variant) -> String:
	return String((what as HumanAssetData).kind) if what is HumanAssetData else String(what)


func test_only_a_live_head_has_the_inside_of_its_mouth() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(61)
	var plain: HumanBuilder.Baked = HumanMeshCache.build_now(look, true)
	var live: HumanBuilder.Baked = HumanMeshCache.build_now(look, false, true)
	assert_false(plain.head_surface_assets.has(&"Mouth"), "shut lips hide it: not a draw")
	assert_true(live.head_surface_assets.has(&"Mouth"), "a jaw that opens shows it")
	assert_eq(plain.head_mesh.get_surface_count(), live.head_mesh.get_surface_count() - 1)
	for zone: StringName in [&"Face", &"Iris", &"Pupil", &"Sclera_Cornea"]:
		assert_true(plain.head_surface_assets.has(zone), "%s stays" % zone)


## The open edges of a surface (drawn one way and never the other) between two of the places of [param among],
## and how many edges are drawn twice the same way: [open, twice]. Vertices are told by their place: a point
## cut by a UV seam is one.
func _open_edges(arrays: Array, among: Dictionary) -> Array[int]:
	var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var drawn: Dictionary = {}  # [from, to] -> times drawn that way
	for t in range(0, index.size() - 2, 3):
		for k in 3:
			var edge: Array = [at[index[t + k]], at[index[t + (k + 1) % 3]]]
			drawn[edge] = int(drawn.get(edge, 0)) + 1
	var out: Array[int] = [0, 0]
	for edge: Array in drawn:
		if drawn[edge] > 1:
			out[1] += 1
		elif not drawn.has([edge[1], edge[0]]) and among.has(edge[0]) and among.has(edge[1]):
			out[0] += 1
	return out


func test_the_skin_is_closed_behind_the_lips() -> void:
	# Without its mouth a head was open between the lips: a slit a third of a millimetre high on faces pushed
	# far, showing what is behind the head. The skin is sewn there, as one surface with the rest.
	assert_gt(HumanBuilder._mouth_cap.size(), 0, "the bank's skin has its loop behind the lips")
	var look: CharacterAppearance = CharacterAppearance.random(67)
	var plain: HumanBuilder.Baked = HumanMeshCache.build_now(look, true)
	var live: HumanBuilder.Baked = HumanMeshCache.build_now(look, false, true)
	var skin: Array = plain.head_mesh.surface_get_arrays(plain.head_surface_assets.find(&"Face"))
	var lips: Dictionary = {}  # where the skin ends behind the lips
	for v in HumanBuilder._mouth_cap:
		lips[(skin[Mesh.ARRAY_VERTEX] as PackedVector3Array)[v]] = true
	assert_gt(lips.size(), 20)
	var open_live: Array[int] = _open_edges(live.head_mesh.surface_get_arrays(live.head_surface_assets.find(&"Face")), lips)
	assert_eq(open_live[0], lips.size(), "a live head's skin opens there, on its mouth: a loop")
	var open_plain: Array[int] = _open_edges(skin, lips)
	assert_eq(open_plain[0], 0, "a plain head's does not: no way to see through the lips")
	assert_eq(open_plain[1], 0, "one surface: an edge two triangles share is drawn once each way (the cap faces the lips)")
	if plain.far_head_mesh != null:
		var far: Array = plain.far_head_mesh.surface_get_arrays(plain.far_head_surface_assets.find(&"Face"))
		assert_eq(_open_edges(far, lips)[0], 0, "nor the far head's")


func test_the_far_head_is_what_shows_from_afar() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(71)
	look.beard = 1
	look.canonicalise()
	var baked: HumanBuilder.Baked = HumanMeshCache.build_now(look, true)
	assert_not_null(baked.far_head_mesh)
	assert_eq(baked.far_head_mesh.get_surface_count(), baked.far_head_surface_assets.size())
	var shown: Array = baked.far_head_surface_assets.map(_shown)
	assert_true(shown.has("Face"), "the skin")
	assert_true(shown.has("eyebrows"), "the brows still show on a pixel or two at 30 m")
	assert_true(shown.has("eyelashes"), "the lashes are the eye's dark stroke: a lit face changed without them")
	for gone: String in ["Iris", "Pupil", "Sclera_Cornea", "Tearline", "Mouth"]:
		assert_false(shown.has(gone), "%s does not show from afar: not a draw" % gone)
	for what: String in shown:
		assert_true(HumanBuilder.FAR_HEAD_ZONES.has(what) or HumanBuilder.FAR_HEAD_KINDS.has(what), "%s is one the far head keeps" % what)
	assert_eq(baked.far_head_mesh.get_surface_count(), baked.head_mesh.get_surface_count() - 4, "the eyes' four surfaces less")
	# The same head: every surface of the far one is a surface of the plain one, vertex for vertex.
	for s in baked.far_head_mesh.get_surface_count():
		var twin: int = baked.head_surface_assets.find(baked.far_head_surface_assets[s])
		assert_ne(twin, -1, "surface %d is one of the plain head's" % s)
		if twin == -1:
			continue
		var far: Array = baked.far_head_mesh.surface_get_arrays(s)
		var plain: Array = baked.head_mesh.surface_get_arrays(twin)
		for array: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_INDEX, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS, Mesh.ARRAY_TEX_UV]:
			assert_eq(far[array], plain[array], "surface %d, array %d: the same as the plain head's" % [s, array])
	assert_eq(baked.far_head_mesh.get_blend_shape_count(), 0)


func test_only_avatars_in_the_world_get_a_far_head() -> void:
	var look: CharacterAppearance = CharacterAppearance.random(73)
	assert_null(HumanMeshCache.build_now(look, false, true).far_head_mesh, "a live head is seen close up")
	var preview: HumanBuilder.Baked = HumanBuilder.build(HumanBuilder.order_for(look, false), HumanMeshCache._bases())
	assert_null(preview.far_head_mesh, "a creator preview (no level of detail) is seen close up")
	assert_true(preview.far_head_surface_assets.is_empty())


func test_the_heads_swap_on_one_node() -> void:
	var looks: HumanAppearance = _puppet(CharacterAppearance.random(79))
	var head: MeshInstance3D = looks.head_mesh()
	var plain: Mesh = head.mesh
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF  # as the distance LOD sets it
	assert_false(looks.is_far_head())
	looks.set_far_head(true)
	assert_true(looks.is_far_head())
	assert_same(looks.head_mesh(), head, "the same node: shadows and layers set on it stay")
	assert_eq(head.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_same(head.mesh, looks._baked.far_head_mesh)
	assert_lt(head.mesh.get_surface_count(), plain.get_surface_count())
	for s in head.mesh.get_surface_count():
		var what: Variant = looks._baked.far_head_surface_assets[s]
		assert_same(head.get_surface_override_material(s), CharacterMaterials.human_material(what, looks.appearance, true),
				"surface %d wears its own material, not the one of the plain head's surface %d" % [s, s])
	var skin: Vector4 = head.get_instance_shader_parameter(&"skin_look")
	assert_almost_eq(skin.x, looks.appearance.skin_tone, 1e-5, "the person's colours are still on the node")
	looks.set_far_head(false)
	assert_false(looks.is_far_head())
	assert_same(head.mesh, plain, "the plain head is back")
	for s in head.mesh.get_surface_count():
		assert_not_null(head.get_surface_override_material(s), "surface %d is dressed again" % s)


func test_a_face_alive_stays_alive() -> void:
	var looks: HumanAppearance = _puppet(CharacterAppearance.random(83))
	var head: MeshInstance3D = looks.head_mesh()
	looks.set_life(true)
	looks._process(0.0)  # the live head is baked on a worker: wait for it
	for _i in 400:
		if looks.is_live():
			break
		await get_tree().process_frame
	assert_true(looks.is_live(), "the live head came")
	var live: Mesh = head.mesh
	looks.set_far_head(true)
	assert_true(looks.is_live(), "a face alive is close: the far head waits")
	assert_same(head.mesh, live)
	assert_false(looks.is_far_head())
	looks.set_life(false)
	assert_true(looks.is_far_head(), "life gone, the head asked for is shown")
	assert_same(head.mesh, looks._baked.far_head_mesh)


func test_a_new_body_keeps_the_head_asked_for() -> void:
	var looks: HumanAppearance = _puppet(CharacterAppearance.random(89))
	looks.set_far_head(true)
	var first: Mesh = looks.head_mesh().mesh
	looks.set_appearance_now(CharacterAppearance.random(97))
	assert_ne(looks.head_mesh().mesh, first, "the new body's head")
	assert_true(looks.is_far_head())
	assert_same(looks.head_mesh().mesh, looks._baked.far_head_mesh, "its far head: the avatar is still far")
	assert_eq(looks.head_mesh().get_surface_override_material_count(), looks._baked.far_head_surface_assets.size())


func test_a_body_without_a_far_head_keeps_the_plain_one() -> void:
	var puppet: Node3D = (load(PUPPET) as PackedScene).instantiate()
	add_child_autofree(puppet)
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	looks.use_lods = false  # a creator preview
	looks.set_appearance_now(CharacterAppearance.random(101))
	var plain: Mesh = looks.head_mesh().mesh
	looks.set_far_head(true)
	assert_false(looks.is_far_head())
	assert_same(looks.head_mesh().mesh, plain)


func test_the_far_head_comes_further_on_a_larger_screen() -> void:
	# The distances are those where the eyes are under a pixel on a 1080-line screen at 75 degrees.
	assert_almost_eq(PlayerClient.head_scale_of(PlayerClient.REMOTE_FAR_HEAD_LINES, PlayerClient.REMOTE_FAR_HEAD_FOV), 1.0, 1e-6)
	assert_almost_eq(PlayerClient.head_scale_of(2160.0, 75.0), 2.0, 1e-6, "twice the lines: twice as far")
	assert_almost_eq(PlayerClient.head_scale_of(540.0, 75.0), 0.5, 1e-6, "half the render scale: half as far")
	assert_gt(PlayerClient.head_scale_of(1080.0, 40.0), 2.0, "a narrow view (a zoom) shows heads larger")
	assert_lt(PlayerClient.head_scale_of(1080.0, 100.0), 0.7, "a wide one, smaller")
	var scale: float = PlayerClient.head_scale_of(1440.0, 75.0)
	var enter: float = PlayerClient.REMOTE_FAR_HEAD_ENTER * scale
	var exit: float = PlayerClient.REMOTE_FAR_HEAD_EXIT * scale
	assert_false(PlayerClient._beyond(false, 20.0, enter, exit), "at 1440 lines the eyes still show at 20 m")
	assert_true(PlayerClient._beyond(false, 22.0, enter, exit))
	assert_true(PlayerClient._beyond(true, 20.0, enter, exit), "and the plain head only comes back nearer (no flicker)")
	assert_gt(PlayerClient.REMOTE_FAR_HEAD_EXIT, PlayerClient.REMOTE_LIFE_EXIT, "on the reference screen a face alive is never far")
