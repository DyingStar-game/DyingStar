@tool
class_name VehicleLift
extends Node3D


## Which lift this is: its parts and measures (VehicleLiftModel). Empty = the first lift (vehicle_lift_model_a).
## Read when the lift enters the tree: change it before, not on a live lift.
@export var model: VehicleLiftModel

## Where the platform stands on its run (%): 0 = at the upper landing, 100 = at the lower one. The
## server drives it while the lift moves; set it by hand in the editor to preview a position.
@export_range(0.0, 100.0, 0.01, "suffix:%") var platform_progress_ratio: float = 0.0:
	set(value):
		platform_progress_ratio = value

		if not Engine.is_editor_hint() and not GameOrchestrator.is_server():
			return

		_update_platform_movement()

## Horizontal distance (m) from the cliff edge (the lift's origin) out to the vertical guide the platform
## runs down, along +Z. 0 on a vertical wall; on a sloped face, at least the slope's run from the edge to
## its foot, or the platform rides into it. Raising it lengthens the bridges to the platform; past ~4 m the
## rail segments no longer touch the cliff.
@export_range(0.0, 500.0, 0.01, "suffix:m") var guide_z_offset: float = 0.0:
	set(value):
		guide_z_offset = max(0.0, value)		# INFO Décalage du bord de la falaise
		update_gizmos()
		_update_visuals()

		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return

		if _sync != null:
			_sync.server_prop_update({
				"guide_z_offset": guide_z_offset
		})

## Height (m) the platform travels down from the upper landing to the lower one, which stands on the ground
## at the foot. Raising it adds rail segments (one per 3 m) and lengthens every trip.
@export_range(3.0, 1000.0, 0.01, "suffix:m") var descent_depth: float = 3.0:
	set(value):
		descent_depth = max(0.0, value)			# INFO Profondeur de descente

		update_gizmos()
		_update_visuals()

		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return

		if _sync != null:
			_sync.server_prop_update({
				"descent_depth": descent_depth
		})


## Length (m) of the notch cut into the terrain under the lift, along +Z from the edge: on a sloped
## cliff, how far out the slope runs before it is down to the lower landing. 0 = no notch (a vertical
## wall, or open ground). Keep it under ~380 m (a notch reaches at most half a finest terrain chunk).
@export_range(0.0, 400.0, 0.1, "suffix:m") var notch_length_m: float = 0.0:
	set(value):
		notch_length_m = maxf(0.0, value)
		_update_notch()
		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return
		if _sync != null:
			_sync.server_prop_update({"notch_length_m": notch_length_m})

## Width (m) of that notch, centred on the lift: wider than the lower landing (22.2 m), or its sides
## stand in the rock.
@export_range(0.0, 100.0, 0.1, "suffix:m") var notch_width_m: float = NOTCH_DEFAULT_WIDTH_M:
	set(value):
		notch_width_m = maxf(0.0, value)
		_update_notch()
		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return
		if _sync != null:
			_sync.server_prop_update({"notch_width_m": notch_width_m})

## Depths (m under the upper landing) where the platform also stops, each with a landing of its own (a
## mine shaft's levels). Empty = a plain two-landing lift. With stops, the platform's down and up buttons
## go to the next stop, and each stop's kiosk calls the platform to it.
@export var stop_depths: PackedFloat32Array = PackedFloat32Array():
	set(value):
		stop_depths = value
		_update_visuals()
		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return
		if _sync != null:
			_sync.server_prop_update({"stop_depths": Array(stop_depths)})


@export_group("Lift Dynamics")
## Cruising speed of the platform (m/s). Higher = shorter trips; the screens' ETA follows.
@export_range(0.1, 10.0, 0.01, "suffix:m/s") var max_speed: float = 5.0
## Acceleration and braking of the platform (m/s²). Lower = gentler starts and stops, but longer
## trips (a short run may never reach max_speed).
@export_range(0.1, 10.0, 0.01, "suffix:m/s") var acceleration: float = 2.0

@export_group("Sounds")
## The winch's hum at the top while the lift runs: the very resource Base/Animated Axis/WinchHum plays
## (sounds/winch.tres), shown here so the lift's sounds are tuned from the lift. Edit its values here;
## picking another resource here changes nothing (the node keeps its own).
@export var sound_winch: LoopSound
## The cart's rolling while the platform drawn here moves: the very resource Platform System/RollingNoise
## plays (sounds/rolling.tres) -- that node is only spawned at run time, so here is where it is reached.
## Edit its values here; picking another resource here changes nothing.
@export var sound_rolling: LoopSound
## The departure alarm at both landings while the lift runs: the very resource both <landing>/Departure
## Alarm play (sounds/alarm.tres). Edit its values here; picking another resource here changes nothing.
@export var sound_alarm: LoopSound
## Played at the platform when it starts or stops (each client, as it hears the lift change state).
@export var sfx_start_stop: AudioStream = preload(
		"res://assets/_universe/audio/sfx/structures/vehicle_lift/lift-platform-start-stop.mp3")
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_start_stop_db: float = 2.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_start_stop_falloff: float = 10.0
## Distance (m) past which the sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_start_stop_distance: float = 100.0
## How the sound fades with distance.
@export var sfx_start_stop_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC
## Slowest the cart drawn on a client is heard rolling (m/s). Braking at 2 m/s², it drops under
## 0.15 m/s some 0.07 s before it rests: the rolling falls silent just before the stop's clunk.
@export_range(0.0, 2.0, 0.01, "suffix:m/s") var rolling_min_speed_m_s: float = 0.15

