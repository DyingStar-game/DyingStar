class_name LdRules
extends RefCounted
## Who may do what in the level designers' sandbox (LdSandbox), and what a request may ask for. Pure,
## shared by the server — which decides, on the roles Horizon verified in the player's token — and the
## client, which only uses it to show or hide keys and to predict what the server will accept.
##
## Two kinds of actions:
##   - VISITOR_ACTIONS: anyone may use them, where the level-design tool is on (going to the sandbox and
##     back);
##   - BUILDER_ACTIONS: only a level designer (AdminRoles.grants_level_design), and only while standing in
##     the sandbox — elsewhere a level designer is a player like any other.
## Every one of them also belongs to the `level_design` dev tool (PlayerServer.DEV_TOOL_OF_ACTION), so a
## build where the tool is off (prod) refuses them all.
##
## A client sends intents, never the result: what it asks for is snapped, clamped and bounded here again
## (volume_fields, block_point), and the server applies what comes out.

## The dev tool (Globals.ENABLED_DEV_TOOLS) the whole sandbox belongs to.
const TOOL := &"level_design"
## Actions anyone may use.
const VISITOR_ACTIONS: Array[String] = ["ld_teleport", "ld_goto", "ld_switch"]
## Actions only a level designer standing in the sandbox may use.
const BUILDER_ACTIONS: Array[String] = [
	"ld_plan_create", "ld_plan_edit", "ld_plan_delete", "ld_place", "ld_edit", "ld_delete",
	"ld_edit_many", "ld_delete_many", "ld_array", "ld_undo", "ld_prefab_save", "ld_prefab_place", "ld_prefab_delete",
	"ld_prefab_folder", "ld_prefab_move", "ld_prefab_folder_rename", "ld_prefab_folder_delete",
	"ld_import", "ld_plan_duplicate", "ld_plan_move",
	"ld_time", "ld_delete_prop", "ld_group", "ld_ungroup",
]
## Dev-tool actions a level designer keeps inside the sandbox where their tool is off (a preprod build):
## the free flight, to build a ceiling or cross the block. Elsewhere they stay refused.
## And the game's objects of the spawn catalogue, to try a layout with real crates and trucks.
const SANDBOX_KEPT_ACTIONS: Array[String] = ["god_mode", "god_mode_speed", "god_mode_land", "spawn_prop"]

## How many plans a sandbox holds, how many volumes a plan, how many volumes in all. To tune by measure.
const MAX_PLANS := 64
const MAX_VOLUMES_PER_PLAN := 600
const MAX_VOLUMES := 4000
## Every volume of a plan stands within this distance (m, horizontal) of the plan's origin: a client
## that receives a volume always has its plan (their replication radii are 1 km and 8 km).
const PLAN_RADIUS_M := 1000.0
## How far (m) from the player a builder action may reach.
const REACH_M := 250.0
## The height band (m, block-local) a volume's centre may stand in: a little under the floor (a pit, a
## basement) up to well over a tower.
const MIN_Y_M := -20.0
const MAX_Y_M := 5000.0
## Longest label, in characters.
const LABEL_MAX := 48
## Longest group id, in characters.
const GROUP_MAX := 16
## Most volumes one multi-target request (a selection) may name.
const MAX_TARGETS := 200
## A repetition makes at most MAX_ARRAY_COUNT copies of each target, MAX_ARRAY_TOTAL copies in all.
const MAX_ARRAY_COUNT := 50
const MAX_ARRAY_TOTAL := 200
## Fastest free flight (m/s) in the sandbox: the block in half a minute, not a planet in a second.
const MAX_FLIGHT_SPEED := 200.0


## Every action of the sandbox, visitor and builder.
static func all_actions() -> Array[String]:
	var out: Array[String] = VISITOR_ACTIONS.duplicate()
	out.append_array(BUILDER_ACTIONS)
	return out


## True when [param action] is one of the sandbox's.
static func handles(action: String) -> bool:
	return VISITOR_ACTIONS.has(action) or BUILDER_ACTIONS.has(action)


## True when [param action] may run for a player with [param player_roles], standing in a sandbox or not
## ([param in_sandbox]): it is not a builder action, or the player builds and stands in the sandbox.
static func is_allowed(action: String, player_roles: Variant, in_sandbox: bool) -> bool:
	if not BUILDER_ACTIONS.has(action):
		return true
	return in_sandbox and AdminRoles.grants_level_design(player_roles)


## True when a switched-off dev-tool [param action] is one a level designer keeps, here and now.
static func keeps_in_sandbox(action: String, player_roles: Variant, in_sandbox: bool) -> bool:
	return in_sandbox and SANDBOX_KEPT_ACTIONS.has(action) and AdminRoles.grants_level_design(player_roles)


## Whether a player may change a plan and what it holds: it is not locked, or it is theirs, or they are
## an admin.
static func may_edit_plan(locked: bool, owner_id: String, player_id: String, player_roles: Variant) -> bool:
	return not locked or owner_id == player_id or AdminRoles.grants_admin(player_roles)


## Whether a player may lock or unlock a plan: its owner, or an admin.
static func may_lock_plan(owner_id: String, player_id: String, player_roles: Variant) -> bool:
	return owner_id == player_id or AdminRoles.grants_admin(player_roles)


## A block-local point from a client's {x, y, z}, or null when it is not one, not finite, or off the
## block (past its edge, or outside MIN_Y_M..MAX_Y_M).
static func block_point(raw: Variant) -> Variant:
	var p: Variant = _vec(raw)
	if p == null:
		return null
	var v: Vector3 = p
	if absf(v.x) > LdSandbox.HALF_SIZE_M or absf(v.z) > LdSandbox.HALF_SIZE_M or v.y < MIN_Y_M or v.y > MAX_Y_M:
		return null
	return v


