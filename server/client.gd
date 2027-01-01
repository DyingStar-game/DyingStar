extends Node

const UUID_UTIL = preload("res://addons/uuid/uuid.gd")
const LIVEKIT_SCRIPT = preload("res://scenes/audio/livekit.gd")

## Horizon's error for a player suspended or banned: it comes with `reason` and `until` (ISO 8601, "" for ever).
const BARRED_CODE: int = 1342

## How long we wait for Horizon to answer (QUIC handshake, then its HelloAck) before showing the
## connection error. Longer than the WebSocket's 2 s: a WebTransport session is TLS + HTTP/3 first.
const HORIZON_CONNECT_TIMEOUT_SECS: float = 5.0
## How long a prop may sit half-received before it counts as lost rather than merely in transit. Well
## past any plausible gap between two channels of the same zone entry.
const STUCK_PROP_MS: int = 8000
## How long we wait, WITHOUT ANY ZONE ENTRY ARRIVING, for the one that CREATES our own player (or
## its parent). The server streams our movement from the first tick, but the creation itself only
## reaches us once its parent object enters our GORC zones, so a few seconds of "moves for a player
## that does not exist yet" is normal. Minutes of it is not: the loading splash is lifted by the
## player itself, so without this watchdog the client sits on it forever.
##
## The clock restarts after every zone entry we finish building, not once at init_ack: Horizon
## sends the whole zone in a burst (~230 entries in 20 ms) but the client BUILDS them one by one in
## the inbound drain, and a planet alone (biomes, bridge plans, railway profiles, moons) can hold
## that drain well past 45 s. Counting from init_ack turned that slow entry into a fake "parent
## never arrived" while the parent was still queued a few packets further.
##
## Nor does it fire while a zone entry is still WAITING in the backlog: on a slow client (a cold first
## launch, a modest PC) the drain can spend more than this between two entries, the parent a few events
## further down (preprod 2026-11-20: failed at the first try, spawned on a reconnect one second later).
const SPAWN_TIMEOUT_MS: int = 45000
## How long the zone entries still waiting in the backlog may hold the watchdog back, counted from the
## first time they did. Past it the client is told it cannot keep up, rather than wait on the splash
## forever.
const SPAWN_BACKLOG_GRACE_MS: int = 120000
## Below this distance (m) a DEFERRED zone exit is treated as stale and dropped — see
## _flush_pending_parent_delete. Deliberately generous: the two cases it separates are metres
## apart and millions of kilometres apart, so there is nothing to tune between them.
const STALE_EXIT_RANGE: float = 500.0
## Horizon's zone for a VR player's hands ("vr_hands", horizonserver/ds_genericprops/props/player_def.json):
## its exit takes the hands back (delete_player).
const HANDS_CHANNEL: int = 2
## Horizon's `error` codes that have their own wording here, the rest show Horizon's message as is.
## Must match ds_player_authentication (authentication.rs): the player's token has expired — the
## launcher refreshes it only when it launches the game — or was refused.
const ERROR_TOKEN_EXPIRED := 1340
const ERROR_TOKEN_REFUSED := 1341
const ERROR_MESSAGE_KEYS := {
	ERROR_TOKEN_EXPIRED: "%%ERR_SESSION_EXPIRED",
	ERROR_TOKEN_REFUSED: "%%ERR_AUTH_REFUSED",
}
## Codes Horizon closes the session with (horizon_protocol::CloseCode) that have their own wording.
## 4000-4002: this client's protocol, frame format or compression is not the server's — an outdated build.
const CLOSE_PROTOCOL_MISMATCH := 4000
const CLOSE_SETTINGS_MISMATCH := 4001
const CLOSE_DICTIONARY_MISMATCH := 4002
const CLOSE_KICKED := 4005
const CLOSE_SERVER_FULL := 4007

var client_peer: ENetMultiplayerPeer = null
## Move packets sent so far: numbers them in order (MoveOrder), so the server can drop one that arrives late.
var _move_counter: int = 0
var peer_id: int = -1

var universe_scene: Node = null
var player_instance: Node = null
var spawn_point: Vector3 = Vector3.ZERO

# For connection with Horizon server: WebTransport (QUIC/UDP), frames in bitcode, through the
# GDExtension in addons/ds_net. client.ini [network] overrides these.
var horizon_url: String = "https://server.dyingstar-game.space:30001"
## The compression of Horizon's WebTransport listener; the frames must match it.
var horizon_compression: String = "zstd"
## false accepts any certificate (a local Horizon's self-signed one); ignored by release builds.
var horizon_tls_verify: bool = true
## The link (HorizonLink). Untyped on purpose: the class exists only when the extension's library is
## there, and a typed reference would stop this whole script from parsing without it (unit tests).
var link = null
var player_entity
## The channel of what players and NPCs say (items_def/player_def.json).
const SPEECH_CHANNEL := 3
## That of what they shout, heard from farther.
const SHOUT_CHANNEL := 4
var players_list: Dictionary = {}
## A player's slower channels (zone 1: its appearance), by uuid, while its channel 0 has not built it
## yet: both zones enter together, in either order. Applied by create_player, dropped with the player.
var _player_side_channels: Dictionary = {}
var props_list: Dictionary = {
	"planet": {},
	"box50cm": {},
	"box4m": {},
}
# We need it when a channel arrives before another in the case of this channel not have the scenename property
var props_pre_creations: Dictionary = {}
## Objects that left our zone, hidden and paused, freed one per frame (_retire / _free_retired).
## Freed at once, leaving the spawn by air dropped ~6 000 nodes in two frames and the engine stalled
## 1.1-1.3 s releasing their meshes, materials and bodies (ClientPerf sync, EVA flight 2026-10-01).
var _retired: Array[Node] = []
# DIAGNOSTIC (temporary): object_id -> true, so "update for an object we never built" is reported ONCE
# per object instead of tens of thousands of times. An object can go missing through two paths that
# used to be completely silent — a node freed with its parent, and a create still waiting on the
# channel that carries scenename/parent_id — which is why the log gave no clue which one it was.
var _missing_object_reported: Dictionary = {}

var my_player_uuid: String = ""
## True once create_player() actually built our own body. Distinguishes "not spawned YET" (the server
## is still streaming the world to us) from "was there and is gone" — only the second one is fatal.
var my_player_created: bool = false
## What Horizon sent, handled in arrival order a time budget a frame (NetBacklog): a zone entry no
## longer freezes the game while it creates hundreds of objects.
var _backlog := NetBacklog.new()
## True once the disappearance of my own body has been reported (see _watch_own_player_alive).
var _own_player_lost: bool = false
## Where my own body last was while it was in the tree: where it is put back if something pulls it out
## (see _recover_own_player).
var _own_last_global: Transform3D = Transform3D()
## Physics frames between two network heartbeats (~5 s at 60 Hz).
const _NET_HEARTBEAT: int = 300
var _net_beat: int = 0
## Ticks (ms) of the last moment our spawn was still plausibly on its way: init_ack, then every zone
## entry finished since (see SPAWN_TIMEOUT_MS). -1 until init_ack, and reset to -1 once the body
## exists so the watchdog stops looking.
var my_player_spawn_due_since: int = -1
## Objects of the zone received before our own body (the loading splash counts them for the player).
var _arrival_objects: int = 0
## Ticks (ms) of init_ack: how long the spawn has been awaited, for the error screen.
var _spawn_awaited_since: int = -1
## Ticks (ms) of the first time zone entries still in the backlog held the watchdog back (see
## SPAWN_BACKLOG_GRACE_MS). -1 while they never did.
var _spawn_backlog_since: int = -1
## The "moves for a player we never built" warning is worth exactly one line, not one per frame.
var _own_player_missing_reported: bool = false
# UUIDs of all my player's ancestors (closest parent first, up to the universe
# root). Rebuilt whenever my player is (re)parented.
var my_parents_uuids: Array = []
# A zone-exit received for one of my player's ancestors: deleting it right away
# would tear my player out of the scene tree, so we stash the event here and
# flush it once my player reparents away. null when nothing is pending.
var pending_parent_delete_event = null

var player_scene = preload("res://scenes/player/player.tscn")
var props_scene: Dictionary = {
	'scenes/_universe/props/vehicles/engine_t1.tscn':
		preload('res://scenes/_universe/props/vehicles/engine_t1.tscn'),
	'scenes/_universe/props/vehicles/battery_t1.tscn':
		preload('res://scenes/_universe/props/vehicles/battery_t1.tscn'),
	'scenes/_universe/props/containers/container_benne_1200x240x240.tscn':
		preload('res://scenes/_universe/props/containers/container_benne_1200x240x240.tscn'),
	'scenes/_universe/props/containers/container_liquid_1200x240x240.tscn':
		preload('res://scenes/_universe/props/containers/container_liquid_1200x240x240.tscn'),
	'scenes/_universe/props/containers/container_plate_1200x240x30.tscn':
		preload('res://scenes/_universe/props/containers/container_plate_1200x240x30.tscn'),
	'scenes/_universe/props/containers/container_standard_a_1200x240x240.tscn':
		preload('res://scenes/_universe/props/containers/container_standard_a_1200x240x240.tscn'),
	'scenes/_universe/props/containers/container_standard_b_1200x240x240.tscn':
		preload('res://scenes/_universe/props/containers/container_standard_b_1200x240x240.tscn'),
	'scenes/_universe/props/containers/crate_container.tscn':
		preload('res://scenes/_universe/props/containers/crate_container.tscn'),
	'scenes/_universe/structures/industrial/mines/Mining_Zone.tscn':
		preload('res://scenes/_universe/structures/industrial/mines/Mining_Zone.tscn'),
	'scenes/_universe/props/containers/hauling_box.tscn':
		preload('res://scenes/_universe/props/containers/hauling_box.tscn'),
	'scenes/_universe/props/containers/pallet_crate.tscn':
		preload('res://scenes/_universe/props/containers/pallet_crate.tscn'),
	'scenes/_universe/props/containers/pallet_benne.tscn':
		preload('res://scenes/_universe/props/containers/pallet_benne.tscn'),
	'scenes/_universe/props/containers/pallet_liquid.tscn':
		preload('res://scenes/_universe/props/containers/pallet_liquid.tscn'),
	'scenes/_universe/props/containers/pallet_plate.tscn':
		preload('res://scenes/_universe/props/containers/pallet_plate.tscn'),
	'scenes/_universe/environment/terrain/rocks/rock_mining_sm.tscn':
		preload('res://scenes/_universe/environment/terrain/rocks/rock_mining_sm.tscn'),
	'scenes/_universe/environment/terrain/rocks/rock_mining_md.tscn':
		preload('res://scenes/_universe/environment/terrain/rocks/rock_mining_md.tscn'),
	'scenes/_universe/environment/terrain/rocks/rock_mining_lg.tscn':
		preload('res://scenes/_universe/environment/terrain/rocks/rock_mining_lg.tscn'),
	'scenes/_universe/structures/industrial/mines/shaft/mine_rock.tscn':
		preload('res://scenes/_universe/structures/industrial/mines/shaft/mine_rock.tscn'),
	'scenes/_universe/vehicles/ground/trucks/truck.tscn':
		preload('res://scenes/_universe/vehicles/ground/trucks/truck.tscn'),
	'scenes/_universe/structures/industrial/mines/crusher.tscn':
		preload('res://scenes/_universe/structures/industrial/mines/crusher.tscn'),
	'scenes/_universe/structures/industrial/refinery/refinery.tscn':
		preload('res://scenes/_universe/structures/industrial/refinery/refinery.tscn'),
	'scenes/_universe/structures/industrial/cargo_depot.tscn':
		preload('res://scenes/_universe/structures/industrial/cargo_depot.tscn'),
}

# on client, Horizon messages can arrives in not right order when have parent_id for players
# so we store the message in this case in the goal to process them later
var pending_messages_player_parenting: Array[Dictionary] = []
# same for generic objects
var pending_messages_generic_objects_parenting: Array[Dictionary] = []
# ...and for OUR OWN player MOVED under a frame we do not know yet: {parent_id, position}. The server
# declares a parent only when it changes, so a declaration we cannot resolve must be KEPT, not
# dropped: it is replayed the moment that object is created (see _resolve_my_pending_frame).
var my_pending_frame: Dictionary = {}


var network_events_received: int = 0
var network_events_sent: int = 0

var token: String = ""

var check_pending_objects_timer: int = 0

