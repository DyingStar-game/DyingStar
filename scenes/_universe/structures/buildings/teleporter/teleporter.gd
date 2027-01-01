class_name Teleporter
extends Node3D

## Dev cabin that sends you to a point of interest, or to coordinates you type in.
##
## Replaces the seven hard-coded pads (the `TELEPORT_TARGETS` wall): a destination is now chosen at
## runtime from the whole system rather than compiled in, and its height is resolved against the
## destination's real terrain instead of a cartesian offset copied by hand.
##
## SPLIT OF DUTIES — this script is the only place the two sides meet, and it keeps them apart:
##   CLIENT — builds nothing and decides nothing. It feeds [TeleporterUI] the catalogue and forwards
##            the chosen destination as a plain action.
##
## There is no "Return": you only ever leave from a cabin, and a trip lands you where there is none —
## the way back is another cabin (one stands aboard the station).
##   SERVER — the only one that resolves a body, a height and a position, and the only one that moves
##            anybody. It re-validates everything: the payload names a place, never an outcome.
##
## The screen contract is [ScreenTarget]'s: expose update_screen(data), plus the optional
## set_screen_actor() and is_typing(). Same wiring as the mining depot.

## Key in [constant Globals.ENABLED_DEV_TOOLS]. It has no InputMap binding — the cabin is walked
## into, not pressed — so nothing in the controls menu looks for it; the entry is purely the switch.
const DEV_TOOL: StringName = &"teleporter"
## Metres of air left under a vehicle that travels with you: enough to settle onto its wheels.
const VEHICLE_CLEARANCE_M: float = 0.5
## Most things one trip carries. A cabin holds a truck and a few people comfortably; the cap is only
## there so a shape query can never walk an unbounded list.
const MAX_TRAVELLERS: int = 16
## Metres of air left under a passenger who travels with you.
const PASSENGER_CLEARANCE_M: float = 2.0
## Physics frames between the player's arrival and the vehicles'.
##
## ⚠️ NOT cosmetic, and not a guess at a race. Moving both in the SAME tick asks GORC to work out two
## subscription changes from one batch, and it got it wrong in the measured way: the truck arrived
## correctly on the server — the database put it 2.5 m from the player — but the client logged
## `[client][STUCK] vehicle … never received scenename` and left it invisible forever. Separated, each
## move is an ordinary transition of the kind that works everywhere else in the game: the player
## arrives, then something drives into their zone.
const RIDER_DELAY_FRAMES: int = 3
## Physics frames between the seats given back and the vehicle free to be handed to another server (half a
## second). Horizon hands a vehicle over with whoever hangs from it, and hears "seated in it" by another
## channel than the vehicle's own moves: let go at once, the truck left without its driver.
const HAND_OVER_DELAY_FRAMES: int = 30
## Longest a trip keeps its travellers from being handed over (ms), should it never get to its end. Above
## what a landing can take: it fetches its ground tile, on the spot.
const TRIP_HOLD_MS: int = 15000

## The system whose bodies this cabin offers. Every cabin can offer a different one; today there is
## only Tarsis, and [TeleportCatalog] discovers the rest the day there are more.
@export var system: String = "tarsis"

@onready var _ui: TeleporterUI = %TeleporterUI
@onready var _interior: Area3D = $Interior

## Server: who pressed the button, handed over by the action router (never read from the payload).
var _actor: Player = null
## Server: a validated trip waiting for a physics frame to sweep the garage in. See _physics_process.
var _pending: Dictionary = {}
## Server: what the sweep found, and the trip it belongs to, while they wait their turn to follow.
var _riders: Array[Node3D] = []
var _rider_trip: Dictionary = {}
var _rider_wait: int = 0
## Server: the seats the travellers were taken out of for the trip ({"player", "vehicle", "seat"}), given
## back once their vehicle has landed, and the physics frames left before that. See _take_out_of_seat.
var _seats_kept: Array[Dictionary] = []
var _reseat_wait: int = 0
## Server: the vehicles (and whoever lost their seat) this server keeps until the trip is over, and the
## physics frames left before that. See _keep_for_the_trip.
var _kept_here: Array[Node3D] = []
var _hand_over_wait: int = 0
## Server: counts the destinations chosen. Horizon's word on a village (VillageArrival.ask) comes a moment
## later: it is for the trip that was last asked for, or for none.
var _trip_asked: int = 0


