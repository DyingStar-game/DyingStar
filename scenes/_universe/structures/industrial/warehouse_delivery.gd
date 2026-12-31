class_name WarehouseDelivery
extends RefCounted

## SERVER: what a hauling crate means to service-inventory when it is shelved in, or taken out of, a
## cargo depot. The depot IS the warehouse (holder `warehouse` = the depot's uuid, the id
## universesimulator gives its warehouses).
##   - Shelved (any shelf of the depot, the NPCs' buffer rack included): the goods leave whoever
##     carries them and land in the warehouse. Once per depot: the crate remembers it
##     (`delivered_to`), so the storekeeper moving it from the buffer rack to its shelf counts nothing.
##   - Taken off a shelf by its owner or a mission partner: the goods leave the warehouse into their
##     hands (`carrier_id`) — the load of a transport mission.
## The crate's `content` carries those marks, replicated and persisted with it (see CrateContent).
##
## A crate stays its miner's until it is shelved: a player may only deposit their OWN crates, or the
## crates of a player sharing one of their missions (the same mission id): anybody else's is left on
## the counter by the storekeepers, and counts nothing when shelved by hand (may_deposit).
## Shelved, it becomes the property of the depot's owner (WarehouseOwner): nobody takes it off a shelf
## but the storekeepers and the players it is reserved for, the takers of a transport mission from this
## depot and their partners (TransportReservations, `reserved_for`); they load it (become its carrier).
## Anybody may still take one, warned first: it is stolen (steal), and the laws of the village say what that costs.
## `stolen` = {from: the depot or the vehicle it was in, by, victim: who held its goods ("" for a warehouse), at}.
## Brought back there, it is stolen no more. Somebody else's crate left on the ground long enough is abandoned:
## whoever finds it (`found`) may shelve it, its owner is paid. Sold for oneself, either is handling, taken only
## where a law on handling is really in force (outcome_of).
## Who deposits is the player who put the crate down (`dropped_by`, noted at every drop): the
## storekeeper who shelves it afterwards acts on their behalf.

const DEPOT_TYPE := "cargo_depot"
## Meta on a crate: the service id of the last player who put it down (server only).
const DROPPED_BY_META := &"dropped_by"
## Meta on a crate: {player id: may deposit it} — the mission service asked once per player.
const DEPOSIT_OK_META := &"deposit_ok"
## Meta on a crate: the depot it is being delivered to while the services answer (a second shelving
## meanwhile — the storekeeper's — must not deliver it twice).
const DELIVERING_META := &"delivering_to"
## How long (ms) what a warehouse buys no more is believed before the simulator is asked again.
const LIMITS_TTL_MS := 30_000
## A crate somebody left on the ground this long (s) ago, and took no more care of, is abandoned.
const ABANDONED_S := 1800.0
## What shelving a crate comes to ([method outcome_of]), "" when the warehouse does not count it.
const OWN := "own"
const FOUND := "found"
const RETURNED := "returned"
const HANDLED := "handled"

## SERVER: what each warehouse buys no more, as the simulator last said: {depot uuid: {full: [goods],
## at: ticks msec, asking: bool}}.
static var _limits: Dictionary = {}


## SERVER: [param player] just put [param item] down: they are who deposits it, whoever shelves it.
static func note_dropped_by(item: Node, player: Node) -> void:
	if item != null and player != null and not bool(player.get("is_npc")):
		item.set_meta(DROPPED_BY_META, str(player.get("client_uuid")))
		var content: Variant = item.get("content")
		if content is Dictionary and CrateContent.holder_of(content) != "":
			update(item, (content as Dictionary).merged({"left_by": str(player.get("client_uuid")),
					"left_at": Time.get_unix_time_from_system()}, true))


