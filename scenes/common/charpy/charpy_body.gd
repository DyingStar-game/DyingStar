class_name CharpyBody
extends Node
## Charpy for any networked prop (layer 11, the generalisation): add this node, named exactly "CharpyBody", as a
## child of the prop's root beside its PropSync, and the prop takes the blows and the weather like a vehicle:
## dents (CharpyDents) and the wind's sand wear (CharpySandView) drawn on its meshes, the health of its one
## zone kept, all of it in the replicated, persisted "damage" key (VehicleDamage, the vehicle's own format).
## Its blows are heard like a vehicle's: the "impacts" key (VehicleImpacts, an event) and the sound of its
## material's family (CharpyImpactSounds). The prop's network definition (Horizon,
## ds_genericprops/props/<type>_def.json) must list "damage" and "impacts".
##
## Where the physics runs (the game server, or a prop off the network on a bench) the host is watched
## (CharpyWatch: the blows) and exposed (CharpyWeathering: the sand), both of which find this node through
## CharpyWatch.receiver. A client only reads the key and draws. A prop whose health runs out stays, battered:
## what breaking would do to its load (a mission's crate) is a question for the team.

## The node name the component is found by (CharpyBody.of).
const NODE_NAME := "CharpyBody"
## The group of the props carrying one (their hosts), for whoever looks them up by uuid or distance.
const GROUP := &"charpy_body"
## Mass (kg) a blow is worked out for on a body without one of its own (a structure): a 1.4 t truck.
const DEFAULT_HIT_MASS_KG := 1425.0
## GameServer.ZONE_FROZEN_META (a prop another server simulates), copied so clients do not compile the server.
const ZONE_FROZEN_META := "_zone_frozen"

## The damage zone the prop's blows go to (one for the whole prop).
@export var zone: String = "body"
## Mean force (N) the prop's shell resists with while it crumples: dent depth = energy / this. Also how
## stiff it is when it shares a blow with what hit it (CharpyWatch). Lower = it dents deeper, takes more.
@export_range(1000.0, 10000000.0, 1000.0) var crush_force_n: float = 120000.0
## Deepest dent (m), however hard the blow. Higher = a harder blow crumples it further.
@export_range(0.01, 2.0, 0.01) var max_dent_m: float = 0.15
## Energy (J) that takes the prop from full health to none. Lower = it is battered sooner.
@export_range(100.0, 10000000.0, 100.0) var zone_energy_j: float = 80000.0
## Seconds of a full sand storm that wear its windward side out (real time, CharpyWeathering). Lower = sooner.
@export_range(60.0, 1000000.0, 60.0) var sand_full_s: float = 7200.0
## Energy (J) a blow must dissipate to be heard. A gentle drop is the prop's landing sound (GenericProp),
## not a blow: raise it if both are heard together.
@export_range(10.0, 100000.0, 10.0) var impact_min_energy_j: float = 2000.0
## Energy (J) of a full-strength blow: loudest, hardest sample. The scale between the two is logarithmic.
@export_range(100.0, 10000000.0, 100.0) var impact_full_energy_j: float = 150000.0
## The sound of its blows. Empty = the game's shared set (CharpyImpactSounds.SHARED_PATH).
@export var impact_sounds: CharpyImpactSounds
## The material family its blows sound like ("metal", "plastic"...). Empty = the family most of its meshes
## are made of (their mat_<family>_... materials).
@export var impact_family: StringName = &""
## What the prop is, named in ARES Infra's repair missions (services ADR 0022): a slug the universe simulator
## names in both languages (crate, pallet, container, pallet_transporter, lamppost). Empty = "object".
@export var repair_kind: StringName = &""

## What the blows and the weather did to the prop.
var damage := VehicleDamage.new()
## The blows loud enough to be heard, an event for the clients.
var impacts := VehicleImpacts.new()

var _host: Node3D = null
var _dents: CharpyDents = null  # client: the dents drawn
var _sand: CharpySandView = null  # client: the sand wear drawn
var _seen: int = 0  # damage.changes when the drawing was last handed the damage
var _restored := false  # server: the database's damage was read (or a newer one published)


## The CharpyBody of [param body], or null.
static func of(body: Node) -> CharpyBody:
	return body.get_node_or_null(NODE_NAME) as CharpyBody if body != null else null


