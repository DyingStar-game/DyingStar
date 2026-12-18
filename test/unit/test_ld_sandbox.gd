extends GutTest
## The level designers' sandbox (LdSandbox): who builds there (LdRules, AdminRoles), where it stands, how it
## is created once, how a visitor lands and is rescued, and why a request was refused (LdNotices).


func test_a_level_designer_or_an_admin_builds() -> void:
	for roles in [["leveldesigner"], PackedStringArray(["player", "leveldesigner"]), ["admin"], ["supervisor"]]:
		assert_true(AdminRoles.grants_level_design(roles), "%s cannot build" % [roles])
	for roles in [["player"], ["moderator"], [], null, "leveldesigner"]:
		assert_false(AdminRoles.grants_level_design(roles), "%s builds" % [roles])


func test_the_level_designer_role_grants_no_admin_action() -> void:
	assert_false(AdminRoles.grants_admin(["leveldesigner"]), "a level designer got the admin actions")


func test_anyone_may_travel_to_the_sandbox() -> void:
	for roles in [["player"], [], null]:
		for in_sandbox: bool in [true, false]:
			assert_true(LdRules.is_allowed("ld_teleport", roles, in_sandbox), "the trip refused to %s" % [roles])


func test_every_sandbox_action_belongs_to_the_level_design_tool() -> void:
	for action: String in LdRules.all_actions():
		assert_eq(PlayerServer.DEV_TOOL_OF_ACTION.get(action, &""), LdRules.TOOL,
				"%s is not switched off with the sandbox" % action)


func test_a_builder_action_needs_the_role_and_the_sandbox() -> void:
	# Checked on a name nobody lists, through the same rule BUILDER_ACTIONS will use.
	for action: String in LdRules.BUILDER_ACTIONS:
		assert_true(LdRules.is_allowed(action, ["leveldesigner"], true), "%s refused in the sandbox" % action)
		assert_false(LdRules.is_allowed(action, ["leveldesigner"], false), "%s ran outside" % action)
		assert_false(LdRules.is_allowed(action, ["player"], true), "%s ran without the role" % action)
	assert_true(LdRules.handles("ld_teleport"))
	assert_false(LdRules.handles("jump"))


func test_it_is_created_only_where_it_is_ours_and_missing() -> void:
	assert_true(LdSandbox.should_create(true, true, false))
	assert_false(LdSandbox.should_create(false, true, false), "created with the tool off (prod)")
	assert_false(LdSandbox.should_create(true, false, false), "created on a server that does not hold its point")
	assert_false(LdSandbox.should_create(true, true, true), "created twice")


## The create payload is made of constants: a second create (two servers during a split) must write the
## very same row, and the uuid must never change, or every build would lose its sandbox.
func test_its_identity_and_place_never_change() -> void:
	assert_eq(LdSandbox.sandbox_uuid(), LdSandbox.sandbox_uuid())
	assert_eq(LdSandbox.spawn_data(), LdSandbox.spawn_data())
	var data: Dictionary = LdSandbox.spawn_data()
	assert_eq(data["type"], LdSandbox.TYPE_NAME)
	assert_eq(data["uuid"], LdSandbox.sandbox_uuid())
	assert_eq(data["parent_id"], "", "the sandbox hangs from nothing: it is in open space")
	assert_true(ResourceLoader.exists("res://" + str(data["scenename"])), "its scene is missing")


## On the star's axis, 1 AU under the ecliptic: measured on tarsis.json (2026-11-28), no orbit of the
## system comes within 1.0 AU of that point (Tarsis 1, hugging the star; the rest 1.1 AU and more).
func test_it_stands_far_from_every_orbit() -> void:
	var au: float = 1.495978707e11
	assert_eq(Vector2(LdSandbox.SYSTEM_POSITION.x, LdSandbox.SYSTEM_POSITION.z), Vector2.ZERO, "off the star's axis")
	assert_lt(LdSandbox.SYSTEM_POSITION.y, -0.9 * au, "too close to the ecliptic, where the planets are")


## On the server the block sits at the origin of its own world: published, that pose would move it — and
## everything it holds — into the star. Its PropSync must never publish it.
func test_it_never_publishes_its_pose() -> void:
	var sandbox: Node = load("res://" + LdSandbox.SCENE_PATH).instantiate()
	var sync := PropSync.of(sandbox)
	assert_not_null(sync, "no PropSync: it would not be networked")
	if sync != null:
		assert_eq(sync.type_name, LdSandbox.TYPE_NAME)
		assert_false(sync.server_publishes_pose, "the server would publish (0, 0, 0)")
	assert_true(sandbox.wants_own_server_world())
	sandbox.free()


## The metre grid is metal: footsteps, dropped props and dust read the family from the material's id.
func test_its_floor_is_metal() -> void:
	var sandbox: Node = load("res://" + LdSandbox.SCENE_PATH).instantiate()
	var floor_mesh := sandbox.get_node("Floor") as GeometryInstance3D
	assert_eq(SurfaceProbe.family_of_material(SurfaceProbe._surface_material(floor_mesh)), &"metal")
	sandbox.free()