## --net-verbose, or `debug_perf=true` in client.ini: break `net:poll` down into net:parse /
## net:route / net:create / net:pending on the [CPerf+] line. Cheap (a get_ticks_usec per packet) but
## off by default, because the top-level net:poll is enough for a health check and these only earn
## their place when something is actually being hunted inside the drain.
##
## Included in `debug_perf` on purpose: it adds no print at all, only detail to lines that are being
## printed anyway, and "where inside the packet drain" is one of the few questions a player's log has
## never been able to answer.
var _net_verbose: bool = false

## --net-echo, or `debug_net_echo=true` in client.ini: dump every inbound packet's full payload.
## This is NOT the same switch as the scopes above, nor part of `debug_perf`, on purpose. Every
## print() in this project is routed through CustomLogger -> Obs.logs_info -> the C# OpenTelemetry
## bridge (tools/observability/obs.gd), so a print costs milliseconds, not microseconds. At 3 Hz
## replication over a populated zone this echo ran ~134 times a second — 8217 lines and 3.8 MB in a
## six-minute session, ~12 prints PER FRAME — and it is what put `proc` at 125 ms and the client at
## 8.5 fps whenever a rock field streamed in.
##
## Sharing one flag with the scopes would mean every attempt to MEASURE the drain also loaded it
## with the heaviest thing that was ever in it, and the measurement would describe the instrument.
## For the same reason it is a SEPARATE ini key: only ask a player for this one when the payloads
## themselves are the question, and expect their framerate to drop while it is on.
var _net_echo: bool = false


## The time a frame may spend on received events (µs): wide while the loading splash hides the world
## (the sooner it is built, the sooner we play), a few milliseconds once the world is on screen.
const BACKLOG_BUDGET_LOADING_US := 100000
const BACKLOG_BUDGET_PLAYING_US := 5000
## The backlog's own events: an object (or a player) that was waiting for its parent, which has come —
## built next, as an event of its own, not inside the parent's.
const PENDING_OBJECT := "_pending_object"
const PENDING_PLAYER := "_pending_player"


## Open a sub-scope of the inbound drain, or nothing when --net-verbose is off.
func _net_t() -> int:
	return ClientPerf.scope_begin() if _net_verbose else 0


## Close one. The sub-scopes NEST inside net:poll (and net:create contains prop:spawn), so the
## breakdown does not sum to net:poll — each name accounts for itself, independently.
func _net_t_end(scope_name: String, token: int) -> void:
	if token != 0:
		ClientPerf.scope_end(scope_name, token)


func _enter_tree() -> void:
	set_process(false)

func _ready() -> void:
	set_process(false)
	var args: PackedStringArray = OS.get_cmdline_args()
	for arg in args:
		if arg.begins_with("--token="):
			token = arg.substr(len("--token="))
			break
	# The ini half of each flag exists because a packaged build cannot be given a command line —
	# see client_config.gd.
	_net_verbose = "--net-verbose" in args or ClientConfig.get_bool("debug_perf", false)
	_net_echo = "--net-echo" in args or ClientConfig.get_bool("debug_net_echo", false)
	if _net_verbose or _net_echo:
		print("[Net] diagnostics: net_verbose=%s net_echo=%s" % [_net_verbose, _net_echo])
	# Custom monitors are GLOBAL: a second client (back to menu -> new game) would re-register the
	# same names and leave the first one's Callable pointing at a freed node. shutdown() removes them.
	# They report running TOTALS: each reader (ClientPerf, the debug panel, the editor profiler) derives
	# its own rate. A counter reset on read made every reader steal counts from the others.
	if not Performance.has_custom_monitor("network/events_received"):
		Performance.add_custom_monitor("network/events_received", func() -> int: return network_events_received)
	if not Performance.has_custom_monitor("network/events_sent"):
		Performance.add_custom_monitor("network/events_sent", func() -> int: return network_events_sent)

## The id this session plays under: the token's `sub` when we have one, so the player is the SAME
## person to Horizon, to the persistence layer and to the services (social keys profiles, presence
## and friendships on that sub). A random uuid per session gave them a second identity the contact
## lists never matched, which is why presence never showed up — hence the fallback ONLY for a
## token-less dev session, where there is no `sub` to use.
func _identity_uuid() -> String:
	var subject: String = PlayerServices.token_subject()
	return subject if subject != "" else UUID_UTIL.v4()


func start_client(receveid_universe_scene: Node, _ip, _port) -> void:
	_load_client_ini_file()
	universe_scene = receveid_universe_scene

	if Globals.player_uuid == "":
		Globals.player_uuid = _identity_uuid()
	if Globals.player_name == "" or Globals.player_name == "I am an idiot !":
		var own_name: String = PlayerServices.token_display_name()
		if own_name != "":
			Globals.player_name = own_name

	# initiate connection to the Horizon server
	if not ClassDB.class_exists("HorizonLink"):
		push_error("[client] HorizonLink is missing: the network extension (addons/ds_net) did not load")
		remove_loading_node()
		GameOrchestrator.connexion_error_message = TranslationServer.translate("%%ERR_NETWORK_EXTENSION")
		GameOrchestrator.change_game_state(GameOrchestrator.GameStates.CONNEXION_ERROR)
		return
	link = ClassDB.instantiate("HorizonLink")
	var connect_started_ms: int = Time.get_ticks_msec()
	var connect_trace: String = Obs.start_trace("client.horizon_connect",
			{"transport": "webtransport", "compression": horizon_compression})
	var err: int = link.connect_to_url(horizon_url, {
		"compression": horizon_compression,
		"tls_verify": horizon_tls_verify,
		"client": "dyingstar/%s" % ProjectSettings.get_setting("application/config/version", "dev"),
		"connect_timeout": HORIZON_CONNECT_TIMEOUT_SECS,
	})
	if err != OK:
		push_error("connect_to_url returned error: %d" % err)
		_end_connect_span(connect_trace, connect_started_ms, "start_failed")
		remove_loading_node()
		GameOrchestrator.change_game_state(GameOrchestrator.GameStates.CONNEXION_ERROR)
		return

	print("Connecting to %s..." % horizon_url)
	# The link gives up by itself after HORIZON_CONNECT_TIMEOUT_SECS; poll it so it moves on.
	while link != null and link.get_status() == link.STATUS_CONNECTING:
		for event in link.poll(0):
			_backlog.push(event)
		await get_tree().process_frame
	if link == null:
		_end_connect_span(connect_trace, connect_started_ms, "cancelled")
		return  # shut down while connecting

	if link.get_status() == link.STATUS_OPEN:
		print("Horizon session OPEN (WebTransport)")
		_end_connect_span(connect_trace, connect_started_ms, "ok")
		set_process(true)
		# Initialization request to the server (player name + spawn point)
		_send_event("player", "init", {
			"token": token,
			# client.ini debug_move_clocks: the clocks of our own moves (MovementProbe), for us only.
			"move_clocks": ClientConfig.get_bool("debug_move_clocks", false),
		})
	else:
		_end_connect_span(connect_trace, connect_started_ms, "failed",
				{"close_kind": str(link.get_close_kind()), "close_code": int(link.get_close_code())})
		remove_loading_node()
		push_error("Unable to connect to %s: %s %d %s"
				% [horizon_url, link.get_close_kind(), link.get_close_code(), link.get_close_reason()])
		GameOrchestrator.connexion_error_message = close_message_for(
				link.get_close_kind(), link.get_close_code(), link.get_close_reason())
		GameOrchestrator.change_game_state(GameOrchestrator.GameStates.CONNEXION_ERROR)
		set_process(false)

	# NOTE: the microphone capture is NOT set up here. It belongs to the voice client (livekit.gd),
	# the only consumer of the Record bus, which creates its own "_MicPlayer" and configures the bus
	# fully (silent send + mute). This node used to add a SECOND AudioStreamMicrophone on the very
	# same bus: two unaligned copies of the same voice summed together (~+6 dB, comb filtering) and
	# the input device stayed open even without voice chat. `audio/driver/enable_input`, which that
	# code also forced, is already set in project.godot.


## Close the "client.horizon_connect" span and record how long the connection took, by outcome (telemetry).
## [param result] ok, failed (with the close kind and code), start_failed or cancelled.
func _end_connect_span(trace: String, started_ms: int, result: String, extra: Dictionary = {}) -> void:
	var tags: Dictionary = {"result": result}
	tags.merge(extra)
	Obs.add_tags_to_trace(trace, tags)
	Obs.stop_trace(trace)
	Obs.add_to_record("dyingstar.client.connect_seconds", float(Time.get_ticks_msec() - started_ms) / 1000.0, tags)


func _load_client_ini_file() -> void:
	var config_file := ConfigFile.new()
	var err := config_file.load("client.ini")
	if err != OK:
		print("No client.ini file found, using default settings.")
		return

	horizon_url = str(config_file.get_value("network", "horizon_url", horizon_url))
	horizon_compression = str(config_file.get_value("network", "compression", horizon_compression))
	# A bool, or the text "true"/"false" when written quoted (the build workflow quotes every value).
	var tls_verify = config_file.get_value("network", "tls_verify", horizon_tls_verify)
	horizon_tls_verify = tls_verify if tls_verify is bool else str(tls_verify).strip_edges().to_lower() != "false"
	if config_file.has_section_key("network", "websocket_url"):
		push_warning("[client] client.ini: websocket_url is obsolete, Horizon is reached at horizon_url (%s)"
				% horizon_url)

func _process(_delta: float) -> void:
	_free_retired()
	# `net:watch` — the two per-frame housekeeping walks, so the accounting of _process is complete
	# and neither can hide inside "everything else".
	var _watch_tok: int = _net_t()
	_report_stuck_pre_creations()
	_watch_own_player_spawn()
	_watch_own_player_alive()
	_net_t_end("net:watch", _watch_tok)
	# `net:pending` — the every-30-frames rescan of the two parenting queues. It walks BOTH queues in
	# full and calls _search_parent_node per entry, so it is a candidate for the ~650 ms of net:poll
	# that prop:spawn did not account for during a zone entry.
	var _pending_tok: int = _net_t()
	if check_pending_objects_timer == 30:
		# every 30 frames, check pending players parenting
		for pending_message in pending_messages_player_parenting.duplicate():
			var pending_player_data = {}
			if pending_message.has("zone_data"):
				pending_player_data = pending_message["zone_data"]
			else:
				pending_player_data = pending_message["data"]
			if pending_player_data["parent_id"] != "" and _search_parent_node(pending_player_data["parent_id"]) != null:
				print(
					"Processing pending message for player %s now that parent_id %s is available" % [
						pending_message["object_id"],
						pending_player_data["parent_id"]
					]
				)
				_backlog.push_next({"type": PENDING_PLAYER, "event": pending_message})
				pending_messages_player_parenting.erase(pending_message)
		for pending_message in pending_messages_generic_objects_parenting.duplicate():
			var pending_object_data = {}
			if pending_message.has("zone_data"):
				pending_object_data = pending_message["zone_data"]
			else:
				pending_object_data = pending_message["object_data"]
			if pending_object_data["parent_id"] != "" and _search_parent_node(pending_object_data["parent_id"]) != null:
				print(
					"Processing pending message for generic object %s now that parent_id %s is available" % [
						pending_message["object_id"],
						pending_object_data["parent_id"]
					]
				)
				_backlog.push_next({"type": PENDING_OBJECT, "event": pending_message})
				pending_messages_generic_objects_parenting.erase(pending_message)
		_resolve_my_pending_frame()
		check_pending_objects_timer = 0
	else:
		check_pending_objects_timer += 1
	_net_t_end("net:pending", _pending_tok)



	# `net:poll` on the [CPerf+] line — the whole inbound drain, which is where every prop spawn,
	# every replicated update and (until it was gated) the per-packet echo were paid for. The x<n>
	# count is the number of frames that drained anything, not the number of packets; that one is
	# the `network/events_received` custom monitor.
	var _net_tok: int = ClientPerf.scope_begin()
	if link == null:
		ClientPerf.scope_end("net:poll", _net_tok)
		return
	# `net:parse` — what the frame received, already decoded by the extension (bitcode, off the main
	# thread) and turned into Dictionaries here. The x<n> count is the number of frames that received
	# anything; `network/events_received` counts the messages.
	var _parse_tok: int = _net_t()
	var received: Array = link.poll(0)
	_net_t_end("net:parse", _parse_tok)
	for event in received:
		if _net_echo:
			print("< Client - Got data from server: %s" % event)
		network_events_received += 1
		_backlog.push(event)
	# Handled in arrival order within the frame's budget; the rest waits for the next frame.
	if not _backlog.drain(_route, BACKLOG_BUDGET_LOADING_US if LoadingSplash.is_up(get_tree())
			else BACKLOG_BUDGET_PLAYING_US):
		ClientPerf.scope_end("net:poll", _net_tok)
		return
	# A session that ended: what it delivered before ending is handled first (the server's `error`
	# comes before its kick, and words the error screen better than the close does).
	if link.get_status() == link.STATUS_CLOSED and _backlog.size() == 0:
		_on_link_closed()
	ClientPerf.scope_end("net:poll", _net_tok)