## What takes Charpy's blows at or above [param node] (a collider the player aims at): a Vehicle, or the
## host of a CharpyBody; null when neither is up its parents.
static func target_of(node: Node) -> Node3D:
	while node != null:
		if node is Vehicle or of(node) != null:
			return node as Node3D
		node = node.get_parent()
	return null


## Every damageable body in [param tree]: the vehicles and the hosts of a CharpyBody.
static func all_in(tree: SceneTree) -> Array[Node3D]:
	var out: Array[Node3D] = []
	for group: StringName in [&"vehicle", GROUP]:
		for n in tree.get_nodes_in_group(group):
			if n is Node3D and target_of(n) == n:
				out.append(n as Node3D)
	return out


## The network uuid of [param target] ("" off the network).
static func uuid_of(target: Node) -> String:
	var sync := PropSync.of(target) if target != null else null
	if sync != null:
		return sync.uuid
	return str(target.get("uuid")) if target != null and "uuid" in target else ""


## The mass (kg) a blow on [param target] is worked out for: its own, or DEFAULT_HIT_MASS_KG.
static func hit_mass_of(target: Node) -> float:
	return (target as RigidBody3D).mass if target is RigidBody3D else DEFAULT_HIT_MASS_KG


func _ready() -> void:
	_host = get_parent() as Node3D
	_host.add_to_group(GROUP)
	damage.crush_force_n = crush_force_n
	damage.max_dent_m = max_dent_m
	damage.zone_energy_j = zone_energy_j
	impacts.min_energy_j = impact_min_energy_j
	impacts.full_energy_j = impact_full_energy_j
	var sync := PropSync.of(_host)
	if sync != null:
		sync.data_received.connect(_on_data)
	if _simulates():
		if _host is RigidBody3D:  # a structure that does not move is never watched: what hits it is
			CharpyWatch.of(get_tree()).watch(_host as RigidBody3D)
		CharpyWeathering.of(get_tree()).expose(_host)
	set_process(false)  # woken by a change of the damage only: props come by the hundred


func _exit_tree() -> void:
	if _host != null and _simulates() and is_inside_tree():
		if _host is RigidBody3D:
			CharpyWatch.of(get_tree()).unwatch(_host as RigidBody3D)
		CharpyWeathering.of(get_tree()).unexpose(_host)


## SERVER (CharpyWatch): a blow the prop took: a dent and some health, sent to the clients.
func charpy_impact(impact: Dictionary) -> void:
	if not _simulates():
		return
	var to_mine := _host.global_transform.basis.orthonormalized().inverse()
	var local := _host.to_local(impact.point as Vector3)
	if impact.get("audible", true):  # one blow, one sound: only one body of the pair plays it
		var hit := impacts.record(float(impact.energy_j), local, VehicleImpacts.kind_of(str(impact.kind)))
		if hit > 0.0 and _off_network():
			_play_impact(hit, local)
	var patch: Dictionary = impact.get("patch", {})
	var contact := {"closing_ms": float(impact.get("closing_ms", 0.0)),
			"slide": to_mine * (impact.get("slide", Vector3.ZERO) as Vector3)}
	if not patch.is_empty():
		contact.major = float(patch.major)
		contact.minor = float(patch.minor)
		contact.axis = to_mine * (patch.axis as Vector3)
	damage.hit(zone, float(impact.get("share_j", impact.energy_j)), local, to_mine * (impact.normal as Vector3), contact)
	_publish()


## CharpyWatch: how stiff the prop is (N).
func charpy_stiffness() -> float:
	return crush_force_n


## SERVER (CharpyWeathering): the wind's sand wore [param amount] (0..1) more, from [param from_side].
func charpy_weather(amount: float, from_side: Vector3) -> void:
	if _simulates() and damage.sandblast(amount, from_side):
		_publish()


## CharpyWeathering: seconds of a full sand storm that wear the prop out.
func charpy_full_wear_s() -> float:
	return sand_full_s


## SERVER: one stroke of the repair wrench at [param local] (m, the host's frame): the nearest dent taken in
## and some health back, up to the field ceiling (VehicleRepair, the vehicle's rules). Returns whether anything
## was mended.
func server_mend(local: Vector3) -> bool:
	if not damage.mend(zone, local, VehicleRepair.HEALTH_STEP, VehicleRepair.FIELD_CEILING,
			VehicleRepair.DENT_STEP_M, VehicleRepair.DENT_REACH_M):
		return false
	_publish()
	return true