## SERVER: [param player] takes [param crate] in their hands, out of [param parent]: what is known of it then. Found
## abandoned, or back with the one it was stolen from.
static func note_taken(crate: Node, parent: Node, player: Node) -> void:
	var content: Variant = crate.get("content")
	if player == null or bool(player.get("is_npc")) or not (content is Dictionary) or (content as Dictionary).is_empty():
		return
	var id := str(player.get("client_uuid"))
	var c := taken(content, id, parent is Vehicle or parent is Shelf, Time.get_unix_time_from_system())
	if (content as Dictionary).has("stolen") and not c.has("stolen"):
		LawWatch.put_right(LawWatch.THEFT, _crate_id(crate))
	if c != content:
		update(crate, c)


## [param content] once [param id] took the crate at [param now] (s, unix), [param kept]: from a vehicle or a shelf,
## where nothing is abandoned. Pure.
static func taken(content: Dictionary, id: String, kept: bool, now: float) -> Dictionary:
	var c := content.duplicate()
	var left_at := float(c.get("left_at", 0.0))
	var stranger := id != CrateContent.holder_of(c) and id != str(c.get("left_by", ""))
	c.erase("left_at")
	c.erase("left_by")
	if id == CrateContent.holder_of(c):
		c.erase("found")
		if c.get("stolen") is Dictionary and str(c.stolen.get("victim", "")) == id:
			c.erase("stolen")
	elif stranger and not kept and left_at > 0.0 and now - left_at >= ABANDONED_S:
		c["found"] = id
	return c


# ── Theft ─────────────────────────────────────────────────────────────────────

## What [param player] would steal by taking [param crate]: from the "warehouse" it is shelved in, from somebody's
## "vehicle", or "" -- nothing. Whether they share a mission with its owner is asked once: not known yet, no theft.
static func theft_of(crate: Node, player: Node) -> String:
	var content: Variant = crate.get("content") if crate != null else null
	if not (content is Dictionary) or (content as Dictionary).is_empty() or bool(player.get("is_npc")):
		return ""
	if not may_take(crate, player):
		return "warehouse"
	var vehicle := crate.get_parent() as Vehicle
	var id := str(player.get("client_uuid"))
	if vehicle == null or vehicle.spawned_by.name in ["", str(player.name)] or (content as Dictionary).has("stolen") \
			or owns_or_unknown(CrateContent.holder_of(content), id):
		return ""
	var known: Dictionary = crate.get_meta(DEPOSIT_OK_META, {})
	if not known.has(id):
		may_deposit(crate, id)  # answers on a later look
		return ""
	return "" if bool(known[id]) else "vehicle"


## [param player] steals [param crate] off its shelf: its goods leave the warehouse for their hands first, so nothing is
## ever held twice. True when it is theirs to grab, [param still] being asked again once the inventory answered.
static func steal(crate: Node, player: Node, still: Callable) -> bool:
	var shelf := crate.get_parent()
	var from := depot_uuid_of(shelf)
	if from == "" or crate.has_meta(DELIVERING_META):
		return false
	var id := str(player.get("client_uuid"))
	var good := CrateContent.good_type(crate.get("content"))
	var units := int((crate.get("content") as Dictionary).get("units", 0))
	var goods := good != "" and units > 0
	crate.set_meta(DELIVERING_META, from)
	var ok: bool = not goods or await MissionHeartbeat.move_unreported(id, good, units, warehouse(from))
	if is_instance_valid(crate):
		crate.remove_meta(DELIVERING_META)
	if not ok:
		return false
	if not is_instance_valid(crate) or crate.get_parent() != shelf or not still.call():
		if goods:
			MissionHeartbeat.move_unreported(id, good, -units, warehouse(from))
		return false
	var c: Dictionary = (crate.get("content") as Dictionary).duplicate()
	c["carrier_id"] = id
	_mark_stolen(crate, c, player, from, "warehouse", "")
	return true


