class_name ItemDispenser
extends StaticBody3D

## An ARES vending machine: pick an item on its screen, it drops into the hatch below after a
## delivery of delivery_s. One machine for every catalogue — vehicle parts in the garage (getting a T1
## motor used to mean spawning a truck and stripping it), rations in the villages, the mining tool in
## the cargo depot — each run by an ARES subsidiary (brand): its screen, its lights and its logos take
## that subsidiary's colours (AresBrand). A variant is an inherited scene that sets brand,
## catalogue_dir and title_key, and resizes the hatch if its items need it. The vehicle terminal is one
## too: its "hatch" is the parking bay beside it, and a player standing there fills it (tray_mask).
##
## SPLIT OF DUTIES, the teleporter's (ScreenTarget contract):
##   CLIENT — shows the catalogue (DispenserCatalog) and sends the chosen item's path as a
##            "screen_state" action. It decides nothing.
##   SERVER — update_screen() checks the path against the catalogue (never loads what the client
##            names), refuses while a delivery runs, and announces the delivery to the players around
##            (ScreenTarget.announce); delivery_s later, in a physics frame, it refuses while anything
##            lies in the hatch and otherwise hands the item out there (MarkerSpawn, as the
##            props a building holds from the start) — a batch when the item says so (rations by three). One delivery at a
##            time: the wait is what stops a player emptying it.
##
## Every client near shows the delivery the same way (screen_event): the screen's filling ring and
## countdown, and the fan running. The hatch's flap is open while something lies in the hatch: each
## client reads the hatch itself (the same box the server checks), so it is right for a player
## arriving late, with nothing sent. A battery comes out full, like any new battery.

const STATE: String = "dispense"
## The screen_events: a delivery under way, a request refused (with the reason's translation key).
const DELIVERING: String = "delivering"
const REFUSED: String = "refused"
## How often (s) a client looks into the hatch to open or close its flap, and how near (m) the camera
## must be for it to bother.
const TRAY_CHECK_S: float = 0.25
const TRAY_CHECK_RANGE_M: float = 20.0
## The catalogue of the garage's vehicle terminal.
const VEHICLE_CATALOGUE: String = "res://scenes/_universe/vehicles/terminal_items/"

## The ARES subsidiary running the machine: the colours of its screen, its lights and its logos.
@export var brand: AresBrand.Subsidiary = AresBrand.Subsidiary.HAULING
## The folder of the items it offers (DispenserCatalog): vehicle component specs, DispenserItem .tres.
@export_dir var catalogue_dir: String = "res://scenes/_universe/vehicles/specs/"
## A second folder of items offered after those of catalogue_dir (a garage's parts dispenser: the repair
## wrench, spare wheels). Empty: none.
@export_dir var extra_catalogue_dir: String = ""
## What the machine is when it breaks down, the word the repair mission names it by (services ADR 0020):
## "dispenser", "terminal" for the vehicle terminal. Empty: it never breaks down.
@export var breakdown_kind: String = "dispenser"
## The screen's title (a translation key).
@export var title_key: String = "%%DISPENSER_TITLE"
## The button's word, and what the screen says while something lies in the hatch (translation keys).
@export var dispense_key: String = "%%DISPENSER_DISPENSE"
## Translation key shown while items remain in the hatch and must be collected.
@export var tray_full_key: String = "%%DISPENSER_TAKE_ITEMS"
## Seconds between a request and the item in the hatch; no other request is taken meanwhile.
@export var delivery_s: float = 5.0
## Gap (m) between the items of a batch (DispenserItem.count), side by side across the hatch.
@export var batch_spacing_m: float = 0.1
## Where a part is handed out: its centre, the part lying across the hatch.
@export var tray_marker: Marker3D
## Size (m) of the hatch's box, over tray_marker, that must be empty before a part is handed out.
@export var tray_box_size: Vector3 = Vector3(0.66, 0.42, 0.4)
## Height (m) of that box's bottom over tray_marker: negative, the marker is the part's centre.
@export var tray_box_lift: float = -0.21
## What fills the hatch. Not the players by default: the hatch is an open pocket at waist height, and a
## player pressed against the machine leans into it. A vehicle bay counts them (MASK_SOLID).
@export_flags_3d_physics var tray_mask: int = Globals.MASK_OBSTACLE
## The hatch's flap, turned about its X axis (its bottom edge) to open: it falls forward like a
## letterbox's, flat under the hatch, rather than sticking out at knee height.
@export var flap: Node3D
## How far the flap swings open (degrees) and how fast (degrees per second).
@export var flap_open_deg: float = 90.0
## Flap rotation speed (degrees per second); higher values open and close the hatch faster.
@export var flap_speed_deg: float = 240.0

