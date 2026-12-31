@icon("res://scenes/globals/prop_sync_icon.svg")
class_name PropSync
extends Node

## Networked-prop networking as a COMPONENT instead of an inheritance base. GDScript has single
## inheritance and props extend different bodies (RigidBody3D / StaticBody3D / Node3D / VehicleBody3D /
## MeshInstance3D), so the shared contract cannot live in one base class. Add this node — named exactly
## "PropSync" — as a child of any prop root; it owns the uuid / state / signals and drives replication
## through the PropNet static helpers, reaching its host body via get_parent(). The dispatch
## (server/server.gd, server/client.gd) resolves it with PropSync.of(root) and addresses it.
##
## The host body keeps only thin FORWARDERS for the members other systems reach by raycast
## (interact / set_carried / server_parent_change / send_properties_to_client / uuid / carried);
## everything else — the whole replication contract — lives here, once.

signal hs_server_prop_update
signal hs_server_prop_delete
## The replicated properties received for the host (a client's update, or the server's restore from the
## database at boot), for the components that keep a part of its state (CharpyBody).
signal data_received(data: Dictionary)

## Networked type key (was `type_name` on each body). Set per-prop on this node in the scene.
@export var type_name: String = "generic_prop"
## When true the host is pickable/carriable (issue #124): added to group "carriable" and interact()
## honours `carried`. Depots / buildings / static infrastructure leave this false.
@export var enable_carry: bool = false
## Client: glide toward the replicated pose instead of snapping to it on every packet. Off by default —
## most props are at rest and a snap is free — but a prop the SERVER moves continuously (a lift
## platform) otherwise steps at the network rate, and against the vehicles / players standing on it,
## which are smoothed by NetInterpolator, those steps show as a visible judder. Never applied while the
## host rides a Player / Vehicle: ride_pin holds that constant local pose itself.
@export var smooth_transform: bool = false
## Client: how this prop sleeps when the camera is far (PropDormancy): out of the physics space, drawn by a
## MultiMesh shared with its neighbours, labels hidden; woken within the kind's near_m (m). Empty: it never
## sleeps. Given to the props that come by the hundred (hauling crates, shelves, rocks).
@export var dormancy: PropDormancyKind = null
## Server: replicate the host's pose when it changes (on by default). Off for a place whose server node
## stands at the origin of its own physics world while its true position is data (LdSandbox): published,
## that origin would move it — and everything it holds — to the universe's origin, into the star.
@export var server_publishes_pose: bool = true

var uuid: String = ""

var spawn_position: Vector3 = Vector3.ZERO
var spawn_rotation: Vector3 = Vector3.UP

var server_last_position = Vector3.ZERO
var server_last_rotation = Vector3.ZERO
# Last parent_id replicated + how many more frames to keep resending it after a change, so a single
# lost drop/settle message can't strand this prop under its old parent on clients (see PropNet).
var server_last_parent_id: String = ""
var server_parent_resend: int = 0
## Server: the host's "motion" as last replicated (see PropRest): [] at rest, [x, y, z] its speed while it moves,
## null when nobody ever said. And when that speed was read (ms).
var server_motion: Variant = null
var server_motion_ms: int = 0
# Cached network uuid of the current parent, keyed by its instance id (see PropNet.server_tick):
# reading `parent.uuid` runs a scripted getter on many hosts — far too hot once per prop per tick.
var _parent_cache_id: int = 0
var _parent_uuid_cache: String = ""

## The building's persisted terrain-pad measures ({relief, pads: {pad uuid: entry}}), as replicated in
## its "terrain_settled" field: a TerrainPad under this prop levels the ground from them instead of
## sampling the relief, and the server skips re-seating the building. {} until the server has measured.
var terrain_settled: Dictionary = {}

var has_parent: bool = false
var carried: bool = false             # carried by a player (issue #124)
## Set by the server just before it frees a prop it hands over rather than destroys (server meshing, a
## bulk unload): that free must not delete the object from Horizon. See _notification.
var server_reparenting: bool = false
## Latched once the prop has been in the tree on the SERVER: only then does freeing it mean anything
## to Horizon. Cached here because the autoload may already be gone when the prop is freed.
var _server_live: bool = false

# Last replicated LOCAL pose, re-asserted every render frame while riding a vehicle bed (see _process).
var _ride_local_pos: Vector3 = Vector3.ZERO
var _ride_local_rot: Vector3 = Vector3.ZERO
# Client smoothing of the replicated pose, created on the first update when smooth_transform is set.
var _interp: NetInterpolator = null