## The session ended without us closing it: the error screen, worded after why.
func _on_link_closed() -> void:
	set_process(false)
	var kind: String = link.get_close_kind()
	var code: int = link.get_close_code()
	var reason: String = link.get_close_reason()
	print("< Client - Horizon session closed: %s (code %d) %s" % [kind, code, reason])
	if kind == "local":
		return
	remove_loading_node()
	GameOrchestrator.connexion_error_message = close_message_for(kind, code, reason)
	GameOrchestrator.change_game_state(GameOrchestrator.GameStates.CONNEXION_ERROR)


## What the connection-error screen says when the session with Horizon ended, from HorizonLink's
## close [param kind] and the server's close [param code] (see HorizonLink.get_close_kind).
static func close_message_for(kind: String, code: int, reason: String) -> String:
	if kind == "protocol" or code in [CLOSE_PROTOCOL_MISMATCH, CLOSE_SETTINGS_MISMATCH, CLOSE_DICTIONARY_MISMATCH]:
		return TranslationServer.translate("%%ERR_UPDATE_REQUIRED")
	if code == CLOSE_SERVER_FULL:
		return TranslationServer.translate("%%ERR_SERVER_FULL")
	if code == CLOSE_KICKED and reason != "":
		return reason
	match kind:
		"timeout", "address", "refused":
			return TranslationServer.translate("%%ERR_SERVER_UNREACHABLE")
		"tls":
			return TranslationServer.translate("%%ERR_SERVER_CERTIFICATE")
	return TranslationServer.translate("%%ERR_CONNECTION_LOST")


## Events received and not handled yet: the zone still being built (the spawn splash waits for it).
func backlog_size() -> int:
	return _backlog.size()


## One event from Horizon, as it was received: creation, deletion, movement, property updates. False
## when it was an error that closed the connection (nothing after it is handled).
func _route(event: Dictionary) -> bool:
	# `net:route` — everything the event triggers: creation, deletion, movement, property updates.
	# prop:spawn nests inside it.
	var _route_tok: int = _net_t()
	if event.has("type"):
		match event["type"]:
			PENDING_OBJECT:
				create_generic_object(event["event"])
			PENDING_PLAYER:
				create_player(event["event"])
			"init_ack":
				# returned by Horizon server when connection established and player authenticated
				# store my player uuid
				my_player_uuid = event["player_id"]
				my_player_spawn_due_since = Time.get_ticks_msec()
				_spawn_awaited_since = my_player_spawn_due_since
				_spawn_backlog_since = -1
				LoadingSplash.status(get_tree(), "%%LOADING_SPAWN_WAIT")
			"gorc_zone_enter":
				# When an object enter in my zone (GorcPlayer, planet, miningrock...)
				create_object(event)
				# The zone is still streaming in, so our parent may simply be further down
				# the queue: give the watchdog a fresh SPAWN_TIMEOUT_MS from the end of
				# this build, not from the start (a single planet can outlast the timeout).
				if my_player_spawn_due_since >= 0 and not my_player_created:
					my_player_spawn_due_since = Time.get_ticks_msec()
				if not my_player_created:
					_arrival_objects += 1
					LoadingSplash.status(get_tree(), "%%LOADING_OBJECTS_RECEIVED", str(_arrival_objects))
			"queued":
				# Horizon holds our spawn: the server owning our apartment takes no new
				# player for now (split under way, too slow, full), or the village habs are
				# not there yet. Sent every 10 s while we wait, each one a fresh
				# SPAWN_TIMEOUT_MS: waiting in the queue is not a lost spawn.
				if my_player_spawn_due_since >= 0 and not my_player_created:
					my_player_spawn_due_since = Time.get_ticks_msec()
				LoadingSplash.say(get_tree(), tr("%%HUD_QUEUED") % int(event.get("position", 0)))
			"gorc_zone_exit":
				# When an object exit from my zone (GorcPlayer, planet, miningrock...)
				delete_object(event)
			"error":
				# when have error in server side
				push_error(event["message"])
				# close the connection
				_close_link()
				GameOrchestrator.connexion_error_message = error_message_for(event)
				GameOrchestrator.change_game_state(GameOrchestrator.GameStates.CONNEXION_ERROR)
				_net_t_end("net:route", _route_tok)
				return false
			_:
				print("< Client - ERROR - Unknown event type: %s" % event["type"])

	elif event.has("object_type"):
		if event["object_type"] == "player":
			# Players replicate through the same generic paths as props:
			# movement via "move", gameplay properties via "update_property".
			var player_event_type = event.get("event_type", "")
			if player_event_type == "gorc_zone_enter":
				create_object(event)
			elif player_event_type == "gorc_zone_exit":
				delete_object(event)  # of channel 0 only: leaving earshot is not leaving sight
			elif player_event_type == "move":
				player_update(event)
			elif player_event_type == "update_property":
				update_generic_object(_standardize_object(event))
		elif event["event_type"] == "update_property":
			# print("< Client - Update generic object: %s" % event)
			var new_event = _standardize_object(event)
			update_generic_object(new_event)
		elif event["event_type"] == "gorc_zone_enter":
			create_object(event)
		elif event["event_type"] == "gorc_zone_exit":
			delete_object(event)
		else:
			print("< Client - ERROR - Unknown object_type event: %s" % event["object_type"])
	elif event.has("event_type"):
		if event["event_type"]== 'livekit_token':
			vocal_manage(event)
		elif event["event_type"] == "livekit_subscribe":
			vocal_subscribe_manage(event)
		elif event["event_type"] == "livekit_unsubscribe":
			vocal_unsubscribe_manage(event)
		else:
			print("< Client - ERROR - Unknown event_type: %s" % event["event_type"])
	else:
		print("< Client - ERROR - Unknown event format: %s" % event)
	_net_t_end("net:route", _route_tok)
	return true


## Network heartbeat, deliberately on the PHYSICS loop.
##
## set_process(false) does not touch _physics_process, and that is the whole point: the symptom
## under investigation is a client that freezes with zero events in and out while its camera still
## answers. If the idle loop were simply switched off, a probe living in it would fall silent and
## say nothing — the same trap that cost three rounds of the camera hunt. This one keeps talking
## whatever happens to _process, and reports which loop is actually alive.
func _physics_process(_delta: float) -> void:
	_net_beat += 1
	if _net_beat % _NET_HEARTBEAT != 1:
		return
	if link == null:
		return
	# What the link threw away: totals since the connection, a growing one is the place to look when
	# remote bodies stutter (unknown_handle = frames for an object never entered). The dropped seq are
	# split by cause, out of the transforms received: repeat = the server's repeat of a position
	# already applied, late = overtaken on the wire, other = older than a transform of another event
	# of the same channel (move and update_property share the channel's seq; never a move, judged
	# against the moves only). overtaken = not a drop: moves applied though a newer transform of
	# another event came first; each was a position lost for good before (the seated body left at
	# the door, playtest 2026-12-19).
	var stats: Dictionary = link.get_stats()
	print(("[net] beat — idle loop %s | link status %d | rtt %.0f ms | sent %d | received %d"
			+ " | datagrams %d transforms %d | dropped seq %d (repeat %d late %d other %d overtaken %d) epoch %d"
			+ " handle %d event %d payload %d")
			% ["on" if is_processing() else "OFF", link.get_status(), link.get_rtt_ms(), network_events_sent,
			network_events_received, stats.get("datagrams_in", 0), stats.get("transforms_in", 0),
			stats.get("dropped_stale_seq", 0), stats.get("dropped_stale_seq_repeat", 0),
			stats.get("dropped_stale_seq_late", 0), stats.get("dropped_stale_seq_other_event", 0),
			stats.get("applied_move_overtaken", 0),
			stats.get("dropped_stale_epoch", 0), stats.get("dropped_unknown_handle", 0),
			stats.get("dropped_unknown_event", 0), stats.get("dropped_bad_payload", 0)])


## Says the moment our own body stops existing. Silent for a whole session when all is well.
##
## It lives HERE and not on the player on purpose: a probe carried by the body goes quiet exactly
## when the body dies, and that silence reads as "nothing happened" — which is how the hunt for
## the bug above cost three rounds of testing. This node outlives it, so it reports the death
## instead of sharing it. Kept because losing your own body is never normal, and because the line
## it prints (why, which ancestors were protected, which delete was held) is what identified the
## cause in one reproduction.
func _watch_own_player_alive() -> void:
	if not my_player_created:
		return
	if is_instance_valid(player_entity) and player_entity.is_inside_tree():
		_own_player_lost = false
		_own_last_global = player_entity.global_transform
		return
	if is_instance_valid(player_entity):
		# Still alive, only pulled out of the tree. Put it back every frame it is out, not once: the
		# frame it belongs to may only come back a few frames later (a vehicle re-created by the game
		# server it was just handed to).
		_recover_own_player()
	if _own_player_lost:
		return  # said once; saying it every frame would cost more than it explains
	_own_player_lost = true
	var why: String = "freed" if not is_instance_valid(player_entity) else "out of the tree"
	var held: String = "none"
	if pending_parent_delete_event != null:
		held = str(pending_parent_delete_event.get("object_id", "?"))
	push_warning("[client] MY PLAYER IS GONE (%s). ancestors I was protecting: %s | delete held back: %s"
			% [why, str(my_parents_uuids), held])


## Puts my own body back in the tree after something pulled it out while it was still alive, and takes
## the view back.
##
## While my body is out of the tree, so is my camera, and Godot hands the view to whatever other camera
## the viewport knows (Viewport::_camera_3d_make_next_current): another avatar's eyes, a truck's cab.
## Nothing on the body can fix that — its own _process does not run out of the tree. Seen on preprod
## (2026-10-04): driving a truck across a game-server hand-over, the truck was pulled out of our scene
## with the body seated in it, and the player watched through other players' eyes until he quit.
##
## The body goes under the closest ancestor it had that is in the tree again (the same vehicle re-created,
## else its planet), at the place it last was; the server's next move fixes the frame and position
## through _apply_my_frame as usual.
func _recover_own_player() -> void:
	var target: Node = null
	for uuid in my_parents_uuids:
		var node: Node = _search_parent_node(uuid)
		if node != null and node.is_inside_tree():
			target = node
			break
	if target == null:
		if my_parents_uuids.size() > 1:
			return  # the frame is still on its way: try again next frame rather than drop into space
		target = universe_scene
	if target == null or not target.is_inside_tree():
		return
	var body: Node3D = player_entity
	var holder: Node = body.get_parent()
	if holder != null:
		holder.remove_child(body)
	target.add_child(body)
	body.global_transform = _own_last_global
	if body.has_method("reset_physics_interpolation"):
		body.reset_physics_interpolation()
	if body.has_method("net_reset_interp"):
		body.net_reset_interp()
	# Seated: the seat we rode went with the old vehicle node. Ride the same seat of the vehicle we are
	# put back in, or the body keeps chasing a seat that is no longer in the tree.
	if "_seat_node" in body and body._seat_node != null and (not is_instance_valid(body._seat_node) or not body._seat_node.is_inside_tree()):
		if "uuid" in target and str(target.uuid) == body._seat_vehicle_uuid and body._seat_is_driver and target.has_method("_driver_seat"):
			body._seat_node = target._driver_seat()
			body._seat_vehicle_node = target
	if body.camera != null:
		body.camera.make_current()
	my_parents_uuids = _collect_parents_uuids(body)
	push_warning("[client] my player was out of the tree: put back under %s" % target.name)


func _collect_parents_uuids(node: Node) -> Array:
	# Walk up the scene tree from `node` and collect the uuid of every ancestor
	# that carries one (props expose `uuid`, players expose `client_uuid`).
	# Closest parent first, up to the universe root.
	var uuids: Array = []
	var current := node.get_parent()
	while current != null:
		if "client_uuid" in current and current.client_uuid != "":
			uuids.append(current.client_uuid)
		elif "uuid" in current and current.uuid != "":
			uuids.append(current.uuid)
		current = current.get_parent()
	return uuids

