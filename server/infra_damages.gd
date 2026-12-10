class_name InfraDamages
extends RefCounted

## SERVER: the objects players damaged, for ARES Infra's repair missions (services ADR 0022). A body whose
## worst zone falls under CharpyHealth.OPEN_BELOW is reported to the universe simulator, with the player who
## caused the blow (CharpyBlame); the simulator offers its repair from the nearest village and charges the
## culprit what the repair cost. When the wrench brings it back to CharpyHealth.REPAIRED_AT, the mission's
## objective is confirmed for the player who holds it (the mission service pays), and the simulator is told
## who repaired it -- and who held the mission, if somebody else: that one is paid a compensation.
##
## Captured at the blow, since a prop falls asleep 10 s after the last player leaves and is then not in the
## tree: what is noted is sent at the next sync (a few seconds later), then the simulator keeps it. The live
## bodies are listed again at each sync (MissionHeartbeat, every minute): health, place, whether a vehicle
## is driven. An absence is no news: a report closes only on a repair, a deletion, or a long silence.

## How soon (s) after a blow that took a body under the threshold the simulator is told.
const SYNC_SOON_S := 5.0
## How many syncs a confirmation that failed for want of an answer is tried again before the repair is said
## anyway (the simulator then cancels the mission: better than a report open on a repaired object).
const CONFIRM_TRIES := 5
## A uuid's length: the simulator takes nothing else as an object's id.
const UUID_LENGTH := 36

## Object uuid -> facts (facts_of) noted when a blow took it under the threshold; sent at the next sync.
static var _noted: Dictionary = {}
## Object uuid -> the player whose blow took it under the threshold; sent once, with the report's making.
static var _culprits: Dictionary = {}
## Object uuid -> {scene, playerId, holderId, mission, tries}: repaired, to tell (after confirming `mission`).
static var _repaired: Dictionary = {}
## Object uuid -> scene: deleted from the world, to tell.
static var _gone: Dictionary = {}
## Object uuid -> {damage, mission, scene}: the reports open, as the simulator last answered.
static var _open: Dictionary = {}


## Whether a report is open, or about to be, on [param uuid].
static func is_known(uuid: String) -> bool:
	return _noted.has(uuid) or _open.has(uuid)


## The repair mission open on [param uuid], "" when none (not published yet, or no report).
static func mission_of(uuid: String) -> String:
	return str((_open.get(uuid, {}) as Dictionary).get("mission", ""))


## SERVER (CharpyWatch.impact_measured): a blow measured. Who caused it tags the body it hit (what that body
## hits next is theirs too), and a body it took under the threshold is noted.
static func on_impact(impact: Dictionary) -> void:
	var body := impact.get("body") as Node3D
	if body == null or not is_instance_valid(body):
		return
	var culprit := CharpyBlame.of_impact(impact)
	CharpyBlame.note(body, culprit)
	after_blow(body, culprit)


## SERVER: [param body] took a blow caused by [param culprit] ("" when nobody: an admin's hammer). Noted
## when it is now under the threshold and was not reported yet.
static func after_blow(body: Node3D, culprit: String) -> void:
	var target := CharpyBody.target_of(body)
	var uuid := CharpyBody.uuid_of(target)
	if target == null or is_known(uuid) or CharpyHealth.of(target) >= CharpyHealth.OPEN_BELOW:
		return
	var facts := facts_of(target)
	if facts.is_empty():
		return
	_noted[uuid] = facts
	_repaired.erase(uuid)
	if culprit != "":
		_culprits[uuid] = culprit
	print("[InfraDamages] %s (%s) damaged to %d %%%s" % [target.name, facts.kind, roundi(float(facts.health) * 100.0),
			", by %s" % culprit if culprit != "" else ""])
	MissionHeartbeat.request_damage_sync()


## SERVER: a stroke of the wrench by [param player_id] mended [param target]. Back to the wrench's ceiling, a
## reported body is repaired: the mission's holder, if it is the repairer, has the objective confirmed at
## the next sync; another holder is named to the simulator (their compensation).
static func note_mended(target: Node3D, player_id: String) -> void:
	var uuid := CharpyBody.uuid_of(target)
	if not is_known(uuid) or _repaired.has(uuid) or CharpyHealth.of(target) < CharpyHealth.REPAIRED_AT:
		return
	var target_name := str(target.name)  # read now: the body may be freed while the mission is read
	var entry := {"scene": scene_of(uuid), "playerId": player_id, "holderId": "", "mission": "", "tries": 0}
	_repaired[uuid] = entry
	_noted.erase(uuid)
	_culprits.erase(uuid)
	var mission := mission_of(uuid)
	if mission != "":
		var read: Dictionary = await RepairMission.detail(mission)
		var data: Variant = read.get("data")
		if bool(read.get("ok", false)) and data is Dictionary:
			var assignments: Variant = (data as Dictionary).get("assignments", [])
			entry.holderId = RepairMission.other_holder(assignments, player_id)
			if MissionTurnIn.holds_assignment(assignments, player_id):
				entry.mission = mission
		else:
			entry.mission = mission  # unread: the confirmation will tell (it reads the mission itself)
	print("[InfraDamages] %s repaired by %s%s" % [target_name, player_id,
			" (mission held by %s)" % entry.holderId if entry.holderId != "" else ""])
	MissionHeartbeat.request_damage_sync()