func _ready() -> void:
	# Physics processing is switched on only for the one frame a trip needs (see _physics_process);
	# a cabin does nothing per-tick the rest of the time.
	set_physics_process(false)
	MachineBreakdown.attach(self, "teleporter")
	if GameOrchestrator.is_server():
		return  # the headless server has no interface to build
	ScreenTarget.defer_build(self, _build_ui)  # when the camera comes near, not as the cabin streams in


## CLIENT: the screen, its lists filled: 135 ms of a frame (Gui3D.defer_build).
func _build_ui() -> void:
	if _ui == null:
		return
	_ui.build()
	_ui.teleport_requested.connect(_on_ui_teleport_requested)
	_ui.set_enabled(Globals.is_dev_tool_enabled(DEV_TOOL))
	_ui.load_systems(TeleportCatalog.systems(), system)


## SERVER: the one frame where the garage can actually be measured.
##
## ⚠️ THE REASON THIS EXISTS. `get_world_3d().direct_space_state` is only usable inside a physics
## frame; from idle time it errors and the query never runs. update_screen() is called from the
## network handler and the move from call_deferred — neither is a physics frame, so the first
## version swept nothing and the truck was silently left behind, with the player teleporting fine.
## Exactly the trap the project has hit before with raycasts fired from _process.
##
## So: validate in update_screen, MEASURE here, and move from a deferred call — because the move
## reparents bodies, which is illegal during physics. Each step in the only place it is allowed.
func _physics_process(_delta: float) -> void:
	if not _pending.is_empty():
		var trip: Dictionary = _pending
		_pending = {}
		_riders = _travellers_inside()  # the ONE place the space state answers
		# You travel with what you sit in: the truck of an actor pressing from its seat makes the trip
		# even when the sweep missed it (parked at the door). Not to a station, which takes no vehicle.
		var own: Vehicle = _vehicle_of(_actor)
		if own != null and trip["body"] is Planet and not _riders.has(own):
			_riders.append(own)
		call_deferred("_move_actor", trip)
		if not _riders.is_empty():
			# The garage follows a few frames later, on its own — see RIDER_DELAY_FRAMES.
			_rider_trip = trip
			_rider_wait = RIDER_DELAY_FRAMES
	elif _rider_wait > 0:
		_rider_wait -= 1
		if _rider_wait == 0:
			call_deferred("_move_riders")
	elif _reseat_wait > 0:
		_reseat_wait -= 1
		if _reseat_wait == 0:
			call_deferred("_reseat")
	elif _hand_over_wait > 0:
		_hand_over_wait -= 1
		if _hand_over_wait == 0:
			call_deferred("_let_hand_over")
	set_physics_process(_rider_wait > 0 or _reseat_wait > 0 or _hand_over_wait > 0)


## CLIENT: Escape gives the keyboard back to the game rather than opening the pause menu — but only
## while one of our fields actually holds it.
##
## Handled HERE and not in the interface, which is where it was first written and where it did not
## work: that interface lives in a SubViewport, so its get_viewport() IS the SubViewport and
## set_input_as_handled() marks the event handled for that viewport alone. The pause menu, sitting in
## the main window, saw Escape anyway — so one press both released the field AND opened the menu.
## The cabin is a plain node of the main scene, so consuming it here consumes it for everybody.
func _input(event: InputEvent) -> void:
	if GameOrchestrator.is_server() or _ui == null or not _ui.is_typing():
		return
	if event.is_action_pressed("pause"):
		_ui.release_fields()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------------------------
# Screen contract (see ScreenTarget)
# ---------------------------------------------------------------------------------------------

## 3D-screen contract: does this console hold the keyboard right now?
##
## PlayerClient asks the screen's OWNER — this node — never the interface buried in the SubViewport,
## so the question has to be relayed. It was not, and the method existing on TeleporterUI alone looked
## for all the world like it was wired: nothing errors when the optional half of a contract is missing,
## _screen_typing() simply answers false forever.
##
## What that cost: polled reads are not shielded by GUI focus, so every gameplay key kept firing while
## a field had focus. Typing a longitude started the engine on "i", lit the torch on "l", crouched on
## "c"; a height of 1750 equipped the mining tool on the way past. Escape is the deliberate exception
## and is handled separately, in _input above, which hands the keyboard back.
func is_typing() -> bool:
	return _ui != null and _ui.is_typing()