## Slowest the cart drawn on a client may still be moving (m/s) and be "at rest": the stop's clunk
## waits for it.
const REST_SPEED_M_S: float = 0.02


@export_group("Debug")
## SERVER, at run time: tick to send the platform up to the upper landing (unticks itself).
@export var debug_move_up: bool = false:
	set(value):
		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return
		if value == true:
			call_to_end(true)
		debug_move_up = false

## SERVER, at run time: tick to stop the platform where it is (unticks itself).
@export var debug_stop_movement: bool = false:
	set(value):
		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return
		if value == true:
			stop_movement()
		debug_stop_movement = false

## SERVER, at run time: tick to send the platform down to the lower landing (unticks itself).
@export var debug_move_down: bool = false:
	set(value):
		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return
		if value == true:
			call_to_end(false)
		debug_move_down = false

## SERVER, at run time: tick to put the platform back at its starting position (unticks itself).
@export var debug_reset_platform: bool = false:
	set(value):
		if Engine.is_editor_hint() or not GameOrchestrator.is_server():
			return

		if value == true:
			reset_platform()
		debug_reset_platform = false

## This lift's model: model, or the first lift's when it has none.
func lift_model() -> VehicleLiftModel:
	if model != null:
		return model
	if _default_model == null:
		_default_model = load(DEFAULT_MODEL_PATH)
	return _default_model


func reset_platform() -> void:
	var platform_system = get_node_or_null("Platform System")
	if not platform_system:
		return

	platform_system.position = lift_model().platform_system_offset
	var platform = platform_system.get_node_or_null("Platform")
	if platform and platform.has_method("debug_reset_position"):
		platform.debug_reset_position()



## The first lift's model, for a lift with none (model). Loaded when first asked (lift_model), never preloaded:
## that model holds the landing and platform scenes, whose scripts name VehicleLift -- a preload here closes the
## loop, and an exported game then fails to load lift_landing.gd ("Can't load dependency").
const DEFAULT_MODEL_PATH := "res://scenes/_universe/structures/industrial/vehicle_lift/vehicle_lift_model_a.tres"
## Width of the notch under a lift when its data does not say (see notch_width_m).
const NOTCH_DEFAULT_WIDTH_M := 24.0
## How far under the lower landing's floor the notch's floor is: the lift's origin stands this high
## above the ground at the top (the hand-placed first lift), so the bottom gets the same step.
const NOTCH_FLOOR_BELOW_LANDING_M := 0.74
## Name of the TerrainNotch child the lift keeps in step with its dimensions.
const NOTCH_NODE_NAME := "TerrainNotch"
## Name of the landing of stop i (stop_depths): this prefix and i. Derived, never saved with the scene.
const STOP_LANDING_PREFIX := "StopLanding"
## A stop this close (m) to the platform is where it already is.
const STOP_REACHED_M := 0.5
## Group of the lift's parts it waits for, called at a stop, before it moves off: each answers holds_departure()
## (the truck elevator's ramp, folding up).
const DEPARTURE_GATE_GROUP := &"lift_departure_gate"
## Depth (m) over which the platform takes up VehicleLiftModel.stop_raise_m leaving the upper landing, and
## foot_raise_m coming to the foot.
const STOP_RAISE_RAMP_M := 2.0

const LIFT_DIR: String = "res://scenes/_universe/structures/industrial/vehicle_lift/"
const RAILING_LIBRARY_SCENE: PackedScene = preload(LIFT_DIR + "railing/railing_segments.tscn")
## The type of a length of railing, and where its top runs (m, its own frame), from one post to the next: what a hand rests on. The
## other types are the posts that end a run and the pieces that turn its corners.
const HANDRAIL_TYPE: String = "Type01"
const HANDRAIL_FROM := Vector3(-0.04, 0.905, 0.0)
const HANDRAIL_TO := Vector3(0.645, 0.905, 0.0)


## The first lift's model once loaded (lift_model), shared by every lift with none.
static var _default_model: VehicleLiftModel = null
var _target_ratio: float = 0.0
var _current_speed: float = 0.0
var _is_moving: bool = false
var _current_direction: float = 1.0
var _ui_update_timer: float = 0.0
var _is_platform_system_spawned: bool = false
## Replicated: a gate (the truck elevator's ramp) cannot close, something stands in its way -- the server's word,
## so every client's ramp waits as the server's does instead of folding through what blocks it.
var _departure_blocked: bool = false

var _travel_time: float = 0.0
## CLIENT: whether a moving state was heard already. The first one is how the lift was when we
## arrived: a lift found running is heard running, without the clunk of a start.
var _moving_heard: bool = false
## CLIENT: the stop's clunk waits for the platform drawn here to be at rest (_process); where the
## cart was drawn last frame, to tell how fast it goes; whether there was a last frame.
var _clunk_on_rest: bool = false
var _cart_drawn_at: Vector3 = Vector3.ZERO
var _cart_seen: bool = false


# Cached PropSync child. Resolved lazily (not @onready) because the uuid facade below is used
# before _ready: spawn code assigns uuid right after instantiate(), before the node enters the tree.
var _sync: PropSync:
	get:
		if not is_instance_valid(_sync):
			_sync = PropSync.of(self)
		return _sync