## SERVER (GameServer._on_prop_delete): [param uuid] left the world for good: its repair is called off.
static func note_gone(uuid: String) -> void:
	if not is_known(uuid):
		return
	_gone[uuid] = scene_of(uuid)
	_noted.erase(uuid)
	_culprits.erase(uuid)
	_repaired.erase(uuid)


## The planet a reported body stands on, as last known ("" when unknown).
static func scene_of(uuid: String) -> String:
	var scene := str((_open.get(uuid, {}) as Dictionary).get("scene", ""))
	return scene if scene != "" else str((_noted.get(uuid, {}) as Dictionary).get("scene", ""))


## What the simulator is told of [param target]: {id, kind, position (from its planet's centre), health, vehicle,
## inUse, scene}; {} when it stands on no planet or has no uuid.
static func facts_of(target: Node3D) -> Dictionary:
	var uuid := CharpyBody.uuid_of(target)
	var planet := Planet.of(target)
	if uuid.length() != UUID_LENGTH or planet == null or planet.planet_data == null:
		return {}
	var at: Vector3 = planet.to_local(target.global_position)
	return {"id": uuid, "kind": kind_of(target), "position": {"x": at.x, "y": at.y, "z": at.z},
			"health": snappedf(CharpyHealth.of(target), 0.001), "vehicle": target is Vehicle,
			"inUse": CharpyBlame.driver_of(target) != "", "scene": str(planet.planet_data.planet_name)}


## The slug the simulator names [param target] by: a vehicle's type (truck, spaceship), a prop's
## CharpyBody.repair_kind, else "object".
static func kind_of(target: Node) -> String:
	if target is Vehicle:
		var type := str((target as Vehicle).id_type).to_lower()
		return "spaceship" if type == "ship" else type
	var charpy := CharpyBody.of(target)
	return str(charpy.repair_kind) if charpy != null and charpy.repair_kind != &"" else "object"


## Whether [param target] is listed now: not carried nor riding a vehicle (its place is its carrier's), nor
## frozen here while another server simulates it (its health here is stale).
static func is_listable(target: Node3D) -> bool:
	return not target.has_meta(CharpyBody.ZONE_FROZEN_META) and not PropNet.rides_parent(target)


## Tell the simulator, planet by planet, what is damaged, repaired and gone, and take its answer: the reports
## open. [param call] is its internal API: func(method, path, body) -> {ok, data | error}; [param confirm] the
## mission confirmation: func(mission_id, object_uuid, player_id) -> "" or an error (RepairMission.confirm).
## A planet that does not answer keeps what it had and is told again next time. Returns how many are open.
static func sync(call: Callable, confirm: Callable, tree: SceneTree) -> int:
	var live: Dictionary = {}
	for target in CharpyBody.all_in(tree):
		var uuid := CharpyBody.uuid_of(target)
		if uuid != "":
			live[uuid] = target
	# Repaired by nobody (an admin, a respawn): a reported body back at the ceiling.
	for uuid: String in live:
		if is_known(uuid) and not _repaired.has(uuid) and CharpyHealth.of(live[uuid]) >= CharpyHealth.REPAIRED_AT:
			_repaired[uuid] = {"scene": scene_of(uuid), "playerId": "", "holderId": "", "mission": "", "tries": 0}
			_noted.erase(uuid)
			_culprits.erase(uuid)
	for uuid: String in _repaired.keys():  # a copy: a repair may come in while a confirmation waits
		var entry: Dictionary = _repaired.get(uuid, {})
		if str(entry.get("mission", "")) == "":
			continue
		var refused: String = await confirm.call(str(entry.mission), uuid, str(entry.playerId))
		entry.tries = int(entry.tries) + 1
		if refused == "" or not worth_retrying(refused) or int(entry.tries) >= CONFIRM_TRIES:
			if refused != "":
				push_warning("[InfraDamages] the repair of %s was not confirmed: %s" % [uuid, refused])
			entry.mission = ""
	# The confirmations awaited the services: a body freed meanwhile (streamed out, deleted) is no longer
	# live -- read, it would be a dangling pointer (release templates do not check it). Its noted facts stand.
	for uuid: String in live.keys():
		if not is_instance_valid(live[uuid]):
			live.erase(uuid)
	var facts: Array = []
	for uuid: String in live:
		var target: Node3D = live[uuid]
		var health := CharpyHealth.of(target)
		var reported := health < CharpyHealth.OPEN_BELOW or (_open.has(uuid) and health < CharpyHealth.REPAIRED_AT)
		if reported and not _repaired.has(uuid) and is_listable(target):
			var f := facts_of(target)
			if not f.is_empty():
				facts.append(f)
	for uuid: String in _noted:
		if not live.has(uuid):
			facts.append(_noted[uuid])  # asleep since the blow: what was noted
	var scenes: Array = []
	for planet: Node in tree.get_nodes_in_group(Planet.GROUP):
		if planet is Planet and (planet as Planet).planet_data != null:
			scenes.append(str((planet as Planet).planet_data.planet_name))
	var bodies := listing(facts, _culprits, _repaired, _gone, scenes)
	for scene: String in bodies:
		var body: Dictionary = bodies[scene]
		var answer: Dictionary = await call.call(HTTPClient.METHOD_PUT, "/damages", body)
		if not bool(answer.get("ok", false)):
			continue
		for d: Dictionary in body.damages:
			_noted.erase(str(d.id))
			_culprits.erase(str(d.id))
		for r: Dictionary in body.repaired:
			_repaired.erase(str(r.id))
		for uuid: String in body.gone:
			_gone.erase(uuid)
		_open = merged(_open, scene, open_of(answer.get("data"), scene))
	return _open.size()