## The action router hands over the player whose action this is, immediately before update_screen.
func set_screen_actor(player: Player) -> void:
	_actor = player


## SERVER: a destination was chosen. This is the authority path — everything is re-checked here, and
## the payload is treated as a request, never as an instruction.
func update_screen(data: Dictionary) -> void:
	if str(data.get("state", "")) != "teleport":
		return  # some other screen action; not ours
	# A dev tool is switched off where it RUNS, not where it is triggered: a client with an old build,
	# or one that simply skips the greyed-out interface, still gets nowhere.
	if not Globals.is_dev_tool_enabled(DEV_TOOL):
		push_warning("[Teleporter] refused: the teleporter is switched off (Globals.ENABLED_DEV_TOOLS)")
		return
	if not is_instance_valid(_actor):
		push_warning("[Teleporter] refused: no actor — the screen was not told who pressed")
		return
	_trip_asked += 1
	var dest: TeleportDestination = TeleportDestination.from_payload(data)
	if not dest.is_valid():
		push_warning("[Teleporter] refused: '%s' is not a usable destination" % dest.describe())
		return
	if dest.is_station():
		_request_station(dest)
		return
	var body: Planet = PlanetRegistry.find_by_name(dest.planet_name)
	if body == null:
		# Not a silent no-op: a body the network never created is exactly the case that used to end
		# with somebody floating in the dark wondering why nothing happened.
		push_warning("[Teleporter] refused: body '%s' is not in the network registry"
				% dest.planet_name)
		return
	# A village is listed by its centre, and its centre is under a building as often as not: the trip
	# ends at the village's own cabin instead (VillageArrival). Anything else lands where it says.
	var arrival: Dictionary = VillageArrival.resolve(body, dest)
	if arrival.is_empty() and VillageArrival.ask(NetworkOrchestrator.network_agent, body, dest,
			_on_village_told.bind(_trip_asked, _actor, body, dest)):
		return  # not a village this server knows: _on_village_told goes on
	_go_to_ground(body, dest, arrival)


## SERVER: Horizon said which village [param dest] is the centre of ({}: none), which another server may
## simulate. [param actor] and [param body] untyped: they may have been freed while it was asked.
func _on_village_told(zone: Dictionary, trip: int, actor: Variant, body: Variant, dest: TeleportDestination) -> void:
	if trip != _trip_asked or not is_instance_valid(actor) or not is_instance_valid(body):
		return
	_actor = actor
	_go_to_ground(body, dest, VillageArrival.resolve(body, dest, zone))


## SERVER: a trip to [param dest] on [param body], or before the village cabin [param arrival] names
## (VillageArrival.resolve).
func _go_to_ground(body: Planet, dest: TeleportDestination, arrival: Dictionary) -> void:
	if not arrival.is_empty():
		dest = arrival["dest"]
	var tile: Array = []
	var local_pos: Vector3 = TeleportGround.local_pos_for(body, dest, tile)
	# int, not the enum: the outcome comes back through an Array, so it arrives as a Variant.
	var outcome: int = int(tile[0]) if not tile.is_empty() else int(TeleportGround.Tile.COARSE)
	# Not a gate. Which pyramid level answered is worth SAYING — it is printed below — but it is not
	# grounds for refusing: the landing is computed with the same function the server's own anti-tunnel
	# clamp uses, so it agrees with the collision whatever level the height came from.
	print("[Teleporter] %s -> %s [%s] local (%.0f, %.0f, %.0f)"
			% [_actor.client_uuid, dest.describe(), TeleportGround.tile_text(outcome),
			local_pos.x, local_pos.y, local_pos.z])
	# Handed to the next physics frame, which is the only place the garage can be measured — see
	# _physics_process. It is that frame which then defers the move.
	_pending = {"body": body, "pos": local_pos, "mode": dest.height_mode, "cabin": arrival.get("cabin")}
	set_physics_process(true)