## True when block-local [param point] stands within PLAN_RADIUS_M (horizontal) of [param plan_origin].
static func within_plan(point: Vector3, plan_origin: Vector3) -> bool:
	return Vector2(point.x - plan_origin.x, point.z - plan_origin.z).length() <= PLAN_RADIUS_M


## What a client asked a volume to be, made safe: {shape, cut, size, yaw_deg, rot_deg, tint, label, steps,
## wall, ceiling, angle, span}, each
## present only when [param raw] holds it (an edit sends some), each clamped. Unknown keys are dropped.
static func volume_fields(raw: Dictionary) -> Dictionary:
	var out := {}
	var shape: String = LdShapes.valid_shape(raw.get("shape", LdShapes.BOX))
	if raw.has("shape"):
		out["shape"] = shape
	if raw.has("cut"):
		out["cut"] = flag(raw["cut"])
	if raw.has("size"):
		var s: Variant = _vec(raw["size"])
		if s != null:
			out["size"] = LdShapes.clamp_size(shape, s)
	if raw.has("yaw_deg") and (raw["yaw_deg"] is float or raw["yaw_deg"] is int):
		out["yaw_deg"] = snappedf(fposmod(float(raw["yaw_deg"]), 360.0), 0.5)
	if raw.has("rot_deg"):
		var r: Variant = _vec(raw["rot_deg"])
		if r != null:
			out["rot_deg"] = clean_rotation(r)
	if raw.has("tint"):
		out["tint"] = LdPalette.clamp_index(raw["tint"])
	if raw.has("label"):
		out["label"] = clean_label(raw["label"])
	if raw.has("steps") and (raw["steps"] is float or raw["steps"] is int):
		out["steps"] = clampi(int(raw["steps"]), 0, LdShapes.MAX_STEPS)
	if raw.has("wall") and (raw["wall"] is float or raw["wall"] is int):
		out["wall"] = clampf(float(raw["wall"]), LdShapes.MIN_WALL_M, LdShapes.MAX_WALL_M)
	if raw.has("ceiling"):
		out["ceiling"] = flag(raw["ceiling"])
	if raw.has("angle") and (raw["angle"] is float or raw["angle"] is int):
		out["angle"] = clampf(float(raw["angle"]), LdShapes.MIN_ANGLE_DEG, LdShapes.MAX_ANGLE_DEG)
	if raw.has("span") and (raw["span"] is float or raw["span"] is int):
		out["span"] = clampf(float(raw["span"]), LdShapes.MIN_SPAN_M, LdShapes.MAX_SPAN_M)
	if raw.has("group"):
		out["group"] = clean_group(raw["group"])
	if raw.has("kind"):
		out["kind"] = LdItems.valid_kind(raw["kind"])
	if raw.has("item"):
		out["item"] = LdItems.clamp_item(LdItems.valid_kind(raw.get("kind", "")), raw["item"])
	return out


## A full turn (deg, Godot's Euler order: yaw, then pitch, then roll) made safe: each angle on the half
## degree, within -180..180.
static func clean_rotation(deg: Vector3) -> Vector3:
	var out := Vector3.ZERO
	for i in 3:
		out[i] = snappedf(wrapf(deg[i], -180.0, 180.0), 0.5)
	return out


## The turn [param fields] ask for (rad, Euler), from [param current] (rad): a full rot_deg replaces it, a
## yaw_deg alone turns it about the vertical and keeps its tilt.
static func rotation_of(fields: Dictionary, current: Vector3 = Vector3.ZERO) -> Vector3:
	if fields.has("rot_deg"):
		var r: Vector3 = fields["rot_deg"]
		return Vector3(deg_to_rad(r.x), deg_to_rad(r.y), deg_to_rad(r.z))
	if fields.has("yaw_deg"):
		return Vector3(current.x, deg_to_rad(float(fields["yaw_deg"])), current.z)
	return current


## A yes / no from the wire: only a real boolean counts — a client's "yes" or 1 is [param default].
static func flag(value: Variant, default: bool = false) -> bool:
	return value if value is bool else default


## A group's id from anything sent: lower-case letters and digits, GROUP_MAX at most; "" is no group.
static func clean_group(value: Variant) -> String:
	var out := ""
	for c in (str(value) if value is String else "").to_lower():
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
			out += c
	return out.substr(0, GROUP_MAX)


## A label a client sent: text only, one line, at most LABEL_MAX characters, trimmed.
static func clean_label(value: Variant) -> String:
	var text := str(value) if value is String else ""
	text = text.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()
	return text.substr(0, LABEL_MAX)


## A Vector3 from {x, y, z} or [x, y, z], or null when it is not a finite one.
static func _vec(raw: Variant) -> Variant:
	var v := Vector3.ZERO
	if raw is Vector3:
		v = raw
	elif raw is Dictionary and raw.has("x") and raw.has("y") and raw.has("z"):
		for k in ["x", "y", "z"]:
			if not (raw[k] is float or raw[k] is int):
				return null
		v = Vector3(float(raw["x"]), float(raw["y"]), float(raw["z"]))
	elif raw is Array and (raw as Array).size() == 3:
		for c in raw:
			if not (c is float or c is int):
				return null
		v = Vector3(float(raw[0]), float(raw[1]), float(raw[2]))
	else:
		return null
	if not (is_finite(v.x) and is_finite(v.y) and is_finite(v.z)):
		return null
	return v