@export_group("Hatch sound")
## Played at the flap when it falls open on a part handed out (each client, as it sees the hatch fill).
@export var sfx_hatch_open: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_hatch_open_db: float = -6.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_hatch_open_falloff: float = 3.0
## Distance (m) past which the sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_hatch_open_distance: float = 25.0
## How the sound fades with distance.
@export var sfx_hatch_open_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_group("Delivery sound")
## Played inside the machine while a part is on its way (each client, from the announced delivery).
@export var sfx_delivery: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_delivery_db: float = -10.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_delivery_falloff: float = 3.0
## Distance (m) past which the sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_delivery_distance: float = 20.0
## How the sound fades with distance.
@export var sfx_delivery_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@onready var _ui: ItemDispenserUI = %ItemDispenserUI

## SERVER: the item on its way, the seconds left before it is handed out, and who asked.
var _pending: Resource = null
## The name of the player who ordered _pending: a vehicle writes it on its plate.
var _pending_for: String = ""
var _delivery_left_s: float = 0.0
var _actor: Player = null
## SERVER: network type of each part scene, by scene path (MarkerSpawn.scene_type, read once).
var _types: Dictionary = {}
## CLIENT: is something lying in the hatch, and when it was last looked at. _tray_seen: looked at
## once already, so a hatch found full on arriving opens silently (the part was not just delivered).
var _tray_full: bool = false
var _tray_seen: bool = false
## CLIENT: the fan running during a delivery.
var _fan: AudioStreamPlayer3D = null
## CLIENT: the screen is built (Gui3D.defer_build: when the camera first comes near).
var _ui_built: bool = false


func _ready() -> void:
	MachineBreakdown.attach(self, breakdown_kind)
	if GameOrchestrator.is_server():
		set_physics_process(false)  # only while a delivery runs (update_screen)
		return
	_wear_brand()
	# The step runs while the flap swings only; the hatch is looked at by a timer. Each machine ticking at every
	# step was 1500 calls a second in a village (session of 2026-12-22).
	set_physics_process(false)
	var watch := Timer.new()
	watch.name = "TrayWatch"
	watch.wait_time = TRAY_CHECK_S
	watch.process_callback = Timer.TIMER_PROCESS_PHYSICS  # _tray_blocker asks the physics space
	watch.autostart = true
	watch.timeout.connect(_watch_tray)
	add_child(watch)
	# When the camera comes near, not as the garage streams in; its screen saver shown meanwhile.
	ScreenTarget.defer_build(self, _build_ui, brand, title_key)


## CLIENT: the screen and its catalogue (Gui3D.defer_build): a garage has seven of them.
func _build_ui() -> void:
	_ui_built = true
	_ui.dispense_key = dispense_key
	_ui.tray_full_key = tray_full_key
	_ui.setup(brand, title_key, items())
	_ui.dispense_requested.connect(_on_dispense_requested)
	if _tray_full:
		_ui.set_tray_full(true)


## SERVER: who sent the action about to be handled (ScreenTarget contract).
func set_screen_actor(player: Player) -> void:
	_actor = player


## SERVER: a screen action, routed by PlayerServer ("screen_state") once it found this screen within
## the player's reach (ScreenTarget.resolve).
func update_screen(data: Dictionary) -> void:
	if str(data.get("state", "")) != STATE:
		return
	if _pending != null:
		_refuse("%%DISPENSER_BUSY")
		return
	var reason: String = refusal(_actor)
	if reason != "":
		_refuse(reason)
		return
	var spec: Resource = find_item(str(data.get("spec", "")))
	if spec == null:
		push_warning("[Dispenser] refused: '%s' is not in the catalogue" % str(data.get("spec", "")))
		return
	if owns_tool_of(_actor, spec):
		_refuse("%%DISPENSER_ALREADY_OWNED")  # one tool of a kind per player (DispenserItem.tool_kind)
		return
	_pending = spec
	_pending_for = str(_actor.name) if is_instance_valid(_actor) else ""
	_delivery_left_s = delivery_s
	set_physics_process(true)
	if is_instance_valid(_actor):
		ScreenTarget.announce(self, _actor, {"state": DELIVERING, "seconds": delivery_s})