## SERVER: a trip to a station. The uuid comes from a client, so it must name a station this server
## really holds, or one of the system's that another server does (_site_elsewhere) — a player cannot be
## sent under an arbitrary node.
func _request_station(dest: TeleportDestination) -> void:
	var station: OrbitalStation = find_station(NetworkOrchestrator.network_agent, dest.station_uuid)
	var site: StationSite = null if station != null \
			else _site_elsewhere(NetworkOrchestrator.network_agent, dest.station_uuid)
	if station == null and site == null:
		push_warning("[Teleporter] refused: station %s is not on this server" % dest.station_uuid)
		return
	var local_pos: Vector3 = station.arrival_position() if station != null else site.arrival_local
	print("[Teleporter] %s -> %s local (%.1f, %.1f, %.1f)%s"
			% [_actor.client_uuid, dest.describe(), local_pos.x, local_pos.y, local_pos.z,
			"" if station != null else ", on another server"])
	_pending = {"body": station, "station": dest.station_uuid, "pos": local_pos, "mode": dest.height_mode}
	set_physics_process(true)


## SERVER: the site of the station [param uuid] when ANOTHER server simulates it, null otherwise: a uuid
## no site answers to, or a station of our own zones that is only not loaded yet. Where it stands is its
## orbital pose at t = 0, the one it is seeded at and never leaves (tools/stations/station_seed.gd).
func _site_elsewhere(agent: Object, uuid: String) -> StationSite:
	if agent == null or not agent.has_method("is_ours"):
		return null
	var site: StationSite = StationSites.by_uuid(system, uuid)
	var body: Planet = PlanetRegistry.find_by_name(site.body_key) if site != null else null
	if body == null or agent.is_ours(body, site.orbit(StationSite.body_props_of(body)).position_at(0.0)):
		return null
	return site


## SERVER: the station [param uuid] names, among the props [param agent] (the game server) holds; null
## when it holds none. A station nobody is near only sleeps in the server's registry, as data: it is
## woken here, since the traveller is about to stand in it. Before that, every trip to a station far
## from all players was refused as "not on this server".
static func find_station(agent: Object, uuid: String) -> OrbitalStation:
	if agent == null or not agent.has_method("_search_parent_node"):
		return null
	var station := agent._search_parent_node(uuid) as OrbitalStation
	if station == null and agent.has_method("wake_prop"):
		station = agent.wake_prop(uuid) as OrbitalStation
	return station


## SERVER, deferred: send the actor. Deferred because it reparents a body. The trip's "body" is a Planet
## or an OrbitalStation; the Player API takes either. Null for a station another server holds.
func _move_actor(trip: Dictionary) -> void:
	if not is_instance_valid(_actor):
		return
	if trip.has("station"):
		_take_out_of_seat(_actor, false)
		_send_aboard(_actor, trip, trip["pos"])
		return
	if not is_instance_valid(trip["body"]):
		return
	# _riders still holds the sweep of this very trip: it is taken by _move_riders, frames from now.
	_take_out_of_seat(_actor, _riders.has(_vehicle_of(_actor)))
	_actor.server_teleport_to(trip["body"], trip["pos"])


## SERVER: put [param player] aboard the station of [param trip], at [param local_pos] in its frame.
func _send_aboard(player: Player, trip: Dictionary, local_pos: Vector3) -> void:
	if is_instance_valid(trip["body"]):
		player.server_teleport_to(trip["body"], local_pos)
	elif _site_elsewhere(NetworkOrchestrator.network_agent, trip["station"]) != null:
		NetworkOrchestrator.network_agent.hand_over_to(player, trip["station"], local_pos)


## The vehicle [param player] is seated in, null on foot.
static func _vehicle_of(player: Player) -> Vehicle:
	if not is_instance_valid(player) or not is_instance_valid(player._seat_node):
		return null
	return player._seat_node.vehicle() as Vehicle