# Networking facade: expose the PropSync child's uuid on the body so the depot can be resolved
# as a networked parent by uuid (same inline pattern as spawn_building).
var uuid: String:
	get:
		return _sync.uuid if _sync != null else ""
	set(value):
		if _sync != null:
			_sync.uuid = value


## The folder of the mine shafts' lift (the truck elevator): a part whose scene comes from there is a
## mine's, any other a canyon's.
const MINE_LIFT_DIR: String = "res://scenes/_universe/structures/industrial/truck_elevator/"


## The breakdown kind (MachineBreakdown) of a lift's [param part] ("platform", "landing_upper",
## "landing_lower", "landing_stop"), which says WHICH lift it is: "mine_lift_platform",
## "canyon_lift_landing_upper"... A repair mission names its machine from it; "the lift of M0001" sent
## a player to the canyon's lift for the mine's, and to the wrong one of its screens (playtest 2026-11-12).
static func breakdown_kind(node: Node, part: String) -> String:
	return "%s_lift_%s" % ["mine" if of_a_mine(node) else "canyon", part]


## Whether [param node] is a part of a mine shaft's lift: its scene, or one of the scenes it stands in,
## comes from MINE_LIFT_DIR.
static func of_a_mine(node: Node) -> bool:
	var at: Node = node
	while at != null:
		if at.scene_file_path.begins_with(MINE_LIFT_DIR):
			return true
		at = at.get_parent()
	return false


static func generate_railings(parent_node: Node3D, json_path: String) -> void:
	if parent_node.has_node("Visuals"):
		return

	var node_owner: Node = null
	if Engine.is_editor_hint():
		node_owner = parent_node.get_tree().edited_scene_root
		if node_owner == null:
			node_owner = parent_node

	var items: Array = _railing_items(json_path)
	if items.is_empty():
		return

	var railing_visuals: Node3D = Node3D.new()
	railing_visuals.name = "Visuals"
	parent_node.add_child(railing_visuals)
	if node_owner:
		railing_visuals.owner = node_owner

	var railing_library: Node3D = RAILING_LIBRARY_SCENE.instantiate()

	var item_index: int = 0
	for item in items:
		var railing_type: String = "Railing " + str(item["type"])
		var railing_source_node: Node3D = railing_library.get_node_or_null(railing_type)

		if railing_source_node:
			var railing_segment: Node3D = railing_source_node.duplicate()
			railing_segment.name = "Railing Segment %d" % item_index
			railing_segment.show()

			railing_segment.position = Vector3(item["position"][0], item["position"][1], item["position"][2])
			railing_segment.rotation = Vector3(item["rotation"][0], item["rotation"][1], item["rotation"][2])

			railing_visuals.add_child(railing_segment)

			if node_owner:
				_set_owner_recursive(railing_segment, node_owner)
		else:
			push_warning("Type de garde-corps introuvable dans la bibliothèque : " + railing_type)

		item_index += 1

	railing_library.queue_free()


## The pieces of a railing, as its layout [param json_path] lists them: each its "type", "position" and "rotation". Empty when it
## cannot be read.
static func _railing_items(json_path: String) -> Array:
	var json_file: FileAccess = FileAccess.open(json_path, FileAccess.READ)
	if json_file == null:
		push_error("Railing layout %s not found" % json_path)
		return []
	var json: JSON = JSON.new()
	if json.parse(json_file.get_as_text()) != OK:
		push_error("Erreur de lecture du JSON à la ligne ", json.get_error_line(), " : ", json.get_error_message())
		return []
	return json.data if json.data is Array else []


## Says where hands may rest on the railing drawn under [param railing] (Handrails), laid out as [param json_path] tells: each
## straight run of its lengths is one handrail.
static func add_handrails(railing: Node3D, json_path: String) -> void:
	var runs: Array = []
	for item: Dictionary in _railing_items(json_path):
		if item["type"] != HANDRAIL_TYPE:
			continue
		var at: Array = item["position"]
		var turn: Array = item["rotation"]
		var place := Transform3D(Basis.from_euler(Vector3(turn[0], turn[1], turn[2])), Vector3(at[0], at[1], at[2]))
		runs.append([place * HANDRAIL_FROM, place * HANDRAIL_TO])
	for run: Array in Handrails.joined(runs):
		Handrails.add(railing, run[0], run[1])


static func _set_owner_recursive(node: Node, new_owner: Node) -> void:
	node.owner = new_owner
	for child in node.get_children():
		_set_owner_recursive(child, new_owner)


static func compute_travel_time(travel_distance: float, max_speed: float, p_acceleration: float) -> float:
	var computed_travel_time: float = 0.0

	if travel_distance <= 0.0 or max_speed <= 0.0 or p_acceleration <= 0.0:
		return computed_travel_time

	var threshold_distance: float = (max_speed * max_speed) / p_acceleration
	if travel_distance >= threshold_distance:
		var nonlinear_speed_time : float = (2.0 * max_speed) / p_acceleration
		var linear_speed_distance : float = travel_distance - threshold_distance
		var linear_speed_time : float = linear_speed_distance / max_speed

		computed_travel_time = nonlinear_speed_time + linear_speed_time
	else:
		var nonlinear_speed_time : float = sqrt(travel_distance / p_acceleration) * 2.0

		computed_travel_time = nonlinear_speed_time

	return computed_travel_time


