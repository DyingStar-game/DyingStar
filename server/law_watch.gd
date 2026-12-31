class_name LawWatch
extends RefCounted

## SERVER: what the laws of the villages bear on, watched where players are (service law). The service says which
## laws are in force in the villages this server holds ([method refresh], every minute); once a second
## ([method watch]) each player there is measured against them: the vehicle they drive, the one they left, or their
## being there at all. An offence that begins is reported, and said over when it ends: a law may leave time to put it
## right. The service decides everything else: who is spared, the warning, the fine.
##
## Where no law bears on an act, nothing is measured nor sent. What a player leaves behind when they log off stays an
## offence (a truck across the depot), but a vehicle nobody got out of is not one: its driver lost the connection.

## The acts watched here. `damage` is not: the simulator reports it, once the repair is paid (InfraDamages).
const DRIVING := "driving"
const PARKING := "parking"
const PRESENCE := "presence"
## What is told when it happens ([method report]), not watched: goods stolen, stolen goods sold, someone else's home
## opened, goods brought back.
const THEFT := "theft"
const HANDLING := "handling"
const INTRUSION := "intrusion"
const RETURN := "return"
const REPORTED: Array[String] = [THEFT, HANDLING, INTRUSION, RETURN]
## Whom a law bears on: the players when it does not say.
const PLAYER := "player"
const NPC := "npc"
## Who notes the offences this file sees: the village's cameras and sensors.
const DETECTION := "auto"
## How long (s) something must last to be an offence: a jolt that throws a truck over the limit is none.
const CONFIRM_S := 2.0
## How long (s) it must have stopped to be over: a truck that hovers about the limit is one offence, not ten.
const LINGER_S := {DRIVING: 60.0, PARKING: 2.0, PRESENCE: 10.0}
## An offence that leaves no time to put it right counts at most once in this time (s), whatever begins again.
const REPEAT_S := 600.0
## Under this speed (km/h) a vehicle nobody drives is parked; over it, it is still rolling.
const STOPPED_KMH := 2.0
## A vehicle not seen for this long (s) is forgotten: its offence, if any, was told.
const FORGET_S := 7200.0

## Village uuid -> its laws in force that this file can see, as the service gives them.
static var _laws: Dictionary = {}
## Village uuid -> the circles its laws name (points of interest): {code, x, y, z, radiusM}, metres from the centre of
## the planet in its own frame.
static var _circles: Dictionary = {}
## Vehicle uuid -> {player, driven, seen, spot}: who drove it last, whether they still do, where it stopped once they
## had got out (in the frame of its planet).
static var _drivers: Dictionary = {}
## "lineId|object|player" -> an offence under way (_open).
static var _episodes: Dictionary = {}
## What happened and is still to be told ([method report], [method put_right]), oldest first: [path, body].
static var _reports: Array[Array] = []
static var _flushing := false


# ── What the service says ───────────────────────────────────────────────────

## Reads the laws of the villages of [param tree] through [param call], the law service's internal API (func(method,
## path, body) -> {ok, data}). A service that does not answer leaves the laws as they were.
static func refresh(call: Callable, tree: SceneTree) -> void:
	var ids: Array[String] = VillageCrowds.uuids_of(tree.get_nodes_in_group(&"poi_villages"))
	if ids.is_empty():
		_laws = {}
		_circles = {}
		return
	var answer: Dictionary = await call.call(HTTPClient.METHOD_GET, "/laws?placeIds=" + ",".join(ids).uri_encode(), {})
	var data: Variant = answer.get("data")
	if bool(answer.get("ok", false)) and data is Dictionary and (data as Dictionary).get("places") is Dictionary:
		_laws = watchable((data as Dictionary).places)
		var circles: Variant = (data as Dictionary).get("zones")
		_circles = circles if circles is Dictionary else {}
		var under_way: Variant = (data as Dictionary).get("underWay")
		if under_way is Array:
			adopt(under_way, Globals.reference_time())


## The offences the service still leaves time to put right ([param under_way]), taken up as if seen here: a server that
## has just started, or been handed a village, would otherwise never say they are over, and they would be fined.
static func adopt(under_way: Array, now: float) -> void:
	for offence: Variant in under_way:
		if not offence is Dictionary or str(offence.get("act", "")) not in LINGER_S:
			continue
		var player := str(offence.get("playerId", ""))
		var object := str(offence.get("objectId", ""))
		var line := str(offence.get("lineId", ""))
		var id := "%s|%s|%s" % [line, object, player]
		if _episodes.has(id):
			continue
		var fact := {"act": offence.act, "player": player, "object": object, "village": str(offence.get("placeId", "")),
				"measures": {}}
		_episodes[id] = _open(fact, {"lineId": line, "graceMinutes": 1}, now).merged({"confirmed": true, "told": true}, true)
		if offence.act == PARKING and not _drivers.has(object):
			_drivers[object] = {"player": player, "driven": false, "seen": now}


