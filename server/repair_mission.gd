class_name RepairMission
extends RefCounted

## SERVER: a repair mission's objective confirmed with the mission service, shared by the breakdowns of ARES
## Machinery (MachineBreakdowns, services ADR 0020) and the infra repairs of ARES Infra (InfraDamages, ADR
## 0022). Both are a `manual` objective whose payload names the object to repair (`machineId`): the game
## server confirms it for the player who holds the mission, and the mission service pays.

## How many times, and how far apart (s), a confirmation that did not answer is looked for in the mission.
const CONFIRM_READS := 4
const CONFIRM_READ_S := 2.0
## What a call that got no answer says (HttpClient): the service may have done the work all the same.
const NO_ANSWER := "UNREACHABLE"


## The objective of [param objectives] (a mission's, the internal detail's) that has the object
## [param object_uuid] repaired and is not done: its id, "" when there is none. Pure.
static func objective_of(objectives: Variant, object_uuid: String) -> String:
	if not (objectives is Array) or object_uuid == "":
		return ""
	for objective: Variant in objectives:
		if not (objective is Dictionary) or str(objective.get("status", "")) == "completed":
			continue
		var payload: Variant = objective.get("payload")
		if payload is Dictionary and str(payload.get("machineId", "")) == object_uuid:
			return str(objective.get("id", ""))
	return ""


## Who holds the mission of [param assignments] when it is not [param repairer]: the player of its first
## active assignment, "" when the repairer holds it or nobody does. Pure.
static func other_holder(assignments: Variant, repairer: String) -> String:
	if not (assignments is Array) or MissionTurnIn.holds_assignment(assignments, repairer):
		return ""
	for a: Variant in assignments:
		if ServiceTypes.is_active_assignment(a) and str(a.get("playerId", "")) != "":
			return str(a.get("playerId", ""))
	return ""


## The mission [param mission_id]'s internal detail: {ok, data | error}.
static func detail(mission_id: String) -> Dictionary:
	return await MissionHeartbeat.mission_internal(HTTPClient.METHOD_GET, "/missions/%s" % mission_id.uri_encode(), null)


## The player [param player_id] repaired [param object_uuid]: the objective of [param mission_id] is confirmed
## (the mission service pays). Returns "" when done, else why not: NO_MISSION, NOT_YOURS (the repair is for who
## holds the mission), or a service's error code.
static func confirm(mission_id: String, object_uuid: String, player_id: String) -> String:
	if mission_id == "" or player_id == "":
		return "NO_MISSION"
	var read: Dictionary = await detail(mission_id)
	if not bool(read.get("ok", false)) or not (read.get("data") is Dictionary):
		return str(read.get("error", "NOT_FOUND"))
	var data: Dictionary = read["data"]
	if not MissionTurnIn.holds_assignment(data.get("assignments", []), player_id):
		return "NOT_YOURS"
	var objective := objective_of(data.get("objectives", []), object_uuid)
	if objective == "":
		return "NO_MISSION"
	var done: Dictionary = await MissionHeartbeat.mission_internal(HTTPClient.METHOD_POST,
			"/missions/%s/objectives/%s/confirm" % [mission_id.uri_encode(), objective.uri_encode()], {})
	if not bool(done.get("ok", false)) and not await _confirmed_anyway(mission_id, object_uuid, done):
		return str(done.get("error", "ERROR"))
	return ""


## Whether the objective of [param object_uuid] in [param mission_id] is done although its confirmation
## [param failed] to answer: the mission service pays through other services and can take longer than
## this server waits. The player was then paid, told "unreachable", and left with a machine still
## broken (playtest 2026-11-12). A refusal ([param failed] with another error) is a refusal.
static func _confirmed_anyway(mission_id: String, object_uuid: String, failed: Dictionary) -> bool:
	if str(failed.get("error", "")) != NO_ANSWER:
		return false
	var tree := Engine.get_main_loop() as SceneTree
	for _i: int in range(CONFIRM_READS):
		if tree != null:
			await tree.create_timer(CONFIRM_READ_S).timeout
		var read: Dictionary = await detail(mission_id)
		if not bool(read.get("ok", false)) or not (read.get("data") is Dictionary):
			continue
		if objective_of((read["data"] as Dictionary).get("objectives", []), object_uuid) == "":
			return true
	return false