## The live node a prop/player should parent to, by uuid, or null. Skips (and cleans up) a lingering
## entry whose node was already freed — otherwise callers would reparent onto a freed instance and
## crash. Returning null there is correct: a freed parent is treated as "not known yet", so the prop
## stays where it is until a real parent resolves.
## The node a replicated `parent_id` designates, with the WORLD frame spelled out. An explicit ""
## means "no networked parent" and resolves to the universe root — a legitimate destination, not a
## failure: it is where a body that left a planet's gravity belongs. Anything else is looked up, and
## null then means "not resolvable YET" (its object has not entered our GORC zones), which is a very
## different situation and must not be silently turned into a move to the world frame.
## Props already had this distinction (see the prop path's fallback to universe_scene); players did
## not, so a player crossing into space kept its planet parent and applied world coordinates as if
## they were local to it.
func _frame_node(parent_id: String) -> Node:
	return universe_scene if parent_id == "" else _search_parent_node(parent_id)


## Put OUR player under [param parent], the frame the server declared, at [param local_pos] in it. One
## place for the two ways that happens: the declaration arrives and the frame is known, or the frame
## arrives after the declaration (_resolve_my_pending_frame).
func _apply_my_frame(player: Node, parent: Node, local_pos: Vector3) -> void:
	if player.get_parent() != parent:
		player.reparent(parent)
		player.reset_physics_interpolation()
		player.net_reset_interp()
		# TAKE THE VIEW BACK. reparent() is remove-then-add, so OUR camera leaves the viewport and comes
		# back — and a viewport whose current camera leaves has none, which any Camera3D entering
		# meanwhile claims for itself (Godot makes an entering camera current when there is no other).
		# Arriving somewhere new is exactly when that crowd shows up: every avatar and every NPC
		# spawning in the new zone carries one. Ours re-enters, finds the seat taken, and never gets it
		# back — a player left watching through an NPC's eyes. Costs nothing when nobody took it.
		if player.camera != null:
			player.camera.make_current()
		# Rare event (teleporter / cross-zone) — worth a trace.
		print("[client] server reparent -> %s at local (%.0f, %.0f, %.0f)"
				% [parent.name, local_pos.x, local_pos.y, local_pos.z])
		# We just left our previous parent. If a former ancestor had a deferred zone-exit, flush it next
		# frame (deferred so the reparent settles first).
		if pending_parent_delete_event != null:
			call_deferred("_flush_pending_parent_delete")
	# Reinit the list with the uuid of each of my new ancestors.
	my_parents_uuids = _collect_parents_uuids(player)


## The frame our player was declared under has arrived: go there, at the last position the server
## gave in it. Called whenever an object is created, and on the periodic pending rescan.
func _resolve_my_pending_frame() -> void:
	if my_pending_frame.is_empty():
		return
	var parent: Node = _frame_node(str(my_pending_frame["parent_id"]))
	if parent == null:
		return
	var player = players_list.get(my_player_uuid)
	if not is_instance_valid(player):
		return
	var has_position: bool = my_pending_frame.has("position")
	var local_pos: Vector3 = my_pending_frame.get("position", Vector3.ZERO)
	my_pending_frame = {}
	_apply_my_frame(player, parent, local_pos)
	if has_position:
		player.net_set_local_target(local_pos)


func _search_parent_node(parent_id: String) -> Node:
	for proptype in props_list.keys():
		if props_list[proptype].has(parent_id):
			var node = props_list[proptype][parent_id]
			if is_instance_valid(node):
				return node
			props_list[proptype].erase(parent_id)
			return null
	for player_id in players_list.keys():
		if player_id == parent_id:
			var pnode = players_list[player_id]
			return pnode if is_instance_valid(pnode) else null
	return null

########################################################################
# TODO NetworkOrchestrator calls, not sure used with new system, needed to check it
########################################################################
## Full stop for this network session: leave the voice room, then close the link. Idempotent,
## and synchronous — NetworkOrchestrator.release_network_agent() calls it right before freeing us,
## because queue_free() alone would let this node (and its LiveKitAudio child) keep processing until
## the end of the frame, still publishing the mic and still receiving voice.
## Quitting the game leaves the tree without shutdown(): the monitors go here too. Left registered, their
## lambdas outlived the scripting -- the engine's Performance frees them last, through a lock already
## destroyed, and the game crashed on quit (ntdll c0000005, Performance's destructor; playtest 2026-10-21).
func _exit_tree() -> void:
	_drop_monitors()


func _drop_monitors() -> void:
	for monitor: StringName in [&"network/events_received", &"network/events_sent"]:
		if Performance.has_custom_monitor(monitor):
			Performance.remove_custom_monitor(monitor)


func shutdown() -> void:
	set_process(false)
	# Drop the clock calibration with the session: the estimate only ever climbs (see
	# Globals.sync_clock), so carrying one authority's offset into the next would be worse than
	# starting over.
	Globals.reset_clock()
	# set_process(false) above does NOT propagate to children, so the voice client would keep
	# running its own _process. Stop it explicitly, and now rather than at the end of the frame.
	var lk: Node = get_node_or_null("LiveKitAudio")
	if lk != null and lk.has_method("shutdown"):
		lk.shutdown()
	_drop_monitors()
	_close_link()


## Ends the session with Horizon, if any (waits up to about a second for the link's threads to stop).
func _close_link() -> void:
	if link != null:
		link.close()
		link = null


## Sends client event [param event_namespace]:[param event] to Horizon, reliably and in order. The link
## refuses (and logs) a [param data] that does not fit the event's type in ds_protocol.
func _send_event(event_namespace: String, event: String, data: Dictionary) -> void:
	if link == null or link.get_status() != link.STATUS_OPEN:
		return
	if link.send_event(event_namespace, event, data) == OK:
		network_events_sent += 1

## Historical public name for the same shutdown.
func disconnect_from_server() -> void:
	shutdown()

func on_connection_established() -> void:
	request_spawn()

func request_spawn() -> void:
	pass
	# NetworkOrchestrator.set_player_uuid.rpc_id(
	# 	1, Globals.player_uuid, "", GameOrchestrator.requested_spawn_point
	# )

func complete_client_initialization(entity) -> void:
	player_instance = entity
	player_instance.player_display_name = ""
	player_instance.label_player_name.text = player_instance.player_display_name
	player_instance.connect("hs_client_action_move", _on_client_action_move)
	# Chat is wired directly to the broker by the ChatNetwork autoload (see
	# direct_chat.gd / chat_network.gd) — no game-server relay here anymore.

########################################################################
# Signal connections
########################################################################

func _on_client_action_requested(datas: Dictionary) -> void:
	_send_event("player", "client_action", datas)


	# NOTE: the dev spawn wheel used to ALSO send a "props/spawn_request" straight to Horizon here,
	# which spawned the prop from data the client had chosen itself (scene, type, position, parent) —
	# the game server was never asked. Spawning now goes through the "spawn_prop" action above, like
	# every other gameplay action: the server validates the key and decides the placement.
	# (The old test ship's "control" / "release_control" ENet RPCs were here: the ship is a Vehicle now,
	# boarded through its seat like the truck.)

func _on_client_action_move(move_direction: Vector2, move_rotation: Vector3) -> void:
	# print("action move")
	# print("action move: %s - %s" % [move_direction, move_rotation])
	_send_event("movement", "update_velocity", {
		"pos": {
			"x": move_direction[0],
			"y": move_direction[1]
		},
		"rot": {
			"x": move_rotation[0],
			"y": move_rotation[1],
			"z": move_rotation[2]
		},
		"uuid": player_entity.client_uuid,
		"seq": MoveOrder.number(Time.get_unix_time_from_system(), _move_counter),
		# The frame "rot" is local to (our parent's uuid, "" = world). The server moves us into a new
		# frame a round trip before we hear of it, and must not read this rotation in that one.
		"frame": PropSpawn.parent_frame_uuid(player_entity),
	})
	_move_counter += 1

#########################################################################
# Horizon server messages handling
#########################################################################

## `net:create` — the whole creation path, against `prop:spawn` which times only instantiate +
## add_child. The GAP between them is the point: the channel merge, _search_parent_node, and above
## all the two pending-queue rescans create_generic_object runs after EVERY successful creation.
## Those are O(queue) per object, so a zone entry that creates thousands of them is O(n²) — the
## shape that would explain the 650 ms of a 1036 ms drain that prop:spawn did not account for.
func create_object(event: Dictionary) -> void:
	var _create_tok: int = _net_t()
	_create_object(event)
	_net_t_end("net:create", _create_tok)


func _create_object(event: Dictionary) -> void:
	# message type:
	#{
	#     "channel": 0,
	#     "object_id": "dc804655-7af7-4172-9dd0-47d8497b722e",
	#     "object_type": "miningrock",
	#     "player_id": "371a6b85-d941-454a-8b91-a28eb1fbe188",
	#     "timestamp": 1763037787,
	#     "type": "gorc_zone_enter",
	#     "zone_data": {
	#         "parent_id": "3388a817-f3ef-421d-b10f-4325e105628e",
	#         "position": {
	#             "x": -2209850,
	#             "y": 1.2,
	#             "z": 46.7425
	#         },
	#         "rotation": {
	#             "x": 0,
	#             "y": 0,
	#             "z": 0
	#         }
	#     }
	# }
	match event["object_type"]:
		"player":
			# Players are BUILT from channel 0 alone (props merge their channels, players do not); the
			# other channels (1: the appearance) only add state to the body channel 0 made.
			if int(event["channel"]) == 0:
				create_player(event)
			else:
				_player_side_channel(str(event["object_id"]), event.get("zone_data", event.get("data", {})))

		"star":
			# The system star is a static node in the level (system_sandbox.tscn "Star"); ignore the
			# network duplicate, otherwise the client ends up with TWO star.tscn instances — two star
			# meshes/glows at the same spot. All code resolves the star via the level node
			# (universe_scene.get_node("Star") / _find_sun), never this networked copy.
			pass

		_:
			# for all props
			var new_event = _standardize_object(event)
			create_generic_object(new_event)

func delete_object(event: Dictionary) -> void:
	if int(event["channel"]) == SPEECH_CHANNEL and players_list.has(event["object_id"]):
		# Out of earshot: the null that ends the line will not come.
		_player_side_channel(event["object_id"], {"conversation": null})
	if int(event["channel"]) == SHOUT_CHANNEL and players_list.has(event["object_id"]):
		_player_side_channel(event["object_id"], {"shout": null})
	if int(event["channel"]) == 0:
		match event["object_type"]:
			# "player" is what the server actually sends (the object definition name in
			# player_def.json). "GorcPlayer" is the legacy name and was the only case matched
			# here, so every remote-player zone exit was silently dropped: the server sent the
			# gorc_zone_exit, the client ignored it, and the other player stayed on screen
			# frozen at their last known position — and the next zone enter created a duplicate.
			"player", "GorcPlayer":
				delete_player(event)

	# We delete only on the channel 6
	if int(event["channel"]) == 6:
		# An object that leaves is gone whether or not it ever made it into the tree: drop any
		# half-received channel data with it. Otherwise a prop that was still waiting for its
		# other channel keeps that stale half forever, and the next zone-enter merges the old
		# data into the new one.
		props_pre_creations.erase(event["object_id"])
		if props_list.has(event["object_type"]):
			var type = event["object_type"]
			if props_list[type].has(event["object_id"]):
				# If this object is one of my player's ancestors, deleting it now would rip my
				# player out of the scene tree. Defer it: keep the object and flush the delete
				# once my player has reparented away (see player_update / _flush_pending_parent_delete).
				if event["object_id"] in my_parents_uuids:
					pending_parent_delete_event = event
					return

				var prop_instance = props_list[type][event["object_id"]]
				# Already freed with a deleted parent (crate in a bed, carried item): nothing to free,
				# just drop the lingering entry. Without this the is_instance_valid() below is false, the
				# carried-object guard is skipped, and queue_free() hits a freed node → client crash.
				if not is_instance_valid(prop_instance):
					props_list[type].erase(event["object_id"])
					return
				# A carried object is parented to a player and follows it locally; its GORC zone
				# position goes stale while carried, so ignore this despawn (otherwise it vanishes
				# from the carrier's hands over distance). It is freed with its player anyway. Not once the
				# carrier has put it down (a wheel refitted on its hub): then the delete is meant.
				if prop_instance.get_parent() is Player and (prop_instance.get_parent() as Player).still_carries():
					return
				_retire(prop_instance)
				props_list[type].erase(event["object_id"])
				return
		# Not one of ours (never received, or already gone with its parent): nothing to delete. Said for each
		# such exit, the line was noise in every player's log.

