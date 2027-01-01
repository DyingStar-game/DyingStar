extends Node

## Player-state heartbeat for service-mission, pushed by the dedicated server.
##
## service-mission measures every PHYSICAL objective — `visit`, `deliver_material`, `transport`,
## `transport_passenger` — and matches a mission's availability `zones[]` against this store
## ([code]PUT /api/internal/missions/player-states[/code]). It reads nothing else: not Social's
## presence, not the game's props. That is what makes a mission independent of the server sharding:
## a place is measured from the BODY named by `scene` (see [method GameServer.mission_place_of]),
## which is a frame that rides along with that body whether it is orbiting or spinning — and which
## reads the same number before and after a hand-over, so the same spot measures the same wherever
## the body happens to be simulated.
##
## Three rules this node exists to enforce, each of them a bug otherwise:
##
##  1. **The seat flags are STORED, never re-derived.** [code]onFoot[/code] / [code]passenger[/code]
##     are read off the tree exactly once, when the player becomes live ([method on_player_live],
##     called from [method GameServer._register_player] AFTER the re-seat), and after that only
##     flipped by the explicit seat hooks. Reading [code]_seat_node[/code] while building a payload
##     would be wrong: [method GameServer._unseat_for_transfer] nulls it on every zone crossing,
##     which is a hand-over rather than a player getting out — it would complete every passenger
##     mission at every border.
##  2. **Every live player is re-pushed on EVERY tick**, not only the ones whose state moved. The
##     service expires a state after 30 s and treats it as "outside every zone", fail-closed. A
##     player standing still past the TTL would otherwise silently vanish from the mission list: the
##     store feeds availability zones too, so this is not only about objectives.
##  3. **The place is ONE frame, shared with service-social.** [method GameServer.mission_place_of]
##     owns it: measured from the body named by `scene`, so it cannot drift with that body's orbit or
##     its daily turn. service-social's presence is the SAME frame — one place, one convention across
##     the game — and this file only flattens it into the shape the mission schema wants (a POI's
##     x/y/z are stored in that frame too, so the service can compare the two directly).
##
## Dormant by default, exactly like [SocialHeartbeat]: without a url or a service identity the whole
## thing is a clean no-op. It is the server's own service-account traffic ([ServiceAuth], client
## credentials), never a player token. Secrets are never logged.

## The server-side helpers this autoload calls, loaded on use and never named by class: an autoload that
## names a gameplay class compiles and loads most of the game at boot, before its first frame (2026-11-19).
const MACHINE_BREAKDOWNS_SCRIPT := "res://server/machine_breakdowns.gd"
const INFRA_DAMAGES_SCRIPT := "res://server/infra_damages.gd"
const REPAIR_MISSION_SCRIPT := "res://server/repair_mission.gd"
const INSPECTION_GROUND_SCRIPT := "res://server/inspection_ground.gd"
const VILLAGE_CROWDS_SCRIPT := "res://server/village_crowds.gd"
const LAW_WATCH_SCRIPT := "res://server/law_watch.gd"
## Planet.GROUP, spelt out for the same reason (test_boot_light_autoloads checks they agree).
const PLANET_GROUP := &"planet"
const HTTP_CLIENT := preload("res://ui/services/http_client.gd")

## Seconds between two full re-pushes. The service expires a state after 30 s, so one beat of slack
## absorbs a single failed call without every standing player dropping out of their mission list.
const INTERVAL_S: float = 10.0
## Seconds between two looks for a move ordered from the admin map (PlayerMoves): short, someone waits for it.
const MOVES_INTERVAL_S: float = 3.0
const PLAYER_MOVES_SCRIPT := "res://server/player_moves.gd"
## Seconds between two reports of what this server holds to the admin map (MapReport).
const MAP_INTERVAL_S: float = 20.0
const MAP_REPORT_SCRIPT := "res://server/map_report.gd"
## Seconds between two looks at the simulator's inspection sites to lay on the ground (InspectionGround),
## and before the first, once the planets are there: sites are made once per village, rarely one waits.
const GROUND_INTERVAL_S: float = 300.0
const GROUND_FIRST_S: float = 45.0
## How often the simulator is asked the crowd of the villages this server holds (s). Its figures move once a step of
## its clock (an hour of game), and the crowd on a grid, so a minute is quick enough and a village woken meanwhile
## waits at most that.
const CROWD_INTERVAL_S: float = 60.0
## How soon (s) a village that just woke on this server asks for its crowd (request_crowd_sync), instead of waiting for
## the next minute: without it, the first minute near a village has a crowd to draw and no body to bump into.
const CROWD_SOON_S: float = 3.0
## How often the simulator is told the machines loaded and asked which are broken down (s).
const BREAKDOWN_INTERVAL_S: float = 60.0
## How often the simulator is told the objects damaged, repaired and gone, and asked which reports are open
## (s); a blow that took an object under the threshold asks sooner (request_damage_sync).
const DAMAGE_INTERVAL_S: float = 60.0
## How soon (s) after such a blow: the blows of one crash come together.
const DAMAGE_SOON_S: float = 5.0
## How often the laws of the villages this server holds are read (s): a law begins a few minutes after it is written.
const LAWS_INTERVAL_S: float = 60.0
## How often the players of those villages are measured against them (s).
const LAW_WATCH_INTERVAL_S: float = 1.0
## Request timeout, shorter than the beat so a hung call can never overlap the next one.
const TIMEOUT_S: float = 3.0
## The schema's `maxItems` on the batch array: a roster larger than this is sent in several calls,
## never truncated, since a dropped tail is players invisible to their own missions.
const MAX_BATCH: int = 500
## How far a player must drift (metres) before a hook-triggered push is worth one. Below this it is
## noise; above it the 10 s tick would have caught it anyway.
const PLACE_EPSILON_M: float = 2.0
## Environment override for the mission base url (the chart/kube way). Wins over server.ini.
const ENV_URL: String = "MISSION_API_URL"
## Base url when neither the environment nor server.ini says otherwise: the in-cluster gateway.
const DEFAULT_URL: String = "http://services.dyingstar.local/mission"
## server.ini section and key holding the base url. `url=""` there disables the heartbeat even
## when auth is configured.
const INI_SECTION: String = "mission"
const INI_KEY_URL: String = "url"
## Same, for service-inventory: this node also writes the goods a player physically carries, which
## the mission service then measures. Inventory stays the OWNER of that quantity — see
## [method credit_mined] and the note on [method set_carried] about why two numbers answer two
## different questions.
const ENV_INVENTORY_URL: String = "INVENTORY_API_URL"
const INI_KEY_INVENTORY_URL: String = "inventory_url"
const DEFAULT_INVENTORY_URL: String = "http://service-inventory:3000"
## The universe simulator's internal API: it buys the goods a player shelves that no mission of theirs
## counted (services ADR 0016). `[mission] usim_url` in server.ini, or USIM_API_URL.
const ENV_USIM_URL: String = "USIM_API_URL"
const INI_KEY_USIM_URL: String = "usim_url"
const DEFAULT_USIM_URL: String = "http://service-universesimulator:9600"
## The law service's internal API (LawWatch). `[mission] law_url` in server.ini, or LAW_API_URL; "" there: no laws.
const ENV_LAW_URL: String = "LAW_API_URL"
const INI_KEY_LAW_URL: String = "law_url"
const DEFAULT_LAW_URL: String = "http://service-law:3000"
## A call keyed on a move (a goods move, the sale that follows it) is tried this many times, this long
## apart (s): the services answer a key they have seen with what they did the first time, so an attempt
## whose answer was lost costs nothing to ask again.
const KEYED_ATTEMPTS: int = 3
const KEYED_RETRY_S: float = 2.0
## The holder kind this node writes under. Only a player can be the server's own actor: a crate of
## How long (ms) a player who left is remembered as gone (forget): longer than any answer still on its way.
const GONE_KEPT_MS: int = 600_000
## ore credited to a corporation is the corporation's good, not the miner stepping on the pedal.
const PLAYER_HOLDER: String = "player"
## service-inventory's goods vocabulary for mined ore: a mineral id prefixed with this.
const MINERAL_GOOD_PREFIX: String = "ore."