func _ready() -> void:
	set_physics_process(false)

	var node_owner: Node = null
	if Engine.is_editor_hint():
		node_owner = get_tree().edited_scene_root
		if node_owner == null:
			node_owner = self
	else:
		node_owner = self

	if not has_node("PropSync"):
		var prop_sync: PropSync = PropSync.new()
		prop_sync.name = "PropSync"
		prop_sync.type_name = "vehicle_lift"
		add_child(prop_sync)

		if node_owner:
			prop_sync.owner = node_owner

	var parts := lift_model()
	for part: Array in [["Base", parts.base_scene], ["Upper Landing", parts.upper_landing_scene],
			["Lower Landing", parts.lower_landing_scene], ["Rail Head", parts.rail_head_scene]]:
		if has_node(part[0]) or part[1] == null:
			continue
		var node: Node = (part[1] as PackedScene).instantiate()
		node.name = part[0]
		add_child(node)
		if node_owner:
			node.owner = node_owner

	if not has_node("Rail Segments"):
		var rail_segments: StaticBody3D = StaticBody3D.new()
		rail_segments.name = "Rail Segments"
		rail_segments.collision_mask = 0
		add_child(rail_segments)

		var rail_segments_visuals: Node3D = Node3D.new()
		rail_segments_visuals.name = "Visuals"
		rail_segments.add_child(rail_segments_visuals)

		var rail_segments_collider: CollisionShape3D = CollisionShape3D.new()
		rail_segments_collider.name = "Collider"
		rail_segments_collider.shape = BoxShape3D.new()
		rail_segments.add_child(rail_segments_collider)

		if node_owner:
			rail_segments.owner = node_owner
			rail_segments_visuals.owner = node_owner
			rail_segments_collider.owner = node_owner

	if not has_node("Dynamic Bridges") and parts.dynamic_bridges_scene != null:
		var dynamic_bridges: Node3D = parts.dynamic_bridges_scene.instantiate()
		dynamic_bridges.name = "Dynamic Bridges"
		add_child(dynamic_bridges)

		if node_owner:
			dynamic_bridges.owner = node_owner

	if not Engine.is_editor_hint() and GameOrchestrator.is_server() and not _is_platform_system_spawned:
		# Deferred: create_generic_object registers us in props_list only after add_child, and the
		# platform system's parent_id is our uuid.
		PerfTasks.deferred("vehicle_lift:spawn_platform_system", spawn_platform_system)

	_update_visuals()


## SERVER: spawn the networked platform system under this lift, once. Its uuid is drawn from ours, so
## a lost is_platformsystem_spawned flag upserts the same platform instead of piling copies.
func spawn_platform_system() -> void:
	if _is_platform_system_spawned or not is_inside_tree() or uuid == "":
		return
	_is_platform_system_spawned = true  # before spawning: apply_prop_data runs again on every update
	var system_uuid := PropSpawn.stable_uuid("%s|platform_system" % uuid)
	NetworkOrchestrator.protected_prop_uuids[system_uuid] = true  # world infrastructure
	NetworkOrchestrator.spawn_prop_authoritative({
		"type": "vehicle_lift_platformsystem",
		"uuid": system_uuid,
		"position": {
			"x": lift_model().platform_system_offset.x,
			"y": lift_model().platform_system_offset.y,
			"z": lift_model().platform_system_offset.z
		},
		"rotation": {"x": 0.0, "y": 0.0, "z": 0.0},
		"scenename": lift_model().platform_system_scene.resource_path.trim_prefix("res://"),
		"parent_id": uuid,
		"name": "Platform System"
	})


func _physics_process(_delta: float) -> void:
	if Engine.is_editor_hint() or descent_depth <= 0.001:
		set_physics_process(false)
		return

	if not GameOrchestrator.is_server():
		return
	_trace_ride(_delta)
	# Called, still standing: wait for what has to get ready first (the truck elevator's ramp folding up).
	if _is_moving and _current_speed <= 0.0 and _departure_held():
		return

	var current_depth_in_meter: float = (platform_progress_ratio / 100.0) * descent_depth
	var target_depth_in_meter: float = (_target_ratio / 100.0) * descent_depth
	var distance_to_target: float = abs(target_depth_in_meter - current_depth_in_meter)

	var stopping_distance = (_current_speed * _current_speed) / (2.0 * acceleration)

	var desired_direction: float = 1.0 if target_depth_in_meter >= current_depth_in_meter else -1.0

	if _is_moving:
		# Freiner avant le changement de direction
		if _current_speed > 0.0 and _current_direction != desired_direction:
			_current_speed -= acceleration * _delta
		else:
			# Arrêt complet -> Changement de direction
			_current_direction = desired_direction

			# Accélération / Décélération
			if distance_to_target <= stopping_distance:
				_current_speed -= acceleration * _delta
			else:
				_current_speed += acceleration * _delta
	else:
		_current_speed -= acceleration * _delta

	_current_speed = clamp(_current_speed, 0.0, max_speed)
	var frame_movement: float = _current_speed * _delta

	if _is_moving and _current_direction == desired_direction and distance_to_target <= frame_movement:
		current_depth_in_meter = target_depth_in_meter
		_current_speed = 0.0
		_is_moving = false
		set_physics_process(false)
			## INFO seulement serveur
		if _sync != null:
			_sync.server_prop_update({
				"is_moving": _is_moving
			})
	else:
		current_depth_in_meter += frame_movement * _current_direction

		if not _is_moving and _current_speed <= 0.0:
			_current_speed = 0.0
			set_physics_process(false)

		elif current_depth_in_meter <= 0.0 or current_depth_in_meter >= descent_depth:
			current_depth_in_meter = clamp(current_depth_in_meter, 0.0, descent_depth)
			_current_speed = 0.0
			_is_moving = false
			set_physics_process(false)
			## INFO seulement serveur
			if _sync != null:
				_sync.server_prop_update({
					"is_moving": _is_moving
				})

	platform_progress_ratio = (current_depth_in_meter / descent_depth) * 100.0

	## INFO seulement serveur
	if _sync != null:
		_sync.server_prop_update({
			"platform_progress_ratio": platform_progress_ratio
		})


