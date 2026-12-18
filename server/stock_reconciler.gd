class_name StockReconciler
extends RefCounted

## SERVER: keeps the crates on a cargo depot's shelves equal to its warehouse stock in service-inventory
## (the team, 2026-11-08: the physical crates are the truth). The stock moves by crates shelved or taken
## (WarehouseDelivery), and by the simulator's factories consuming: when the stock is a crate's worth below
## the crates, crates are taken off the shelves (never one kept for a transport); when it is a crate's worth
## above them -- a fresh world's initial stock -- crates appear, the stock being already there.
##
## Every REFRESH_S, on the depots awake on this server whose shelves are in: one read of the warehouse,
## then per good of the gold chain the crates are matched to it. A depot is left alone a cycle while a crate
## is being shelved or taken, and for WAKE_GRACE_S after it woke (its shelves and crates stream in).

const REFRESH_S := 30.0
## Seconds after a depot woke before it is reconciled.
const WAKE_GRACE_S := 20.0
## The network type of a hauling crate.
const CRATE_TYPE := "crate_container"
## The SpawnCatalog entry of the crate a warehouse is stocked with (CargoDepot.FILL_CATALOG_KEY too).
const CRATE_CATALOG_KEY := "hauling_box"
## The least a stocked crate is filled to (of a full one): its weight is drawn between that and full, so
## the crates of a warehouse do not all weigh the same (playtest 2026-11-09).
const MIN_FILL := 0.6
## The least the last crate stocked holds (of a full one): below it, what is missing is left to the next goods
## shelved. Missing more is stocked down to it, so the shelves hold what the stock says to a few kg -- a
## mission counted on the stock, and a whole lightest crate short (up to 45 kg once a crate held 76) left a
## delivery unable to load (playtest 2026-12-09).
const LEAST_LAST_FILL := 0.1
## A crate packed while ores weighed a 25th of their real weight (before 2026-12-01) counts a fifth of the
## metal it holds now (its units were reckoned then): units under this share of today's metal give it away.
const OLD_PACK_UNITS_SHARE := 0.5
## Depot meta: ticks msec until which crates just spawned there are on their way through Horizon --
## counted by nobody yet, so the depot is not reconciled before (hold_off).
const HOLD_META := &"stock_hold_until_ms"
## Seconds a depot is left alone after crates were spawned on its shelves.
const HOLD_S := 45.0
## Crate meta: ticks msec it was first seen shelved here without being this warehouse's yet.
const UNMARKED_META := &"stock_unmarked_since_ms"
## Seconds such a crate is taken for one being shelved; past them it is one that never will be (an
## old test crate, a crate of another warehouse): it is left out, and blocks nothing any more.
const UNMARKED_S := 60.0

static var _next_ms: int = 0
static var _rng := RandomNumberGenerator.new()
static var _running: bool = false
## Depot node instance id -> ticks msec it was first seen awake.
static var _seen_ms: Dictionary = {}
## Depot node instance ids reconciled once since they woke (their first count is logged).
static var _reported: Dictionary = {}
## Depot node instance id -> the last reason it was left alone, said once until it changes.
static var _said: Dictionary = {}


## SERVER, from the server's loop: reconcile every REFRESH_S.
static func tick(tree: SceneTree) -> void:
	if _running or Time.get_ticks_msec() < _next_ms:
		return
	_next_ms = Time.get_ticks_msec() + int(REFRESH_S * 1000.0)
	_running = true
	var depots: Array = TransportReservations.live_depots(tree)
	var live: Dictionary = {}
	for depot: Node in depots:
		live[depot.get_instance_id()] = true
	for id: int in _seen_ms.keys():
		if not live.has(id):
			_seen_ms.erase(id)  # gone to sleep: its grace starts over when it wakes again
			_reported.erase(id)
			_said.erase(id)
	# Untyped on purpose: each reconcile waits on the services, and a depot streamed out meanwhile is still in
	# this list. Typed, the loop's own assignment of a freed object fails before is_instance_valid can say
	# so, the coroutine stops there and _running stays true: no warehouse was reconciled again.
	for depot: Variant in depots:
		if is_instance_valid(depot) and _settled(depot):
			await reconcile(depot)
	_running = false