var _url: String = ""
var _inventory_url: String = ""
var _usim_url: String = ""
var _law_url: String = ""
var _http: HTTPRequest = null
var _client: HttpClient = null
var _law_client: HttpClient = null
var _timer: Timer = null

## player uuid -> {onFoot: bool, passenger: bool}. The authority for the two seat flags: set when
## the player becomes live, flipped by the seat hooks, never read back off the node.
var _seat: Dictionary = {}
## player uuid -> their body, for the moves ordered from the admin map.
var _bodies: Dictionary = {}
var _moving := false
## player uuid -> {goodType: quantity}. What this player physically has with them RIGHT NOW (in hand,
## or in a bay of the vehicle they are in) — NOT what they own. The owning quantity is
## service-inventory's `carried` column and answers to `available`; the two answer different
## questions and drift on purpose whenever a truck changes hands.
var _carried: Dictionary = {}
## player uuid -> the exact entry the service last accepted, so a hook-triggered push can tell a
## change from a restatement.
var _sent: Dictionary = {}
## player uuid -> ticks msec they left at (forget), for GONE_KEPT_MS or until they are live again.
var _gone: Dictionary = {}

## One flush at a time: HTTPRequest serves a single request, and a flush is a chain of them.
var _flush_running: bool = false
## Set when a hook asked for a flush while one was in flight: it may predate that change.
var _flush_again: bool = false
## Last failure code, for an edge-triggered warning: say it when it CHANGES, not every 10 s.
var _last_error: String = ""
## The dormant reason last said out loud, so a fixed/unchanged credential prints nothing twice.
var _dormant_noted: String = ""
## How many machines were broken at the last look, so the line only prints when it changes.
var _broken_reported: int = -1
var _damages_reported: int = -1
var _crowd_sync_soon := false  # a crowd sync is due CROWD_SOON_S after a village woke
var _crowd_syncing := false
var _damage_sync_soon := false  # a sync is due DAMAGE_SOON_S after a blow
var _damage_syncing := false  # one runs: its calls await the services
## How many states the last accepted flush carried, so the line only prints when it changes.
var _last_reported: int = -1


func _ready() -> void:
	_load_config()
	# The HTTPRequest must live in the tree (parented here = polled by the engine) or
	# request_completed never fires — see ui/services/http_client.gd and addons/dyingstar.
	_http = HTTPRequest.new()
	_http.timeout = TIMEOUT_S
	add_child(_http)
	_client = HTTP_CLIENT.new(_http)
	# The laws have their own: a client sends one call at a time, and theirs come every second.
	var law_http := HTTPRequest.new()
	law_http.timeout = TIMEOUT_S
	add_child(law_http)
	_law_client = HTTP_CLIENT.new(law_http)
	_timer = Timer.new()
	_timer.wait_time = INTERVAL_S
	_timer.autostart = true
	_timer.timeout.connect(_on_timer)
	add_child(_timer)
	_every(MOVES_INTERVAL_S, _take_moves)
	_every(MAP_INTERVAL_S, _report_map)
	get_tree().create_timer(GROUND_FIRST_S).timeout.connect(_lay_inspection_sites)
	var ground := Timer.new()
	ground.wait_time = GROUND_INTERVAL_S
	ground.autostart = true
	ground.timeout.connect(_lay_inspection_sites)
	add_child(ground)
	var breakdowns := Timer.new()
	breakdowns.wait_time = BREAKDOWN_INTERVAL_S
	breakdowns.autostart = true
	breakdowns.timeout.connect(_sync_breakdowns)
	add_child(breakdowns)
	var crowds := Timer.new()
	crowds.wait_time = CROWD_INTERVAL_S
	crowds.autostart = true
	crowds.timeout.connect(_sync_crowds)
	add_child(crowds)
	var damages := Timer.new()
	damages.wait_time = DAMAGE_INTERVAL_S
	damages.autostart = true
	damages.timeout.connect(_sync_damages)
	add_child(damages)
	var laws := Timer.new()
	laws.wait_time = LAWS_INTERVAL_S
	laws.autostart = true
	laws.timeout.connect(_read_laws)
	add_child(laws)
	var law_watch := Timer.new()
	law_watch.wait_time = LAW_WATCH_INTERVAL_S
	law_watch.autostart = true
	law_watch.timeout.connect(_watch_laws)
	add_child(law_watch)