func _update_visuals() -> void:
	_update_notch()
	var base: Node3D = get_node_or_null("Base")
	var upper_landing: Node3D = get_node_or_null("Upper Landing")
	var lower_landing: Node3D = get_node_or_null("Lower Landing")
	var rail_head: Node3D = get_node_or_null("Rail Head")
	var rail_segments: Node3D = get_node_or_null("Rail Segments")
	var dynamic_bridges: Node3D = get_node_or_null("Dynamic Bridges")

	if base and base.has_method("set_axis_length"):
		base.set_axis_length(guide_z_offset)

	if upper_landing:
		upper_landing.position = Vector3(0, 0, guide_z_offset)

	if lower_landing:
		lower_landing.position = lift_model().lower_landing_offset + Vector3(0, -descent_depth, guide_z_offset)

	_update_stop_landings()

	if rail_head:
		rail_head.position = Vector3(0, 0, guide_z_offset)

	if rail_segments:
		var node_owner: Node = null
		if Engine.is_editor_hint():
			node_owner = get_tree().edited_scene_root
			if node_owner == null:
				node_owner = self

		rail_segments.position = Vector3(0, 0, guide_z_offset)

		var parts := lift_model()
		var segment_height: float = parts.segment_height_m
		var nb_segments: int = parts.segment_count(descent_depth)

		var rail_segments_visuals: Node3D = rail_segments.get_node_or_null("Visuals")
		if rail_segments_visuals:
			var current_segment_index: int = rail_segments_visuals.get_child_count()

			for segment_index in range(current_segment_index, nb_segments):
				if parts.rail_segment_scene == null:
					break
				var segment = parts.rail_segment_scene.instantiate()
				segment.name = "Rail Segment %d" % segment_index

				var pos: Vector3 = Vector3(0.0, parts.segment_y(segment_index), 0.0)
				segment.position = pos
				rail_segments_visuals.add_child(segment)

				if node_owner:
					segment.owner = node_owner

			if current_segment_index > nb_segments:
				for segment_index in range(current_segment_index - 1, nb_segments - 1, -1):
					var segment = rail_segments_visuals.get_child(segment_index)
					rail_segments_visuals.remove_child(segment)
					segment.queue_free()

		var rail_segments_collider: CollisionShape3D = rail_segments.get_node_or_null("Collider")

		if rail_segments_collider and rail_segments_collider.shape is BoxShape3D:
			var total_height = maxf(nb_segments * segment_height, 0.01)
			rail_segments_collider.shape.size = Vector3(parts.rail_collider_size.x, total_height,
					parts.rail_collider_size.y)
			rail_segments_collider.position = Vector3(parts.rail_collider_center.x,
					-(parts.segment_top_m + total_height / 2.0), parts.rail_collider_center.y)

	if dynamic_bridges and dynamic_bridges.has_method("update_length"):
		dynamic_bridges.update_length(guide_z_offset)
		dynamic_bridges.update_collider_position(guide_z_offset)

	if not Engine.is_editor_hint() and not GameOrchestrator.is_server():
		return

	_update_platform_movement()


## One landing per stop (stop_depths), the upper landing's scene at each depth: built when a stop appears,
## moved with the guide, freed when the stop goes.
func _update_stop_landings() -> void:
	var index := 0
	while true:
		var extra := get_node_or_null(STOP_LANDING_PREFIX + str(index))
		if extra == null:
			break
		if index >= stop_depths.size():
			extra.name = "%sGone%d" % [STOP_LANDING_PREFIX, extra.get_instance_id()]
			extra.queue_free()
		index += 1
	for stop in stop_depths.size():
		var landing := get_node_or_null(STOP_LANDING_PREFIX + str(stop)) as Node3D
		if landing == null:
			var scene: PackedScene = lift_model().stop_landing_scene
			if scene == null:
				scene = lift_model().upper_landing_scene
			if scene == null:
				continue
			landing = scene.instantiate()
			landing.name = STOP_LANDING_PREFIX + str(stop)
			landing.set("is_upper", false)
			landing.set("stop_index", stop)
			add_child(landing)
		landing.position = Vector3(0.0, -stop_depths[stop], guide_z_offset)


## Every landing of the lift: the upper one, the lower one, then the stops'.
func _landings() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for landing_name in ["Upper Landing", "Lower Landing"]:
		var landing := get_node_or_null(landing_name) as Node3D
		if landing != null:
			out.append(landing)
	for stop in stop_depths.size():
		var landing := get_node_or_null(STOP_LANDING_PREFIX + str(stop)) as Node3D
		if landing != null:
			out.append(landing)
	return out


## Seconds until the next "[LiftRide]" line (see _trace_ride), and what each body did since the last one.
var _ride_trace_s := 0.0
var _ride_span: Dictionary = {}