## Gone for the game now — hidden, paused, out of props_list at the caller — and freed later, one per
## frame: the cost of releasing a building is spread instead of paid for every object of a zone at once.
func _retire(node: Node) -> void:
	# The building left our zone, not the world: its level ground stays. Unregistered, each pad
	# rebuilt every chunk it touched — ~200 ms per building leaving, flying off the spawn — and the
	# ground under a building still standing out there went back to the slope. As the server does
	# for a building put to sleep (Server._keep_pads_of).
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is TerrainPad:
			(n as TerrainPad).keep_on_exit = true
		elif n is CaveSite:
			(n as CaveSite).keep_on_exit = true  # nor does a cave's opening
		elif n is MineSite:
			(n as MineSite).keep_on_exit = true  # nor a mine's hole
		elif n is CrowdNear:
			(n as CrowdNear).set_aside()  # its people are for the next village: taken apart below, they would be freed
		stack.append_array(n.get_children())
	if node is Node3D:
		(node as Node3D).visible = false
	node.process_mode = Node.PROCESS_MODE_DISABLED
	PropDormancy.forget(node)  # asleep, it was drawn by a batch of its parent's: gone now, not when freed
	_retired.append(node)


## A few nodes of the retired objects freed per frame (see _retire). A whole building in one frame
## still cost 130-150 ms of release; freed a leaf at a time — the deepest last node, then its emptied
## parent, up to the root — under a time budget a frame, unseen while they go.
## Time a frame may spend on it, µs. A count was not a bound: one step can be a whole physics body
## or CSG tree, several ms each, and 32 of them cost 150-340 ms a frame.
const RETIRE_BUDGET_USEC := 2000


func _free_retired() -> void:
	if _retired.is_empty():
		return
	var _tok: int = _net_t()
	_free_retired_some()
	_net_t_end("net:retire", _tok)
	ClientPerf.gauge("net:retired_left", _retired.size())


func _free_retired_some() -> void:
	var deadline := Time.get_ticks_usec() + RETIRE_BUDGET_USEC
	while not _retired.is_empty():
		# Untyped on purpose: an object can be freed with its parent (a crate in a truck's bed) while
		# it waits here, and assigning a freed instance to a typed variable is a script error that
		# stopped this loop every frame — 4 700 errors and their backtraces in the log.
		var entry: Variant = _retired.back()
		if not is_instance_valid(entry):
			_retired.pop_back()
			continue
		var root: Node = entry
		var leaf: Node = root
		while leaf.get_child_count() > 0:
			leaf = leaf.get_child(leaf.get_child_count() - 1)
		# Never take apart what is rebuilt whole on every removal: a CSG shape (its parent's mesh is
		# re-baked) or a physics body (its compound shape is rebuilt for each CollisionShape3D gone).
		# Leaf by leaf through those cost 130-220 ms of script a frame. Such a group goes whole.
		# Only BELOW the root: once the root has no child left it is its own leaf, and the walk from
		# its parent never met the root again — it climbed out of the retired object and took the
		# highest physics body above it. A crate retired on the vehicle lift took the Platform System,
		# the platform and the player riding it (7001, 2026-10-13); in a truck bed, the truck.
		var up: Node = leaf.get_parent() if leaf != root else null
		while up != null and up != root:
			if up is CSGShape3D or up is CollisionObject3D:
				leaf = up
			up = up.get_parent()
		if leaf == root:
			_retired.pop_back()
		else:
			# Out of the tree now: queue_free acts at the end of the frame, and the same leaf would
			# be found again by the next round of this loop.
			var holder: Node = leaf.get_parent()
			if holder != null:
				holder.remove_child(leaf)
		leaf.queue_free()
		if Time.get_ticks_usec() >= deadline:
			break


func _flush_pending_parent_delete() -> void:
	print("Flushing pending parent delete event: %s" % pending_parent_delete_event)
	# Runs deferred, after my player's reparent has settled. Now that my player is no
	# longer parented to it, actually remove the object whose zone-exit we held back.
	if pending_parent_delete_event == null:
		return
	var event = pending_parent_delete_event
	# Still one of my ancestors? Then the reparent did not move us off it — keep waiting.
	if event["object_id"] in my_parents_uuids:
		return
	pending_parent_delete_event = null
	var type = event["object_type"]
	if props_list.has(type) and props_list[type].has(event["object_id"]):
		var prop_instance = props_list[type][event["object_id"]]
		if is_instance_valid(prop_instance):
			# A HELD VERDICT MUST BE RE-CHECKED BEFORE IT IS OBEYED.
			#
			# This exit was computed while we were still a CHILD of the object, i.e. while our
			# position WAS its position — so "you are out of its zone" could not have been true when
			# it was written. Obeying it a moment later freed the truck a passenger had just stepped
			# out of, one metre away: gone for them, still there for everyone else, and back only
			# after driving out of the zone and in again, which recreates the object.
			#
			# The distance is what separates a stale verdict from a real one, and it separates them
			# by orders of magnitude: a vehicle we just left is metres away, a planet we genuinely
			# teleported off is millions of kilometres. Anything still this close contradicts the
			# exit, so we drop it and wait for one computed while we are no longer aboard.
			var me: Node = players_list.get(my_player_uuid)
			if is_instance_valid(me) and prop_instance is Node3D \
					and (me as Node3D).global_position.distance_to(
					(prop_instance as Node3D).global_position) < STALE_EXIT_RANGE:
				push_warning("[client] dropping a stale zone exit for %s '%s': still %.1f m away"
						% [type, event["object_id"],
						(me as Node3D).global_position.distance_to(
						(prop_instance as Node3D).global_position)])
				return
			_retire(prop_instance)
		props_list[type].erase(event["object_id"])

## Apply a player's gameplay state on the client — flashlight, equipped tool, head/helmet, carrying,
## etc. ONE shared path used both when a player is first created (late-join: the full current state
## rides the gorc_zone_enter snapshot) and on every later delta, so the two never drift. Position /
## rotation / velocity ride the dedicated "move" path, so they are skipped here. SOLID/DRY: any NEW
## whitelisted player property is covered automatically — just handle it in client_channel_data_update,
## nothing to change here.
func _apply_player_gameplay_props(player_node: Node, data: Dictionary) -> void:
	# TEMP DEBUG (dialog): pairs with the "[dialog] -> wire" print on the server. If that one fires and
	# this one never does, Horizon is dropping the property. Remove with its server-side twin.
	if data.has("conversation"):
		print("[dialog] <- horizon: ", data["conversation"], " valid_node=", is_instance_valid(player_node))
	if not is_instance_valid(player_node):
		return
	var props: Dictionary = data.duplicate()
	props.erase("position")
	props.erase("rotation")
	props.erase("velocity")
	if not props.is_empty():
		player_node.client_channel_data_update(props)

func create_player(event: Dictionary) -> void:
	# TODO have channel 0 (position , rotation) and 6 (parent_id)
	# we are here with position. rotation but not parent_id

	# print("Create player: %s" % event)
	var player_data = {}

	if event.has("zone_data"):
		player_data = event["zone_data"]
	else:
		player_data = event["data"]

	# Special code because received 2 times the gorc_zone_enter for the same player (my player)
	if players_list.has(event["object_id"]):
		# special case when parent to very far away object and have a gorc_zone_enter
		var player = players_list[event["object_id"]]
		if not is_instance_valid(player):  # freed with a deleted parent — drop the stale entry
			players_list.erase(event["object_id"])
			return
		var current_parent = player.get_parent()
		# "" is the WORLD frame (the star's space), not "no frame". The plain uuid lookup gave null for
		# it and reparent(null) failed; the world root has no uuid to compare either, hence nodes.
		var new_parent: Node = _frame_node(str(player_data["parent_id"]))
		var at := Vector3(player_data["position"]["x"], player_data["position"]["y"], player_data["position"]["z"])
		if current_parent == null and player_data["parent_id"] != null:
			print("case not coded")
		elif event["object_id"] == my_player_uuid:
			# OUR player: the same rule as a player update (see player_update), so a frame change of ours
			# always takes the view back and refreshes our ancestors, and a frame not here yet is waited for.
			if new_parent == null:
				my_pending_frame = {"parent_id": str(player_data["parent_id"]), "position": at}
			elif current_parent != new_parent:
				my_pending_frame = {}
				_apply_my_frame(player, new_parent, at)
				player.position = at
		elif new_parent != null and current_parent != new_parent:
			print("Reparenting player %s to new parent %s" % [event["object_id"], player_data["parent_id"]])
			player.reparent(new_parent)
			player.reset_physics_interpolation()
			player.net_reset_interp()
			player.position = at
		return

	if player_data["parent_id"] != "" and _search_parent_node(player_data["parent_id"]) == null:
		# store pending message
		pending_messages_player_parenting.append(event)
		print("Pending message for player %s because parent_id %s not found yet" % [event["object_id"], player_data["parent_id"]])
		return

	if event["object_id"] == my_player_uuid:
		# The server (Horizon) provides our display name (a generated pseudo when the
		# token is bypassed in dev). It is the single source of truth for the player
		# name — chat author, labels, HOME plates, future character screens.
		Globals.player_name = str(player_data.get("name", Globals.player_name))
		# await get_tree().create_timer(1).timeout
		# me:instantiate / me:enter / me:after (debug_perf): our own player made, then entering the tree
		# (its _ready: PlayerClient.setup, me:*), then what is done to it after.
		# me:rs_pending first: the first RenderingServer call of the main thread runs what the worker threads
		# queued (their meshes); a getter does it, so me:instantiate is the scene's own cost.
		var _me_tok: int = ClientPerf.scope_begin()
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)
		ClientPerf.scope_end("me:rs_pending", _me_tok)
		_me_tok = ClientPerf.scope_begin()
		var spawned_entity_instance = player_scene.instantiate()
		ClientPerf.scope_end("me:instantiate", _me_tok)
		_me_tok = ClientPerf.scope_begin()
		spawned_entity_instance.spawn_position = Vector3(
			player_data["position"]["x"], player_data["position"]["y"], player_data["position"]["z"]
		)
		spawned_entity_instance.name = my_player_uuid
		spawned_entity_instance.connect("hs_client_action_move", _on_client_action_move)
		spawned_entity_instance.tree_entered.connect(func():
			spawned_entity_instance.owner = get_tree().current_scene
		)
		spawned_entity_instance.set_physics_process(false)
		ClientPerf.scope_end("me:prepare", _me_tok)
		_me_tok = ClientPerf.scope_begin()

		var parented = false
		if player_data["parent_id"] != "":
			var parent = _search_parent_node(player_data["parent_id"])
			if parent != null:
				parented = true
				parent.add_child(spawned_entity_instance)

		if not parented:
			universe_scene.add_child(spawned_entity_instance)
		ClientPerf.scope_end("me:enter", _me_tok)
		_me_tok = ClientPerf.scope_begin()

		spawned_entity_instance.client_uuid = my_player_uuid
		spawned_entity_instance.connect("client_action_requested", _on_client_action_requested)
		player_entity = spawned_entity_instance
		players_list[event["object_id"]] = spawned_entity_instance
		my_player_created = true
		my_player_spawn_due_since = -1  # spawned: the watchdog has nothing left to watch
		# Record the uuid of each of my ancestors.
		my_parents_uuids = _collect_parents_uuids(spawned_entity_instance)
		ClientPerf.scope_end("me:after", _me_tok)
	else:
		# create remote player
		if not players_list.has(event["object_id"]):
			var remote_player_instance = player_scene.instantiate()
			remote_player_instance.spawn_position = Vector3(
				player_data["position"]["x"], player_data["position"]["y"], player_data["position"]["z"]
			)
			remote_player_instance.name = player_data["name"]
			remote_player_instance.remote_player = true
			remote_player_instance.tree_entered.connect(func():
				remote_player_instance.owner = get_tree().current_scene
			)
			remote_player_instance.set_physics_process(false)

			var parented = false
			if player_data["parent_id"] != "":
				var parent = _search_parent_node(player_data["parent_id"])
				if parent != null:
					parented = true
					parent.add_child(remote_player_instance)

			if not parented:
				universe_scene.add_child(remote_player_instance)

			remote_player_instance.client_uuid = event["object_id"]

			# Apply the orientation carried by the zone-enter snapshot. Without this the body keeps
			# player.tscn's default basis: on a curved planet surface that is not the local "up", so
			# the character appears lying flat on the ground. It used to be corrected by the first
			# "move" that arrived — but a player standing still sends no move, so it stayed down
			# forever. Same frame convention as net_set_target(): rotation is replicated in the
			# parent-local frame and applied directly as the local basis.
			if player_data.has("rotation"):
				remote_player_instance.net_set_target(
					remote_player_instance.position,
					Vector3(
						player_data["rotation"]["x"],
						player_data["rotation"]["y"],
						player_data["rotation"]["z"]
					)
				)
				remote_player_instance.net_reset_interp()

			players_list[event["object_id"]] = remote_player_instance

	# Late-join: apply the player's CURRENT full state right after creating it (torch on, tool out,
	# helmet off, …), not just position/name/parent — the whole state rides the gorc_zone_enter
	# snapshot. Same path as the live deltas below, so future properties are covered for free.
	# `player:props` (debug_perf): that state applied, the appearance with it (the body built again).
	var _props_tok: int = ClientPerf.scope_begin()
	_apply_player_gameplay_props(players_list.get(event["object_id"], null), player_data)
	# Its other channels, if they came first (the appearance).
	if _player_side_channels.has(event["object_id"]):
		_apply_player_gameplay_props(players_list.get(event["object_id"], null), _player_side_channels[event["object_id"]])
		_player_side_channels.erase(event["object_id"])
	ClientPerf.scope_end("player:props", _props_tok)

	NetworkOrchestrator.set_gameserver_number_players.emit(players_list.size() + 1)