func _load_config() -> void:
	_url = OS.get_environment(ENV_URL).strip_edges()
	_inventory_url = OS.get_environment(ENV_INVENTORY_URL).strip_edges()
	_usim_url = OS.get_environment(ENV_USIM_URL).strip_edges()
	_law_url = OS.get_environment(ENV_LAW_URL).strip_edges()
	var config := ConfigFile.new()
	var loaded: bool = config.load("server.ini") == OK
	if _url == "":
		_url = str(config.get_value(INI_SECTION, INI_KEY_URL, DEFAULT_URL)).strip_edges() if loaded \
				else DEFAULT_URL
	if _inventory_url == "":
		_inventory_url = str(config.get_value(INI_SECTION, INI_KEY_INVENTORY_URL,
				DEFAULT_INVENTORY_URL)).strip_edges() if loaded else DEFAULT_INVENTORY_URL
	if _usim_url == "":
		_usim_url = str(config.get_value(INI_SECTION, INI_KEY_USIM_URL, DEFAULT_USIM_URL)).strip_edges() \
				if loaded else DEFAULT_USIM_URL
	if _law_url == "":
		_law_url = str(config.get_value(INI_SECTION, INI_KEY_LAW_URL, DEFAULT_LAW_URL)).strip_edges() \
				if loaded else DEFAULT_LAW_URL
	_law_url = _law_url.rstrip("/")
	_url = _url.rstrip("/")
	_inventory_url = _inventory_url.rstrip("/")
	_usim_url = _usim_url.rstrip("/")


## True when a flush may run: this process is the game server, with an url to call and a service
## identity to call it with.
func _is_active() -> bool:
	return GameOrchestrator.is_server() and _url != "" and ServiceAuth.is_configured()


## Same, for the goods side: writing `carried` needs its own url, and a deployment that pushes
## player-states without an inventory would otherwise mint goods into the void.
func _carried_is_active() -> bool:
	return GameOrchestrator.is_server() and _inventory_url != "" and ServiceAuth.is_configured()


# ── Hooks: the game server is the only writer ───────────────────────────────────────────────────

## A player became LIVE here: they joined, or a hand-over woke them in
## [method GameServer.activate_object]. Both paths run through [method GameServer._register_player],
## which re-seats a seated hand-over BEFORE this is called — so the seat read here is the one the
## player actually landed in, not the dormant body's.
func on_player_live(player_id: String, node: Node3D) -> void:
	_gone.erase(player_id)  # back: what is read of them is theirs again
	if not _accepts(player_id, node):
		return
	_seat[player_id] = seat_state_of(node)
	_bodies[player_id] = node
	_request_flush()


## The player sat down. [param driver] is the seat's own answer, read by the caller from the seat
## it just entered — never guessed here, so this file needs no knowledge of VehicleSeat.
func on_player_seated(player_id: String, driver: bool) -> void:
	if not _is_active():
		return
	_seat[player_id] = {"onFoot": false, "passenger": not driver}
	_request_flush()


## The player got OUT of the seat: a real disembark, told by the exit handler after it re-read the
## seat (see [method on_player_live] on why that distinction matters). NOT the zone hand-over, which
## frees the body instead and goes through [method forget].
func on_player_dismounted(player_id: String) -> void:
	if not _is_active():
		return
	_seat[player_id] = {"onFoot": true, "passenger": false}
	_request_flush()


## A player left this server for good: clean quit, or a hand-over freeing the body here. Their state
## must not linger — the next server pushes their own.
func forget(player_id: String) -> void:
	_bodies.erase(player_id)
	_seat.erase(player_id)
	_carried.erase(player_id)
	_sent.erase(player_id)
	# An answer still on its way for them (a carried read-back, a batch of states) is not to write them
	# back: it did, and the entry stayed for good -- pushed as what they carry if they came back.
	var now: int = Time.get_ticks_msec()
	for id: String in _gone.keys():
		if now - int(_gone[id]) > GONE_KEPT_MS:
			_gone.erase(id)
	_gone[player_id] = now
	if _is_active():
		load(LAW_WATCH_SCRIPT).forget_player(player_id)


## What this player physically has with them, as {goodType: quantity}. A full snapshot, not a delta:
## the service reads it as one. [method credit_mined] and friends keep this in step with the
## inventory on their own; call it only for a carrier the inventory does not track.
func set_carried(player_id: String, carried: Dictionary) -> void:
	if not _is_active():
		return
	var clean := sanitize_carried(carried)
	if _carried.get(player_id, {}) == clean:
		return
	_carried[player_id] = clean
	_request_flush()


## Goods that appeared in the world: the mining depot packed a crate out of the ore it refined.
## service-inventory CREATES them (`quantity += units`, `carried += units`).
##
## ⚠️ This is the one call that MINTS goods, which is why it lives here and never on a player
## route: a player able to send it could hand themselves ore at will. The game server is the world
## authority, it is the only thing that knows a crate was really filled, and it acts under
## [ServiceAuth] rather than a player's token.
func credit_mined(player_id: String, good_type: String, units: int) -> void:
	_carried_delta(player_id, good_type, units, {})