## Settings > Debug "movement" (a dedicated server: [debug] movement in its ini): while the lift runs, every physics
## step on the server and every frame on a client, how the platform and what rides it sit in the Platform System's
## frame; once a second a "[LiftRide]" line of each body's height range (low..high, m), its largest tilt (deg) and,
## on the server, its fastest vertical speed (m/s) -- a load hopping on the deck shows as a range of centimetres and
## a speed, a deck ringing on its spring as the Platform's range, a load knocked crooked as its tilt.
func _trace_ride(delta: float) -> void:
	if not SettingsManager.debug.is_on(&"movement_debug"):
		_ride_span.clear()
		return
	var system := get_node_or_null("Platform System") as Node3D
	if system == null:
		return
	for child in system.get_children():
		if not (child is PhysicsBody3D) or child.name == &"Cart":
			continue
		var body := child as Node3D
		var tilt := maxf(absf(body.rotation_degrees.x), absf(body.rotation_degrees.z))
		var vy := absf((body as RigidBody3D).linear_velocity.dot(system.global_basis.y)) if body is RigidBody3D else 0.0
		var span: Vector4 = _ride_span.get(body.name, Vector4(INF, -INF, 0.0, 0.0))
		_ride_span[body.name] = Vector4(minf(span.x, body.position.y), maxf(span.y, body.position.y),
				maxf(span.z, tilt), maxf(span.w, vy))
	_ride_trace_s -= delta
	if _ride_trace_s > 0.0:
		return
	_ride_trace_s = 1.0
	var parts := PackedStringArray()
	for body_name: StringName in _ride_span:
		var span: Vector4 = _ride_span[body_name]
		parts.append("%s y=%.3f..%.3f (%.0f mm) tilt=%.1f vy=%.2f" % [body_name, span.x, span.y,
				(span.y - span.x) * 1000.0, span.z, span.w])
	_ride_span.clear()
	var side := "server" if GameOrchestrator.is_server() else "client"
	print("[LiftRide] %s %s ratio=%.2f speed=%.2f %s" % [side, name, platform_progress_ratio, _current_speed,
			" | ".join(parts)])


## SERVER: whether a part of this lift in DEPARTURE_GATE_GROUP holds it at its stop (holds_departure()).
func _departure_held() -> bool:
	for gate in get_tree().get_nodes_in_group(DEPARTURE_GATE_GROUP):
		if is_ancestor_of(gate) and gate.has_method("holds_departure") and gate.holds_departure():
			return true
	return false


## Whether a gate of this lift waits to close because something stands in its way (replicated, see set_departure_blocked).
func departure_blocked() -> bool:
	return _departure_blocked


## SERVER: a gate (the ramp) says whether something stands in its way; replicated only when it changes.
func set_departure_blocked(blocked: bool) -> void:
	if blocked == _departure_blocked:
		return
	_departure_blocked = blocked
	if _sync != null:
		_sync.server_prop_update({"departure_blocked": blocked})


## The next stop (as a ratio, %) going down ([param down]) or up from where the platform is: a stop landing,
## or the end of the run.
func next_stop_ratio(down: bool) -> float:
	if descent_depth <= 0.0:
		return 0.0
	var here := platform_progress_ratio / 100.0 * descent_depth
	var best := descent_depth if down else 0.0
	for depth in stop_depths:
		if down and depth > here + STOP_REACHED_M and depth < best:
			best = depth
		elif not down and depth < here - STOP_REACHED_M and depth > best:
			best = depth
	return best / descent_depth * 100.0


## SERVER: send the platform straight to the upper landing ([param upper]) or the lower one, past every stop: that
## landing's call button. (The platform's own up and down buttons go stop by stop: move_up, move_down.)
func call_to_end(upper: bool) -> void:
	_go_to_ratio(0.0 if upper else 100.0)


## Whether the platform stands at the upper landing (within STOP_REACHED_M).
func at_top() -> bool:
	return platform_progress_ratio / 100.0 * descent_depth < STOP_REACHED_M


## SERVER: send the platform to stop [param index] (a stop landing's call button).
func call_to_stop(index: int) -> void:
	if index < 0 or index >= stop_depths.size() or descent_depth <= 0.0:
		return
	_go_to_ratio(stop_depths[index] / descent_depth * 100.0)


## SERVER: start the platform towards [param ratio] (%) unless it is moving or already there.
func _go_to_ratio(ratio: float) -> void:
	if _is_moving or _current_speed > 0.0:
		return
	if absf(ratio - platform_progress_ratio) / 100.0 * descent_depth < STOP_REACHED_M * 0.2:
		return
	_target_ratio = clampf(ratio, 0.0, 100.0)
	_is_moving = true
	set_physics_process(true)
	if _sync != null:
		_sync.server_prop_update({
			"is_moving": _is_moving,
			"target_ratio": _target_ratio
		})


## How much higher (m) than its depth says the platform stands [param depth_m] down a run of [param descent_m]:
## [param stop_raise_m] (VehicleLiftModel.stop_raise_m) at the intermediate stops, [param foot_raise_m] at the foot,
## nothing at the upper landing; each taken up over STOP_RAISE_RAMP_M, so the platform never jumps. Static and pure.
static func raise_at(depth_m: float, descent_m: float, stop_raise_m: float, foot_raise_m: float) -> float:
	var levels := stop_raise_m * clampf(depth_m / STOP_RAISE_RAMP_M, 0.0, 1.0)
	return lerpf(levels, foot_raise_m, clampf((depth_m - descent_m) / STOP_RAISE_RAMP_M + 1.0, 0.0, 1.0))