## A player's state from a channel other than 0 (zone entry or update): applied to its body, or kept
## until create_player builds it.
func _player_side_channel(object_id: String, data: Dictionary) -> void:
	var player = players_list.get(object_id, null)
	if player != null and is_instance_valid(player):
		_apply_player_gameplay_props(player, data)
		return
	if not _player_side_channels.has(object_id):
		_player_side_channels[object_id] = {}
	(_player_side_channels[object_id] as Dictionary).merge(data, true)

## The event of an object already waiting on a missing parent, {} if it is not. Repeated updates for an
## unbuilt object also reach the create path: they go into that event, the queue holds an object once.
func _pending_generic_object(object_id: String) -> Dictionary:
	for m in pending_messages_generic_objects_parenting:
		if str(m.get("object_id", "")) == object_id:
			return m
	return {}

func create_generic_object(event: Dictionary) -> void:
	# for better readability, we store in variable couple key/values
	var object_id = event["object_id"]
	var object_type = event["object_type"]
	var object_data = event["object_data"]

	if not props_list.has(object_type):
		props_list[object_type] = {}

	# special case for serverinfo, not create object in godot for it
	if object_type == "serverinfo":
		return

	# A lingering entry may point at a FREED node: a prop parented to another object (a crate in a bed,
	# a carried item) is freed by Godot together with that parent when the parent is deleted, but only
	# the parent's own props_list entry is erased — the child's is not. Drop the stale entry so we fall
	# through to the create branch and re-instantiate it fresh, instead of touching a freed instance.
	if props_list[object_type].has(object_id) and not is_instance_valid(props_list[object_type][object_id]):
		props_list[object_type].erase(object_id)

	if props_list[object_type].has(object_id):
		var prop_instance = props_list[object_type][object_id]
		# Address the networking through the PropSync component when present; fall back to the root for
		# props not yet migrated (incremental). get_parent()/tree ops stay on the root body.
		var net = PropSync.of(prop_instance)
		if net == null:
			net = prop_instance
		# manage special case for new parent (only when it actually changes — parent_id rides the
		# 30/s zone-0 channel, so reapplying it every frame would churn the carry).
		if object_data.has("parent_id"):
			if object_data["parent_id"] != "":
				var parent = _search_parent_node(object_data["parent_id"])
				# Only reparent when the new parent is KNOWN. If it isn't resolved yet, leave the prop
				# where it is — do NOT detach a bed-riding crate just because its truck wasn't found
				# for one frame (GORC zone churn at speed), or it stops following the truck.
				if parent != null and prop_instance.get_parent() != parent:
					net.client_parent_change(parent)
			elif prop_instance.get_parent() != universe_scene:
				net.client_parent_change(universe_scene)
		#print("client_channel_data_update (1) for existing object %s" % object_id)
		net.client_channel_data_update(object_data)

	else:
		# The item does not exist yet. Merge any channel data buffered earlier so we decide
		# instantiation with the full picture (replication channels can arrive in any order).
		var merged: Dictionary = event["object_data"].duplicate()
		# Complete but waiting for its parent: what came since goes over what it was queued with.
		var queued: Dictionary = _pending_generic_object(object_id)
		if not queued.is_empty():
			merged.merge(queued["object_data"])
		if props_pre_creations.has(object_id):
			for channel in props_pre_creations[object_id]["channels"]:
				merged.merge(props_pre_creations[object_id]["channels"][channel])

		# A prop is only instantiated once we have BOTH its scene (scenename) AND its
		# placement (parent_id) — these may travel on different replication channels. A
		# client that only received the data channel (e.g. between two zone distances) must
		# NOT spawn the prop at the world origin: buffer and wait for the other channel.
		if merged.has("scenename") and merged.has("parent_id"):
			props_pre_creations.erase(object_id)
			object_data = merged
			event["object_data"] = merged

			var parent = null
			if object_data["parent_id"] != "":
				parent = _search_parent_node(object_data["parent_id"])
				if parent == null:
					# parent object not created yet -> wait for it. Queued ONCE: this path is now also
					# reached from update_generic_object, which fires many times a second, and stacking
					# a duplicate per update would grow the queue without bound.
					if queued.is_empty():
						pending_messages_generic_objects_parenting.append(event)
						print("Pending message for object %s because parent_id %s not found yet" % [object_id, object_data["parent_id"]])
					else:
						queued["object_data"] = merged
					return
			if not queued.is_empty():
				pending_messages_generic_objects_parenting.erase(queued)  # its new parent is here: built now

			var prop_scene: PackedScene
			# And by scene (`spawn:<file>`, `spawn_load:<file>` the first time it is read): which buildings
			# a village arrival pays for — 5 s of spawning over 44 s of arrival, by kind (2026-11-28).
			var _spawn_kind: String = str(object_data["scenename"]).get_file().get_basename()
			if props_scene.has(object_data["scenename"]):
				prop_scene = props_scene[object_data["scenename"]]
			else:
				var _load_tok: int = ClientPerf.scope_begin()
				prop_scene = load("res://" + object_data["scenename"])
				ClientPerf.scope_end("spawn_load:" + _spawn_kind, _load_tok)
				# Kept: nothing else holds a PackedScene once it is instanced, so the engine dropped it and the
				# next one was read from disk again — 114 shelves of a village, 114 reads, 0.66 s (2026-11-28).
				if prop_scene != null:
					props_scene[object_data["scenename"]] = prop_scene
			# A persisted prop can reference a scene that no longer exists at that path (moved/renamed
			# by the asset-taxonomy migration). Skip it instead of crashing the whole loader.
			if prop_scene == null:
				push_warning("create_generic_object: scene not found for scenename '%s' (uuid %s), skipping" \
					% [object_data["scenename"], object_id])
				return
			# `prop:spawn` on the [CPerf+] heartbeat, with a separate scope for the rocks: walking into
			# a mining field lands hundreds of props in a handful of frames, and this is the one place
			# that measures what ONE of them costs the main thread end to end (instantiate + the
			# first channel apply + entering the tree, which is where _ready runs).
			var _spawn_tok: int = ClientPerf.scope_begin()
			var _spawn_scope: String = "prop:spawn:rock" \
					if str(object_data["scenename"]).contains("rock_mining") else "prop:spawn"

			var prop_instance = prop_scene.instantiate()
			# The machines' CSG blockouts drawn from their baked meshes, before Godot works their booleans
			# out at the end of this frame (~90 ms for a garage): see CsgBake.
			CsgBake.swap(prop_instance)
			# Fringe on the ground, draw distance for buildings, no physics of its own: the dressing
			# every client-side replica gets (see ReplicaDress; the menu stage dresses its props alike).
			ReplicaDress.prepare(prop_instance)
			# Address networking via the PropSync component when present; fall back to the root
			# (incremental migration). Physics/freeze stay on the root body.
			var net = PropSync.of(prop_instance)
			if net == null:
				net = prop_instance
			prop_instance.tree_entered.connect(func():
				prop_instance.owner = get_tree().current_scene
			)

			net.uuid = object_id

			# client_channel_data_update must be called before parent for the position
			# (`spawn_data:<file>`: the data applied out of the tree; `spawn_enter:<file>`: entering it.)
			var _step_tok: int = ClientPerf.scope_begin()
			net.client_channel_data_update(object_data)
			ClientPerf.scope_end("spawn_data:" + _spawn_kind, _step_tok)

			_step_tok = ClientPerf.scope_begin()
			if parent != null:
				parent.add_child(prop_instance)
			else:
				# parent_id == "" -> root-level object, attach to the universe.
				universe_scene.add_child(prop_instance)
			ClientPerf.scope_end("spawn_enter:" + _spawn_kind, _step_tok)
			ClientPerf.scope_end(_spawn_scope, _spawn_tok)
			ClientPerf.scope_end("spawn:" + _spawn_kind, _spawn_tok)

			props_list[object_type][object_id] = prop_instance
			# Far from the camera it sleeps (out of physics, drawn by a shared MultiMesh): see PropDormancy.
			PropDormancy.track(prop_instance)

			# generic object created: if OUR player was moved under it before it arrived, go there now
			_resolve_my_pending_frame()
			# generic object created, now process pending messages for players waiting for this generic object as parent
			for pending_message in pending_messages_player_parenting.duplicate():
				var pending_player_data = {}
				if pending_message.has("zone_data"):
					pending_player_data = pending_message["zone_data"]
				else:
					pending_player_data = pending_message["data"]
				if pending_player_data["parent_id"] == event["object_id"]:
					print(
						"Processing pending message for player %s now that parent_id %s is available" % [
							pending_message["object_id"],
							pending_player_data["parent_id"]
						]
					)
					_backlog.push_next({"type": PENDING_PLAYER, "event": pending_message})
					pending_messages_player_parenting.erase(pending_message)

			# generic object created, now process pending messages for generic objects waiting for this generic object as parent
			for pending_message in pending_messages_generic_objects_parenting.duplicate():
				var pending_object_data = {}
				pending_object_data = pending_message["object_data"]
				if pending_object_data["parent_id"] == object_id:
					print(
						"Processing pending message for generic object %s now that parent_id %s is available" % [
							pending_message["object_id"],
							pending_object_data["parent_id"]
						]
					)
					pending_messages_generic_objects_parenting.erase(pending_message)
					_backlog.push_next({"type": PENDING_OBJECT, "event": pending_message})
		else:
			# Missing scenename or parent_id: buffer THIS channel's data and wait for the
			# other channel (the merge above will then have everything to instantiate).
			if not props_pre_creations.has(object_id):
				# Nothing is logged here on purpose: waiting for the other channel is the NORMAL path,
				# and announcing it printed several hundred lines per connection — noise that buried
				# the one line that matters. Only a prop still half-received after STUCK_PROP_MS says
				# anything, and by then it never will complete (see _report_stuck_pre_creations).
				props_pre_creations[object_id] = {
					"type": object_type,
					"channels": {}
				}
			# ADDED to what the channel already brought, never in its place: the zone entry carries the whole
			# channel, an update only what changed. Horizon writes an arriving player in their building's
			# `apartments` while that building is still coming in: replaced, its channel lost parent_id, which
			# is never sent again, and the player could not spawn (ERREUR 1337, preprod 2026-12-15).
			var channels: Dictionary = props_pre_creations[object_id]["channels"]
			if not channels.has(event["channel"]):
				channels[event["channel"]] = {}
			(channels[event["channel"]] as Dictionary).merge(event["object_data"], true)
			if not props_pre_creations[object_id].has("since"):
				props_pre_creations[object_id]["since"] = Time.get_ticks_msec()