## Goods leave the player entirely and land on [param destination] — a `Holder`, e.g.
## `{"holderType": "warehouse", "holderId": <cargo depot uuid>}` (see WarehouseDelivery). Mandatory on a
## negative delta: the service answers 422 DESTINATION_REQUIRED rather than voiding the goods.
## True when the inventory accepted it (the caller may wait for that: WarehouseDelivery does).
## [param sell]: the goods are the player's own (WarehouseDelivery.is_sellable) -- what their missions do
## not count of a drop into a warehouse is sold to the federation (services ADR 0016).
## [param seller]: who is paid, the player themselves when not named (stolen goods pay who brings them).
func drop_carried(player_id: String, good_type: String, units: int, destination: Dictionary,
		move_key: String = "", sell: bool = false, seller: String = "") -> bool:
	if not await _carried_delta(player_id, good_type, -units, {"to": destination}):
		return false
	if not sell:
		_report_goods_move(player_id, good_type, units, "drop", destination, move_key)
		return true
	if seller != "" and seller != player_id:
		_sell(seller, good_type, units, str(destination.get("holderId", "")), move_key)
		return true
	var counted: int = await _report_goods_move(player_id, good_type, units, "drop", destination, move_key)
	var surplus := sale_quantity(units, counted)
	if surplus > 0:
		_sell(player_id, good_type, surplus, str(destination.get("holderId", "")), move_key)
	return true


## What of a drop of [param units] is sold: what the player's missions did not count ([param counted],
## -1 when the mission service did not answer: nothing is sold on a guess). Pure, for the tests.
static func sale_quantity(units: int, counted: int) -> int:
	return maxi(units - counted, 0) if counted >= 0 else 0


## Sell [param units] of [param good_type] shelved in [param warehouse_id] to the federation, for
## [param player_id]: it pays them at the market price and tells them. Keyed on the drop, paid once.
## Detached, said once on failure.
func _sell(player_id: String, good_type: String, units: int, warehouse_id: String, move_key: String) -> void:
	if move_key == "" or warehouse_id == "" or _usim_url == "" or not _is_active():
		return
	var result := await _keyed_post(true, _usim_url, "/warehouse-sales", {
		"idempotencyKey": (move_key + ":sale").right(100), "warehouseId": warehouse_id,
		"goodType": good_type, "quantity": units, "playerId": player_id,
	})
	if bool(result.get("ok", false)):
		var data: Variant = result.get("data")
		print("[Warehouse] sold %d x %s for %s: %s" % [units, good_type, player_id,
				str((data as Dictionary).get("amount", "?")) if data is Dictionary else "?"])
	else:
		# The goods are in the warehouse and the simulator may hold the sale, recorded and not paid, under
		# its key (services ADR 0017): said in full, it is money owed to a player.
		push_warning("[Warehouse] sale of %d x %s for %s NOT paid after %d tries (%s), key %s" % [units, good_type,
				player_id, KEYED_ATTEMPTS, str(result.get("error", "ERROR")), (move_key + ":sale").right(100)])