## SERVER: order the first item of the catalogue for [param actor], as its screen's button would -- for a
## caller with no screen: an NPC pressing the garage's old truck kiosk (PlayerServer, "kiosk_spawn").
func server_order_first(actor: Player) -> void:
	var offered: Array[Resource] = items()
	if offered.is_empty():
		return
	set_screen_actor(actor)
	update_screen({"state": STATE, "spec": offered[0].resource_path})


## The vehicle terminal inside [param building], or null when it has none.
static func vehicle_terminal_of(building: Node) -> ItemDispenser:
	if building == null:
		return null
	for found: Node in building.find_children("*", "ItemDispenser", true, false):
		if (found as ItemDispenser).catalogue_dir == VEHICLE_CATALOGUE:
			return found
	return null


## What the machine offers: the items of catalogue_dir, then those of extra_catalogue_dir.
func items() -> Array[Resource]:
	var all: Array[Resource] = DispenserCatalog.all(catalogue_dir).duplicate()
	if extra_catalogue_dir != "":
		all.append_array(DispenserCatalog.all(extra_catalogue_dir))
	return all


## The offered item saved at [param path], or null: what a client asks for is checked against the catalogue.
func find_item(path: String) -> Resource:
	var item: Resource = DispenserCatalog.find(catalogue_dir, path)
	if item == null and extra_catalogue_dir != "":
		item = DispenserCatalog.find(extra_catalogue_dir, path)
	return item


## Whether [param actor] already owns the tool [param item] is (DispenserItem.tool_kind): one per player.
static func owns_tool_of(actor: Player, item: Resource) -> bool:
	var kind: String = str(item.get("tool_kind")) if "tool_kind" in item else ""
	return kind != "" and is_instance_valid(actor) and actor.owns_tool(kind)


## SERVER: why [param actor] may not have an item from this machine, as a translation key; "" when
## they may. A variant with a rule of its own overrides it (ToolDispenser: one tool per player).
func refusal(_actor: Player) -> String:
	return ""


## SERVER: refuse a request, said on the screen of everyone near (screen_event REFUSED).
func _refuse(reason_key: String) -> void:
	print("[Dispenser] refused: %s" % reason_key)
	if is_instance_valid(_actor):
		ScreenTarget.announce(self, _actor, {"state": REFUSED, "reason": reason_key})


func _physics_process(delta: float) -> void:
	if GameOrchestrator.is_server():
		_delivery_left_s -= delta
		if _delivery_left_s <= 0.0:
			_serve_pending()
		return
	_swing_flap(delta)


## SERVER: hand the pending item out — a batch side by side when its count says so — unless the
## hatch is not empty.
func _serve_pending() -> void:
	set_physics_process(false)
	var spec: Resource = _pending
	_pending = null
	if spec == null or tray_marker == null:
		return
	var blocker: Object = _tray_blocker()
	if blocker != null:
		print("[Dispenser] refused: the hatch holds %s" % (str((blocker as Node).name) if blocker is Node else "something"))
		return
	var scene: PackedScene = load(spec.scene_path)
	if not _types.has(spec.scene_path):
		_types[spec.scene_path] = MarkerSpawn.scene_type(scene)
	if str(_types[spec.scene_path]) == "":
		push_warning("[Dispenser] refused: %s is not networked" % spec.scene_path)
		return
	var count: int = DispenserCatalog.count_of(spec)
	for i in count:
		var at := Marker3D.new()
		tray_marker.add_child(at)
		at.position.x = batch_offset(i, count, batch_spacing_m)
		if "spawn_offset" in spec:
			at.position += spec.spawn_offset  # an item placed off the marker (DispenserItem.spawn_offset)
		# Who ordered it: a vehicle writes their name on its plate (VehicleSpawnedBy); other props drop it.
		MarkerSpawn.spawn(scene, str(_types[spec.scene_path]), at, "",
				{VehicleSpawnedBy.KEY: _pending_for} if _pending_for != "" else {})
		at.free()
	print("[Dispenser] handed out %d x %s" % [count, spec.resource_path])