## [param player] steals [param crate] from the [param vehicle] it is in: its goods stay its owner's until it is sold.
static func steal_from_vehicle(crate: Node, vehicle: Vehicle, player: Node) -> void:
	var c: Dictionary = (crate.get("content") as Dictionary).duplicate()
	_mark_stolen(crate, c, player, vehicle.uuid, "vehicle", CrateContent.holder_of(c))


static func _mark_stolen(crate: Node, c: Dictionary, player: Node, from: String, where: String, victim: String) -> void:
	var id := str(player.get("client_uuid"))
	var reserved := "yes" if not CrateContent.mission_of(c).is_empty() else "no"
	c["stolen"] = {"from": from, "by": id, "victim": victim, "at": Time.get_unix_time_from_system()}
	if where == "warehouse":
		c.erase("delivered_to")
		c.erase("reserved_for")
	c["move_seq"] = int(c.get("move_seq", 0)) + 1
	update(crate, c)
	print("[Warehouse] %s stolen by %s from the %s %s" % [_crate_id(crate), id, where, from])
	LawWatch.report(LawWatch.THEFT, id, _crate_id(crate), crate as Node3D,
			_measures(c).merged({"from": where, "reserved": reserved}))


## [param crate] was put in [param vehicle] by [param player]: back where it was stolen, it is stolen no more.
static func on_loaded(crate: Node, vehicle: Node, player: Node) -> void:
	var content: Variant = crate.get("content")
	if not (content is Dictionary) or not (content as Dictionary).get("stolen") is Dictionary \
			or not vehicle is Vehicle or str(content.stolen.get("from", "")) != (vehicle as Vehicle).uuid:
		return
	_given_back(crate, content, str(player.get("client_uuid")))
	var c: Dictionary = (content as Dictionary).duplicate()
	c.erase("stolen")
	update(crate, c)


## A stolen crate of [param content] is back where it was: its thief ([param by]) is forgiven if the law leaves them the
## time, anybody else did a good deed.
static func _given_back(crate: Node, content: Dictionary, by: String) -> void:
	if by == str(content.stolen.get("by", "")):
		LawWatch.put_right(LawWatch.THEFT, _crate_id(crate))
	else:
		LawWatch.report(LawWatch.RETURN, by, _crate_id(crate), crate as Node3D, _measures(content).merged({"state": "stolen"}))


## What the laws measure of a crate's goods.
static func _measures(content: Dictionary) -> Dictionary:
	return {"goods": CrateContent.good_type(content), "kg": int(content.get("units", 0))}


# ── Shelving ──────────────────────────────────────────────────────────────────

## What shelving [param crate] in [param depot_uuid] comes to for [param depositor] (OWN, FOUND, RETURNED, HANDLED), ""
## when the warehouse does not count it. The mission service may be asked.
static func outcome(crate: Node, depositor: String, depot_uuid: String) -> String:
	var allowed := await may_deposit(crate, depositor)
	if not is_instance_valid(crate) or not (crate.get("content") is Dictionary):
		return ""
	return outcome_of(crate.get("content"), depositor, depot_uuid, allowed,
			LawWatch.in_force(LawWatch.HANDLING, crate as Node3D))


## The same. [param allowed]: the crate is theirs, or a mission partner's. [param handling]: a law on handling is really
## in force there. Pure.
static func outcome_of(content: Dictionary, depositor: String, depot_uuid: String, allowed: bool, handling: bool) -> String:
	var stolen: Dictionary = content.stolen if content.get("stolen") is Dictionary else {}
	if not stolen.is_empty() and str(stolen.get("from", "")) == depot_uuid:
		return RETURNED
	# Stolen from a warehouse, its goods are in the thief's hands: that does not make them theirs.
	var from_warehouse := not stolen.is_empty() and str(stolen.get("victim", "")) == ""
	if allowed and not from_warehouse:
		return OWN
	if not from_warehouse and depositor != "" and str(content.get("found", "")) == depositor:
		return FOUND
	return HANDLED if handling and depositor != "" else ""