## SERVER: [param traveller] out of the seat it rides, just before it is moved. [param follows]: its
## vehicle makes the trip too.
##
## SEATED TRAVELLERS MAKE THE TRIP ON FOOT, AND SIT DOWN AGAIN. A vehicle moved with somebody in it is
## the one transition the network does badly: its own occupant watches it leave their zone and come
## back as another node, their body still hanging from the first. So the trip is cut into three moves
## that each work everywhere else in the game: the traveller leaves the seat and arrives like anyone
## (here), the vehicle follows (_move_riders), and they are put back at the same place in it (_reseat).
## To the player it reads as arriving at the wheel.
##
## The seat is kept only when its vehicle makes the trip too: not to a station, which takes none. The
## traveller then arrives standing and the ride is over.
func _take_out_of_seat(traveller: Player, follows: bool) -> void:
	if _vehicle_of(traveller) == null:
		return
	if follows:
		_keep_for_the_trip(traveller)
		_keep_for_the_trip(_vehicle_of(traveller))
	var kept: Dictionary = traveller.server_unseat_in_place(not follows)
	if follows and not kept.is_empty():
		kept["player"] = traveller
		_seats_kept.append(kept)


## SERVER: [param node] stays on this server until the trip is over, wherever it lands. The destination may
## belong to another one: handed over at the first of the three moves, the traveller was gone when the seat
## was to be given back, and their truck arrived without them (preprod 2027-01-01). Sat down again, they
## cross with it, the way a truck driven over a border does.
func _keep_for_the_trip(node: Node3D) -> void:
	var agent: Node = NetworkOrchestrator.network_agent
	if agent != null and agent.has_method("hold_hand_over"):
		agent.hold_hand_over(node, TRIP_HOLD_MS)


## SERVER, deferred: the trip is over, what was kept here may go to the server it landed on.
func _let_hand_over() -> void:
	var kept: Array[Node3D] = _kept_here
	_kept_here = []
	var agent: Node = NetworkOrchestrator.network_agent
	if agent == null or not agent.has_method("end_hand_over_hold"):
		return
	for node in kept:
		if is_instance_valid(node) and node.is_inside_tree():
			agent.end_hand_over_hold(node)


## SERVER, deferred, a few frames after the vehicles landed: the travellers taken out of their seats
## are put back in them (_take_out_of_seat).
func _reseat() -> void:
	var kept: Array[Dictionary] = _seats_kept
	_seats_kept = []
	var seated: int = 0
	for seat: Dictionary in kept:
		var vehicle: Variant = seat.get("vehicle")  # untyped: it may have been freed since
		if is_instance_valid(vehicle) and not _kept_here.has(vehicle):
			_kept_here.append(vehicle)
		var traveller: Variant = seat.get("player")
		if not is_instance_valid(traveller) or not traveller.is_inside_tree():
			continue
		if traveller.server_reseat(seat):
			seated += 1
		else:
			_kept_here.append(traveller)  # on foot: handed over on their own
	print("[Teleporter] %d of %d seated traveller(s) back in their seat" % [seated, kept.size()])
	_hand_over_wait = HAND_OVER_DELAY_FRAMES
	set_physics_process(true)


## SERVER, deferred: send what was parked in the garage, a few frames behind the actor.
##
## The vehicles have NOT moved since the sweep — they are still sitting in the cabin — so their
## offsets are read here, at the last moment, rather than captured earlier.
func _move_riders() -> void:
	var trip: Dictionary = _rider_trip
	var riders: Array[Node3D] = _riders
	_rider_trip = {}
	_riders = []
	if trip.has("station"):
		_move_riders_aboard(trip, riders)
		return
	var body: Planet = trip.get("body") as Planet
	if not is_instance_valid(body):
		return
	var local_pos: Vector3 = trip["pos"]
	# Everything keeps its layout: a truck parked five metres behind you arrives five metres behind
	# you. The offset is taken in the CABIN's frame and replayed in a frame built at the landing site,
	# because the two are on opposite sides of a sphere — a world-axes offset would arrive sideways.
	var cabin_inv: Basis = global_transform.basis.orthonormalized().inverse()
	var landing: Basis = _frame_for_up(local_pos.normalized())
	var around: Vector3 = local_pos
	# Bound for a village: into ITS cabin, each where it stood in this one. Replayed around the actor's
	# landing they came down wherever the offset fell -- in a wall of the cabin the actor lands before.
	if trip.get("cabin") is Transform3D:
		var into: Transform3D = trip["cabin"]
		landing = into.basis
		around = into.origin
	var moved: int = 0
	for rider: Node3D in riders:
		# Frames have passed since the sweep: a rider could have been deleted in between.
		if not is_instance_valid(rider) or not rider.is_inside_tree():
			continue
		moved += 1
		var offset: Vector3 = cabin_inv * (rider.global_position - global_position)
		var spot: Vector3 = around + landing * Vector3(offset.x, 0.0, offset.z)
		var passenger := rider as Player
		if passenger != null:
			_place_passenger(passenger, body, spot, int(trip["mode"]))
			continue
		var vehicle := rider as Vehicle
		# Whoever is still seated in it (the actor is out already) goes first, on foot, from where
		# they sit: see _take_out_of_seat.
		for occupant: Player in _seated_in(vehicle):
			var seat_offset: Vector3 = cabin_inv * (occupant.global_position - global_position)
			_take_out_of_seat(occupant, true)
			_place_passenger(occupant, body, around + landing * Vector3(seat_offset.x, 0.0, seat_offset.z),
					int(trip["mode"]))
		# Heading is carried the same way the offset is: read in the cabin's frame, replayed in the
		# landing one. A truck that was nose-out of the door arrives nose-out of nothing in particular,
		# but at least it does not arrive across its own axis.
		var nose: Vector3 = cabin_inv * (-vehicle.global_basis.z)
		_place_vehicle(vehicle, body, spot, offset.y, int(trip["mode"]),
				landing * Vector3(nose.x, 0.0, nose.z))
	print("[Teleporter] %d traveller(s) followed" % moved)
	if not _seats_kept.is_empty():
		# The seats are given back once the vehicles are there, as its own move: RIDER_DELAY_FRAMES.
		_reseat_wait = RIDER_DELAY_FRAMES
		set_physics_process(true)