# The host body, resolved once. get_parent() runs per prop per physics frame, which with ~1000 props
# resting on a planet is measurable on its own. Cleared on _enter_tree (the body may have been
# reparented), never held across frees.
var _body_cache: Node3D = null

## Resolve the PropSync child of a prop root, or null when the prop hasn't been migrated yet — callers
## fall back to addressing the root directly, so the migration can proceed one prop at a time.
static func of(root: Node) -> PropSync:
	return root.get_node_or_null("PropSync") as PropSync

## The networked node [param node] belongs to: itself or its nearest ancestor whose PropSync carries a
## uuid, or null. A PropSync without one is skipped, as the photocells and the pads do: a machine
## networked on its own when a village layout places it (an ARES dispenser) also sits, never given a
## uuid, inside a networked building (the garage) — and then the building is the one.
static func networked_from(node: Node) -> Node:
	var n: Node = node
	while n != null:
		var sync := of(n)
		if sync != null and sync.uuid != "":
			return n
		n = n.get_parent()
	return null

## The host body this component drives (its parent in the scene tree).
func _body() -> Node3D:
	if _body_cache == null:
		_body_cache = get_parent() as Node3D
	return _body_cache

func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	_body_cache = null  # a reparent (carry / drop / bed-settle) took us out and back in
	if not GameOrchestrator.is_server():
		_client_refresh_process()  # under a carrier now, or no longer
	if GameOrchestrator.is_server():
		_server_live = true
		server_reparenting = false
		# Re-arm the tick: the body just changed parent, so it may now be carried or bed-loaded and
		# must replicate every frame again even if the sleep gate below had silenced it.
		set_physics_process(server_publishes_pose)

func _ready() -> void:
	if Engine.is_editor_hint():
		return
	# Each side only ever uses ONE of the two per-frame callbacks (server_tick is server-only, ride_pin
	# is client-only): turn the other off entirely — with many props, even an early-return per prop per
	# frame is measurable in the profiler.
	if GameOrchestrator.is_server():
		set_process(false)
		set_physics_process(server_publishes_pose)
	else:
		set_physics_process(false)
		_client_refresh_process()
	var body := _body()
	if body == null:
		return
	# Apply a provided spawn position only when one was set. Most props receive their pose via
	# client_channel_data_update BEFORE add_child and leave spawn_position ZERO; _ready must not clobber
	# that back to the parent origin (the depot crate was spawning under the screen — issue #124).
	if spawn_position != Vector3.ZERO:
		body.position = spawn_position
	if enable_carry:
		# So the carry pickup can resolve this prop by uuid (the client sends what it aims at).
		body.add_to_group("carriable")
	# Server: stop ticking while the host sleeps (see _on_host_sleeping_state_changed).
	if GameOrchestrator.is_server() and body is RigidBody3D and server_publishes_pose:
		body.sleeping_state_changed.connect(_on_host_sleeping_state_changed)
	# Created already under a vehicle (cargo loaded before we arrived): ride it (KINEMATIC).
	PropNet.apply_ride_freeze_mode(body)

## Server: a settled prop is dead weight — Jolt will not move it, so PropNet.server_tick can only
## recompute a pose and throw it away. Early-returning inside the callback is not enough at this
## scale: with ~1000 rocks resting on a planet, the per-prop GDScript call overhead alone sank the
## server to a few TPS. Stop the callback entirely instead, and re-arm it the moment the body wakes.
##
## Carried (Player) / bed-loaded (Vehicle) props are NEVER gated: they re-send their pose every frame
## precisely because their LOCAL pose is constant, to keep Horizon's GORC entry from going stale.
func _on_host_sleeping_state_changed() -> void:
	var body := _body()
	if not (body is RigidBody3D):
		return  # only ever connected on a RigidBody3D host, but the cache may have gone stale
	var rb: RigidBody3D = body
	if rb.sleeping and not PropNet.rides_parent(rb):
		server_came_to_rest()
		# Parked, not merely off: `sleeping = false` from a script wakes a body without this signal, and
		# poll_parked still sees it.
		_park()
	else:
		set_physics_process(true)

## Server: the host lies still now. Said once, when the last thing said is that it moved.
func server_came_to_rest() -> void:
	if PropRest.is_moving(server_motion):
		server_motion = []
		server_prop_update({"motion": []})