## Who deposits [param crate] when [param player] shelves it: the player themselves, or for a
## storekeeper the player who put it on the counter. "" when unknown.
static func depositor_of(crate: Node, player: Node) -> String:
	if player != null and not bool(player.get("is_npc")):
		return str(player.get("client_uuid"))
	return str(crate.get_meta(DROPPED_BY_META, "")) if crate != null else ""


## Whether [param player_id] may deposit (or load) [param crate]: their own, a mission partner's, or a
## crate nobody owns (the admin fill). An unknown player (a crate already on the counter at boot)
## passes. The partner question is asked once per player and remembered on the crate.
static func may_deposit(crate: Node, player_id: String) -> bool:
	var content: Variant = crate.get("content") if crate != null else null
	var holder := CrateContent.holder_of(content) if content is Dictionary else ""
	if owns_or_unknown(holder, player_id):
		return true
	var known: Dictionary = crate.get_meta(DEPOSIT_OK_META, {})
	if known.has(player_id):
		return bool(known[player_id])
	var ok := await share_a_mission(holder, player_id)
	if is_instance_valid(crate):
		known[player_id] = ok
		crate.set_meta(DEPOSIT_OK_META, known)
	return ok


## The cases decided without asking anybody: nobody owns it, nobody is known, or it is theirs.
static func owns_or_unknown(holder: String, player_id: String) -> bool:
	return holder == "" or player_id == "" or holder == player_id


## Whether [param a] and [param b] both hold an active assignment of the same mission.
static func share_a_mission(a: String, b: String) -> bool:
	var of_a := await _active_mission_ids(a)
	if of_a.is_empty():
		return false
	for id: String in await _active_mission_ids(b):
		if of_a.has(id):
			return true
	return false


static func _active_mission_ids(player_id: String) -> Array:
	var result := await MissionHeartbeat.mission_internal(HTTPClient.METHOD_GET,
			"/players/%s/missions?limit=100" % player_id.uri_encode(), null)
	var ids: Array = []
	for row: Dictionary in ServiceTypes.mission_rows(result.get("data")):
		if ServiceTypes.is_active_assignment(row.get("assignment")):
			ids.append(str(row["assignment"].get("missionId", "")))
	return ids


## [param crate] was just stored on [param shelf] by [param player] (a player or a storekeeper).
static func on_stored(crate: Node, shelf: Node, player: Node = null) -> void:
	var depot_uuid := depot_uuid_of(shelf)
	var content: Variant = crate.get("content")
	if depot_uuid == "" or not (content is Dictionary) or (content as Dictionary).is_empty():
		return
	if str((content as Dictionary).get("delivered_to", "")) == depot_uuid \
			or str(crate.get_meta(DELIVERING_META, "")) == depot_uuid:
		return  # counted, or being counted, in this warehouse (the storekeeper moving it on)
	crate.set_meta(DELIVERING_META, depot_uuid)
	var depositor := depositor_of(crate, player)
	var delivered := await _deliver(crate, shelf, depot_uuid, depositor)
	if is_instance_valid(crate):
		crate.remove_meta(DELIVERING_META)
	if delivered == "" or not is_instance_valid(shelf):
		return  # the shelf may have streamed out while the services answered
	var owner: Dictionary = await WarehouseOwner.owner_of(shelf.get_parent())
	if not is_instance_valid(crate):
		return
	var c: Dictionary = (crate.get("content") as Dictionary).duplicate()
	c["delivered_to"] = depot_uuid
	for mark: String in ["carrier_id", "reserved_for", "stolen", "found", "left_at", "left_by"]:
		c.erase(mark)
	if delivered == HANDLED:
		c.erase("for_mission")  # no mission's any more
	# A mission's crate put back on a shelf (its taker's, or a storekeeper given it) stays its mission's: kept
	# for the same players, not swapped for another (playtest 2026-11-09). TransportReservations lifts the
	# mark if this is not the warehouse the mission loads from -- a delivery at its end.
	var mission := CrateContent.mission_of(c)
	if not mission.is_empty():
		c["reserved_for"] = {"mission": mission.get("id", ""), "title": mission.get("title", ""),
				"name": mission.get("name", ""), "ids": mission.get("ids", [])}
	c.erase("for_mission")
	# The warehouse's now: its owner on the plate.
	c["owner"] = WarehouseOwner.plate_owner(owner)
	c["owner_type"] = str(owner.get("type", ""))
	c["owner_id"] = str(owner.get("id", ""))
	c["move_seq"] = int(c.get("move_seq", 0)) + 1
	update(crate, c)