## The laws of [param places] this file can see for itself, the villages without one left out. Pure.
static func watchable(places: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for village: Variant in places:
		var seen: Array = (places[village] as Array).filter(func(law: Variant) -> bool:
			return law is Dictionary and (str(law.get("act", "")) in LINGER_S or str(law.get("act", "")) in REPORTED) \
					and DETECTION in (law.get("detections", []) as Array))
		if not seen.is_empty():
			out[str(village)] = seen
	return out


## Whether [param law] bears on a simulated citizen ([param npc]), or on a player.
static func bears_on(law: Dictionary, npc: bool) -> bool:
	return (NPC if npc else PLAYER) in (law.get("subjects", [PLAYER]) as Array)


## Whether a law of [param village] on [param act] bears on it, on a simulated citizen or a player.
static func _has_law(village: String, act: String, npc: bool = false) -> bool:
	return _laws.get(village, []).any(func(law: Dictionary) -> bool:
		return str(law.get("act", "")) == act and bears_on(law, npc))


## Whether [param measures] meet every one of a law's [param conditions]. The same reading as the service's
## (services/law/src/rules.ts): a number not measured meets nothing, a text not measured is "". A measure
## may be several texts at once (the zones one is in): one of them is enough. Pure.
static func meets(conditions: Array, measures: Dictionary) -> bool:
	return conditions.all(func(condition: Dictionary) -> bool: return _meets_one(condition, measures))


## A group ("any" of them, "all", or "none") or a comparison.
static func _meets_one(condition: Dictionary, measures: Dictionary) -> bool:
	var op := str(condition.get("op", ""))
	if condition.get("of") is Array:
		var of: Array = condition.of
		if op == "all":
			return meets(of, measures)
		return of.any(func(inner: Dictionary) -> bool: return _meets_one(inner, measures)) == (op == "any")
	var value: Variant = measures.get(str(condition.get("attribute", "")))
	if op == "one_of" or op == "none_of":
		var texts: Array = value if value is Array else [str(value) if value != null else ""]
		var wanted: Array = condition.get("values", [])
		return texts.any(func(text: Variant) -> bool: return text in wanted) == (op == "one_of")
	if not (value is float or value is int):
		return false
	var number := float(value)
	match op:
		"at_least":
			return number >= _number_of(condition.get("value"), measures)
		"at_most":
			return number <= _number_of(condition.get("value"), measures)
		"between":
			var from := float(condition.get("from", 0.0))
			var to := float(condition.get("to", 0.0))
			return number >= from and number < to if from <= to else number >= from or number < to
	return false


## A number, or one worked out from another measure ({attribute, times, plus}); NAN, which meets nothing, when that
## one was not measured.
static func _number_of(value: Variant, measures: Dictionary) -> float:
	if value is float or value is int:
		return float(value)
	if not value is Dictionary:
		return NAN
	var other: Variant = measures.get(str((value as Dictionary).get("attribute", "")))
	if not (other is float or other is int):
		return NAN
	return float(other) * float(value.get("times", 1.0)) + float(value.get("plus", 0.0))


# ── What happens ────────────────────────────────────────────────────────────

## Measures the players of [param players] (uuid -> Player) and the vehicles left in [param tree], at [param now] (s,
## unix), and opens or closes their offences. [method flush] tells them.
static func watch(players: Dictionary, tree: SceneTree, now: float) -> void:
	if _laws.is_empty() and _episodes.is_empty():
		_drivers.clear()
		return
	var places := _places(tree, now)
	var facts: Array[Dictionary] = []
	var driven: Dictionary = {}
	var npcs: bool = _laws.values().any(func(laws: Array) -> bool:
		return laws.any(func(law: Dictionary) -> bool: return bears_on(law, true)))
	for id: Variant in players:
		var player := players[id] as Player
		if player == null or not is_instance_valid(player) or not player.is_inside_tree():
			continue
		var npc: bool = player.is_npc
		if npc and not npcs:
			continue
		var place := _place_of(places, player.global_position)
		var vehicle := _driven_by(player)
		if vehicle != null and vehicle.uuid != "":
			driven[vehicle.uuid] = true
			_drivers[vehicle.uuid] = {"player": str(id), "name": str(player.name), "npc": npc, "driven": true, "seen": now}
			if not place.is_empty() and _has_law(place.id, DRIVING, npc):
				facts.append(_fact(DRIVING, str(id), vehicle.uuid, place,
						_driving_measures(vehicle, str(player.name)), npc))
		if not place.is_empty() and _has_law(place.id, PRESENCE, npc):
			var on_foot := "no" if is_instance_valid(player._seat_node) else "yes"
			facts.append(_fact(PRESENCE, str(id), str(id), place, {"on_foot": on_foot}, npc))
	var unseen := _watch_parked(tree, places, driven, facts, now)
	note(facts, unseen, now)


## The vehicles somebody drove here and left: added to [param facts]. Returns those this server does not hold now
## (asleep, nobody near): nothing is known of them, so nothing is over.
static func _watch_parked(tree: SceneTree, places: Array[Dictionary], driven: Dictionary, facts: Array[Dictionary],
		now: float) -> Dictionary:
	var unseen: Dictionary = _drivers.duplicate()
	for node: Node in tree.get_nodes_in_group(&"vehicle"):
		var vehicle := node as Vehicle
		if vehicle == null or not _drivers.has(vehicle.uuid):
			continue
		unseen.erase(vehicle.uuid)
		var left: Dictionary = _drivers[vehicle.uuid]
		left.seen = now
		if driven.has(vehicle.uuid) or vehicle.pilot_uuid != "":
			continue
		left.driven = false
		if absf(vehicle.forward_speed_kmh()) >= STOPPED_KMH:
			continue
		var planet := Planet.of(vehicle)
		if not left.has("spot"):
			left.spot = planet.to_local(vehicle.global_position) if planet != null else vehicle.global_position
		var place := _place_of(places, vehicle.global_position)
		var npc := bool(left.get("npc", false))
		if place.is_empty() or not _has_law(place.id, PARKING, npc):
			continue
		# Pushed here from another village: not where its driver left it.
		var first := _place_of(places, planet.to_global(left.spot) if planet != null else left.spot)
		if first.get("id") != place.id:
			continue
		var more := {"vehicle": InfraDamages.kind_of(vehicle),
				"owner": owner_of(vehicle.spawned_by.name, str(left.get("name", "")))}
		var fact := _fact(PARKING, left.player, vehicle.uuid, place, more, npc)
		fact.left = _fact(PARKING, left.player, vehicle.uuid, first, more, npc).measures
		facts.append(fact)
	for uuid: String in unseen:
		if now - float(_drivers[uuid].seen) > FORGET_S:
			_drivers.erase(uuid)
	return unseen


## Opens, keeps or closes the offences from what is seen now ([param facts]: {act, player, object, village, measures},
## and `left`, the measures where a driver left their vehicle: pushed into an offence since, it is not theirs).
## [param unseen]: the objects nothing is known of, whose offences are left as they are.
static func note(facts: Array[Dictionary], unseen: Dictionary, now: float) -> void:
	for fact: Dictionary in facts:
		for law: Dictionary in _laws.get(fact.village, []):
			if str(law.get("act", "")) != fact.act or not bears_on(law, fact.get("npc", false)) \
					or not meets(law.get("conditions", []), fact.measures) \
					or not meets(law.get("conditions", []), fact.get("left", fact.measures)):
				continue
			var id := "%s|%s|%s" % [law.get("lineId", ""), fact.object, fact.player]
			if not _episodes.has(id):
				_episodes[id] = _open(fact, law, now)
			var episode: Dictionary = _episodes[id]
			if episode.over:
				continue  # the last one is still being told: this one opens after
			episode.last = now
			if not episode.told and float(fact.measures.get("speed", 0.0)) > float(episode.body.measures.get("speed", 0.0)):
				episode.body.measures = fact.measures  # a fine may grow with the speed: the fastest seen
	for id: String in _episodes.keys():
		var episode: Dictionary = _episodes[id]
		if episode.over:
			continue
		if unseen.has(episode.body.objectId):
			if now - float(episode.last) > FORGET_S:
				_episodes.erase(id)
			continue
		if now > float(episode.last) and not episode.confirmed:
			_episodes.erase(id)  # it did not last
		elif now - float(episode.last) >= float(LINGER_S[episode.body.act]):
			episode.over = true
		elif now - float(episode.since) >= CONFIRM_S:
			episode.confirmed = true


static func _open(fact: Dictionary, law: Dictionary, now: float) -> Dictionary:
	var line := str(law.get("lineId", ""))
	var lasting := int(law.get("graceMinutes", 0)) > 0
	var step := int(now) if lasting else int(now / REPEAT_S)
	return {
		"since": now, "last": now, "confirmed": false, "over": false, "told": false, "lasting": lasting,
		"body": {
			# 128 characters at most for the service: three ids and a time are 121. The line says which act it is.
			"key": "%s:%s:%s:%d" % [line, fact.object, fact.player, step],
			"act": fact.act, "placeId": fact.village, "playerId": fact.player, "objectId": fact.object, "lineId": line,
			"detection": DETECTION, "occurredAt": _iso(now),
			"measures": fact.measures,
		},
	}


static func _iso(now: float) -> String:
	return Time.get_datetime_string_from_unix_time(int(now)) + "Z"


## Tells the service the offences begun and over, through [param call]. What it could not take (unreachable, or a
## service it needs is down) is tried again at the next turn; what it refuses is dropped, and said.
static func flush(call: Callable) -> void:
	if _flushing:
		return
	_flushing = true
	while not _reports.is_empty():
		if not await _tell(call, _reports[0][0], _reports[0][1]):
			_flushing = false
			return
		_reports.pop_front()
	for id: String in _episodes.keys():
		var episode: Dictionary = _episodes.get(id, {})
		if episode.is_empty() or not episode.confirmed:
			continue
		if not episode.told and not await _tell(call, "/offences", episode.body):
			break
		episode.told = true
		if not episode.over:
			continue
		# Nothing to put right without a grace: the service closed it when it was told.
		if episode.lasting and not await _tell(call, "/offences/cleared",
				{"act": episode.body.act, "objectId": episode.body.objectId, "lineId": episode.body.lineId, "endedAt": _iso(episode.last)}):
			break
		if _episodes.get(id) == episode:
			_episodes.erase(id)
	_flushing = false


## [param player_id] did [param act] to [param object] at [param where] (a node there): told to the service when a law of
## that village bears on it. It happened, once: nothing is watched, [method put_right] says it was undone.
static func report(act: String, player_id: String, object: String, where: Node3D, measures: Dictionary) -> void:
	var now := Globals.reference_time()
	var place := _place_at(where, now)
	if place.is_empty() or player_id == "":
		return
	var fact := _fact(act, player_id, object, place, measures)
	if not _laws.get(place.id, []).any(func(law: Dictionary) -> bool:
			return str(law.get("act", "")) == act and bears_on(law, false) and meets(law.get("conditions", []), fact.measures)):
		return
	var body: Dictionary = _open(fact, {}, now).body
	body.erase("lineId")
	body.key = "%s:%s:%s:%d" % [act, object, player_id, int(now)]
	_reports.append(["/offences", body])


## What was done to [param object] by [param act] was undone: in time, the service forgets it.
static func put_right(act: String, object: String) -> void:
	if not _laws.is_empty():
		_reports.append(["/offences/cleared", {"act": act, "objectId": object}])


## Whether a law on [param act] is really in force (not on trial) for the players at [param where].
static func in_force(act: String, where: Node3D) -> bool:
	var place := _place_at(where, Globals.reference_time())
	return not place.is_empty() and _laws.get(place.id, []).any(func(law: Dictionary) -> bool:
		return str(law.get("act", "")) == act and bool(law.get("enforced", false)) and bears_on(law, false))


## The village with laws [param where] stands in, {} for none.
static func _place_at(where: Node3D, now: float) -> Dictionary:
	if _laws.is_empty() or where == null or not where.is_inside_tree():
		return {}
	return _place_of(_places(where.get_tree(), now), where.global_position)


## True when the service took [param body], or refused it for good.
static func _tell(call: Callable, path: String, body: Dictionary) -> bool:
	var result: Dictionary = await call.call(HTTPClient.METHOD_POST, path, body)
	if bool(result.get("ok", false)):
		return true
	var status := int(result.get("status", 0))
	if status == 0 or status >= 500 or status == 401 or status == 403 or status == 429:
		return false
	push_warning("[LawWatch] %s refused (%s): %s" % [path, str(result.get("error", status)), body.get("key", body.objectId)])
	return true


## SERVER (MissionHeartbeat.forget): [param player_id] left this server. What they were doing is over; the vehicle they
## had got out of stays where they left it, the one they were driving is nobody's fault.
static func forget_player(player_id: String) -> void:
	for uuid: String in _drivers.keys():
		if _drivers[uuid].player == player_id and _drivers[uuid].driven:
			_drivers.erase(uuid)
	_end(func(body: Dictionary) -> bool: return body.playerId == player_id and body.act != PARKING)


## SERVER (GameServer._on_prop_delete): [param uuid] left the world for good.
static func note_gone(uuid: String) -> void:
	_drivers.erase(uuid)
	_end(func(body: Dictionary) -> bool: return body.objectId == uuid)


## The offences [param which] picks (by their body) are over: told so at the next flush, forgotten when nothing was yet.
static func _end(which: Callable) -> void:
	for id: String in _episodes.keys():
		if not which.call(_episodes[id].body):
			continue
		if _episodes[id].confirmed:
			_episodes[id].over = true
		else:
			_episodes.erase(id)


# ── Measures ────────────────────────────────────────────────────────────────

## The villages of [param tree] with laws: {id, at, radius, alarm, hour, zones, circles, planet}.
static func _places(tree: SceneTree, now: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for node: Node in tree.get_nodes_in_group(&"poi_villages"):
		var sync := PropSync.of(node)
		if sync == null or not _laws.has(sync.uuid):
			continue
		var village := node as Node3D
		out.append({"id": sync.uuid, "at": village.global_position, "radius": float(village.get("radius_m")),
				"alarm": str(village.get("alarm")), "hour": hour_at(village, now),
				"zones": tree.get_nodes_in_group(LawZone.GROUP), "circles": _circles.get(sync.uuid, []),
				"planet": Planet.of(node)})
	return out


## The hour of the sun (0-24) over [param node] at [param now], null where a day has no meaning.
static func hour_at(node: Node3D, now: float) -> Variant:
	var planet := Planet.of(node)
	if planet == null or planet.rotation_period_hours <= 0.0:
		return null
	var day_s: float = planet.rotation_period_hours * 3600.0
	return CrowdPlan.hour_at(now + planet.solar_shift_s(planet.to_local(node.global_position), now), day_s)


static func _place_of(places: Array[Dictionary], at: Vector3) -> Dictionary:
	for place: Dictionary in places:
		if at.distance_to(place.at) <= place.radius:
			return place.merged({"where": at})
	return {}


static func _fact(act: String, player: String, object: String, place: Dictionary, more: Dictionary,
		npc: bool = false) -> Dictionary:
	var measures := {"zone": _zones_at(place), "alarm": place.alarm}
	if place.hour != null:
		measures.hour = snappedf(place.hour, 0.01)
	return {"act": act, "player": player, "object": object, "village": place.id, "npc": npc,
			"measures": measures.merged(more)}


## Every zone the spot of [param place] is in: the kinds of place marked in the scenes, then the circles the laws name.
static func _zones_at(place: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for node: Node in place.zones:
		var zone := node as LawZone
		if zone.code not in out and zone.contains(place.where):
			out.append(zone.code)
	var planet: Planet = place.planet
	if planet == null or (place.circles as Array).is_empty():
		return out
	var spot := planet.to_local(place.where)
	for circle: Dictionary in place.circles:
		if in_circle(circle, spot):
			out.append(str(circle.code))
	return out


## Whether [param spot] (metres from the centre of the planet, in its frame) is over or under the ground of
## [param circle]: its height does not count, a circle is drawn on a map. Pure.
static func in_circle(circle: Dictionary, spot: Vector3) -> bool:
	var center := Vector3(circle.x, circle.y, circle.z)
	return (spot - center).slide(center.normalized()).length() <= float(circle.radiusM)


static func _driven_by(player: Player) -> Vehicle:
	var seat: Node = player._seat_node
	if not is_instance_valid(seat) or not seat.has_method("vehicle") or not seat.is_driver_seat():
		return null
	return seat.vehicle() as Vehicle


## Whose vehicle it is to [param driver]: [param plate] is the name on it, of who had it delivered. Pure.
static func owner_of(plate: String, driver: String) -> String:
	if plate == "":
		return "nobody"
	return "self" if plate == driver or driver == "" else "other"


static func _driving_measures(vehicle: Vehicle, driver: String) -> Dictionary:
	return {
		"owner": owner_of(vehicle.spawned_by.name, driver),
		"vehicle": InfraDamages.kind_of(vehicle), "speed": snappedf(absf(vehicle.forward_speed_kmh()), 0.1),
		"lights": "yes" if vehicle.is_headlights_on() else "no",
		"load": snappedf(vehicle.get_cargo_mass() / maxf(vehicle.max_payload, 1.0) * 100.0, 0.1),
	}


## Forget everything (a test).
static func clear() -> void:
	_laws = {}
	_circles = {}
	_drivers = {}
	_episodes = {}
	_reports = []
	_flushing = false