## How much higher (m) than its depth the platform stands now (raise_at, this lift's model): what its deck stands
## over the landing's floor, read by the truck elevator's ramp to reach down to it.
func deck_raise() -> float:
	var model := lift_model()
	return raise_at(platform_progress_ratio / 100.0 * descent_depth, descent_depth, model.stop_raise_m, model.foot_raise_m)


func _update_platform_movement() -> void:
	if not Engine.is_editor_hint() and not GameOrchestrator.is_server():
		return

	var platform = get_node_or_null("Platform System") as AnimatableBody3D

	if platform:
		var target_y: float = -platform_progress_ratio / 100.0 * descent_depth + deck_raise()
		var target_position: Vector3 = lift_model().platform_system_offset + Vector3(0, target_y, guide_z_offset)

		### INFO Ne fonctionne pas en ligne: probablement à cause du mouvement combiné (planete, orbite)
		#if Engine.is_editor_hint():
			### INFO Déplacement par position (peut provoquer des "sauts" physiques en jeu)
			#platform.position = target_position
		#else:
			### INFO Déplacement physique (censé poser moins de problème : pas probant)
			#var platform_motion: Vector3 = target_position - platform.position
			##print_rich("\t[color=gold]platform_motion = [/color][color=green]%.1v[/color]" % platform_motion)
			#
			#platform.move_and_collide(platform_motion)

		platform.position = target_position



func _process(_delta: float) -> void:
	if Engine.is_editor_hint() or GameOrchestrator.is_server():
		return

	var base: Node3D = get_node_or_null("Base") as StaticBody3D
	var platform_system: Node3D = get_node_or_null("Platform System") as AnimatableBody3D

	var current_depth_in_meter: float = (platform_progress_ratio / 100.0) * descent_depth
	var target_depth_in_meter: float = (_target_ratio / 100.0) * descent_depth

	var display_direction: float = 1.0 if target_depth_in_meter >= current_depth_in_meter else -1.0

	_sound_cart(_delta)
	if _is_moving:
		_trace_ride(_delta)

	_ui_update_timer += _delta
	if _ui_update_timer >= 1.0:
		_ui_update_timer = 0.0
		_travel_time -= 1.0

		var eta: int = 0
		if _is_moving:
			eta = ceili(_travel_time)

			for landing in _landings():
				landing.update_interface_lift_progress(platform_progress_ratio, eta, "Going Up" if display_direction < 0.0 else "Going Down")
			if platform_system:
				platform_system.update_interface_lift_progress(platform_progress_ratio, eta, "Going Up" if display_direction < 0.0 else "Going Down")

	if base and base.has_method("update_animated_axis_rotation"):
		base.set_axis_length(guide_z_offset)
		base.update_animated_axis_rotation(platform_progress_ratio, descent_depth)


## Down to the next stop (the lower landing when there is none on the way).
func move_down() -> void:
	if platform_progress_ratio >= 100.0:
		return
	_go_to_ratio(next_stop_ratio(true))


## Up to the next stop (the upper landing when there is none on the way).
func move_up() -> void:
	if platform_progress_ratio <= 0.0:
		return
	_go_to_ratio(next_stop_ratio(false))


## Whether the platform is travelling (replicated: the server's word on every client too).
func is_moving() -> bool:
	return _is_moving


func stop_movement() -> void:
	_is_moving = false
	_ui_update_timer = 0.0

		## INFO seulement serveur
	if _sync != null:
		_sync.server_prop_update({
			"is_moving": _is_moving
		})


func _on_lift_started() -> void:
	var current_depth_in_meter: float = (platform_progress_ratio / 100.0) * descent_depth
	var target_depth_in_meter: float = (_target_ratio / 100.0) * descent_depth
	var distance_to_target: float = abs(target_depth_in_meter - current_depth_in_meter)

	_travel_time = compute_travel_time(distance_to_target, max_speed, acceleration)

	for landing in _landings():
		landing.start_beacons()
	_sound_running(true)


func _on_lift_stopped() -> void:
	_travel_time = 0.0

	var platform: Node3D = get_node_or_null("Platform System")
	for landing in _landings():
		landing.stop_beacons()
		landing.update_interface_lift_progress(platform_progress_ratio, 0, "Stopped")
	if platform:
		platform.update_interface_lift_progress(platform_progress_ratio, 0, "Stopped")
	_sound_running(false)


## CLIENT: the lift's machinery heard while it runs ([param running]): the winch at the top, and the
## clunk of the platform as it sets off — or, on a stop, once the platform drawn here is at rest
## (_sound_cart): the server says it stopped as it arrives, while the platform we draw still glides
## into place. The cart's rolling is _sound_cart's too.
func _sound_running(running: bool) -> void:
	var winch := get_node_or_null("Base/Animated Axis/WinchHum") as AmbientLoop3D
	if winch != null:
		winch.set_running(running)
	_clunk_on_rest = false
	if not _moving_heard:
		return  # how the lift was when we arrived: no start nor stop was heard
	if running:
		_play_clunk()
	else:
		_clunk_on_rest = true


## CLIENT: the clunk of the platform starting or stopping, at the cart.
func _play_clunk() -> void:
	if sfx_start_stop == null or Sfx3D.muted():
		return
	var cart: Node3D = get_node_or_null("Platform System") as Node3D
	Sfx3D.play(cart if cart != null else self, sfx_start_stop, sfx_start_stop_db, sfx_start_stop_falloff,
			sfx_start_stop_distance, sfx_start_stop_attenuation)