## Names the props that are STUCK half-received, and only those.
##
## A prop needs both its scene (scenename) and its placement (parent_id), and they travel on separate
## replication channels — so being half-received is the NORMAL state for a fraction of a second, and
## logging it as it happens buries the real fault under a hundred harmless lines. What is not normal is
## being half-received minutes later: the server only sends a property when it CHANGES, and scenename
## changes exactly once, at creation, so a channel we never received is never resent. Those props are
## invisible for the rest of the session. Reported once each, when the wait stops being plausible.
func _report_stuck_pre_creations() -> void:
	var now: int = Time.get_ticks_msec()
	for object_id in props_pre_creations:
		var entry: Dictionary = props_pre_creations[object_id]
		if entry.get("reported", false) or now - int(entry.get("since", now)) < STUCK_PROP_MS:
			continue
		entry["reported"] = true
		var merged: Dictionary = {}
		for channel in entry["channels"]:
			merged.merge(entry["channels"][channel])
		var missing: Array[String] = []
		if not merged.has("scenename"):
			missing.append("scenename")
		if not merged.has("parent_id"):
			missing.append("parent_id")
		print("[client][STUCK] %s %s never received %s (has channels %s) — it will stay invisible" % [
			entry["type"], object_id, ", ".join(missing), entry["channels"].keys()
		])


## Fails the connection when our own body never arrives, instead of leaving the client on the loading
## splash forever. The splash is removed by the player itself (see PlayerClient.setup), so "no player"
## and "still loading" look identical on screen — this turns it into the error dialog it really is,
## with what we were waiting on.
func _watch_own_player_spawn() -> void:
	if my_player_created or my_player_spawn_due_since < 0:
		return
	var now: int = Time.get_ticks_msec()
	if now - my_player_spawn_due_since < SPAWN_TIMEOUT_MS:
		return
	# The zone is still being built, only slowly: what we wait for may be a few events further down.
	var zone_still_coming: bool = _backlog.any_waiting(is_zone_build_event)
	if zone_still_coming:
		if _spawn_backlog_since < 0:
			_spawn_backlog_since = now
			print("[client] spawn watchdog: %d s without a zone entry built, %d events still waiting — waiting for them"
					% [SPAWN_TIMEOUT_MS / 1000, _backlog.size()])
		if now - _spawn_backlog_since < SPAWN_BACKLOG_GRACE_MS:
			my_player_spawn_due_since = now
			return
	my_player_spawn_due_since = -1  # report once, then stop
	var waiting_on: String = ""
	for pending_message in pending_messages_player_parenting:
		if str(pending_message.get("object_id", "")) != my_player_uuid:
			continue
		var pending_player_data: Dictionary = pending_message.get("zone_data", pending_message.get("data", {}))
		waiting_on = str(pending_player_data.get("parent_id", ""))
		break
	var where: Dictionary = {}
	if waiting_on != "":
		where = object_whereabouts(waiting_on, _backlog, props_pre_creations,
				pending_messages_generic_objects_parenting)
	var waited_s: int = int((now - _spawn_awaited_since) / 1000.0) if _spawn_awaited_since >= 0 else 0
	if zone_still_coming:
		GameOrchestrator.connexion_error_message = spawn_too_slow_message(waited_s, _backlog.size())
	else:
		GameOrchestrator.connexion_error_message = spawn_failure_message(my_player_uuid, waiting_on, where)
	push_error(("Fatal error, my player never spawned on client side: 7002 (%s) — parent %s: %s, %d events waiting, "
			+ "%d props half-received, %d props waiting for a parent, %d s since init_ack")
			% [GameOrchestrator.connexion_error_message, waiting_on if waiting_on != "" else "-", where,
			_backlog.size(), props_pre_creations.size(), pending_messages_generic_objects_parenting.size(), waited_s])
	GameOrchestrator.change_game_state(GameOrchestrator.GameStates.CONNEXION_ERROR)


## Does [param event], still in the backlog, build part of the zone: a zone entry, or an object or a
## player that was waiting for its parent?
static func is_zone_build_event(event: Dictionary) -> bool:
	return str(event.get("type", "")) in ["gorc_zone_enter", PENDING_OBJECT, PENDING_PLAYER]


## Where the object [param uuid], not in the tree, is on its way, from the client's own queues:
## {"state": "backlog"} its zone entry is still waiting in [param backlog]; {"state": "incomplete",
## "missing": [...]} received on part of its channels only ([param pre_creations]); {"state": "orphan",
## "parent_id": ..., "parent": <the same for that parent>} built-ready but waiting for its own parent
## ([param pending_objects]); {"state": "never"} nothing of it ever reached us.
static func object_whereabouts(uuid: String, backlog: NetBacklog, pre_creations: Dictionary,
		pending_objects: Array, depth: int = 0) -> Dictionary:
	if backlog.any_waiting(func(e: Dictionary) -> bool:
			return str(e.get("object_id", "")) == uuid and str(e.get("type", "")) == "gorc_zone_enter"):
		return {"state": "backlog"}
	for pending in pending_objects:
		if str(pending.get("object_id", "")) != uuid:
			continue
		var parent_id: String = str((pending.get("object_data", {}) as Dictionary).get("parent_id", ""))
		var parent: Dictionary = {"state": "?"}
		if depth < 8 and parent_id != "":  # a chain of frames is a few deep; a cycle must not hang us
			parent = object_whereabouts(parent_id, backlog, pre_creations, pending_objects, depth + 1)
		return {"state": "orphan", "parent_id": parent_id, "parent": parent}
	if pre_creations.has(uuid):
		var merged: Dictionary = {}
		var channels: Dictionary = pre_creations[uuid].get("channels", {})
		for channel in channels:
			merged.merge(channels[channel])
		var missing: Array[String] = []
		for key in ["scenename", "parent_id"]:
			if not merged.has(key):
				missing.append(key)
		return {"state": "incomplete", "missing": missing}
	return {"state": "never"}


## The error screen's words when our body never spawned: our own creation never came ([param
## waiting_on] empty), or it waits for a parent that is [param where] (see object_whereabouts).
static func spawn_failure_message(player_uuid: String, waiting_on: String, where: Dictionary) -> String:
	if waiting_on == "":
		return TranslationServer.translate("%%ERR_NO_PLAYER") % player_uuid
	match str(where.get("state", "never")):
		"incomplete":
			return TranslationServer.translate("%%ERR_PARENT_INCOMPLETE") % [
				waiting_on, ", ".join(where.get("missing", []))]
		"orphan":
			# Name the ancestor that is really missing, at the end of the chain.
			var missing: String = str(where.get("parent_id", ""))
			var link: Dictionary = where.get("parent", {})
			while str(link.get("state", "")) == "orphan":
				missing = str(link.get("parent_id", ""))
				link = link.get("parent", {})
			return TranslationServer.translate("%%ERR_PARENT_ORPHAN") % [waiting_on, missing]
	return TranslationServer.translate("%%ERR_NO_PARENT") % waiting_on


## The error screen's words when the zone was still being built after the grace: the client receives
## faster than it builds.
static func spawn_too_slow_message(waited_s: int, events_waiting: int) -> String:
	return TranslationServer.translate("%%ERR_SPAWN_TOO_SLOW") % [waited_s, events_waiting]


## What the connection-error screen says for Horizon's `error` [param event]: our own wording for the
## codes of ERROR_MESSAGE_KEYS (both mean "relaunch from the launcher"), Horizon's message otherwise.
static func error_message_for(event: Dictionary) -> String:
	if int(event.get("code", 0)) == BARRED_CODE:
		var until: String = str(event.get("until", "")).left(16).replace("T", " ")
		if until == "":
			return TranslationServer.translate("%%ERR_BARRED") % str(event.get("reason", ""))
		return TranslationServer.translate("%%ERR_BARRED_UNTIL") % [until + " UTC", str(event.get("reason", ""))]
	var key: String = str(ERROR_MESSAGE_KEYS.get(int(event.get("code", 0)), ""))
	if key != "":
		return TranslationServer.translate(key)
	return str(event.get("message", ""))


## `net:update` — the steady-state counterpart of net:create: every replicated property change for
## every prop, several times a second each. Separated so a zone's ARRIVAL cost and its ONGOING cost
## can never be mistaken for one another.
func update_generic_object(event: Dictionary) -> void:
	var _update_tok: int = _net_t()
	_update_generic_object(event)
	_net_t_end("net:update", _update_tok)


func _update_generic_object(event: Dictionary) -> void:
	# for better readability, we store in variable couple key/values
	var object_id = event["object_id"]
	var object_type = event["object_type"]
	var object_data = event["object_data"]

	# TEMPORARY (cut diagnosis): the LAST unknown. The server proves it queues and flushes a rock's
	# fracture list, yet the piece stays whole here. This says whether the update reaches the client
	# process at all — logged before any routing, so a lookup or channel filter further down cannot
	# hide it.
	if _net_echo and object_type == "miningrock" and (object_data as Dictionary).has("fractures"):
		print("[cut] RECV %s ch=%s known=%s fractures=%s" % [
			str(object_id).substr(0, 8), event.get("channel", "?"),
			props_list.get(object_type, {}).has(object_id),
			(object_data["fractures"] as Array).map(
				func(f): return (f as Dictionary).get("fractured", "<absent>"))])

	if object_type == "serverinfo":
		if object_data.has("godotserver"):
			if object_data["godotserver"].has("players_number"):
				NetworkOrchestrator.set_gameserver_number_players.emit(object_data["godotserver"]["players_number"])
			if object_data["godotserver"].has("tps"):
				NetworkOrchestrator.set_gameserver_server_tps.emit(object_data["godotserver"]["tps"])
			if object_data["godotserver"].has("objects_number"):
				NetworkOrchestrator.set_gameserver_number_objects.emit(object_data["godotserver"]["objects_number"])
			if object_data["godotserver"].has("scenes_number"):
				NetworkOrchestrator.set_gameserver_number_scenes.emit(object_data["godotserver"]["scenes_number"])
			if object_data["godotserver"].has("scenes_number_actives"):
				NetworkOrchestrator.set_gameserver_number_active_scenes.emit(object_data["godotserver"]["scenes_number_actives"])
			if object_data["godotserver"].has("zones"):
				NetworkOrchestrator.set_gameserver_zones.emit(object_data["godotserver"]["zones"])
			if object_data["godotserver"].has("name"):
				NetworkOrchestrator.set_gameserver_name.emit(object_data["godotserver"]["name"])
		if object_data.has("universe"):
			if object_data["universe"].has("godotservers_number"):
				NetworkOrchestrator.set_universe_servers.emit(object_data["universe"]["godotservers_number"])
			if object_data["universe"].has("players_number"):
				NetworkOrchestrator.set_universe_players.emit(object_data["universe"]["players_number"])
		return

	if object_type == "player":
		# A player is just another replicated object. Apply the gameplay properties
		# (tools, head, perforating, carrying, ...); position/rotation/velocity come
		# from the dedicated "move" path, so skip them here.
		if players_list.has(object_id):
			var player_instance = players_list[object_id]
			# The node may already be FREED while its entry lingers here (freed along with a deleted
			# parent, or a late update after delete_player). Passing a freed object to the typed
			# _apply_player_gameplay_props is rejected outright ("previously freed ... not a subclass
			# of the expected argument class"), once per update.
			# Skip the update, but do NOT erase the entry: player_update() reads the same dictionary
			# and treats a MISSING own player as fatal ("my player deleted on client side: 7001" ->
			# CONNEXION_ERROR -> the client drops the session). Removing entries is delete_player's
			# job; a read path must never shrink the roster.
			if not is_instance_valid(player_instance):
				return
			_apply_player_gameplay_props(player_instance, object_data)
		elif (object_data as Dictionary).has("appearance"):
			_player_side_channel(str(object_id), object_data)  # its look, before its body: kept for it
		else:
			print("Update player property but player not found: %s" % object_id)
		return

	if props_list.has(object_type):
		if props_list[object_type].has(object_id):
			var prop_instance = props_list[object_type][object_id]
			# The node may already be FREED while its entry lingers here: a prop parented to another
			# object (a crate in a truck bed, a carried item) is freed by Godot together with that
			# parent when the parent is deleted, but only the PARENT's own props_list entry is erased —
			# the child's is not. A late update for the child then lands on a freed instance. Drop the
			# stale entry and bail (a later create re-instantiates it fresh if it comes back).
			if not is_instance_valid(prop_instance):
				# DIAGNOSTIC: this erase was silent, and it is the point of no return — nothing ever
				# re-creates the object afterwards, so every later update just prints "not found".
				print("[diag] prop %s (%s) was FREED (parent deleted?) — dropping its entry" \
						% [object_id, object_type])
				props_list[object_type].erase(object_id)
				return
			# Address networking via the PropSync component when present; fall back to the root
			# (incremental migration). get_parent()/tree ops stay on the root body.
			var net = PropSync.of(prop_instance)
			if net == null:
				net = prop_instance
			# Reparent ONLY when the parent actually changes. parent_id rides zone 0 (30/s), so without
			# this guard we'd reparent every prop every frame (spam + churn that fights the carry).
			if object_data.has("parent_id"):
				if object_data["parent_id"] != "":
					var parent = _search_parent_node(object_data["parent_id"])
					if parent != null and prop_instance.get_parent() != parent:
						net.client_parent_change(parent)
				elif prop_instance.get_parent() != universe_scene:
					# parent_id "" -> dropped to the world root. Reparent, else it stays stuck under
					# its old parent (truck/player) on the client (it was never moved back).
					net.client_parent_change(universe_scene)

			#print("client_channel_data_update (5) for existing object %s" % object_id)
			net.client_channel_data_update(object_data)
		else:
			# DIAGNOSTIC: once per object (this used to fire tens of thousands of times), and now says
			# WHY — still buffered waiting for a channel, still queued on a missing parent, or neither
			# (i.e. it was created and then lost).
			if not _missing_object_reported.has(object_id):
				_missing_object_reported[object_id] = true
				var state := "unknown (created then lost?)"
				if props_pre_creations.has(object_id):
					state = "buffered in props_pre_creations, channels=%s" \
							% str(props_pre_creations[object_id]["channels"].keys())
				else:
					for m in pending_messages_generic_objects_parenting:
						if m.get("object_id", "") == object_id:
							state = "queued on missing parent %s" % m["object_data"].get("parent_id", "?")
							break
				print("[diag] Update for unbuilt object %s (%s) — %s" % [object_id, object_type, state])
			# An update carries genuine replicated data — for a vehicle that includes `scenename`
			# (see addons/dyingstar/network_defs.json). Dropping it is a POINT OF NO RETURN: a client
			# rebuild wipes props_pre_creations while Horizon, which already sent the gorc_zone_enter,
			# never replays it, so the object can only ever be described by updates from then on. Feed
			# it back through the create path, which either completes the object or re-buffers it.
			create_generic_object(event)
	else:
		print("Update generic object but type not found: %s" % object_type)