static func _settled(depot: Node) -> bool:
	var id := depot.get_instance_id()
	if not _seen_ms.has(id):
		_seen_ms[id] = Time.get_ticks_msec()
	if Time.get_ticks_msec() - int(_seen_ms[id]) < int(WAKE_GRACE_S * 1000.0):
		return false
	var why := _moving_reason(depot)
	if why != "":
		_say(depot, why)
	return why == ""


## Log once why [param depot] is left alone ([param why]), until the reason changes.
static func _say(depot: Node, why: String) -> void:
	var id := depot.get_instance_id()
	if str(_said.get(id, "")) != why:
		print("[Stock] %s: left alone, %s" % [depot.name, why])
	_said[id] = why


## Whether a crate of [param depot] is being shelved or taken right now (its goods and its marks not yet
## agreeing): the stock and the crates may disagree for a moment.
static func _moving(depot: Node) -> bool:
	return _moving_reason(depot) != ""


## Why [param depot] is moving (see _moving), "" when it is not.
static func _moving_reason(depot: Node) -> String:
	if Time.get_ticks_msec() < int(depot.get_meta(HOLD_META, 0)):
		return "crates on their way"
	var depot_uuid := _uuid_of(depot)
	for shelf: Node in depot.get_children():
		if not (shelf is Shelf):
			continue
		for crate: Node in shelf.get_children():
			var content: Variant = crate.get("content")
			if not (content is Dictionary) or (content as Dictionary).is_empty():
				continue
			if crate.has_meta(WarehouseDelivery.DELIVERING_META):
				return "%s being shelved" % crate.name
			if str((content as Dictionary).get("delivered_to", "")) == depot_uuid:
				crate.remove_meta(UNMARKED_META)
				continue
			if not crate.has_meta(UNMARKED_META):
				crate.set_meta(UNMARKED_META, Time.get_ticks_msec())
			if Time.get_ticks_msec() - int(crate.get_meta(UNMARKED_META)) < int(UNMARKED_S * 1000.0):
				return "%s not marked as this warehouse's yet" % crate.name
	return ""


## Match [param depot]'s crates to its warehouse stock, good by good.
static func reconcile(depot: Node) -> void:
	var depot_uuid := _uuid_of(depot)
	var result: Dictionary = await MissionHeartbeat.inventory_internal(HTTPClient.METHOD_GET,
			"/holders/warehouse/%s" % depot_uuid.uri_encode(), null)
	if not is_instance_valid(depot):
		return
	if not bool(result.get("ok", false)):
		_say(depot, "its stock could not be read: %s" % str(result.get("error", result.get("status", "?"))))
		return
	var stock := stock_of(result.get("data"))
	for good: String in [MissionHeartbeat.good_type_for_mineral(SpawnCatalog.TEST_MINERAL),
			CrateContent.INGOT_GOOD_PREFIX + SpawnCatalog.TEST_MINERAL]:
		var crates: Array = crates_of_good(depot, good)
		var sum := 0
		for crate: Node in crates:
			sum += int((crate.get("content") as Dictionary).get("units", 0))
		var full := int(_new_content(good, {}).get("units", 0))
		var units: Array = []
		var kept: Array = []
		var metal: Array = []
		for crate: Node in crates:
			var content: Dictionary = crate.get("content")
			units.append(int(content.get("units", 0)))
			kept.append(content.get("reserved_for") is Dictionary)
			metal.append(CrateContent.metal_kg(content))
		# Old light crates go first, the stock untouched: the next cycle stocks what they held in crates of
		# today's weight. A truck took 16 of them for a solo mission, and 16 of today's, 2.4 t, it cannot move.
		var repack := old_pack_plan(units, metal, kept)
		if not repack.is_empty():
			_take(crates, repack, good, depot.name, "packed at the old ore weight, repacked")
			continue
		var have := int(stock.get(good, 0))
		var taken := take_plan(units, kept, sum - have)
		var fills := fills_for(have - sum, full, _rng)
		if not _reported.has(depot.get_instance_id()):
			print("[Stock] %s: %s stock %d, crates %d kg (%d) -> -%d / +%d crate(s)" % [depot.name, good,
					have, sum, crates.size(), taken.size(), fills.size()])
		if not taken.is_empty():
			_take(crates, taken, good, depot.name, "consumed")
		elif not fills.is_empty():
			await _add(depot, good, fills)
			if not is_instance_valid(depot):
				return  # streamed out while the owner was read: the next good would read a freed node
	if is_instance_valid(depot):
		_reported[depot.get_instance_id()] = true
		_said.erase(depot.get_instance_id())  # reconciled: a later reason is said again