## The calls to make, by planet: {scene: {scene, damages, repaired, gone}}. [param facts] are facts_of's (the
## culprit added from [param culprits]); a repair of [param repaired] waiting for its confirmation (a mission
## still set) is not said yet. Every scene of [param scenes] is asked, with nothing to say: its answer
## refreshes the reports open. Pure.
static func listing(facts: Array, culprits: Dictionary, repaired: Dictionary, gone: Dictionary,
		scenes: Array) -> Dictionary:
	var out: Dictionary = {}
	var call_for := func(scene: String) -> Dictionary:
		return out.get_or_add(scene, {"scene": scene, "damages": [], "repaired": [], "gone": []})
	for scene: String in scenes:
		call_for.call(scene)
	for f: Dictionary in facts:
		if str(f.get("scene", "")) == "":
			continue
		var d := f.duplicate()
		d.erase("scene")
		if culprits.has(str(f.id)):
			d["culprit"] = str(culprits[str(f.id)])
		(call_for.call(str(f.scene)).damages as Array).append(d)
	for uuid: String in repaired:
		var entry: Dictionary = repaired[uuid]
		if str(entry.get("mission", "")) != "" or str(entry.get("scene", "")) == "":
			continue
		var r := {"id": uuid}
		if str(entry.get("playerId", "")) != "":
			r["playerId"] = str(entry.playerId)
		if str(entry.get("holderId", "")) != "":
			r["holderId"] = str(entry.holderId)
		(call_for.call(str(entry.scene)).repaired as Array).append(r)
	for uuid: String in gone:
		if str(gone[uuid]) != "":
			(call_for.call(str(gone[uuid])).gone as Array).append(uuid)
	return out


## The simulator's answer ([param data]: {open: [{objectId, damageId, missionId}]}) for [param scene] as
## {object uuid: {damage, mission, scene}}. Pure.
static func open_of(data: Variant, scene: String) -> Dictionary:
	var out: Dictionary = {}
	var rows: Variant = data.get("open") if data is Dictionary else null
	if not (rows is Array):
		return out
	for row: Variant in rows:
		if not (row is Dictionary) or str(row.get("objectId", "")) == "" or str(row.get("damageId", "")) == "":
			continue
		var mission: Variant = row.get("missionId")
		out[str(row.objectId)] = {"damage": str(row.damageId), "mission": str(mission) if mission != null else "",
				"scene": scene}
	return out


## [param known] after [param scene] answered: its reports take the answer ([param answered], open_of), those of
## the other planets keep theirs. Pure.
static func merged(known: Dictionary, scene: String, answered: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for uuid: String in known:
		if str((known[uuid] as Dictionary).get("scene", "")) != scene:
			out[uuid] = known[uuid]
	out.merge(answered, true)
	return out


## Whether a confirmation refused with [param error] may pass later: no answer, no token yet, a service down.
## A refusal of the mission service itself (NOT_YOURS, NO_MISSION...) will not. Pure.
static func worth_retrying(error: String) -> bool:
	return error in [RepairMission.NO_ANSWER, "NO_SERVICE_TOKEN", "NOT_CONFIGURED"] or error.begins_with("HTTP_5")