## SERVER: as new (a workshop, an admin).
func server_repair() -> void:
	damage.repair()
	_publish()


## SERVER: the damage, as it changed, to the clients and the database (and to our own drawing, on a bench).
func _publish() -> void:
	_restored = true  # what we hold now is newer than anything the database could still send
	_wake()
	var data := {}
	damage.write_changes(data)
	impacts.write_changes(data)
	var sync := PropSync.of(_host)
	if not data.is_empty() and sync != null:
		sync.server_prop_update(data)


## SERVER: a prop handed over by another server (GameServer._adopt_transferred_prop) carries its damage.
func server_adopt_state(data: Dictionary) -> void:
	damage.read(data)
	impacts.read(data)
	impacts.take_heard()  # the sender's clients heard its blows; the server has no audio
	_restored = true


## Whether the replicated properties [param data] come to be read. A client always reads them. A server reads
## the first ones it gets (the database's, at boot or when the prop wakes up from streaming: they reach the
## prop once it is networked, its uuid set, so the uuid cannot tell them from an echo) and those of a prop
## another server simulates (frozen here for its zone); never its own echo afterwards, which would roll a
## newer blow back.
static func takes_data(on_server: bool, networked: bool, restored: bool, simulated_elsewhere: bool) -> bool:
	return not on_server or not networked or not restored or simulated_elsewhere


## The replicated properties: a client draws what it got; the server takes back what the database kept.
func _on_data(data: Dictionary) -> void:
	var sync := PropSync.of(_host)
	if not takes_data(GameOrchestrator.is_server(), sync != null and sync.uuid != "", _restored,
			_host.has_meta(ZONE_FROZEN_META)):
		return
	if sync != null and sync.uuid != "":
		_restored = true
	var before: Dictionary = CharpyRepairSound.snapshot(damage) if data.has(VehicleDamage.KEY) else {}
	damage.read(data)
	impacts.read(data)
	for blow: Dictionary in impacts.take_heard():
		_play_impact(float(blow.strength), blow.position)
	if not before.is_empty():
		CharpyRepairSound.play_if_struck(_host, before, damage)
	_wake()


## Draw again when the damage changed (a client, or a bench).
func _wake() -> void:
	if damage.changes != _seen and not _draws_nothing():
		set_process(true)


# CLIENT: hand the drawing the damage when it changed, and spread the dents' rebuild over frames.
func _process(_delta: float) -> void:
	if damage.changes != _seen:
		_seen = damage.changes
		if _dents == null and damage.is_damaged():
			_dents = CharpyDents.new(_host)
			_sand = CharpySandView.new(_host)
			var targets := _targets()
			_dents.set_targets(targets)
			_sand.set_targets(targets)
		if _dents != null:
			_dents.set_dents(damage.dents())
			_sand.show_wear(damage.sand(), damage.sand_from())
	if _dents != null and _dents.is_pending():
		_dents.process()
	else:
		set_process(false)  # drawn: asleep until the damage changes again


## CLIENT (or a bench): the sound of a blow of [param strength] (0..1) at [param local] (m, the host's frame).
func _play_impact(strength: float, local: Vector3) -> void:
	if _draws_nothing():
		return
	var sounds := impact_sounds if impact_sounds != null else CharpyImpactSounds.shared()
	if impact_family == &"":
		impact_family = SurfaceProbe.dominant_family(_host)
	sounds.play(_host, impact_family, strength, local)


## Where the physics runs: the game server, or a prop off the network (a bench, a test).
func _simulates() -> bool:
	return GameOrchestrator.is_server() or _off_network()


## Not networked (a bench, a test): it plays and draws its own blows.
func _off_network() -> bool:
	var sync := PropSync.of(_host)
	return sync == null or sync.uuid == ""


## A game server draws nothing (no display).
func _draws_nothing() -> bool:
	return DisplayServer.get_name() == "headless" and GameOrchestrator.is_server()


## The meshes the dents bend and the sand wears: every mesh of the prop.
func _targets() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for n in _host.find_children("*", "MeshInstance3D", true, false):
		out.append(n as MeshInstance3D)
	return out