## CLIENT, every frame: the cart as it is DRAWN here decides its sounds — rolling while it goes, the
## stop's clunk once it rests. The server's word comes as the platform arrives, and the platform we
## draw glides on a little after it: the sounds follow what the player sees.
func _sound_cart(delta: float) -> void:
	var cart := get_node_or_null("Platform System") as Node3D
	if cart == null or delta <= 0.0:
		_cart_seen = false
		return
	var speed: float = cart.position.distance_to(_cart_drawn_at) / delta if _cart_seen else 0.0
	_cart_drawn_at = cart.position
	_cart_seen = true
	var rolling := cart.get_node_or_null("RollingNoise") as AmbientLoop3D
	if rolling != null:
		rolling.set_running(rolling_heard(speed, rolling_min_speed_m_s))
	if _clunk_on_rest and at_rest(speed):
		_clunk_on_rest = false
		_play_clunk()


## Whether the cart drawn here, going at [param speed] (m/s), is heard rolling: faster than
## [param min_speed] (rolling_min_speed_m_s).
static func rolling_heard(speed: float, min_speed: float) -> bool:
	return speed > min_speed


## Whether the cart drawn here, going at [param speed] (m/s), is at rest (REST_SPEED_M_S).
static func at_rest(speed: float) -> bool:
	return speed <= REST_SPEED_M_S


func platform_system_spawned() -> void:
	_is_platform_system_spawned = true
	# Where the run says, not where it was saved: the system comes back at its stored position, and only a move of
	# the lift placed it again -- a lift standing still kept its old height after a change of the model's offset
	# (playtest 2026-11-12). Deferred: the stored transform is applied after the system's _ready.
	if not Engine.is_editor_hint() and GameOrchestrator.is_server():
		PerfTasks.deferred("vehicle_lift:update_platform_movement", _update_platform_movement)
	if _sync != null:
		_sync.server_prop_update({
			"is_platformsystem_spawned": _is_platform_system_spawned
	})


# PropSync applies the replicated transform, then calls this with the full payload so the depot can
# apply its own machine state. Replaces the old client_channel_data_update override.
func apply_prop_data(_data: Dictionary) -> void:
	if "name" in _data and not name == _data["name"]:
		name = _data["name"]
	if "notch_width_m" in _data:
		notch_width_m = _data["notch_width_m"]
	if "notch_length_m" in _data:
		notch_length_m = _data["notch_length_m"]
	if "descent_depth" in _data:
		descent_depth = _data["descent_depth"]
	if "stop_depths" in _data and _data["stop_depths"] != null:
		stop_depths = PackedFloat32Array(_data["stop_depths"])
	if "guide_z_offset" in _data:
		guide_z_offset = _data["guide_z_offset"]
	if "max_speed" in _data:
		max_speed = _data["max_speed"]
	if "acceleration" in _data:
		acceleration = _data["acceleration"]
	if "platform_progress_ratio" in _data:
		platform_progress_ratio = _data["platform_progress_ratio"]
	if "target_ratio" in _data:
		_target_ratio = _data["target_ratio"]
	if "departure_blocked" in _data and _data["departure_blocked"] != null:
		_departure_blocked = bool(_data["departure_blocked"])
	if "is_platformsystem_spawned" in _data:
		_is_platform_system_spawned = _data["is_platformsystem_spawned"]
	if "is_moving" in _data:
		var last_moving_state: bool = _is_moving
		_is_moving = _data["is_moving"]

		if not GameOrchestrator.is_server():
			if _is_moving != last_moving_state:
				if _is_moving:
					_on_lift_started()
				else:
					_on_lift_stopped()
			_moving_heard = true


## Keep the TerrainNotch child in step with the lift: a box [member notch_width_m] wide and
## [member notch_length_m] long from the edge, down to the lower landing's ground. Created on first
## need, removed when the length goes back to 0. Never owned by the scene: it is derived, not saved.
func _update_notch() -> void:
	if not is_inside_tree():
		return
	var notch := get_node_or_null(NOTCH_NODE_NAME) as TerrainNotch
	if notch_length_m <= 0.0:
		if notch != null:
			notch.queue_free()
		return
	if notch == null:
		notch = TerrainNotch.new()
		notch.name = NOTCH_NODE_NAME
		add_child(notch)
	notch.width_m = notch_width_m
	notch.length_m = notch_length_m
	notch.floor_depth_m = descent_depth + NOTCH_FLOOR_BELOW_LANDING_M


## The notch record of a lift described by its network data [param od], standing at [param rel] in
## the terrain's frame — what the server registers for a lift that is not in the tree (asleep, not
## built yet), the very numbers its live TerrainNotch will state. {} when the lift has no notch.
static func notch_record_from_data(data, rel: Transform3D, od: Dictionary, uuid: String) -> Dictionary:
	var length := float(od.get("notch_length_m", 0.0))
	if length <= 0.0:
		return {}
	var rec := TerrainNotch.record_for(data, rel, float(od.get("notch_width_m", NOTCH_DEFAULT_WIDTH_M)),
			length, float(od.get("descent_depth", 3.0)) + NOTCH_FLOOR_BELOW_LANDING_M, uuid)
	return {} if rec.has("_refusal") else rec