## Server: what lay on the host is woken as it goes: picked up, stored, loaded, destroyed. Not when its whole
## neighbourhood goes with it (a chunk unloaded, a zone handed over: server_reparenting), nor off a carrier.
func _exit_tree() -> void:
	if Engine.is_editor_hint() or not _server_live or server_reparenting:
		return
	var host := get_parent() as RigidBody3D
	if host != null and not (host is Vehicle) and not PropNet.rides_parent(host):
		PropRest.wake_neighbours(host)


## A host that is NOT a RigidBody3D (StaticBody3D shelves and rocks, Node3D props) never moves on its
## own, so its tick can only ever find the pose it found last time — yet ~200 of them cost ~2.6 ms of
## every physics step at the depot, for zero emits. They are sampled at 60 / STATIC_TICK_EVERY Hz
## instead; a script that moves one is still replicated within a sixth of a second. Never applied while
## the host rides a Player / Vehicle (a carried prop re-sends every tick on purpose, see server_tick),
## nor to a smooth_transform host: the server moves it continuously (a lift platform, an
## AnimatableBody3D), and at 6 Hz the client's interpolator caught up and waited between packets.
const STATIC_TICK_EVERY: int = 10

## SERVER: the PropSyncs whose callback is off ("parked") because their host cannot move on its own -- a
## static host, a RigidBody3D frozen or asleep, a prop with no uuid yet. poll_parked looks at each of them
## once every STATIC_TICK_EVERY steps instead: it samples a static host's pose and re-arms the callback of a
## body that can move again. A callback per prop per step only to find nothing to do was the largest script
## cost of a busy server: crates on shelves and settled mining rocks frozen by their own script (the culler
## silences those it freezes itself), thousands once mining fields were seeded (preprod 2026-11-26, 10
## players on one pod, 23 % of the main thread). Freed ones are dropped by the poll.
static var _parked: Array = []
static var _park_cursor: int = 0
var _is_parked: bool = false
## The host as the poll reads it, set when parked: the RigidBody3D, or null for a static host.
var _park_rb: RigidBody3D = null
var _park_host: Node3D = null


## SERVER, once per physics step (server.gd): a STATIC_TICK_EVERY-th of the parked PropSyncs, round robin.
static func poll_parked() -> void:
	var count := ceili(float(_parked.size()) / STATIC_TICK_EVERY)
	for i: int in count:
		if _parked.is_empty():
			return
		if _park_cursor >= _parked.size():
			_park_cursor = 0
		var sync: Variant = _parked[_park_cursor]
		var valid := is_instance_valid(sync)
		if valid and not sync._parked_tick():
			_park_cursor += 1
			continue
		if valid:
			sync._is_parked = false
		_parked[_park_cursor] = _parked[_parked.size() - 1]  # swap-remove: the order does not matter
		_parked.pop_back()


## How many PropSyncs are parked (the tests, the perf rig).
static func parked_count() -> int:
	return _parked.size()


## Whether [param host] has nothing to replicate on this step that a sample every STATIC_TICK_EVERY steps
## would miss. Riding a Player / Vehicle / carrier never parks: a carried prop re-sends its constant local
## pose every step on purpose (see PropNet.server_tick); nor does a smooth_transform host, which the server
## moves continuously (see STATIC_TICK_EVERY).
func _parks(host: Node3D) -> bool:
	if uuid == "":
		return true  # not networked yet: nothing to replicate until the dispatch gives it one
	if smooth_transform or PropNet.rides_parent(host):
		return false
	if host is RigidBody3D:
		var rb: RigidBody3D = host
		return rb.freeze or rb.sleeping  # server_tick returns at once for those (its resting early-out)
	return true


func _park() -> void:
	set_physics_process(false)
	_park_host = _body()
	_park_rb = _park_host as RigidBody3D
	if not _is_parked:
		_is_parked = true
		_parked.append(self)


## SERVER, from poll_parked: true when this PropSync leaves the parked list -- its callback is on again or
## its body can move. Kept to the least, it runs for every parked prop: a new parent (carried, loaded in a
## bed, on a lift) is not looked for here, because a reparent goes through _enter_tree, which re-arms the
## callback. A static host's pose is sampled.
func _parked_tick() -> bool:
	if is_physics_processing():
		return true
	if uuid == "":
		return false
	if _park_rb != null:
		if _park_rb.freeze or _park_rb.sleeping:
			return false
		set_physics_process(true)
		return true
	if _park_host != null:
		_server_tick(_park_host)
	return false