## Whether [param depot_uuid] refuses a crate of [param content]: the player's own goods (is_sellable),
## or stolen ones to be sold there, of a good the warehouse holds its capacity of. It would pay nothing for them (services ADR 0017,
## amended), so they are not taken at all. A mission's crate or a transport's load is never refused. Read
## from the simulator's last answer, asked again (detached) when it is old; not known yet: not refused.
static func refuses(depot_uuid: String, content: Variant) -> bool:
	if depot_uuid == "" or not (content is Dictionary) or not _is_sold(content, depot_uuid):
		return false
	var known: Dictionary = _limits.get(depot_uuid, {})
	if limits_are_old(known, Time.get_ticks_msec()) and not bool(known.get("asking", false)):
		read_limits(depot_uuid)
	return (known.get("full", []) as Array).has(CrateContent.good_type(content))


## The same, on an answer that is never old: the simulator is asked first when it has to be. For what
## cannot be undone by the player -- a storekeeper taking the crate off the counter, the goods changing
## hands -- where an answer not known yet must not pass for "not refused".
static func refuses_now(depot_uuid: String, content: Variant) -> bool:
	if depot_uuid == "" or not (content is Dictionary) or not _is_sold(content, depot_uuid):
		return false
	if limits_are_old(_limits.get(depot_uuid, {}), Time.get_ticks_msec()):
		await read_limits(depot_uuid)
	return refuses(depot_uuid, content)


static func _is_sold(content: Dictionary, depot_uuid: String) -> bool:
	var stolen: Variant = content.get("stolen")
	return str(stolen.get("from", "")) != depot_uuid if stolen is Dictionary else is_sellable(content)


## Whether what is [param known] of a warehouse is to be asked again at [param now] (ticks msec). Pure.
static func limits_are_old(known: Dictionary, now: int) -> bool:
	return not known.has("at") or now - int(known["at"]) >= LIMITS_TTL_MS


## Ask the simulator what [param depot_uuid] holds against its capacities, and remember what it buys no
## more. An answer that fails keeps what was known, to be asked again after the same wait.
static func read_limits(depot_uuid: String) -> void:
	var known: Dictionary = _limits.get(depot_uuid, {})
	known["asking"] = true
	_limits[depot_uuid] = known
	var result: Dictionary = await MissionHeartbeat.usim_internal(HTTPClient.METHOD_GET,
			"/warehouses/%s" % depot_uuid.uri_encode(), null)
	known["asking"] = false
	known["at"] = Time.get_ticks_msec()
	if bool(result.get("ok", false)) and result.get("data") is Dictionary:
		known["full"] = full_goods(result["data"])


## What is known of [param depot_uuid]: the goods it buys no more ([param full]), as of now. For the tests.
static func note_limits(depot_uuid: String, full: Array) -> void:
	_limits[depot_uuid] = {"full": full, "at": Time.get_ticks_msec(), "asking": false}