## POST [param body] to [param path], a call keyed on a move: tried again while it fails for a reason
## another try may cure (worth_retrying).
func _keyed_post(active: bool, base_url: String, path: String, body: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for attempt: int in KEYED_ATTEMPTS:
		result = await _internal(active, base_url, HTTPClient.METHOD_POST, path, body)
		if bool(result.get("ok", false)) or not worth_retrying(result) or attempt == KEYED_ATTEMPTS - 1:
			break
		await get_tree().create_timer(KEYED_RETRY_S).timeout
	return result


## Whether a failed call ([param result], an HttpClient answer) may pass on another try: the service was
## not reached, answered a server error (one of its own calls failed), or is still at it. A request it
## refused (4xx) will be refused again. Pure, for the tests.
static func worth_retrying(result: Dictionary) -> bool:
	var status := int(result.get("status", 0))
	return status == 0 or status >= 500 or str(result.get("error", "")) == "SALE_IN_PROGRESS"


## Goods move from a stock the player has access to into their hands. The service re-reads
## [param source]'s AVAILABLE stock, so it is the authority on whether the load was affordable.
## True when it accepted the load.
func load_carried(player_id: String, good_type: String, units: int, source: Dictionary,
		move_key: String = "") -> bool:
	if not await _carried_delta(player_id, good_type, units, {"from": source}):
		return false
	_report_goods_move(player_id, good_type, units, "load", source, move_key)
	return true


## Goods move between [param player_id]'s hands and [param warehouse] outside any mission: stolen from it
## ([param units] > 0), or given back (< 0). True when the inventory accepted it.
func move_unreported(player_id: String, good_type: String, units: int, warehouse: Dictionary) -> bool:
	return await _carried_delta(player_id, good_type, units, {"from" if units > 0 else "to": warehouse})


## Tell the mission service that goods really moved between [param player_id] and a warehouse — a
## crate shelved in a cargo depot or taken off a shelf: what its `via: warehouse` objectives count.
## Only after the inventory accepted the move, and only for a warehouse with a [param move_key]
## (unique per move, so a retry counts once). Detached, said once on failure, like the rest.
## Returns how much of the move the player's missions counted, -1 when it was not told or not answered.
func _report_goods_move(player_id: String, good_type: String, units: int, direction: String,
		holder: Dictionary, move_key: String) -> int:
	if move_key == "" or str(holder.get("holderType", "")) != "warehouse" or not _is_active():
		return -1
	var result := await _keyed_post(_is_active(), _url, "/missions/goods-moves", {
		"playerId": player_id, "goodType": good_type, "quantity": units, "direction": direction,
		"warehouseId": str(holder.get("holderId", "")), "key": move_key,
	})
	if not bool(result.get("ok", false)):
		_note_error(str(result.get("error", "ERROR")), "goods-moves", false)
		return -1
	var answer: Variant = result.get("data")
	# A mission service that does not say (an older one), or could not tell (null: inventory was down):
	# not told, so nothing is sold on a guess.
	var counted: Variant = (answer as Dictionary).get("counted") if answer is Dictionary else null
	return int(counted) if counted != null else -1


## One call to the mission service's internal API ([param path] under /api/internal) under the game
## server's service identity: {ok, data | error}. For the turn-in at a kiosk and the goods moves.
func mission_internal(method: HTTPClient.Method, path: String, body: Variant) -> Dictionary:
	return await _internal(_is_active(), _url, method, path, body)


## The same, for the universe simulator's internal API.
func usim_internal(method: HTTPClient.Method, path: String, body: Variant) -> Dictionary:
	return await _internal(_usim_url != "" and _is_active(), _usim_url, method, path, body)


func _every(seconds: float, what: Callable) -> void:
	var timer := Timer.new()
	timer.wait_time = seconds
	timer.autostart = true
	timer.timeout.connect(what)
	add_child(timer)


## Say what this server holds (zones, caves) to the admin map.
func _report_map() -> void:
	if _usim_url != "" and _is_active():
		await load(MAP_REPORT_SCRIPT).sync(usim_internal, NetworkOrchestrator.network_agent)


## Carry out the moves ordered from the admin map for the players this server holds.
func _take_moves() -> void:
	if _usim_url == "" or not _is_active() or _moving:
		return
	_moving = true
	await load(PLAYER_MOVES_SCRIPT).sync(usim_internal, _bodies)
	_moving = false


## Tell the simulator the machines loaded and take which are broken down (services ADR 0020).
func _sync_breakdowns() -> void:
	if _usim_url == "" or not _is_active():
		return
	var broken: int = await load(MACHINE_BREAKDOWNS_SCRIPT).sync(usim_internal, get_tree())
	if broken != _broken_reported:
		_broken_reported = broken
		print("[Breakdown] %d machine(s) broken down" % broken)


## Ask the simulator the crowd of the villages this server holds (VillageCrowds), and have those whose crowd
## changed replicate it (PoiVillages.server_crowd_tick): the clients and the server then draw and collide with the
## same citizens, and the only traffic is a village's two properties when its crowd really changed.
func _sync_crowds() -> void:
	if _usim_url == "" or not _is_active() or _crowd_syncing:
		return
	_crowd_syncing = true
	var changed: Array = await load(VILLAGE_CROWDS_SCRIPT).sync_tree(usim_internal, get_tree())
	_crowd_syncing = false
	if changed.is_empty():
		return
	for village: Node in get_tree().get_nodes_in_group(&"poi_villages"):
		village.server_crowd_tick()


## A village woke on this server: its crowd is asked CROWD_SOON_S later (once, whatever the number of villages that woke
## in between), not at the next minute's beat.
func request_crowd_sync() -> void:
	if _crowd_sync_soon or not is_inside_tree():
		return
	_crowd_sync_soon = true
	get_tree().create_timer(CROWD_SOON_S).timeout.connect(func() -> void:
		_crowd_sync_soon = false
		_sync_crowds())


## Tell the simulator the damaged objects soon (InfraDamages, services ADR 0022): once, DAMAGE_SOON_S from the
## first ask, whatever asks in between.
func request_damage_sync() -> void:
	if _damage_sync_soon or not is_inside_tree():
		return
	_damage_sync_soon = true
	get_tree().create_timer(DAMAGE_SOON_S).timeout.connect(func() -> void:
		_damage_sync_soon = false
		_sync_damages())


## Tell the simulator the objects damaged, repaired and gone, and take the reports open (services ADR 0022).
## One at a time: a sync asked while one runs is the next one's.
func _sync_damages() -> void:
	if _usim_url == "" or not _is_active() or _damage_syncing:
		return
	_damage_syncing = true
	var confirm := Callable(load(REPAIR_MISSION_SCRIPT), "confirm")
	var open: int = await load(INFRA_DAMAGES_SCRIPT).sync(usim_internal, confirm, get_tree())
	_damage_syncing = false
	if open != _damages_reported:
		_damages_reported = open
		print("[InfraDamages] %d damaged object(s) reported" % open)


## The law service's internal API.
func law_internal(method: HTTPClient.Method, path: String, body: Variant) -> Dictionary:
	return await _internal(_law_url != "" and _is_active(), _law_url, method, path, body, _law_client)


## Read the laws in force in the villages this server holds (LawWatch).
func _read_laws() -> void:
	if _law_url != "" and _is_active():
		load(LAW_WATCH_SCRIPT).refresh(law_internal, get_tree())


## Measure the players against them, and tell the service the offences begun and over.
func _watch_laws() -> void:
	var agent: Node = _game_server()
	if _law_url == "" or not _is_active() or agent == null:
		return
	var watch: GDScript = load(LAW_WATCH_SCRIPT)
	watch.watch(agent.get("players_list"), get_tree(), Globals.reference_time())
	watch.flush(law_internal)


## Lay on the ground the inspection sites the simulator made since the last look (services ADR 0019).
func _lay_inspection_sites() -> void:
	if _usim_url == "" or not _is_active():
		return
	var laid: int = await load(INSPECTION_GROUND_SCRIPT).lay(usim_internal, get_tree().get_nodes_in_group(PLANET_GROUP))
	if laid > 0:
		print("[InspectionGround] %d site(s) laid on the ground" % laid)


## The same, for the inventory service's internal API (the warehouse behind a POI, at a turn-in).
func inventory_internal(method: HTTPClient.Method, path: String, body: Variant) -> Dictionary:
	return await _internal(_carried_is_active(), _inventory_url, method, path, body)


func _internal(active: bool, base_url: String, method: HTTPClient.Method, path: String,
		body: Variant, client: HttpClient = _client) -> Dictionary:
	if not active:
		return {"ok": false, "error": "NOT_CONFIGURED"}
	var headers: PackedStringArray = await ServiceAuth.authorization_header()
	if headers.is_empty():
		return {"ok": false, "error": "NO_SERVICE_TOKEN"}
	return await client.request(method, "%s/api/internal%s" % [base_url, path], headers, body)


## One `POST .../stacks/{goodType}/carried`. [param counterparty] is empty for a mining credit, and
## carries the `from` / `to` half otherwise. Detached: the caller (a depot, an interface) is not
## waiting on it, and the service owns the outcome either way.
##
## A failure is said ONCE and never retried in a loop: the delta has already been lost server-side,
## so replaying it would either double-credit or fight the player's next real action.
##
## True when the inventory accepted the move.
func _carried_delta(player_id: String, good_type: String, delta: int,
		counterparty: Dictionary) -> bool:
	if not _carried_is_active() or delta == 0 or good_type == "" or player_id == "":
		return false
	var body := {"goodType": good_type, "delta": delta}
	body.merge(counterparty)
	var headers: PackedStringArray = await ServiceAuth.authorization_header()
	if headers.is_empty():
		_note_error("NO_SERVICE_TOKEN", "carried", false)
		return false
	var result: Dictionary = await _client.request(HTTPClient.METHOD_POST,
			_carried_url(player_id, good_type), headers, body)
	if not bool(result.get("ok", false)):
		_note_error(str(result.get("error", "ERROR")), "carried %s %+d" % [good_type, delta], false)
		return false
	_note_error("", "carried")
	# The write answers a Stack, which carries no `carried`: the new figure is whatever the service
	# says it is, so it is read back rather than computed from the delta we just sent.
	await _read_carried(player_id, good_type)
	return true


## Re-read one player's carried quantity for one good and adopt it as the truth.
func _read_carried(player_id: String, good_type: String) -> void:
	var headers: PackedStringArray = await ServiceAuth.authorization_header()
	if headers.is_empty():
		return
	var result: Dictionary = await _client.request(HTTPClient.METHOD_GET,
			"%s/api/internal/holders/%s/%s/stacks/%s" % [_inventory_url, PLAYER_HOLDER,
			player_id.uri_encode(), good_type.uri_encode()], headers, null)
	if not bool(result.get("ok", false)):
		_note_error(str(result.get("error", "ERROR")), "carried read", false)
		return
	_adopt_carried(player_id, good_type, int(carried_of(result.get("data"))))


func _carried_url(player_id: String, good_type: String) -> String:
	return "%s/api/internal/holders/%s/%s/stacks/%s/carried" % [_inventory_url, PLAYER_HOLDER,
		player_id.uri_encode(), good_type.uri_encode()]


## [param view] is a StackView; its `carried` is the authoritative physical quantity. An unreadable
## answer reads as 0, which is the safe direction: the player owns less than they should, never more.
static func carried_of(view: Variant) -> int:
	if not (view is Dictionary):
		return 0
	var carried: Variant = (view as Dictionary).get("carried", 0)
	return int(carried) if carried is int or carried is float else 0


## Write one good's quantity into [member _carried] and push if that moved anything.
func _adopt_carried(player_id: String, good_type: String, units: int) -> void:
	if _gone.has(player_id):
		return  # they left while the inventory answered
	var entry: Dictionary = (_carried.get(player_id, {}) as Dictionary).duplicate()
	if units > 0:
		entry[good_type] = units
	else:
		entry.erase(good_type)
	if entry == _carried.get(player_id, {}):
		return
	_carried[player_id] = entry
	_request_flush()


## The service's goods name for a mineral id ("gold" -> "ore.gold"). An empty or inert id yields "",
## which every caller refuses rather than crediting goods to "ore.".
static func good_type_for_mineral(mineral_id: String) -> String:
	var clean := mineral_id.strip_edges()
	return "" if clean == "" else MINERAL_GOOD_PREFIX + clean



## Push now, so a change is measured in a second instead of at the next tick. Only what actually
## changed goes out: the timer's full refresh is what guarantees no state goes stale, and a hook
## has no reason to restate forty standing players.
func _request_flush() -> void:
	if _flush_running:
		# A tick already asked for everything; remember that the follow-up must be a full one too.
		_flush_again = true
		return
	_run_flush(false)


func _on_timer() -> void:
	if _flush_running:
		_flush_again = true
		return
	_run_flush(true)


func _accepts(player_id: String, node: Node3D) -> bool:
	return _is_active() and player_id != "" and node != null and is_instance_valid(node)


# ── Flush ──────────────────────────────────────────────────────────────────────────────────────

## The flush body, guarded so the timer and the hooks can never interleave on the one HTTPRequest.
func _run_flush(force: bool) -> void:
	if not _is_active():
		_note_dormant()
		return
	_flush_running = true
	await _flush(force)
	_flush_running = false
	if _flush_again:
		_flush_again = false
		_run_flush(true)


func _flush(force: bool) -> void:
	var entries := _entries_to_send(force)
	if entries.is_empty():
		return
	var sent := 0
	var index := 0
	while index < entries.size():
		var chunk: Array = entries.slice(index, mini(index + MAX_BATCH, entries.size()))
		index += chunk.size()
		if await _send_chunk(chunk):
			sent += chunk.size()
	# A rejected tail is players invisible to their own missions, and nothing anywhere would say so.
	if sent != entries.size():
		_note_error("PARTIAL_BATCH", "player-states (%d/%d)" % [sent, entries.size()])


## The entries to push. [param force] is the timer's: the whole live roster, because a state the
## service considers stale has dropped out of every zone. Without it, only what changed since the
## last accepted push — which is what a hook-triggered flush wants.
func _entries_to_send(force: bool) -> Array:
	var agent = _game_server()
	if agent == null:
		return []
	var out: Array = []
	for player_id: Variant in agent.players_list.keys():
		var node: Variant = agent.players_list[player_id]
		if not is_instance_valid(node) or bool(node.get("is_npc")):
			continue
		var id: String = str(player_id)
		var entry := build_entry(id, place_of(node), _seat.get(id, {}), _carried.get(id, {}))
		if force or _needs_push(_sent.get(id, {}), entry):
			out.append(entry)
	return out


## Whether [param entry] is worth a push: anything the last accepted entry did not already say.
static func _needs_push(sent: Dictionary, entry: Dictionary) -> bool:
	if sent.is_empty():
		return true
	if sent.get("onFoot", true) != entry.get("onFoot", true):
		return true
	if sent.get("passenger", false) != entry.get("passenger", false):
		return true
	if sent.get("carried", {}) != entry.get("carried", {}):
		return true
	return place_moved(sent.get("place", null), entry.get("place", null))


## One batch of at most [constant MAX_BATCH] states. Returns whether the service took it, and only
## then records it as sent: a failed batch has to be retried, not remembered as delivered.
func _send_chunk(chunk: Array) -> bool:
	var headers: PackedStringArray = await ServiceAuth.authorization_header()
	if headers.is_empty():
		_note_error("NO_SERVICE_TOKEN", "player-states")
		return false
	var result: Dictionary = await _client.request(HTTPClient.METHOD_PUT,
			"%s/api/internal/missions/player-states" % _url, headers, {"players": chunk})
	if not bool(result.get("ok", false)):
		_note_error(str(result.get("error", "ERROR")), "player-states")
		return false
	_note_error("", "player-states")
	for entry: Dictionary in chunk:
		if not _gone.has(str(entry.get("playerId", ""))):  # left while the batch was on its way
			_sent[str(entry.get("playerId", ""))] = entry
	_note_sent(chunk.size(), _updated_count(result))
	return true


## Record that [param size] states went out and [param updated] is how many the service says it
## took. The two are different questions: the size is what we sent, the count is what the service
## kept, and a gap between them is players missing from their own mission zones with nothing else
## saying so. -1 means the answer carried no count, which is not a gap.
func _note_sent(size: int, updated: int) -> void:
	if size != _last_reported:
		_last_reported = size
		print("[MissionHeartbeat] player-states OK (%d)" % size)
	if updated >= 0 and updated != size:
		# The whole text in brackets: `%` binds tighter than `+`, and formatted the second half alone, which
		# has no placeholder -- an error in place of the warning.
		push_warning(("[MissionHeartbeat] player-states accepted %d of %d — those players are missing "
				+ "from their mission zones") % [updated, size])


## The service's `updated` count, or -1 when the answer does not carry a readable one.
static func _updated_count(result: Dictionary) -> int:
	var data: Variant = result.get("data")
	if not (data is Dictionary):
		return -1
	var updated: Variant = (data as Dictionary).get("updated")
	return int(updated) if updated is int or updated is float else -1


# ── Payload: static and pure, so a test pins the shape without a tree ──────────────────────────

## One [code]PlayerStateEntry[/code] — exactly the object the openapi schema accepts.
##
## [param place] is already flattened to {system, scene, x, y, z}: the mission schema's Place is
## FLAT, unlike Social's {system, scene, position:{x,y,z}} that the very same coordinates come
## from, so it cannot be forwarded as-is. Null means "not known", which the service reads as
## outside every zone — the honest answer, whereas a zeroed coordinate would read as the origin and
## could match a POI sitting on it.
static func build_entry(player_id: String, place: Variant, seat: Dictionary,
		carried: Dictionary) -> Dictionary:
	return {
		"playerId": player_id,
		"place": place,
		"onFoot": bool(seat.get("onFoot", true)),
		"passenger": bool(seat.get("passenger", false)),
		"carried": carried,
	}


## Whether [param value] is a number at all. A null is not a number, and this is the family of bug
## that cost an hour: `float(null)` has no constructor, and a service serialising SQL NULL as JSON
## null reached it once (a POI with no radius). Every coordinate read from data this file does not
## itself build goes through here or through [method coordf].
static func is_number(value: Variant) -> bool:
	return value is float or value is int


## [param value] as a float, or 0.0 when it is not one — never a crash, and never a warning nobody
## would see either.
static func coordf(value: Variant) -> float:
	if value is float:
		return value
	return float(value) if value is int else 0.0


## [param location] is a [SocialHeartbeat.build_location] answer; this is its mission twin.
## Empty when the answer carries no position: there is no place to report, and inventing one would
## be worse than reporting none (see [method build_entry] on why an origin is never the answer).
##
## Also empty when a coordinate is unreadable (null, a string): a place with a hole in it is not a
## place at zero — an origin is a real spot a POI can sit on, which is exactly how a body
## mid-transfer would satisfy a `visit` aimed at one.
static func build_place(location: Dictionary) -> Dictionary:
	var position: Variant = location.get("position")
	if not (position is Dictionary):
		return {}
	var coords: Dictionary = position as Dictionary
	if not (is_number(coords.get("x")) and is_number(coords.get("y")) and is_number(coords.get("z"))):
		return {}
	return {
		"system": str(location.get("system", "")),
		"scene": str(location.get("scene", "")),
		# No default here on purpose: the guard above proved all three are numbers.
		"x": float(coords.get("x")),
		"y": float(coords.get("y")),
		"z": float(coords.get("z")),
	}


## [param node]'s mission place, or null when there is no body to read or the agent cannot say
## where it is. Asks the game server, the single owner of this frame.
static func place_of(node: Node3D) -> Variant:
	if node == null or not is_instance_valid(node):
		return null
	var agent = _game_server()
	if agent == null:
		return null
	return as_mission_place(agent.mission_place_of(node))


## The mission shape of [param location], or null when there is none.
##
## Accepts BOTH shapes the project produces on purpose, and this is not redundancy — it closed a bug
## that failed silently and completely:
##   • **flat**, `{system, scene, x, y, z}` — what [method GameServer.mission_place_of] returns;
##   • **nested**, `{system, scene, position: {x, y, z}}` — what a social presence is built as.
##
## [method place_of] used to run the flat answer through [method build_place], which looks for the
## NESTED key and, finding none, returned an EMPTY dictionary — which read as null here, and null
## means "outside every zone" to service-mission. Every player would have been pushed as belonging
## nowhere, no mission zone would ever have matched, and nothing anywhere would have said so: no
## error, no warning, no crash. A shape confusion is cheap and lethal, hence a normaliser that says
## what it is doing instead of a bare `if`.
static func as_mission_place(location: Variant) -> Variant:
	if not (location is Dictionary):
		return null
	var source := location as Dictionary
	# Already flat: x/y/z at the top is the mission shape — hand it back untouched. Detecting it by
	# the coordinates rather than by "no position key" keeps a social presence with no position
	# from being mistaken for a mission place.
	if source.has("x") or source.has("y") or source.has("z"):
		return source
	var flat := build_place(source)
	return null if flat.is_empty() else flat


## The seat state of [param node] right now: seated in a driver seat, seated as a passenger, or on
## foot. Read once, at [method on_player_live], and stored — see the header on why it is never
## re-read while a payload is built.
static func seat_state_of(node: Node3D) -> Dictionary:
	var seat: Variant = node.get("_seat_node")
	if not (seat is Node) or not is_instance_valid(seat):
		return {"onFoot": true, "passenger": false}
	var driver: bool = false
	if (seat as Node).has_method("is_driver_seat"):
		driver = bool((seat as Node).call("is_driver_seat"))
	return {"onFoot": false, "passenger": not driver}


## A {goodType: quantity} map with the empties dropped: the schema wants integers >= 0, and a
## `carried` carrying a zero would make every push differ from the last for no reason.
static func sanitize_carried(carried: Dictionary) -> Dictionary:
	var clean := {}
	for good_type: Variant in carried.keys():
		var quantity: int = int(carried[good_type])
		if quantity > 0:
			clean[str(good_type)] = quantity
	return clean


## Whether a place moved far enough to be worth a push. A body that gained or lost its place counts
## as moved; one that drifted less than [constant PLACE_EPSILON_M] does not.
static func place_moved(old: Variant, current: Variant) -> bool:
	if not (old is Dictionary) or not (current is Dictionary):
		return old != current
	var previous: Dictionary = old as Dictionary
	var now: Dictionary = current as Dictionary
	if str(previous.get("system", "")) != str(now.get("system", "")):
		return true
	if str(previous.get("scene", "")) != str(now.get("scene", "")):
		return true
	# coordf, not float(): a place can come back from outside this file (see [method
	# as_mission_place]), and a coordinate nobody built may be null.
	var was := Vector3(coordf(previous.get("x")), coordf(previous.get("y")),
			coordf(previous.get("z")))
	return was.distance_to(Vector3(coordf(now.get("x")), coordf(now.get("y")),
			coordf(now.get("z")))) > PLACE_EPSILON_M


# ── Logging ────────────────────────────────────────────────────────────────────────────────────

## Warn when the failure reason changes (including when the service recovers), stay quiet otherwise.
## [param retried] is what the message says about the next try, and it is not cosmetic: the beat
## rebuilds every state from the roster, while a goods delta is gone the moment the service
## refuses it, so promising a retry there would be a lie.
func _note_error(code: String, what: String = "", retried: bool = true) -> void:
	var key: String = "%s|%s" % [what, code]
	if key == _last_error:
		return
	_last_error = key
	if code == "":
		print("[MissionHeartbeat] %sservice calls restored" % ("%s: " % what if what != "" else ""))
		return
	push_warning("[MissionHeartbeat] %sfailed (%s) — %s" % [
		"%s: " % what if what != "" else "", code,
		"next beat retries" if retried else "not retried, the goods were NOT credited"])


## Why the heartbeat is not running, in one line — or "" when everything it needs is in place.
## Server-side only: the client runs this autoload too, and logging a dormant reason there would
## cry wolf on every player session.
func _dormant_reason() -> String:
	if not GameOrchestrator.is_server():
		return ""
	if _url == "":
		return "no url configured ([mission] url / MISSION_API_URL empty)"
	if not ServiceAuth.is_configured():
		return "no Keycloak service credentials (missing: %s)" % ", ".join(ServiceAuth.missing_config())
	return ""


## Say the heartbeat is dormant — and exactly why, once per reason. The bug this closes: a dormant
## heartbeat is indistinguishable from a working one. Nothing reaches service-mission, missions stop
## matching their zones, and nothing anywhere says why.
func _note_dormant() -> void:
	var reason := _dormant_reason()
	if reason == _dormant_noted:
		return
	_dormant_noted = reason
	if reason != "":
		push_warning(("[MissionHeartbeat] dormant: %s — player-states NOT sent, mission zones and "
				+ "physical objectives will not match") % reason)

## The server's GameServer (it has mission_place_of), or null on a client and in the tests. Not named
## by its class: an autoload that names GameServer compiles and loads most of the game at boot
## (2026-11-19).
static func _game_server() -> Node:
	var agent: Node = NetworkOrchestrator.network_agent
	return agent if agent != null and agent.has_method(&"mission_place_of") else null