## The players seated in [param vehicle]: they hang from it in the tree.
static func _seated_in(vehicle: Vehicle) -> Array[Player]:
	var seated: Array[Player] = []
	for child: Node in vehicle.get_children():
		var player := child as Player
		if player != null and is_instance_valid(player._seat_node):
			seated.append(player)
	return seated


## SERVER: the garage, bound for a station. Stations take PLAYERS only, for now: the other passengers
## land around the arrival point with the layout they had in the cabin; vehicles stay in the cabin
## (the screen says so as soon as a station is picked).
##
## No ground to find up there: the station's own frame IS the landing frame (+Y is its up), so the
## cabin offset is replayed as it is, in station-local axes.
func _move_riders_aboard(trip: Dictionary, riders: Array[Node3D]) -> void:
	var cabin_inv: Basis = global_transform.basis.orthonormalized().inverse()
	var moved: int = 0
	var left: int = 0
	for rider: Node3D in riders:
		if not is_instance_valid(rider) or not rider.is_inside_tree():
			continue
		var passenger := rider as Player
		if passenger == null:
			left += 1
			continue
		var offset: Vector3 = cabin_inv * (rider.global_position - global_position)
		_send_aboard(passenger, trip, trip["pos"] + Vector3(offset.x, 0.0, offset.z))
		moved += 1
	print("[Teleporter] %d traveller(s) followed aboard, %d vehicle(s) left in the cabin" % [moved, left])


## Send a PASSENGER — somebody else who was standing in the cabin — to [param spot] (planet-local).
##
## Goes through the same Player API the actor uses, so a passenger arrives exactly as correctly as
## the person who pressed the button: reparented, velocity cleared, ground hold re-armed.
## Somebody SEATED in a travelling vehicle comes this way too, taken out of the seat first and put back
## in it at the arrival (_take_out_of_seat).
func _place_passenger(passenger: Player, body: Planet, spot: Vector3, height_mode: int) -> void:
	var dir: Vector3 = spot.normalized()
	var radius: float = spot.length()
	if height_mode == TeleportDestination.Height.GROUND and body.planet_data != null:
		TeleportGround.ensure_tile(body.planet_data, dir)
		radius = TeleportGround.stand_dist(body.planet_data, dir) + PASSENGER_CLEARANCE_M
	passenger.server_teleport_to(body, dir * radius)