## The goods a warehouse buys no more, from the simulator's view of it ([param data], its `stocks`):
## those it holds its capacity of, or more. A good without a capacity is always bought. Pure, for the tests.
static func full_goods(data: Dictionary) -> Array:
	var full: Array = []
	var stocks: Variant = data.get("stocks")
	if not (stocks is Array):
		return full
	for stock: Variant in stocks:
		if not (stock is Dictionary) or (stock as Dictionary).get("capacity") == null:
			continue
		var good := str((stock as Dictionary).get("goodType", (stock as Dictionary).get("code", "")))
		if good != "" and float((stock as Dictionary).get("quantity", 0)) >= float((stock as Dictionary).get("capacity")):
			full.append(good)
	return full


## The goods of [param crate] into [param depot_uuid]'s stock: what it came to (outcome_of), "" when they are not there.
static func _deliver(crate: Node, shelf: Node, depot_uuid: String, depositor: String) -> String:
	var as_what := await outcome(crate, depositor, depot_uuid)
	if as_what == "":
		# The mission service was asked meanwhile: a crate freed since (its depot streamed out, deleted) is a
		# dangling pointer in a release build, not to be read for the sake of a log line.
		if is_instance_valid(crate):
			print("[Warehouse] %s refused: %s may not deposit %s's crate" % [_crate_id(crate), depositor,
				CrateContent.holder_of(crate.get("content"))])
		return ""
	# Still on that shelf once the mission service answered: taken back meanwhile, it is no delivery.
	if not is_instance_valid(crate) or crate.get_parent() != shelf:
		return ""
	var c: Dictionary = crate.get("content")
	var holder := CrateContent.holder_of(c)
	var good := CrateContent.good_type(c)
	var units := int(c.get("units", 0))
	if holder == "" or good == "" or units <= 0:
		return as_what  # nothing anybody holds (the admin fill): shelved, nothing to move
	# The last word before the goods change hands: the drop was let through on an answer not known yet,
	# or a storekeeper shelved it. Left on the shelf, still the player's, nothing counted.
	if _is_sold(c, depot_uuid):
		var refused: bool = await refuses_now(depot_uuid, c)
		if not is_instance_valid(crate) or crate.get_parent() != shelf:
			return ""
		if refused:
			print("[Warehouse] %s refused: %s buys no more %s" % [_crate_id(crate), depot_uuid, good])
			return ""
	var key := move_key(c, _crate_id(crate), "drop", depot_uuid)
	var ok: bool
	if as_what == RETURNED:
		ok = await MissionHeartbeat.move_unreported(holder, good, -units, warehouse(depot_uuid))
	else:
		ok = await MissionHeartbeat.drop_carried(holder, good, units, warehouse(depot_uuid), key,
				as_what == HANDLED or is_sellable(c), depositor if as_what == HANDLED else "")
	print("[Warehouse] %d x %s from %s into %s (%s): %s" % [units, good, holder, depot_uuid, as_what,
			"ok" if ok else "refused"])
	if not ok or not is_instance_valid(crate):
		return ""
	var stolen := c.get("stolen") is Dictionary
	match as_what:
		RETURNED:
			_given_back(crate, c, depositor)
		FOUND:
			LawWatch.report(LawWatch.RETURN, depositor, _crate_id(crate), crate as Node3D,
					_measures(c).merged({"state": "stolen" if stolen else "abandoned"}))
		HANDLED:
			LawWatch.report(LawWatch.HANDLING, depositor, _crate_id(crate), crate as Node3D,
					_measures(c).merged({"stolen": "yes" if stolen else "no"}))
	return as_what


## Whether a crate of [param content] holds the player's own goods, which the federation buys when no
## mission of theirs counts them (services ADR 0016): mined by them, never taken off a warehouse's shelf
## (a transport's load, `carrier_id`), no mission's crate. Pure, for the tests.
static func is_sellable(content: Dictionary) -> bool:
	return str(content.get("miner_id", "")) != "" and str(content.get("carrier_id", "")) == "" \
			and CrateContent.mission_of(content).is_empty()


