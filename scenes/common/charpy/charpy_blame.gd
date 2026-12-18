class_name CharpyBlame
extends RefCounted
## SERVER: who caused a blow, for the fines of ARES Infra (InfraDamages, services ADR 0022). Charpy measures
## bodies, not players: the player is found from the bodies of the blow, in this order:
## 1. the damaged body is a vehicle somebody drives: its driver (each pays for the vehicle they drive);
## 2. the other body is a vehicle somebody drives: its driver;
## 3. the other body was set moving by a player a moment ago (dropped, spilled, knocked by a blamed blow);
## 4. the damaged body was;
## 5. nobody: no fine (weather, an admin's hammer, a crash nobody drove).
## The "moment ago" is a tag on the body (meta TAG_META), FRESH_MS long.

## The server meta a body set moving by a player carries: [player id, Time.get_ticks_msec()].
const TAG_META := &"charpy_blame"
## How long (ms) a body set moving by a player still blames them for what it hits.
const FRESH_MS := 15000


## Tag [param body] as set moving by [param player_id] at [param now_ms] (nothing for no player).
static func note(body: Object, player_id: String, now_ms: int = Time.get_ticks_msec()) -> void:
	if body is Node and player_id != "" and is_instance_valid(body):
		(body as Node).set_meta(TAG_META, [player_id, now_ms])


## The player [param body] was set moving by less than FRESH_MS before [param now_ms], "" when none.
static func recent(body: Object, now_ms: int = Time.get_ticks_msec()) -> String:
	if not (body is Node) or not is_instance_valid(body) or not (body as Node).has_meta(TAG_META):
		return ""
	var tag: Variant = (body as Node).get_meta(TAG_META)
	if not (tag is Array) or (tag as Array).size() < 2 or now_ms - int(tag[1]) > FRESH_MS:
		return ""
	return str(tag[0])


## The player who drives [param body] when it is a vehicle, "" otherwise.
static func driver_of(body: Object) -> String:
	return str((body as Vehicle).pilot_uuid) if body is Vehicle and is_instance_valid(body) else ""


## Who caused [param impact] (CharpyWatch.impact_measured: its "body" took it, its "other" hit it), by the rules
## above; "" when nobody. Pure but for the bodies' state.
static func of_impact(impact: Dictionary, now_ms: int = Time.get_ticks_msec()) -> String:
	var body: Object = impact.get("body")
	var other: Object = impact.get("other")
	for found: String in [driver_of(body), driver_of(other), recent(other, now_ms), recent(body, now_ms)]:
		if found != "":
			return found
	return ""
