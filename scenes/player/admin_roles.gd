class_name AdminRoles
extends RefCounted

## Which Keycloak realm roles open the admin actions (PlayerServer.ADMIN_ACTIONS). Its own class so the
## server (the player's roles, verified by Horizon in its token) and the client (its own token, only to
## show the admin entries) share it without PlayerServer / PlayerClient naming Player.

## The realm roles that grant the admin actions: moderator < admin < supervisor are the moderation levels
## of the realm, and a moderator does not stock depots.
const ROLES: Array[String] = ["admin", "supervisor"]
## Dev tools (Globals.ENABLED_DEV_TOOLS) an admin keeps where they are switched off — every build turns
## them all off (build-client / build-server workflows). The spawn wheel (Alt+T): its spawns and its Admin
## entries. A tool listed here is still checked where it RUNS: the server reads the roles Horizon
## verified (PlayerServer.is_action_allowed), the client its own token only to show the key.
const DEV_TOOLS: Array[StringName] = [&"spawn_wheel"]
## The realm roles that let a player build in the level designers' sandbox (LdSandbox, LdRules). An admin
## (ROLES) may build there too.
const LEVEL_DESIGN_ROLES: Array[String] = ["leveldesigner"]
## The realm roles of the content creators (videos, screenshots): they fly and spawn props and vehicles where
## those tools are switched off, without the admin part (no Admin entries, no CREATOR_WITHHELD_ACTIONS).
## Dev and preprod only: the creator_tools switch (Globals.ENABLED_DEV_TOOLS) is turned off by a release.
const CREATOR_ROLES: Array[String] = ["creator"]
## The dev tools a creator keeps where they are switched off: the free flight ($) and the spawn wheel (Alt+T).
const CREATOR_TOOLS: Array[StringName] = [&"god_mode", &"spawn_wheel"]
## Actions of CREATOR_TOOLS a creator still may not run: the spawn wheel's ore stock fills a depot with crates
## to sell, wealth made from nothing in a shared economy.
const CREATOR_WITHHELD_ACTIONS: Array[String] = ["stock_ore"]
## The Globals.ENABLED_DEV_TOOLS switch of the creators' tools: off in a release, on in dev and preprod.
const CREATOR_SWITCH: StringName = &"creator_tools"

## True when [param player_roles] (an Array or PackedStringArray of role names) holds one of ROLES.
static func grants_admin(player_roles: Variant) -> bool:
	return _holds(player_roles, ROLES)

## True when [param player_roles] (an Array or PackedStringArray of role names) let the player build in
## the sandbox: one of LEVEL_DESIGN_ROLES, or an admin role.
static func grants_level_design(player_roles: Variant) -> bool:
	return grants_admin(player_roles) or _holds(player_roles, LEVEL_DESIGN_ROLES)

## True when [param player_roles] hold one of CREATOR_ROLES. Says nothing of the switch (creator_opens).
static func grants_creator(player_roles: Variant) -> bool:
	return _holds(player_roles, CREATOR_ROLES)

## True when [param tool] opens for this player even while Globals.ENABLED_DEV_TOOLS switches it off: one of
## DEV_TOOLS for an admin, or one of CREATOR_TOOLS for a creator while [param creator_switch_on] (the
## creator_tools switch; the game passes Globals.is_dev_tool_enabled(CREATOR_SWITCH), the default).
static func opens_dev_tool(tool: StringName, player_roles: Variant, creator_switch_on: Variant = null) -> bool:
	if DEV_TOOLS.has(tool) and grants_admin(player_roles):
		return true
	return CREATOR_TOOLS.has(tool) and creator_opens(player_roles, creator_switch_on)

## True when [param player_roles] are a creator's and the creators' tools are switched on
## ([param creator_switch_on]; null asks Globals).
static func creator_opens(player_roles: Variant, creator_switch_on: Variant = null) -> bool:
	if not grants_creator(player_roles):
		return false
	return bool(creator_switch_on) if creator_switch_on != null else Globals.is_dev_tool_enabled(CREATOR_SWITCH)

## True when [param action] is withheld from this player although its tool opened for them: a creator who
## is no admin may not run CREATOR_WITHHELD_ACTIONS (the ore stock).
static func withholds(action: String, player_roles: Variant) -> bool:
	return CREATOR_WITHHELD_ACTIONS.has(action) and not grants_admin(player_roles)

static func _holds(player_roles: Variant, wanted: Array[String]) -> bool:
	if not (player_roles is Array or player_roles is PackedStringArray):
		return false
	for role in player_roles:
		if wanted.has(str(role)):
			return true
	return false