func delete_player(event: Dictionary) -> void:
	if int(event["channel"]) == HANDS_CHANNEL:
		# Out of a VR player's hands zone (Horizon's zone 2, 40 m): its last hands would stay frozen in the
		# air -- its avatar takes the animation's back (PlayerClient._remote_hands_in).
		var far = players_list.get(event["object_id"], null)
		if far != null and is_instance_valid(far):
			_apply_player_gameplay_props(far, {"vr_hands": ""})
		return
	if not int(event["channel"]) == 0:
		return
	_player_side_channels.erase(event["object_id"])
	# NEVER our own body. players_list holds it alongside every remote one, and this function used to
	# free whatever uuid it was handed — so a zone exit naming OUR player deleted the body we are
	# playing, and with it our camera and our input. The view then fell to whatever camera was left
	# (an NPC's, a truck's mirror) and nothing answered any more.
	#
	# A zone exit for ourselves is not something to obey: we are, by construction, always in our own
	# zone. Whatever made the server or Horizon say otherwise, the body is not ours to delete here —
	# it is created by create_player and it leaves with the session.
	if event["object_id"] == my_player_uuid:
		push_warning("[client] ignoring a zone exit for MY OWN player (%s) — we are always in our own zone"
				% event["object_id"])
		return
	if players_list.has(event["object_id"]):
		var remote_player = players_list[event["object_id"]]
		players_list.erase(event["object_id"])
		if is_instance_valid(remote_player):  # may already be freed with a deleted parent
			_set_down_carried(remote_player)
			remote_player.queue_free()
		NetworkOrchestrator.set_gameserver_number_players.emit(players_list.size() - 1)
		print("Player %s has been removed." % event["object_id"])
	else:
		print("Player to delete %s not found." % event)

## What a leaving player carries, set down where it is before their body is freed: a carried prop is a child
## of that body here. Horizon tells us a player left before the game server's drop of their load reaches us
## (8 ms after, 2026-12-10): freed with the body, the crate was gone from this client while it lay on the
## ground for everyone else, until the zone was entered again. The drop that follows places it as usual.
func _set_down_carried(remote_player: Node) -> void:
	var ground: Node = remote_player.get_parent()
	if ground == null:
		return
	for child: Node in remote_player.get_children():
		var net := PropSync.of(child)
		if net != null:
			net.client_parent_change(ground)


## The clocks a move came with, unix ms (-1 when absent): the game server's simulation time, then
## Horizon's on receiving it and on sending it to us.
static func _move_clocks(data: Dictionary) -> PackedFloat64Array:
	var clocks := PackedFloat64Array()
	for key: String in ["servergodot_ms", "horizon_received_ms", "horizon_sent_ms"]:
		var value = data.get(key)
		clocks.append(float(value) if value is float or value is int else -1.0)
	return clocks


func player_update(message: Dictionary) -> void:
	# Player movement only (position/rotation/parenting). Gameplay properties are
	# replicated through the unified update_generic_object() path, like any prop.
	if int(message["channel"]) == 0:
		var uuid = message["object_id"]
		if players_list.has(uuid):
			if message["event_type"] == "move":
				var player = players_list[uuid]
				if not is_instance_valid(player):
					players_list.erase(uuid)
					return
				# A parent_id is reliable, a position is not: a new parent whose first position took too
				# long comes alone (godot_net's HOLD_TIMEOUT). It is applied all the same, the body keeps
				# its place in the world and the next move sets its position in the new frame. Dropped,
				# that next move would be read in the old frame, for good: the parent is declared once.
				var has_position: bool = message["data"].has("position")
				var ppos := Vector3.ZERO
				if has_position:
					ppos = Vector3(
						message["data"]["position"]["x"],
						message["data"]["position"]["y"],
						message["data"]["position"]["z"]
					)
				if uuid == my_player_uuid:
					if message["data"].has("parent_id"):
						my_pending_frame = {}
						var parent = _frame_node(message["data"]["parent_id"])
						if parent == null:
							# The server declared a frame we cannot resolve YET: its object has not entered
							# our GORC zones (arriving by teleporter in a station is exactly that). The
							# server only re-declares on change, so the declaration is kept and replayed
							# the moment that object is created — see _resolve_my_pending_frame. Until
							# then we stay put: this position is measured in a frame we do not have.
							my_pending_frame = {"parent_id": str(message["data"]["parent_id"])}
							if has_position:
								my_pending_frame["position"] = ppos
							push_warning("[client] my player: parent_id %s not here yet, waiting for it"
									% message["data"]["parent_id"])
						else:
							_apply_my_frame(player, parent, ppos)
					elif not my_pending_frame.is_empty() and has_position:
						my_pending_frame["position"] = ppos  # still measured in the frame we are waiting for
					if my_pending_frame.is_empty() and has_position:
						player.net_set_local_target(ppos, _move_clocks(message["data"]))
				else:
					# Remote player: smooth it (entity interpolation) instead of teleporting at 30 Hz.
					if message["data"].has("parent_id"):
						var parent = _frame_node(message["data"]["parent_id"])
						if parent == null:
							push_warning("[client] player %s: unresolved parent_id %s — its frame now diverges from the server"
									% [uuid, message["data"]["parent_id"]])
						elif player.get_parent() != parent:
							player.reparent(parent)
							player.reset_physics_interpolation()
							player.net_reset_interp()
					if has_position:
						var prot := Vector3(
							message["data"]["rotation"]["x"],
							message["data"]["rotation"]["y"],
							message["data"]["rotation"]["z"]
						)
						player.net_set_target(ppos, prot)
		else:
			# Another player's move before its zone entry, or after its exit: dropped, the next one places it.
			if uuid == my_player_uuid:
				if not my_player_created:
					# We have never been spawned: the server streams our movement from its first tick,
					# while the zone entry that CREATES us waits on its parent object. This is a race at
					# join time, not a deletion — killing the session here dropped players who were about
					# to spawn normally. _watch_own_player_spawn() reports it if it really never comes.
					if not _own_player_missing_reported:
						_own_player_missing_reported = true
						push_warning("[client] my player: move received before its zone entry — still waiting to spawn")
					return
				print("My player seems deleted...")
				# Disconnect from server with error
				push_error("Fatal error, my player deleted on client side: 7001")
				GameOrchestrator.change_game_state(GameOrchestrator.GameStates.CONNEXION_ERROR)


func vocal_manage(event: Dictionary) -> void:
	var may_speak: bool = bool(event.get("can_publish", true))
	var joined: Node = get_node_or_null("LiveKitAudio")
	if joined != null:
		if joined.use_token(event["token"], may_speak):
			# Social's sanctions say why and until when (the DataPad's reputation page).
			ChatNetwork.notification_received.emit({"type": "voice",
					"body": tr("%%VOICE_GIVEN_BACK" if may_speak else "%%VOICE_TAKEN_AWAY")})
		return
	var missing: Array[String] = LIVEKIT_SCRIPT.missing_system_libraries()
	if not missing.is_empty():
		push_warning("[livekit] Voice chat off: %s not found on this system" % ", ".join(missing))
		return
	# Message type:
	# {
	#   "event_type": "livekit_token",
	#   "livekit_url": "ws://192.168.49.2:30188",
	#   "room": "global_room",
	#   "token": "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJleHAdWxsfQ.wzK7yErqGvFxZroIYXiy35cNaQ9R02gTpppk-hTLx5k"
	# }
	var livekit_node := LIVEKIT_SCRIPT.new()
	livekit_node.name = "LiveKitAudio"
	livekit_node.livekit_url = event["livekit_url"]
	livekit_node.livekit_token = event["token"]
	livekit_node.may_speak = may_speak
	add_child(livekit_node)

## Horizon lets us hear a player it had forbidden (livekit.gd hears everybody near us otherwise).
func vocal_subscribe_manage(event: Dictionary) -> void:
	var lk: Node = get_node_or_null("LiveKitAudio")
	if lk != null and event.has("participant_uuid"):
		lk.allow_participant(event["participant_uuid"])

func vocal_unsubscribe_manage(event: Dictionary) -> void:
	var lk: Node = get_node_or_null("LiveKitAudio")
	if lk != null and event.has("participant_uuid"):
		lk.forbid_participant(event["participant_uuid"])

func _standardize_object(event: Dictionary) -> Dictionary:
	var channel = 0
	var object_id = ""
	var object_type = ""
	var player_id = ""
	var timestamp = 0

	if event.has("channel"):
		channel = event["channel"]
	else:
		print("ERROR: event has no channel field: %s" % event)

	if event.has("object_id"):
		object_id = event["object_id"]
	else:
		print("ERROR: event has no object_id field: %s" % event)

	if event.has("object_type"):
		object_type = event["object_type"]
	else:
		print("ERROR: event has no object_type field: %s" % event)

	if event.has("player_id"):
		player_id = event["player_id"]
	else:
		print("ERROR: event has no player_id field: %s" % event)

	if event.has("timestamp"):
		timestamp = event["timestamp"]
		# The SAME clock the game server calibrates on (see ServerNetwork), so both sides derive the
		# celestial positions from one shared instant instead of from two Windows clocks that merely
		# happen to be close. Nothing else about time crosses the network.
		Globals.sync_clock(float(timestamp))
	else:
		print("ERROR: event has no timestamp field: %s" % event)

	var new_event = {
		"channel": channel,
		"object_id": object_id,
		"object_type": object_type,
		"player_id": player_id,
		"timestamp": timestamp,
		"object_data": {},
	}
	if event.has("zone_data"):
		new_event["object_data"] = event["zone_data"]
	elif event.has("object_data"):
		new_event["object_data"] = event["object_data"]
	elif event.has("data"):
		if event["data"].has("object_data"):
			new_event["object_data"] = event["data"]["object_data"]
		else:
			new_event["object_data"] = event["data"]
	else:
		print("ERROR: event has no data field: %s" % event)

	return new_event

func remove_loading_node():
	# get_node_or_null, not get_node: the splash may already be gone (a previous error path freed it),
	# and get_node would log a spurious "Node not found" on the way out.
	var loading_node = get_tree().root.get_node_or_null("Loading")
	if loading_node != null:
		loading_node.queue_free()