## The quantity of each good a warehouse holds, from service-inventory's holder view.
static func stock_of(view: Variant) -> Dictionary:
	var out: Dictionary = {}
	var stacks: Variant = (view as Dictionary).get("stacks") if view is Dictionary else null
	for stack: Variant in (stacks if stacks is Array else []):
		if stack is Dictionary:
			out[str(stack.get("goodType", ""))] = int(float(stack.get("quantity", 0)))
	return out


## Which crates to take (indices in [param units], their weights) when they hold [param excess] more than
## the stock: the last first, each only when the excess covers its whole weight, never one [param kept] for
## a transport. What is left under a crate stays as it is, so taking and stocking never fight. Pure.
static func take_plan(units: Array, kept: Array, excess: int) -> Array[int]:
	var out: Array[int] = []
	for i: int in range(units.size() - 1, -1, -1):
		if excess <= 0:
			break
		if i < kept.size() and bool(kept[i]):
			continue
		if int(units[i]) > 0 and int(units[i]) <= excess:
			out.append(i)
			excess -= int(units[i])
	return out


## Which crates (indices in [param units], their units; [param metal], the metal each holds at today's weight,
## game kg) were packed at the old weight (OLD_PACK_UNITS_SHARE), never one [param kept] for a transport. Pure.
static func old_pack_plan(units: Array, metal: Array, kept: Array) -> Array[int]:
	var out: Array[int] = []
	for i: int in units.size():
		if (i < kept.size() and bool(kept[i])) or i >= metal.size():
			continue
		if float(metal[i]) >= 2.0 and float(units[i]) < float(metal[i]) * OLD_PACK_UNITS_SHARE:
			out.append(i)
	return out


## The fills (of a full crate, worth [param full] units) of the crates to stock for [param missing] units:
## each drawn by [param rng] between MIN_FILL and full, the last cut to what is missing (lighter than the
## others when less than the lightest crate is left), and none once less than LEAST_LAST_FILL of a crate is
## missing. Pure but for the draw.
static func fills_for(missing: int, full: int, rng: RandomNumberGenerator) -> Array[float]:
	var out: Array[float] = []
	if full <= 0:
		return out
	var least := maxi(1, ceili(full * LEAST_LAST_FILL))
	while missing >= least:
		var fill := minf(rng.randf_range(MIN_FILL, 1.0), float(missing) / float(full))
		out.append(fill)
		missing -= maxi(1, roundi(full * fill))
	return out


## The shelved crates of [param good] in [param depot], those that may go first (not kept for a transport),
## last shelf first.
static func crates_of_good(depot: Node, good: String) -> Array:
	var out: Array = []
	for crate: Node in TransportReservations.crates_of(depot):
		if CrateContent.good_type(crate.get("content")) == good:
			out.append(crate)
	return out