func _physics_process(_delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if not server_publishes_pose:
		set_physics_process(false)
		return  # a pose the server must never publish (a prop with no uuid yet parks below, see _parks)
	var host := _body()
	if host == null:
		return
	if _parks(host):
		_park()
		return
	if host is RigidBody3D:
		_in_the_water(host, _delta)
	_server_tick(host)


## SERVER: the water it is in, carried and in a truck's bed excepted (WaterProp).
var _water: WaterProp = null


func _in_the_water(rb: RigidBody3D, delta: float) -> void:
	if PropNet.rides_parent(rb) or rb.freeze:
		if _water != null:
			_water.leave(rb)
			_water = null
		return
	if _water == null:
		_water = WaterProp.new()
	_water.update(rb, delta)


func _server_tick(host: Node3D) -> void:
	if PropNet.prof_on:
		# Measured HERE, not inside server_tick: this is the inclusive per-call cost (body + emit +
		# server.gd's handler), which is exactly what the engine profiler claimed was 5.9 ms.
		var _t0: int = Time.get_ticks_usec()
		PropNet.server_tick(host, self)
		PropNet.prof_tick_usec += Time.get_ticks_usec() - _t0
		PropNet.prof_calls += 1
		return
	PropNet.server_tick(host, self)

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if _is_drawn():
		return  # another draws it for now, and says so every frame (draw_at)
	if _drawn_frame >= 0:
		_drawn_frame = -1
		_landing_last_pos = Vector3.INF  # it is watched from where it was laid
		_landing_quiet = 0.0
		if not PropNet.rides_parent(_body()):
			_body().position = _ride_local_pos
			_body().rotation = _ride_local_rot
	PropNet.ride_pin(_body(), self)  # hold the constant local bed pose at render rate (no jitter)
	if _interp != null and not PropNet.rides_parent(_body()):
		_interp.update(_body(), delta)
		_gliding = not _interp.settle(_body())
		_splash_of(_body(), delta)
	if _landing_watch:
		_watch_landing(delta)
	_client_refresh_process()


## CLIENT: what a gliding prop throws up of the water (BodySplash).
var _splash: BodySplash = null
var _box := AABB()


func _splash_of(body: Node3D, delta: float) -> void:
	if smooth_transform or not body is RigidBody3D:
		return  # a machine's part, not a prop let go
	if _splash == null:
		_splash = BodySplash.new()
		_box = InteriorGi.local_aabb(body)
	_splash.update(body, delta, _box.size, -_box.position.y)


## CLIENT: whether _process has work: hold the pose on a carrier (a truck's bed, a player's hands), glide
## to the last pose received, watch a dropped prop land. Idle, it does not run at all: 250 props a frame
## in the village (0.4-0.8 ms of the frame), nearly all of them standing still.
func _client_refresh_process() -> void:
	if Engine.is_editor_hint():
		return
	var body := _body()
	set_process(_landing_watch or _gliding or _drawn_frame >= 0 or (body != null and PropNet.rides_parent(body)))


## CLIENT: the host is drawn at [param pose] (its parent's frame) this frame, not where the server has it: a crate between the ground
## and a player's arms (crate_gesture.gd). Not said again, it is back where the server has it on the next frame but one.
func draw_at(pose: Transform3D) -> void:
	_drawn_frame = Engine.get_process_frames()
	_body().position = pose.origin
	_body().quaternion = pose.basis.get_rotation_quaternion()
	set_process(true)


func _is_drawn() -> bool:
	return _drawn_frame >= 0 and Engine.get_process_frames() - _drawn_frame <= 1


## CLIENT: where the server has the host, in its parent's frame.
func placed() -> Transform3D:
	return Transform3D(Basis.from_euler(_ride_local_rot), _ride_local_pos)


## CLIENT: the host is heard being picked up: now that it leaves the ground, when a player bent down for it.
func sound_taken() -> void:
	var body := _body()
	if body != null and body.has_method("on_carry_changed"):
		body.on_carry_changed(true)


## CLIENT: a prop we saw released is falling. Fire its landing sound the moment the replicated pose
## stops changing. Hooked onto the callback that already runs every frame for every prop, so the cost
## of not watching is one boolean test.
func _watch_landing(delta: float) -> void:
	var body := _body()
	if body == null:
		_landing_watch = false
		return
	_landing_age += delta
	if _landing_age > LANDING_TIMEOUT_S:
		_landing_watch = false  # never settled: stay silent rather than fire late on a stray bump
		return
	var pos: Vector3 = body.position  # LOCAL: the parent frame is what the wire carries
	if _landing_last_pos == Vector3.INF:
		_landing_last_pos = pos
		return  # the release itself reparents the prop, so the first delta is a frame change, not motion
	var moved: float = pos.distance_to(_landing_last_pos)
	_landing_last_pos = pos
	if moved > LANDING_STILL_M:
		_landing_quiet = 0.0
		return
	_landing_quiet += delta
	if _landing_quiet < LANDING_QUIET_S:
		return
	_landing_watch = false
	if body.has_method("on_prop_landed"):
		body.on_prop_landed()

## Tell Horizon the prop is gone when it is DESTROYED — freed by itself, or with what it hangs from — and
## only then. Leaving the tree is not it: reparenting ANY ancestor takes the whole subtree out and back
## in. A crate in the hands of a player being teleported was deleted from Horizon, and from the base,
## while the server still held it — measured: the delete landed the millisecond the player changed
## frame, and putting the crate down then hit "Unknown props uuid", so no client ever saw it land.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or not _server_live or server_reparenting or uuid == "":
		return
	emit_signal("hs_server_prop_delete", uuid, type_name)

func server_prop_update(data: Dictionary) -> void:
	if uuid == "":
		return  # not networked yet — nothing to replicate under
	emit_signal("hs_server_prop_update", uuid, data, type_name, has_parent)

func send_properties_to_client(parent_uuid: String) -> void:
	var body := _body()
	# Send the body's REAL mass, not a constant: a mining rock derives its own from the mineral
	# density and the volume left after each cut (RockMining._refresh_mass), and a flat 200 here
	# would overwrite that on every carry / drop. A host that is not a RigidBody has no mass: nothing to
	# send (its type's network definition holds no weight either — test_prop_keys_in_defs).
	var data := {"position": body.position, "rotation": body.rotation, "parent_id": parent_uuid}
	if body is RigidBody3D:
		data["weight"] = (body as RigidBody3D).mass
	server_prop_update(data)

## Server: reparent the host. A reparent is never reported as a deletion (see _notification).
func server_parent_change(parent: Node) -> void:
	_body().reparent(parent)

## Client: apply a new parent to the host and refresh ride / carry state.
func client_parent_change(parent: Node) -> void:
	var body := _body()
	var before: Node = body.get_parent()
	var held: Transform3D = body.transform
	body.reparent(parent)
	has_parent = true
	if _interp != null:
		_interp.snap_next()  # the local frame changed: gliding from the old local pose would be wrong
	PropNet.apply_ride_freeze_mode(body)  # KINEMATIC under a vehicle so it rides the moving truck
	var was_carried := _carried_locally
	_carried_locally = _is_carrier(parent)
	_apply_carry_collision_exception(parent)
	# The body that takes it, or lays it, may show it go (crate_gesture.gd): it is then heard once it is up.
	var heard_later: bool = false
	if _carried_locally and not was_carried and parent.crate_gesture != null:
		heard_later = parent.crate_gesture.taken(self)
	elif was_carried and not _carried_locally and is_instance_valid(before) and before is Player and before.crate_gesture != null:
		before.crate_gesture.left(self, held)
	# Tell a host that cares (a carriable crate wanting its pick-up sound). Optional method, like
	# apply_prop_data below: a prop that does not implement it costs nothing.
	if was_carried != _carried_locally and not heard_later and body != null and body.has_method("on_carry_changed"):
		body.on_carry_changed(_carried_locally)
	# Just released: the DROP is voiced on impact, not here. Watch it fall (see _watch_landing).
	if was_carried and not _carried_locally:
		_landing_watch = true
		_landing_age = 0.0
		_landing_quiet = 0.0
		_landing_last_pos = Vector3.INF  # unset: the first frame only records, never compares
	_client_refresh_process()

## Landing watch (CLIENT). A dropped prop should be heard when it HITS something, not when the hand
## opens -- release a crate at waist height and the two are half a second apart.
##
## We cannot ask the physics engine: on a client the prop is FROZEN and its pose comes from the wire
## (see PropNet.apply_client_transform), so it never reports a contact. What we do get is the motion
## itself -- the server streams the fall and then goes quiet, because a settled body stops replicating
## (see PropNet.server_tick). "Stopped moving" IS the landing, and it costs nothing to observe.
var _landing_watch: bool = false
var _landing_age: float = 0.0
var _landing_quiet: float = 0.0
var _landing_last_pos: Vector3 = Vector3.INF
## Movement under this (m, per frame) counts as still. The wire snaps positions to 5 mm, so anything
## finer than that is not motion, it is quantisation.
const LANDING_STILL_M: float = 0.006
## How long it must stay still before we call it landed. Long enough to ride out a dropped packet
## mid-fall, short enough that the sound still reads as the impact.
const LANDING_QUIET_S: float = 0.12
## Give up after this long. A prop dropped down a hole may never settle, and a stale armed watch must
## not fire on some unrelated nudge minutes later.
const LANDING_TIMEOUT_S: float = 10.0


## CLIENT: gliding to the last pose received (smooth_transform), until NetInterpolator.settle.
var _gliding: bool = false

## CLIENT: the frame another last drew the host in (draw_at), -1 when nobody does.
var _drawn_frame: int = -1

## True while this prop hangs from a player -- ANY player, not just ours: a crate someone else picks
## up in front of us must sound the same. Derived from the replicated parent, so it costs no bytes.
var _carried_locally: bool = false

## Is this parent a player, i.e. does hanging from it mean "being carried"?
func _is_carrier(parent: Node) -> bool:
	return parent != null and parent is Player


## Client: if WE (the local player) are the new parent, we're carrying this prop — ignore collisions
## between us and it so our own move_and_slide isn't blocked. Otherwise clear any stale exception so it
## stays solid to us. No-op unless the host is a PhysicsBody3D (only those hold collision exceptions).
func _apply_carry_collision_exception(parent: Node) -> void:
	if GameOrchestrator.is_server():
		return
	var body := _body()
	if not (body is PhysicsBody3D):
		return
	var agent = NetworkOrchestrator.network_agent
	var local_player = agent.player_entity if agent != null and "player_entity" in agent else null
	if not is_instance_valid(local_player) or not (local_player is PhysicsBody3D):
		return
	if parent == local_player:
		body.add_collision_exception_with(local_player)
	else:
		body.remove_collision_exception_with(local_player)

## Client: apply the replicated transform, then let a custom-state host consume the rest of the payload
## (reception lists, machine state, …) through an optional apply_prop_data(data) method on the body.
func client_channel_data_update(data: Dictionary) -> void:
	var body := _body()
	if body != null and not PropNet.rides_parent(body) and (smooth_transform or _afloat(body, data)):
		_set_smooth_target(body, data)
	elif _is_drawn():
		_note_pose(data)
	else:
		PropNet.apply_client_transform(body, self, data)
	# Apply the name
	if "name" in data:
		body.name = data["name"]
	if data.get("terrain_settled") is Dictionary:
		terrain_settled = data["terrain_settled"]
	if data.has("motion"):
		server_motion = data["motion"]
	if body != null and body.has_method("apply_prop_data"):
		body.apply_prop_data(data)
	data_received.emit(data)

## Client: whether [param body] is told a move in the water: rocked by the waves it never stops, and glides as a smooth_transform one does.
func _afloat(body: Node3D, data: Dictionary) -> bool:
	return body is RigidBody3D and data.has("position") and WaterWatch.near(body)


## Client, smooth_transform or afloat: record the replicated LOCAL pose as the interpolation target (the same
## _ride_local_* fields apply_client_transform fills, so a later ride_pin still has the right pose).
## A payload without position / rotation (a state-only update) keeps the previous target.
func _set_smooth_target(body: Node3D, data: Dictionary) -> void:
	if _interp == null:
		_interp = NetInterpolator.new()
		_ride_local_pos = body.position
		_ride_local_rot = body.rotation
	if not (data.has("position") or data.has("rotation")):
		return
	_note_pose(data)
	_interp.set_target(body, _ride_local_pos, Basis.from_euler(_ride_local_rot))
	_gliding = true
	_client_refresh_process()


## Client: the replicated LOCAL pose, kept for whoever draws the host.
func _note_pose(data: Dictionary) -> void:
	if data.has("position"):
		_ride_local_pos = Vector3(data["position"]["x"], data["position"]["y"], data["position"]["z"])
	if data.has("rotation"):
		_ride_local_rot = Vector3(data["rotation"]["x"], data["rotation"]["y"], data["rotation"]["z"])

# ── Carry contract (issue #124): a carriable prop becomes pickable with E ──
## The one question both the "Carry [E]" prompt and the grab ask (PlayerServer). It must check
## enable_carry itself: the prompt reaches any prop with a PropSync, not only the "carriable" group.
func interact(_interactor: Node = null) -> bool:
	return enable_carry and not carried

func set_carried(value: bool) -> void:
	carried = value
	# A carried prop KEEPS its collision (solid to the world and other players); the carrier adds a
	# collision exception with it instead, so it isn't blocked by what it carries.