## [param crate] is being taken off [param shelf] by [param player], who may (may_take): the goods leave
## the warehouse into their hands — the load of their transport.
static func on_taken(crate: Node, shelf: Node, player: Node) -> void:
	if player == null or bool(player.get("is_npc")):
		return  # a storekeeper tidying the depot: the goods stay in the warehouse
	var content: Variant = crate.get("content")
	if not (content is Dictionary):
		return
	var from := str((content as Dictionary).get("delivered_to", ""))
	if from == "" or from != depot_uuid_of(shelf):
		return
	var carrier := str(player.get("client_uuid"))
	if carrier == "" or not may_take(crate, player):
		return
	var c: Dictionary = (crate.get("content") as Dictionary).duplicate()
	var good := CrateContent.good_type(c)
	var units := int(c.get("units", 0))
	if good == "" or units <= 0:
		return
	if not await MissionHeartbeat.load_carried(carrier, good, units, warehouse(from),
			move_key(c, _crate_id(crate), "load", from)):
		return  # the warehouse refused: the goods stay there, the crate stays the owner's
	print("[Warehouse] %d x %s from %s to %s" % [units, good, from, carrier])
	if not is_instance_valid(crate):
		return
	c["carrier_id"] = carrier
	c.erase("delivered_to")
	# Kept for a transport: it goes on as that mission's load until it is delivered (its plate says so, and
	# TransportReservations counts it as on its way instead of keeping another crate for it).
	var mission := CrateContent.mission_of(c)
	if not mission.is_empty():
		c["for_mission"] = mission
	c.erase("reserved_for")
	c["move_seq"] = int(c.get("move_seq", 0)) + 1
	update(crate, c)


## Whether [param player] may take [param crate]: anything not shelved in a warehouse; a shelved one
## (the warehouse's) only for a storekeeper or the players it is reserved for (reserved_for.ids). Both
## sides answer it: the server for the grab, the client for the prompt (Player.horizon_id is the id
## the services know on both).
static func may_take(crate: Node, player: Node) -> bool:
	var content: Variant = crate.get("content") if crate != null else null
	if not (content is Dictionary) or str((content as Dictionary).get("delivered_to", "")) == "":
		return true
	if player == null or bool(player.get("is_npc")):
		return true
	var id := str(player.call("horizon_id")) if player.has_method("horizon_id") else str(player.get("client_uuid"))
	var reserved: Variant = (content as Dictionary).get("reserved_for")
	return reserved is Dictionary and id in ((reserved as Dictionary).get("ids", []) as Array)


## The uuid of the cargo depot [param shelf] belongs to, "" for a shelf anywhere else.
static func depot_uuid_of(shelf: Node) -> String:
	var depot := shelf.get_parent() if shelf != null else null
	var sync := PropSync.of(depot) if depot != null else null
	if sync == null or sync.type_name != DEPOT_TYPE:
		return ""
	return str(sync.uuid)


## The key of one move of a crate, the same however often it is sent: the crate, which way, which
## depot, and how many moves the crate has made ([code]move_seq[/code] in [param content]) — so the
## mission service counts a repeated report once, and the crate's next real move anew.
static func move_key(content: Dictionary, crate_id: String, direction: String, depot_uuid: String) -> String:
	return "%s:%s:%s:%d" % [crate_id, direction, depot_uuid, int(content.get("move_seq", 0))]


static func _crate_id(crate: Node) -> String:
	var sync := PropSync.of(crate)
	return str(sync.uuid) if sync != null else str(crate.name)


## The inventory holder of a warehouse: the cargo depot it is.
static func warehouse(depot_uuid: String) -> Dictionary:
	return {"holderType": "warehouse", "holderId": depot_uuid}


## Set the crate's new content here and on every client (and in persistence).
static func update(crate: Node, content: Dictionary) -> void:
	crate.set("content", content)
	var sync := PropSync.of(crate)
	if sync != null:
		sync.server_prop_update({"content": content})