## Take the crates of [param crates] at [param indices] (take_plan, old_pack_plan) off their shelves for good,
## logged with [param why]. The stock is not touched.
static func _take(crates: Array, indices: Array[int], good: String, depot_name: String, why: String) -> void:
	var taken := 0
	for i: int in indices:
		var crate: Node = crates[i]
		if not is_instance_valid(crate):
			continue
		var shelf := crate.get_parent()
		if shelf != null and shelf.has_method("release_cargo"):
			shelf.release_cargo(crate)
		var uuid := _uuid_of(crate)
		crate.queue_free()
		if NetworkOrchestrator.network_agent != null and NetworkOrchestrator.network_agent.has_method("_on_prop_delete"):
			NetworkOrchestrator.network_agent._on_prop_delete(uuid, CRATE_TYPE)
		taken += 1
	print("[Stock] %s: %d crate(s) of %s taken off the shelves (%s)" % [depot_name, taken, good, why])


## Put a crate of [param good] per fill of [param fills] on free slots of [param depot]'s shelves, as if
## delivered: the stock already holds their goods, so nothing is credited.
static func _add(depot: Node, good: String, fills: Array[float]) -> void:
	var count := fills.size()
	var owner: Dictionary = await WarehouseOwner.owner_of(depot)
	if not is_instance_valid(depot):
		return
	var batch: Array = []
	for shelf: Node in depot.get_children():
		if batch.size() >= count:
			break
		if not (shelf is Shelf) or (shelf as Shelf).uuid == "" or ShelfLabels.label_for(shelf) == "":
			continue
		for idx: int in (shelf as Shelf).reserve_free_slots(count - batch.size()):
			batch.append(crate_spawn(shelf as Shelf, idx, _new_content(good, owner, fills[batch.size()]), _uuid_of(depot)))
	hold_off(depot)
	NetworkOrchestrator.spawn_props_authoritative(batch, false)
	print("[Stock] %s: %d crate(s) of %s put on the shelves (stock)" % [depot.name, batch.size(), good])


## The spawn of a crate holding [param content] on slot [param idx] of [param shelf], delivered to
## [param depot_uuid] (CargoDepot.server_stock_ore spawns its crates with it too).
static func crate_spawn(shelf: Shelf, idx: int, content: Dictionary, depot_uuid: String) -> Dictionary:
	var c := content.duplicate()
	c["delivered_to"] = depot_uuid
	var slot: Vector3 = shelf.shelf_slots[idx]
	var box: Dictionary = SpawnCatalog.entry(CRATE_CATALOG_KEY)
	return {
		"type": str(box["type"]),
		"uuid": UUID_UTIL.v4(),
		"position": {"x": slot.x, "y": slot.y, "z": slot.z},
		"rotation": {"x": 0.0, "y": Shelf.SLOT_YAW, "z": 0.0},
		"scenename": str(box["scene"]).trim_prefix("res://"),
		"parent_id": shelf.uuid,
		"content": c,
	}


## A crate of [param good] as the gold chain packs it (SpawnCatalog's test crate), its owner the warehouse's.
static func _new_content(good: String, owner: Dictionary, fill: float = 1.0) -> Dictionary:
	var kind := CrateContent.KIND_INGOT if good.begins_with(CrateContent.INGOT_GOOD_PREFIX) else CrateContent.KIND_CRUSHED
	var plate := WarehouseOwner.plate_owner(owner) if not owner.is_empty() else CrateContent.OWNER_ARES
	var content := SpawnCatalog.test_crate({"crate": kind}, "", plate, fill)
	if not owner.is_empty():
		content["owner_type"] = str(owner.get("type", ""))
		content["owner_id"] = str(owner.get("id", ""))
	return content


## Leave [param depot] alone for HOLD_S: crates spawned on its shelves are on their way, and its stock
## may already count them (CargoDepot.server_stock_ore credits it at once).
static func hold_off(depot: Node) -> void:
	depot.set_meta(HOLD_META, Time.get_ticks_msec() + int(HOLD_S * 1000.0))


static func _uuid_of(node: Node) -> String:
	var sync := PropSync.of(node) if node != null else null
	return str(sync.uuid) if sync != null else ""


const UUID_UTIL := preload("res://addons/uuid/uuid.gd")