## Put [param vehicle] down at [param spot] (planet-local) on [param body], upright on that spot's own
## ground and pointing along [param nose] (planet-local, already tangent to the surface).
func _place_vehicle(vehicle: Vehicle, body: Planet, spot: Vector3, lift: float,
		height_mode: int, nose: Vector3) -> void:
	var dir: Vector3 = spot.normalized()
	var radius: float = spot.length()
	if height_mode == TeleportDestination.Height.GROUND and body.planet_data != null:
		# Its OWN ground, not the actor's: over ten metres of offset the terrain has already moved.
		TeleportGround.ensure_tile(body.planet_data, dir)
		radius = TeleportGround.stand_dist(body.planet_data, dir) + maxf(lift, 0.0) + VEHICLE_CLEARANCE_M
	var local: Vector3 = dir * radius
	# Nobody is seated in it by now: its occupants went ahead on foot and sit down again once it has
	# landed (_take_out_of_seat). A vehicle moved with its occupant left that occupant's own client
	# with the view somewhere else in the cab and a walk that no longer answered.
	if vehicle.get_parent() != body:
		vehicle.reparent(body)
	# A RigidBody that was asleep stays asleep through a teleport, and both PropNet.server_tick and
	# Vehicle._replicate_transform skip a sleeping body — it would arrive on the server and nowhere
	# else, which is the least debuggable failure available.
	vehicle.sleeping = false
	vehicle.linear_velocity = Vector3.ZERO
	vehicle.angular_velocity = Vector3.ZERO
	vehicle.global_transform = Transform3D(
			_basis_facing(dir, nose),
			body.global_position + body.global_basis * local)
	# Still until its ground is built: with nobody on the other side of the world a moment ago, it is not.
	var agent: Node = NetworkOrchestrator.network_agent
	if agent != null and agent.has_method("_hold_if_no_ground"):
		agent._hold_if_no_ground(vehicle)
	# The parent_id and the new position go out together on the next tick: Vehicle._replicate_transform
	# already puts them in ONE payload whenever the parent changes, which is exactly this case.


## SERVER: everything inside the cabin that should travel — parked vehicles, and any player other
## than the one who pressed the button. Swept on demand with a shape query: the project's rule is
## one active monitor, the player, so a volume like this is never left monitoring.
func _travellers_inside() -> Array[Node3D]:
	var out: Array[Node3D] = []
	var shape: CollisionShape3D = _interior.get_node_or_null("CollisionShape3D")
	if shape == null or shape.shape == null:
		return out
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space == null:
		return out
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape.shape
	query.transform = shape.global_transform
	query.collision_mask = (1 << (Globals.LAYER_VEHICLE - 1)) | (1 << (Globals.LAYER_PLAYER - 1))
	query.collide_with_bodies = true
	var hits := PhysicsIntersectShapeResult3D.new()  # one query per teleport: not worth keeping
	hits.max_intersections = MAX_TRAVELLERS
	if not space.intersect_shape_into(query, hits):
		return out
	for i in hits.get_intersection_count():
		var node = hits.get_collider(i)
		# The actor is excluded: they are sent first, by _move_actor.
		if node == _actor or not (node is Vehicle or node is Player):
			continue
		if not out.has(node):
			out.append(node)
	return out


## An orthonormal frame whose Y is [param up]. The reference axis is swapped near the poles, where the
## usual one is parallel to up and the cross product would collapse to zero.
static func _frame_for_up(up: Vector3) -> Basis:
	var reference: Vector3 = Vector3.UP if absf(up.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var east: Vector3 = reference.cross(up).normalized()
	return Basis(east, up, up.cross(east).normalized())


## Standing on [param up] and facing [param nose]. Godot's forward is -Z, so that is the column the
## heading goes into — negated. A nose parallel to up carries no heading at all (it happens when a
## vehicle is nose-down), and then any frame will do.
static func _basis_facing(up: Vector3, nose: Vector3) -> Basis:
	var forward: Vector3 = nose - up * nose.dot(up)
	if forward.length_squared() < 1e-6:
		return _frame_for_up(up)
	forward = forward.normalized()
	return Basis(forward.cross(up).normalized(), up, -forward)


# ---------------------------------------------------------------------------------------------
# Client
# ---------------------------------------------------------------------------------------------

## CLIENT: forward the chosen destination. The cabin adds nothing of its own — the server resolves
## the body, the ground and the position from the lon/lat alone.
func _on_ui_teleport_requested(payload: Dictionary) -> void:
	if GameOrchestrator.is_server():
		return
	var action: Dictionary = payload.duplicate()
	action["state"] = "teleport"
	ScreenTarget.send(self, action)
