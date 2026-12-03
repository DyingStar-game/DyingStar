extends GutTest
## A dev tool is refused where it RUNS: the game server turns down the action of a switched-off tool,
## whatever the client sends. The client only hides the key, so an old build, or a modified one, could
## otherwise still delete props from the database or spawn trucks on a production server.

const GATED_ACTIONS: Array[String] = [
	"delete_prop", "spawn_prop", "stock_ore", "god_mode", "god_mode_speed", "god_mode_land", "ld_teleport",
	"ld_plan_create", "ld_plan_edit", "ld_plan_delete", "ld_place", "ld_edit", "ld_delete",
	"ld_edit_many", "ld_delete_many", "ld_array", "ld_undo", "ld_prefab_save", "ld_prefab_place", "ld_prefab_delete",
	"ld_prefab_folder", "ld_prefab_move", "ld_prefab_folder_rename", "ld_prefab_folder_delete",
	"ld_import", "ld_plan_duplicate", "ld_plan_move",
	"ld_goto", "ld_switch", "ld_time", "ld_delete_prop", "ld_group", "ld_ungroup",
]
const SERVER_BUILDS: Array[String] = [
	"res://.github/workflows/build-server-preprod.yaml",
	"res://.github/workflows/build-server-prod.yaml",
]
## Tools a PREPROD server build keeps on, on purpose: the level designers meet on preprod (LdSandbox). The
## production build still switches them off like every other tool.
const PREPROD_KEPT_TOOLS: Array[StringName] = [&"level_design"]

var _build_loop := RegEx.create_from_string("for tool in ([a-z_ ]+); do")


func test_a_switched_off_tool_is_refused() -> void:
	for action: String in GATED_ACTIONS:
		assert_false(PlayerServer.is_action_allowed(action, _off), "%s ran with its dev tool off" % action)


func test_a_switched_on_tool_runs() -> void:
	for action: String in GATED_ACTIONS:
		assert_true(PlayerServer.is_action_allowed(action, _on), "%s refused with its dev tool on" % action)


func test_an_ordinary_action_never_asks_a_dev_tool() -> void:
	for action: String in ["jump", "sprint", "enter_vehicle", "kiosk_spawn", "screen_state", ""]:
		assert_true(PlayerServer.is_action_allowed(action, _off), "'%s' was gated as a dev tool" % action)


## Every build switches the dev tools off; an admin keeps the spawn wheel (AdminRoles.DEV_TOOLS), on the
## roles Horizon verified. Nobody else does, and an admin keeps no other tool.
func test_an_admin_keeps_the_spawn_wheel_when_it_is_off() -> void:
	for roles in [["admin"], PackedStringArray(["player", "supervisor"])]:
		assert_true(PlayerServer.is_action_allowed("spawn_prop", _off, roles), "%s refused the wheel" % [roles])
	for roles in [["player", "moderator"], [], null]:
		assert_false(PlayerServer.is_action_allowed("spawn_prop", _off, roles), "%s opened the wheel" % [roles])
	for action: String in ["delete_prop", "god_mode", "god_mode_speed", "god_mode_land", "ld_teleport"]:
		assert_false(PlayerServer.is_action_allowed(action, _off, ["admin"]), "an admin ran %s while off" % action)


## The dispatcher passes Globals.is_dev_tool_enabled itself: if that reference were wrong, EVERY player
## action (jump, sprint...) would fail at the gate, not just the dev tools.
func test_the_game_switch_answers_through_the_gate() -> void:
	assert_true(PlayerServer.is_action_allowed("jump", Globals.is_dev_tool_enabled))
	for action: String in GATED_ACTIONS:
		var tool: StringName = PlayerServer.DEV_TOOL_OF_ACTION[action]
		assert_eq(PlayerServer.is_action_allowed(action, Globals.is_dev_tool_enabled),
				Globals.is_dev_tool_enabled(tool), "%s does not follow the %s switch" % [action, tool])


func test_every_gated_action_is_listed() -> void:
	assert_eq(PlayerServer.DEV_TOOL_OF_ACTION.keys().size(), GATED_ACTIONS.size())
	for action: String in GATED_ACTIONS:
		assert_true(PlayerServer.DEV_TOOL_OF_ACTION.has(action), "%s is not gated" % action)


## A tool name missing from Globals.ENABLED_DEV_TOOLS counts as OFF for ever: a typo in the table would
## refuse the action everywhere, the editor included, without a word.
func test_every_gated_tool_is_a_real_switch() -> void:
	for tool: StringName in PlayerServer.DEV_TOOL_OF_ACTION.values():
		assert_true(Globals.ENABLED_DEV_TOOLS.has(String(tool)), "%s is not in ENABLED_DEV_TOOLS" % tool)