## Where the [param i]-th of [param count] items lies across the hatch (m from its middle).
static func batch_offset(i: int, count: int, spacing: float) -> float:
	return (float(i) - 0.5 * float(count - 1)) * spacing


## CLIENT: the subsidiary's colours on the machine — its accent pieces (group "brand_accent") — and
## its logo in place of every "brand_logo" placeholder, at that placeholder's height.
func _wear_brand() -> void:
	AresBrand.wear(self, brand)


## CLIENT: an announced delivery (ScreenTarget contract): the countdown on the screen and the fan,
## for what is left of it — a player arriving midway joins it at the right second.
func screen_event(event: Dictionary) -> void:
	if str(event.get("state", "")) == REFUSED:
		if ScreenTarget.time_left(event, ItemDispenserUI.REFUSAL_SHOWN_S) > 0.0:
			ScreenTarget.build_now(self)
			_ui.show_refusal(str(event.get("reason", "")))
		return
	if str(event.get("state", "")) != DELIVERING:
		return
	var total: float = float(event.get("seconds", delivery_s))
	var left: float = ScreenTarget.time_left(event, total)
	if left <= 0.0:
		return
	ScreenTarget.build_now(self)
	_ui.start_delivery(left, total)
	if Sfx3D.muted() or sfx_delivery == null:
		return
	if _fan == null:
		_fan = AudioStreamPlayer3D.new()
		add_child(_fan)
	Sfx3D.configure(_fan, sfx_delivery, sfx_delivery_db, sfx_delivery_falloff, sfx_delivery_distance,
			sfx_delivery_attenuation)
	_fan.play(total - left)
	WorldSounds.follow(_fan)
	get_tree().create_timer(left).timeout.connect(_fan.stop)


## CLIENT: look into the hatch now and then while near, and swing the flap toward what it holds.
func _watch_tray() -> void:
	if tray_marker == null or not _camera_near():
		return
	var full: bool = _tray_blocker() != null
	if full != _tray_full:
		_tray_full = full
		set_physics_process(flap != null)
		if _ui_built:
			_ui.set_tray_full(full)  # not built yet: _build_ui shows it
		if full and _tray_seen and not Sfx3D.muted():
			Sfx3D.play(flap if flap != null else self, sfx_hatch_open, sfx_hatch_open_db,
					sfx_hatch_open_falloff, sfx_hatch_open_distance, sfx_hatch_open_attenuation)
	_tray_seen = true


## CLIENT: the flap on its way to open or shut, until it is there.
func _swing_flap(delta: float) -> void:
	var before: float = flap.rotation.x
	flap.rotation.x = flap_angle(before, _tray_full, flap_open_deg, flap_speed_deg, delta)
	if flap.rotation.x == before:
		set_physics_process(false)


## The flap's next angle (rad) from [param current], swinging at [param speed_deg] °/s toward open
## ([param open_deg], falling forward about its bottom edge) or shut.
static func flap_angle(current: float, open: bool, open_deg: float, speed_deg: float, delta: float) -> float:
	var target: float = deg_to_rad(open_deg) if open else 0.0
	return move_toward(current, target, deg_to_rad(speed_deg) * delta)


## What lies in the hatch (tray_mask), or null. The server and the clients read it with the same mask,
## so they agree.
## The bodies of the networked node the machine belongs to are left out (the garage's walls reach
## into the hatch): the building it stands in, or the machine itself when a village placed it (or
## when it is in no networked node at all: offline, in a test).
func _tray_blocker() -> Object:
	var networked: Node = PropSync.networked_from(self)
	return MarkerSpawn.blocker(tray_marker, tray_box_size, tray_box_lift, networked if networked != null else self,
			tray_mask)


func _camera_near() -> bool:
	var camera: Camera3D = get_viewport().get_camera_3d()
	return camera != null and camera.global_position.distance_squared_to(global_position) \
			< TRAY_CHECK_RANGE_M * TRAY_CHECK_RANGE_M


## CLIENT: the screen's button. Only the item's path travels; the server checks it.
func _on_dispense_requested(spec_path: String) -> void:
	ScreenTarget.send(self, {"state": STATE, "spec": spec_path})