func test_the_server_keeps_the_true_position_as_data() -> void:
	var sandbox := LdSandbox.new()
	sandbox.position = Vector3(1, 2, 3)
	sandbox.server_keep_pose_as_data({"position": {"x": 10.0, "y": -1.5e11, "z": 20.0}})
	assert_eq(sandbox.true_origin, Vector3(10.0, -1.5e11, 20.0))
	assert_eq(sandbox.position, Vector3.ZERO, "the node left its world's origin")
	sandbox.free()


func test_visitors_land_near_the_centre_and_apart() -> void:
	var spots: Array[Vector3] = []
	for i in 20:
		var spot: Vector3 = LdSandbox.arrival_spot(i)
		assert_almost_eq(spot.y, LdSandbox.ARRIVAL.y, 0.0001, "landed above or under the floor")
		assert_lte(Vector2(spot.x, spot.z).length(), LdSandbox.ARRIVAL_SPREAD_M * 0.5 + 0.0001)
		spots.append(spot)
	assert_ne(spots[0], spots[1], "two visitors landed in the same spot")
	assert_eq(LdSandbox.arrival_spot(7), LdSandbox.arrival_spot(7))


func test_landing_sets_down_straight_under_on_the_floor() -> void:
	assert_eq(LdSandbox.landing_spot(Vector3(12.5, 300.0, -40.0)), Vector3(12.5, LdSandbox.ARRIVAL.y, -40.0))
	var past_edge: Vector3 = LdSandbox.landing_spot(Vector3(9000.0, 50.0, -9000.0))
	assert_eq(past_edge, Vector3(LdSandbox.HALF_SIZE_M, LdSandbox.ARRIVAL.y, -LdSandbox.HALF_SIZE_M),
			"set down off the block")
	assert_false(LdSandbox.has_fallen(past_edge), "the landing spot itself counts as fallen")


func test_a_body_off_the_block_is_rescued() -> void:
	assert_false(LdSandbox.has_fallen(Vector3(0, 0.2, 0)))
	assert_false(LdSandbox.has_fallen(Vector3(2400, 50, -2400)), "rescued while on the floor")
	assert_false(LdSandbox.has_fallen(Vector3(0, 400, 0)), "rescued while jumping or flying above it")
	assert_true(LdSandbox.has_fallen(Vector3(0, -LdSandbox.RESCUE_BELOW_M - 1.0, 0)))
	assert_true(LdSandbox.has_fallen(Vector3(LdSandbox.HALF_SIZE_M + LdSandbox.RESCUE_MARGIN_M + 1.0, 0, 0)))
	assert_true(LdSandbox.has_fallen(Vector3(0, 0, -LdSandbox.HALF_SIZE_M - LdSandbox.RESCUE_MARGIN_M - 1.0)))


func test_whatever_hangs_from_it_stands_in_it() -> void:
	var sandbox := LdSandbox.new()
	var plan := Node3D.new()
	var volume := Node3D.new()
	sandbox.add_child(plan)
	plan.add_child(volume)
	assert_eq(LdSandbox.of(volume), sandbox)
	assert_true(LdSandbox.holding(volume))
	assert_true(LdSandbox.holding(sandbox))
	var elsewhere := Node3D.new()
	assert_false(LdSandbox.holding(elsewhere))
	assert_false(LdSandbox.holding(null))
	elsewhere.free()
	sandbox.free()


## Horizon drops a type it has no definition for, and every key its definition does not list. The
## sandbox needs its own (zone 6 carries the scene and the deletion), and the way back must reach the
## player's record or it is lost at the next login.
func test_horizon_knows_what_the_sandbox_sends() -> void:
	var sandbox_def: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/ld_sandbox_def.json"))
	assert_true(sandbox_def is Dictionary, "no definition for ld_sandbox in items_def/")
	if sandbox_def is Dictionary:
		var zone6: Array = (sandbox_def["channels"] as Array).filter(func(c): return int(c["zone"]) == 6)
		assert_eq(zone6.size(), 1, "no zone 6: the sandbox could never be deleted nor built on clients")
		if zone6.size() == 1:
			assert_has(zone6[0]["properties"], "scenename")
	var player_text: String = FileAccess.get_file_as_string("res://items_def/player_def.json")
	assert_true(player_text.contains("\"%s\"" % LdTravel.RETURN_KEY), "the way back is not replicated")


func test_every_refusal_reads_as_a_sentence() -> void:
	for reason: String in LdNotices.KEYS:
		assert_eq(LdNotices.key_of("ld:%s:3" % reason), LdNotices.KEYS[reason])
	assert_eq(LdNotices.key_of("ld:something_new:1"), LdNotices.UNKNOWN_KEY)
	assert_eq(LdNotices.key_of("ld"), LdNotices.UNKNOWN_KEY)