## The gate only protects production if the server builds switch the tool off (the repository ships it
## on, for developers). A tool added to the table must be added to their `sed` loop too.
func test_the_server_builds_switch_every_gated_tool_off() -> void:
	for path: String in SERVER_BUILDS:
		var found: RegExMatch = _build_loop.search(FileAccess.get_file_as_string(path))
		assert_not_null(found, "%s has no dev-tool loop" % path)
		if found == null:
			continue
		var switched_off: PackedStringArray = found.get_string(1).split(" ", false)
		var preprod: bool = path.get_file().contains("preprod")
		for tool: StringName in PlayerServer.DEV_TOOL_OF_ACTION.values():
			if preprod and PREPROD_KEPT_TOOLS.has(tool):
				assert_false(String(tool) in switched_off, "%s switches %s off" % [path.get_file(), tool])
				continue
			assert_true(String(tool) in switched_off, "%s leaves %s on" % [path.get_file(), tool])


## A creator (AdminRoles.CREATOR_ROLES) keeps the flight and the spawn wheel where they are off, while the
## creator_tools switch is on (dev, preprod): no ore stock, no admin action, no other tool.
func test_a_creator_flies_and_spawns_but_does_no_admin_work() -> void:
	var creator := PackedStringArray(["player", "creator"])
	for action: String in ["god_mode", "god_mode_speed", "god_mode_land", "spawn_prop"]:
		assert_true(PlayerServer.is_action_allowed(action, _only_creator_switch, creator), "a creator refused %s" % action)
	for action: String in ["stock_ore", "delete_prop", "ld_teleport", "ld_place"]:
		assert_false(PlayerServer.is_action_allowed(action, _only_creator_switch, creator), "a creator ran %s" % action)
	for action: String in PlayerServer.ADMIN_ACTIONS:
		assert_false(PlayerServer.is_admin_action_allowed(action, creator), "a creator ran the admin %s" % action)


## In a release the creator_tools switch is off: a creator is an ordinary player there.
func test_a_creator_is_an_ordinary_player_once_the_switch_is_off() -> void:
	for action: String in ["god_mode", "spawn_prop"]:
		assert_false(PlayerServer.is_action_allowed(action, _off, ["creator"]), "a creator ran %s in a release" % action)


## The ore stock stays an admin's on a role-opened wheel, and anyone's where the wheel is on (dev).
func test_the_ore_stock_is_withheld_from_a_creator_only() -> void:
	assert_true(PlayerServer.is_action_allowed("stock_ore", _only_creator_switch, ["admin"]))
	assert_true(PlayerServer.is_action_allowed("stock_ore", _on, ["creator"]), "the wheel switched on: everyone's")
	assert_true(AdminRoles.withholds("stock_ore", ["creator"]))
	assert_false(AdminRoles.withholds("stock_ore", ["creator", "admin"]))
	assert_false(AdminRoles.withholds("spawn_prop", ["creator"]))


## A creator's wheel shows no ore stock, and no Admin category.
func test_a_creator_wheel_leaves_the_ore_stock_out() -> void:
	var keys: Array = []
	for option: Dictionary in SpawnCatalog.build_wheel(false, AdminRoles.CREATOR_WITHHELD_ACTIONS):
		keys.append(option.get("data", ""))
		for child: Dictionary in option.get("submenu", []):
			keys.append(child.get("data", ""))
	assert_false(keys.has("stock_ore"))
	assert_true(keys.has("truck"))
	for key: String in SpawnCatalog.ADMIN_ENTRIES:
		assert_false(keys.has(key), "%s on a creator's wheel" % key)


## creator_tools is a real switch, kept by the preprod builds and turned off by the release ones.
func test_the_creator_switch_is_preprod_only() -> void:
	assert_true(Globals.ENABLED_DEV_TOOLS.has(String(AdminRoles.CREATOR_SWITCH)))
	for path: String in SERVER_BUILDS:
		var found: RegExMatch = _build_loop.search(FileAccess.get_file_as_string(path))
		assert_not_null(found, "%s has no dev-tool loop" % path)
		if found != null:
			var off: bool = String(AdminRoles.CREATOR_SWITCH) in found.get_string(1).split(" ", false)
			assert_eq(off, not path.get_file().contains("preprod"), "%s and creator_tools" % path.get_file())
	var client: String = FileAccess.get_file_as_string("res://.github/workflows/build-client.yaml")
	assert_true(client.contains("TOOLS=\"$TOOLS level_design creator_tools\""), "a release client turns it off")


func _only_creator_switch(tool: StringName) -> bool:
	return tool == AdminRoles.CREATOR_SWITCH


func _off(_tool: StringName) -> bool:
	return false


func _on(_tool: StringName) -> bool:
	return true
