extends Node3D

## True once the networked items of spawn_scene have been spawned (server-side), so they never spawn twice.
@export var is_spawned: bool = false
## Set by Horizon when it needs this village's habs for new players (on top of the spawn when the
## village is loaded, a player nearby).
@export var spawn_requested: bool = false
## Layout scene whose networked items are spawned in this village (res:// path; the prefix may be omitted).
@export var spawn_scene: String = ""
## Radius of the village (m), from the POI data: no canyon inside it, and no mining zone (the POI
## zone, PlanetTerrain.set_poi_zone). Larger = a wider patch of whole ground around the village.
@export var radius_m: int = 0
## Population of the village, from the POI data. Informational: replicated, not read by the game code.
@export var population: int = 0
## Kind of POI, from the POI data (e.g. "mining village"). Informational: replicated, not read by the game code.
@export var type: String = ""
## The storm alarm as the server replicates it (VillageAlarm: "off", "warning", "during"), and the
## Globals.reference_time() it began at (the siren's rhythm counts from it). Written only on change.
var alarm: String = "off"
var alarm_since: float = 0.0
## The share of the daylight the storm's dust over the village leaves (0..1, VillageAlarm.dust_light; 1 =
## clear), as the server replicates it with the alarm's tick: the street lamps' photocells multiply it into
## the daylight they read (Planet.daylight_through_weather_at), the same on every client.
var dust_light: float = 1.0

## The village's background crowd as the server replicates it (CrowdSnapshot.to_wire): the seed its citizens are
## drawn from and how many there are, numbered 0..crowd_size-1. The same two values on every machine that holds
## the village, so the server's collision bodies and the clients' drawings are the same citizens. Written only
## when the size changes (the simulator moves it on a fixed grid, so rarely) and once after the node is made.
var crowd_seed: String = ""
var crowd_size: int = 0
## How many of them a client draws at most (0 = its own default): the simulator's budget for this village.
var crowd_cap: int = 0
## The citizens lent to a talking NPC right now ("3,17"): not drawn, their place is the NPC's (CrowdBorrows).
var crowd_held: String = ""
## What the simulator decides of the crowd's life (CrowdRules.to_wire).
var crowd_rules: String = ""

## The group the villages are in: the admin tools find the one a player stands in (PlayerServer).
const GROUP := &"poi_villages"
## How often the server forecasts the weather of its village for the alarm (s): a wall takes minutes to cross
## its 10 min lookahead, a beat of 10 s is heard as on time.
const ALARM_TICK_S := 10.0
## How often the server moves the crowd's collision bodies (s): a citizen walks about 1.4 m/s, so a beat of 0.2 s keeps
## it within 30 cm of where the clients draw it.
const CROWD_BODIES_TICK_S := 0.2
## How often the village looks whether its parked background trucks can be placed, or have to be again (s).
const PARKING_TICK_S := 2.0
## How far past radius_m a player still counts as in the village for the admin tools (m): its edge is drawn
## loosely, and a small village's radius is a few hundred metres.
const ADMIN_REACH_M := 300.0
## Wait before forecasting again after calling in a wall (s): ClimateWeather reads the walls called in with the
## systems, kept SYSTEMS_KEPT_MS.
const CALLED_WALL_SEEN_S := ClimateWeather.SYSTEMS_KEPT_MS / 1000.0 + 0.5

## How long the server waits for the elevation tile under the village before spawning its items at
## the stored pose anyway (ms): a village whose habs Horizon asked for must not wait forever.
const GROUND_WAIT_MAX_MS := 30000
## Retry period while that tile is on its way (s).
const GROUND_RETRY_S := 0.5

## How long a frame may spend spawning items and measuring their pads (us). Raising it spawns a village
## faster and costs the server's frames that much more; a city's 246 items take ~0.7 s of it.
const SPAWN_BUDGET_US := 4000

## How many of a layout's pads a frame registers. Lower = smaller hitches over more frames.
const SPAWN_PADS_PER_FRAME := 24

## The spawn under way (_spawn_step): what is left of its steps, its items as the data of their
## props (_item_data) and where it stands in them, their pads held for the terrain.
var _spawn_steps: Array[Callable] = []
var _spawn_path: String = ""
var _spawn_todo: Array = []
var _spawn_item_at: int = 0
var _spawn_pads: Array = []
var _spawn_holds_stream: bool = false
## SERVER: the spawn cannot happen (no spawn_scene, or one that cannot be found or loaded): nothing to wait for.
var _spawn_gave_up: bool = false

## First time spawn_items found the ground unreadable (0 = it has not), and whether a retry is set.
var _ground_wait_since_ms: int = 0
var _ground_retry_pending: bool = false

## SERVER: the alarm's state machine, and whether its state was told since this node was made (a village
## waking from the streaming does not know what Horizon holds for it: it tells its own once).
var _alarm := VillageAlarm.new()
var _alarm_told: bool = false
## SERVER: whether dust_light was told since this node was made (the same reason as _alarm_told).
var _dust_light_told: bool = false
## SERVER: whether the crowd was told since this node was made (the same reason as _alarm_told).
var _crowd_told: bool = false
## CLIENT: whether a retry of the crowd's drawing is set (the village has no network identity yet).
var _crowd_retry_pending: bool = false
## SERVER: the collision bodies of the crowd's citizens near players (CrowdBodies), and when they were last moved.
var _crowd_bodies: CrowdBodies = null
var _crowd_bodies_at: float = 0.0
## CLIENT: the loudspeaker, made the first time the alarm sounds.
var _siren: VillageSiren = null


func _ready() -> void:
	add_to_group(GROUP)
	if TrafficSwitch.parked():
		var parking := Timer.new()
		parking.name = "ParkingTimer"
		parking.wait_time = PARKING_TICK_S
		parking.autostart = true
		parking.timeout.connect(_park_trucks)
		add_child(parking)
	if not GameOrchestrator.is_server():
		# The crowd's properties may have arrived with the village, before it was in the tree: draw it now.
		_show_crowd.call_deferred()
		return
	var timer := Timer.new()
	timer.name = "AlarmTimer"
	timer.wait_time = ALARM_TICK_S
	timer.autostart = true
	timer.timeout.connect(server_alarm_tick)
	add_child(timer)
	var bodies := Timer.new()
	bodies.name = "CrowdBodiesTimer"
	bodies.wait_time = CROWD_BODIES_TICK_S
	bodies.autostart = true
	bodies.timeout.connect(server_crowd_bodies_tick)
	add_child(bodies)
	MissionHeartbeat.request_crowd_sync()
	server_alarm_tick.call_deferred()
	server_crowd_tick.call_deferred()


func apply_prop_data(data: Dictionary) -> void:
	if data.has("is_spawned"):
		is_spawned = data["is_spawned"]
	if data.has("spawn_requested"):
		spawn_requested = data["spawn_requested"]
	if data.has("spawn_scene"):
		spawn_scene = data["spawn_scene"]
	if data.has("radius_m"):
		radius_m = data["radius_m"]
	if data.has("population"):
		population = data["population"]
	if data.has("type"):
		type = data["type"]
	if data.has("name"):
		name = data["name"]
	if data.has("alarm") or data.has("alarm_since"):
		alarm = str(data.get("alarm", alarm))
		alarm_since = float(data.get("alarm_since", alarm_since))  # float(): Horizon's JSON may hand an int back
		_note_alarm()
		_show_alarm()
	if data.has("dust_light"):
		dust_light = float(data["dust_light"])  # 1 and 0 come back from Horizon's JSON as ints
	if data.has(CrowdSnapshot.PROP_SEED):
		crowd_seed = str(data[CrowdSnapshot.PROP_SEED])
	if data.has(CrowdSnapshot.PROP_SIZE):
		crowd_size = int(data[CrowdSnapshot.PROP_SIZE])  # an int, whatever Horizon's JSON hands back
	if data.has(CrowdSnapshot.PROP_CAP):
		crowd_cap = int(data[CrowdSnapshot.PROP_CAP])
	if data.has(CrowdSnapshot.PROP_RULES):
		crowd_rules = str(data[CrowdSnapshot.PROP_RULES])
	if data.has(CrowdSnapshot.PROP_HELD):
		crowd_held = str(data[CrowdSnapshot.PROP_HELD])
		var view := get_node_or_null("VillageCrowd") as VillageCrowd
		if view != null:
			view.set_held(CrowdBorrows.held_from_wire(crowd_held))
	if data.has(CrowdSnapshot.PROP_SEED) or data.has(CrowdSnapshot.PROP_SIZE) or data.has(CrowdSnapshot.PROP_CAP) \
			or data.has(CrowdSnapshot.PROP_RULES):
		_show_crowd.call_deferred()

	# A client registers the villages it receives. The server already knows them all from their data
	# (server.gd), but one awake has a body around: registered from the node too, as the client does, its
	# fences go first (want_village_fences). Registering the same ground again changes nothing. Deferred:
	# the first call runs before add_child and the uuid.
	PerfTasks.deferred("poi_villages:register_zone", _register_zone)
	if not is_spawned and GameOrchestrator.is_server():
		# Deferred: create_generic_object calls us BEFORE registering this village in props_list, so
		# a child spawned right now could not find its parent_id and would sit in the pending queue.
		PerfTasks.deferred("poi_villages:spawn_items", spawn_items)


## SERVER: must this village stay awake? Horizon asked for its habs (spawn_requested) and they are not all out
## yet: it waits for its ground (up to GROUND_WAIT_MAX_MS) or is spawning them. Put to sleep meanwhile (the
## streamer's dormant delay, 10 s, is shorter than that wait), it never spawned them and nothing woke it again:
## M0002, woken while the server was loading, held every new player out (2026-12-14).
func awaits_spawn() -> bool:
	if not spawn_requested or _spawn_gave_up:
		return false
	return not is_spawned or not _spawn_steps.is_empty()


func spawn_items() -> void:
	# The first apply_prop_data runs before add_child and before the uuid is assigned: wait for the
	# second one, when the village is a real networked frame its items can be parented to.
	if is_spawned or not is_inside_tree():
		return
	var s := PropSync.of(self)
	if s == null or s.uuid == "":
		return
	if spawn_scene == "":
		push_warning("[PoiVillages] %s: no spawn_scene, nothing to spawn" % name)
		_spawn_gave_up = true
		return
	var path: String = spawn_scene if spawn_scene.begins_with("res://") else "res://" + spawn_scene
	if not ResourceLoader.exists(path):
		push_warning("[PoiVillages] %s: spawn_scene '%s' not found" % [name, path])
		_spawn_gave_up = true
		return
	# Stand on the ground FIRST: every item's pose is composed with ours below, so a village stored
	# kilometres above or under its ground (startup_items.json) spawns all of it there. The buildings
	# with a TerrainPad would come back down; everything else (the mining depot) would not.
	if not _stand_on_ground():
		return  # the elevation under us is on its way: called back by the retry
	is_spawned = true  # before spawning: apply_prop_data runs again on every replicated update
	# Told to the others once all of it is out (_spawn_done): a restart meanwhile spawns the same uuids again.
	_spawn_path = path
	_spawn_steps = [_spawn_read_layout, _spawn_next_items, _spawn_register_pads, _spawn_done]
	_spawn_item_at = 0
	_spawn_pads = []
	ResourceLoader.load_threaded_request(path)
	get_tree().process_frame.connect(_spawn_step)


## One frame's share of the spawn: the layout read by a loader thread, then its items for up to
## SPAWN_BUDGET_US, then their pads, each big step alone in its frame. All of it in one frame froze the
## server, and every client with it, for 16 s when F0001 woke (2026-11-05).
func _spawn_step() -> void:
	var step: Callable = _spawn_steps[0]
	if step.call():
		_spawn_steps.pop_front()
	if _spawn_steps.is_empty():
		get_tree().process_frame.disconnect(_spawn_step)


## True once the layout is loaded, and what it holds read. A layout that cannot be loaded ends the spawn.
func _spawn_read_layout() -> bool:
	match ResourceLoader.load_threaded_get_status(_spawn_path):
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
		ResourceLoader.THREAD_LOAD_LOADED:
			var packed := ResourceLoader.load_threaded_get(_spawn_path) as PackedScene
			if packed != null:
				_spawn_list_items(packed)
				return true
	push_warning("[PoiVillages] %s: spawn_scene '%s' could not be loaded" % [name, _spawn_path])
	is_spawned = false
	_spawn_gave_up = true
	_spawn_steps = [_spawn_nothing]
	return false


func _spawn_nothing() -> bool:
	return true


## What to spawn from the layout [param packed], read and done with in one go. Only read, never added to
## the tree: its items' own _ready (e.g. a mining_depot placeholder self-spawning) must not run — the
## networked copies replace them. Not kept for the next frame either: its CSG nodes build their meshes in
## the deferred calls of the frame that made them (0.6 s for a city), unless they are gone by then.
func _spawn_list_items(packed: PackedScene) -> void:
	var s := PropSync.of(self)
	# The items are published under OUR parent's frame, not under the village itself: their pose is
	# therefore composed with ours, so it is expressed in the frame parent_id names ("" = world).
	var parent_uuid: String = PropSpawn.parent_frame_uuid(self)
	var frame: Transform3D = transform if parent_uuid != "" else global_transform
	var layout: Node = packed.instantiate()
	_spawn_todo = []
	var keys := {}
	# What is not spawnable is decoration baked into the layout, not a networked prop.
	for item in top_items(layout):
		# Its name alone, whatever folder it is tidied in: moving it into one keeps its uuid.
		var key := str(item.name)
		if keys.has(key):
			push_error("layout %s: two items named %s, the second replaces the first" % [packed.resource_path, key])
		keys[key] = true
		# layout root = us -> parent frame
		_spawn_todo.append(_item_data(item, frame * LayoutLine.frame_in(item, layout), parent_uuid, key, s.uuid))
		# What the layout placed UNDER it (the containers of a storage area) is spawned as its children:
		# their pose stays local to it, so they follow it when the server seats it on its ground.
		for child in layout_children(item, layout):
			_spawn_todo.append(_item_data(child, (child as Node3D).transform, _item_uuid(s.uuid, key),
					"%s/%s" % [key, child.name], s.uuid))
	layout.free()
	_hold_stream(true)


## Spawn items for up to SPAWN_BUDGET_US. True when there is none left. Their pads are measured as
## they come and kept for _spawn_register_pads: held only while this runs, so that a building already
## standing somewhere keeps registering its pad and reading its altitude at once.
func _spawn_next_items() -> bool:
	var terrain := _planet_terrain()
	if terrain != null:
		terrain.begin_terrain_pad_batch(_spawn_pads)
	var end := Time.get_ticks_usec() + SPAWN_BUDGET_US
	while _spawn_item_at < _spawn_todo.size() and Time.get_ticks_usec() < end:
		# Through the streaming, not built now: a village wakes for Horizon (spawn_requested) or a zone
		# warm-up with nobody near, and after a new QGIS export all 89 of tarsis_3 did at once — every
		# mining depot and hab of the planet built, then kept 5 min (costly types) before sleeping.
		NetworkOrchestrator.spawn_prop_authoritative(_spawn_todo[_spawn_item_at], false)
		_spawn_item_at += 1
	if terrain != null:
		terrain.end_terrain_pad_batch()
	return _spawn_item_at >= _spawn_todo.size()


## A share of the pads (they are measured already), the chunks under them all rebuilt once at the end.
func _spawn_register_pads() -> bool:
	var terrain := _planet_terrain()
	if terrain == null or _spawn_pads.is_empty():
		_hold_stream(false)
		return true
	terrain.register_terrain_pads_share(_spawn_pads.slice(0, SPAWN_PADS_PER_FRAME))
	_spawn_pads = _spawn_pads.slice(SPAWN_PADS_PER_FRAME)
	if not _spawn_pads.is_empty():
		return false
	terrain.terrain_pad_shares_done()
	_hold_stream(false)
	return true


func _spawn_done() -> bool:
	print("[PoiVillages] %s: %d items spawned from %s" % [name, _spawn_todo.size(), _spawn_path])
	_spawn_todo = []
	PropSync.of(self).server_prop_update({"is_spawned": true})
	return true


func _exit_tree() -> void:
	_release_crowd_bodies()
	if _spawn_steps.is_empty():
		return
	# Gone before its spawn ended (a released server): the items out so far stay registered, by the uuids
	# a next spawn upserts. Not told as spawned, so it is the next spawn's to finish.
	get_tree().process_frame.disconnect(_spawn_step)
	_spawn_steps = []
	_spawn_todo = []
	_hold_stream(false)
	is_spawned = false


## No prop of the server's streaming built while [param hold]: a building near a player would register its
## pad on its own before the layout's are all known, and the chunks under it be built again for each.
func _hold_stream(hold: bool) -> void:
	if hold == _spawn_holds_stream:
		return
	_spawn_holds_stream = hold
	var agent = NetworkOrchestrator.network_agent
	if agent != null and "stream_holds" in agent:
		agent.stream_holds += 1 if hold else -1


## Whether a layout node is a networked prop poi_villages spawns: a PropSync, from a scene.
static func is_spawnable(node: Node) -> bool:
	return PropSync.of(node) != null and node is Node3D and node.scene_file_path != ""


## Whether [param node] is a folder of a layout: a bare Node3D (no script, not a scene) a level designer
## tidies things under. What stands in it is read as if it stood under the layout's root.
static func is_folder(node: Node) -> bool:
	return node.get_class() == "Node3D" and node.get_script() == null and node.scene_file_path == ""


## The nodes of [param layout] that count as its own: its root's children and, through its folders
## ([method is_folder], nested or not), theirs. The folders themselves are left out.
static func top_nodes(layout: Node) -> Array[Node]:
	var out: Array[Node] = []
	for n in layout.get_children():
		if is_folder(n):
			out.append_array(top_nodes(n))
		else:
			out.append(n)
	return out


## The networked props [param layout] spawns under the village itself: those of [method top_nodes].
## Their pose in the layout is LayoutLine.frame_in(item, layout), a folder's own transform included.
static func top_items(layout: Node) -> Array[Node]:
	var out: Array[Node] = []
	for n in top_nodes(layout):
		if is_spawnable(n):
			out.append(n)
	return out


## The networked props the LAYOUT placed under [param item] (not the ones of item's own scene): what a
## storage area carries. Nodes the layout file declares are owned by the layout's root.
static func layout_children(item: Node, layout: Node) -> Array[Node]:
	var out: Array[Node] = []
	for child in item.get_children():
		if child.owner == layout and is_spawnable(child):
			out.append(child)
	return out


## The uuid of the layout item [param key] of this village: stable, so a server restart upserts the
## same items instead of piling duplicates.
static func _item_uuid(village_uuid: String, key: String) -> String:
	return PropSpawn.stable_uuid("%s|%s" % [village_uuid, key])


## The data of the prop of the layout [param item] at [param xform], expressed in the frame
## [param parent_uuid] names, its uuid drawn from [param key] (_item_uuid).
func _item_data(item: Node, xform: Transform3D, parent_uuid: String, key: String, village_uuid: String) -> Dictionary:
	var item_sync := PropSync.of(item)
	var rot: Vector3 = xform.basis.get_euler()
	var item_uuid: String = _item_uuid(village_uuid, key)
	NetworkOrchestrator.protected_prop_uuids[item_uuid] = true  # world infrastructure
	# The item's own network properties (its <type>_def.json), with the values set in the layout.
	var data: Dictionary = _def_properties(item, item_sync.type_name)
	data.merge({
		"type": item_sync.type_name,
		"uuid": item_uuid,
		"scenename": item.scene_file_path.trim_prefix("res://"),
		"parent_id": parent_uuid,
		"name": str(item.name),
		"position": {"x": xform.origin.x, "y": xform.origin.y, "z": xform.origin.z},
		"rotation": {"x": rot.x, "y": rot.y, "z": rot.z},
	}, true)
	# poi_uuid ties an item to its village (parent_id is our parent, not the village): Horizon
	# assigns apartments by it, and any other item that declares it learns which village it is in.
	if "poi_uuid" in item:
		data["poi_uuid"] = village_uuid
	if item_sync.type_name == "spawnbuilding":
		# A new building of this village, every apartment free: the layout node still carries
		# the script's defaults (test apartment, total 1 / available 0).
		var capacity: int = int(item.rows) * int(item.cols) * int(item.floors)
		data.merge({"apartments": [], "total": capacity, "available": capacity}, true)
	return data


## Move the village radially onto the ground under its centre, +Y along the radial, heading kept —
## the editor's Snap to planet surface, at runtime, on the server. The new pose replicates and is
## persisted like any move (PropNet). False while the elevation tile there is not readable yet: a
## retry is then set, and after GROUND_WAIT_MAX_MS the village gives up and stays where it is.
func _stand_on_ground() -> bool:
	var terrain := _planet_terrain()
	if terrain == null or terrain.planet_data == null:
		return true  # not on a body: nothing to stand on
	var pxf := terrain.global_transform
	var inv := pxf.affine_inverse()
	var local := inv * global_position
	if local.length_squared() < 1.0:
		return true
	var up := local.normalized()
	var ready := terrain.planet_data.height_ready_at(up)
	if ready == 0:
		var now := Time.get_ticks_msec()
		if _ground_wait_since_ms == 0:
			_ground_wait_since_ms = now
		if now - _ground_wait_since_ms < GROUND_WAIT_MAX_MS:
			if not _ground_retry_pending:
				_ground_retry_pending = true
				get_tree().create_timer(GROUND_RETRY_S).timeout.connect(func() -> void:
					_ground_retry_pending = false
					spawn_items())
			return false
		push_warning("[PoiVillages] %s: no elevation under the village after %d s, items spawned at the stored pose"
				% [name, GROUND_WAIT_MAX_MS / 1000])
		return true
	if ready < 0:
		push_warning("[PoiVillages] %s: no elevation will ever be published here, items spawned at the stored pose"
				% name)
		return true
	var ground: Vector3 = terrain.surface_point_for_direction(up)
	var b := inv.basis * global_transform.basis
	var z_axis := b.z - up * b.z.dot(up)
	if z_axis.length_squared() < 1e-9:
		z_axis = up.cross(Vector3.RIGHT)
		if z_axis.length_squared() < 1e-9:
			z_axis = up.cross(Vector3.BACK)
	z_axis = z_axis.normalized()
	var x_axis := up.cross(z_axis).normalized()
	z_axis = x_axis.cross(up).normalized()
	global_transform = Transform3D(pxf.basis * Basis(x_axis, up, z_axis).scaled(b.get_scale()), pxf * ground)
	print("[PoiVillages] %s posé sur le sol (%+.1f m)" % [name, ground.length() - local.length()])
	return true


## CLIENT: hand this village's zone to its planet's terrain, so the canyons stay out of it and the
## ground the client draws matches the server's collision. Never withdrawn when the village goes out
## of range: the ground under it does not change for that.
func _register_zone() -> void:
	if not is_inside_tree() or radius_m <= 0:
		return
	var s := PropSync.of(self)
	var terrain := _planet_terrain()
	if s == null or s.uuid == "" or terrain == null:
		return
	var planet := terrain.get_parent() as Node3D
	var local: Vector3 = planet.global_transform.affine_inverse() * global_position
	var heading: Basis = planet.global_basis.inverse() * global_basis
	terrain.set_poi_zone(s.uuid, str(name), local, float(radius_m), heading, spawn_scene)
	if GameOrchestrator.is_server():
		terrain.want_village_fences(s.uuid)


## CLIENT: hand the replicated alarm to the loudspeaker, made the first time the alarm is not off. Nothing on
## the server (no audio there) nor in the editor.
func _show_alarm() -> void:
	if Sfx3D.muted() or (_siren == null and alarm == String(VillageAlarm.OFF)):
		return
	if _siren == null:
		_siren = VillageSiren.new()
		_siren.name = "VillageSiren"
		add_child(_siren)
	_siren.show_alarm(StringName(alarm), alarm_since)


## CLIENT: draw the crowd the server replicated (VillageCrowd, child of this village), from the places of its
## layout. Nothing on the server (no drawing there: its bodies are another matter) nor before the village is a real
## networked frame. Deferred: the first update runs before the uuid.
func _show_crowd() -> void:
	if GameOrchestrator.is_server() or crowd_seed == "" or spawn_scene == "" or not is_inside_tree():
		return  # called again from _ready, and by the next update
	var s := PropSync.of(self)
	if s == null or s.uuid == "":
		# The village is not yet a networked frame (its uuid comes after it enters the tree): the properties may
		# never be sent again, so ask again shortly rather than wait for an update that may not come.
		if not _crowd_retry_pending:
			_crowd_retry_pending = true
			get_tree().create_timer(0.5).timeout.connect(func() -> void:
				_crowd_retry_pending = false
				_show_crowd())
		return
	var view := get_node_or_null("VillageCrowd") as VillageCrowd
	if view == null:
		view = VillageCrowd.new()
		view.name = "VillageCrowd"
		view.alert_now = _crowd_alert
		view.cars_now = _cars_near_crowd
		view.time_now = crowd_time
		add_child(view)
		var gust := VillageGust.new()
		gust.name = "VillageGust"
		gust.wind_now = func() -> Array: return _gust() + [_storm_side()] if alarm != String(VillageAlarm.OFF) else [0.0, 0.0, Vector3.ZERO]
		gust.ground_at = _dust_ground_at
		add_child(gust)
	view.set_held(CrowdBorrows.held_from_wire(crowd_held))
	var snapshot := CrowdSnapshot.from_wire(s.uuid, _crowd_wire())
	snapshot.day_s = crowd_day_length_s()
	snapshot.ground = _ground_of_crowd()
	view.show_crowd(snapshot, CrowdPlaces.of_scene(spawn_scene),
			CrowdPlaces.routes_of_scene(spawn_scene), "%s (%s)" % [name, spawn_scene], float(radius_m))


## SERVER: forecast the weather at the village's centre (VillageAlarm.danger_at over LOOKAHEAD_S) and step its
## alarm; the state is replicated only when it changes, and once after the node is made. The dust there now
## gives the village's dust_light on the same tick (a wall's front crosses a village in 4-12 s; the lamps
## wait up to PhotocellTuning.max_delay_s after it anyway).
func server_alarm_tick() -> void:
	if not is_inside_tree():
		return
	server_crowd_tick()
	var planet := _planet()
	var weather := planet.current_weather_source() as ClimateWeather if planet != null else null
	if weather == null or weather.profile == null or not weather.profile.has_atmosphere:
		return
	var dir := planet.local_dir_of(global_position)
	if dir.is_zero_approx():
		return
	var lonlat := HEALPix.vec2lonlat(dir)
	var t := ClimateWeather.now()
	_server_dust_light(VillageAlarm.dust_light(VillageAlarm.dust_tau_at(weather, planet, lonlat, t)))
	var eta := VillageAlarm.eta(func(offset: float) -> bool:
		return VillageAlarm.danger_at(weather, planet, lonlat, t + offset))
	if not _alarm.step(Globals.reference_time(), eta) and _alarm_told:
		return
	var s := PropSync.of(self)
	if s == null or s.uuid == "":
		return  # told at the next tick, once networked
	_alarm_told = true
	alarm = String(_alarm.state)
	alarm_since = _alarm.since
	_note_alarm()
	s.server_prop_update({"alarm": alarm, "alarm_since": alarm_since})
	print("[PoiVillages] %s: storm alarm %s (arrival %s)" % [name, alarm, "none in sight" if eta < 0.0 else "in %d s" % int(eta)])


## SERVER: replicate [param light] (VillageAlarm.dust_light) as dust_light when it changed, and once after
## the node is made.
func _server_dust_light(light: float) -> void:
	if is_equal_approx(light, dust_light) and _dust_light_told:
		return
	var s := PropSync.of(self)
	if s == null or s.uuid == "":
		return  # told at the next tick, once networked
	_dust_light_told = true
	dust_light = light
	s.server_prop_update({"dust_light": dust_light})


## SERVER: replicate the crowd the simulator states for this village (VillageCrowds, read by the heartbeat) when it
## differs from what is told, and once after the node is made. Called when a new snapshot is taken and at each alarm
## tick (so a node woken after the last snapshot tells its own once, as the alarm does). Nothing when no snapshot is
## held yet: a village that has none draws no crowd.
func server_crowd_tick() -> void:
	var s := PropSync.of(self)
	if s == null or s.uuid == "":
		return  # told at the next tick, once networked
	var snapshot: CrowdSnapshot = VillageCrowds.snapshot_for(s.uuid, str(name))
	if snapshot == null:
		return
	var wire := snapshot.to_wire()
	if _crowd_told and not snapshot.differs_from_wire(_crowd_wire()):
		return
	_crowd_told = true
	crowd_seed = str(wire[CrowdSnapshot.PROP_SEED])
	crowd_size = int(wire[CrowdSnapshot.PROP_SIZE])
	crowd_cap = int(wire[CrowdSnapshot.PROP_CAP])
	crowd_rules = str(wire[CrowdSnapshot.PROP_RULES])
	s.server_prop_update(wire)
	print("[PoiVillages] %s: crowd of %d (revision %d)" % [name, crowd_size, snapshot.revision])


## The crowd as replicated (CrowdSnapshot.to_wire).
func _crowd_wire() -> Dictionary:
	return { CrowdSnapshot.PROP_SEED: crowd_seed, CrowdSnapshot.PROP_SIZE: crowd_size, CrowdSnapshot.PROP_CAP: crowd_cap,
			CrowdSnapshot.PROP_RULES: crowd_rules }


## CLIENT: the number of who holds the place [param citizen] of the crowd now (CrowdRules.PLACES).
func crowd_holder_of(citizen: int) -> int:
	var view := get_node_or_null("VillageCrowd") as VillageCrowd
	return view.holder_of(citizen) if view != null else citizen


## CLIENT: the citizen of this village a ray (the player's look) meets, or -1.
func crowd_citizen_at(world_from: Vector3, world_dir: Vector3, max_m: float) -> int:
	var view := get_node_or_null("VillageCrowd") as VillageCrowd
	return view.pick(world_from, world_dir, max_m) if view != null else -1


## CLIENT: ask the server to let [param player] talk to [param citizen] of this village (CrowdBorrowServer answers with the
## player's `crowd_talk` property: `{ ok, npc }` or `{ ok: false, why }`).
func client_talk_to(player: Node, citizen: int) -> void:
	var s := PropSync.of(self)
	if s == null or s.uuid == "" or citizen < 0:
		return
	var view := get_node_or_null("VillageCrowd") as VillageCrowd
	player.client_send_action_to_server({ "action": "crowd_talk", "village": s.uuid, "citizen": citizen,
			"yaw": view.yaw_of(citizen) if view != null else 0.0 })


## SERVER: tell the clients which citizens are lent to a talking NPC ([param wire]: CrowdBorrows.held_wire), when it changed.
## [param again]: even if it did not, the server that had the village before may have spoken since.
func server_set_crowd_held(wire: String, again: bool = false) -> void:
	if wire == crowd_held and not again:
		return
	var s := PropSync.of(self)
	if s == null or s.uuid == "":
		return
	crowd_held = wire
	if _crowd_bodies != null:
		_crowd_bodies.drop(CrowdBorrows.held_from_wire(wire))
	s.server_prop_update({ CrowdSnapshot.PROP_HELD: wire })


## SERVER: give the crowd's citizens near a player their collision bodies (CrowdBodies), where [CrowdPlan] puts them now
## (the clients draw them there from the same plan); none, and the pool given back, when nobody is near the village.
func server_crowd_bodies_tick() -> void:
	var s := PropSync.of(self)
	var snapshot: CrowdSnapshot = VillageCrowds.snapshot_for(s.uuid, str(name)) if s != null and s.uuid != "" else null
	var near := _players_near_crowd()
	if snapshot == null or spawn_scene == "" or near.is_empty() or not is_inside_tree():
		_release_crowd_bodies()
		return
	if _crowd_bodies != null and _crowd_bodies.is_busy():
		return  # a big crowd on a busy machine: at the next beat
	var plan := _crowd_inputs(snapshot)
	if not snapshot.is_prepared(plan["places"], plan["routes"]):
		return  # a second at most, when the village wakes up
	if _crowd_bodies == null:
		_crowd_bodies = CrowdBodies.new()
	var now := Time.get_ticks_msec() / 1000.0
	var dt := now - _crowd_bodies_at if _crowd_bodies_at > 0.0 else CROWD_BODIES_TICK_S
	_crowd_bodies_at = now
	_crowd_bodies.step_ahead(get_world_3d().space, snapshot, plan["places"], plan["routes"], global_transform, plan["hour"], near, dt,
			plan["held"], _cars_near_crowd())


## SERVER: where the crowd of this village is now (CrowdScene.positions, as the clients draw it), {} without a layout. For
## what asks once (a player who wants to talk to a citizen: CrowdBorrowServer), not each beat as the bodies do.
func crowd_scene_now(snapshot: CrowdSnapshot) -> Dictionary:
	if spawn_scene == "":
		return {}
	var plan := _crowd_inputs(snapshot)
	var inverse := global_transform.affine_inverse()
	var locals: Array = _players_near_crowd().map(func(p: Vector3) -> Vector3: return inverse * p)
	return CrowdScene.positions(snapshot, plan["places"], plan["routes"], plan["hour"], locals, PackedVector3Array(),
			plan["held"], [], CrowdScene.APART_M, _cars_near_crowd())


## SERVER: what the crowd's plan reads now (its places, streets, hour on its planet's day, the citizens held): one place
## for the server's readers of the crowd.
func _crowd_inputs(snapshot: CrowdSnapshot) -> Dictionary:
	snapshot.day_s = crowd_day_length_s()
	snapshot.ground = _ground_of_crowd()
	snapshot.alert = _crowd_alert()
	snapshot.set_time(crowd_time(), Globals.reference_time())
	return { "places": CrowdPlaces.of_scene(spawn_scene), "routes": CrowdPlaces.routes_of_scene(spawn_scene),
			"hour": CrowdPlan.hour_at(snapshot.reference, snapshot.day_s), "held": CrowdBorrows.held_from_wire(crowd_held) }


var _crowd_ground: CrowdGround = null


## The planet's ground under this village's crowd (null when it is not on a planet).
func _ground_of_crowd() -> CrowdGround:
	var terrain := _planet_terrain()
	if terrain == null or terrain.planet_data == null:
		return null
	var to_planet := terrain.global_transform.affine_inverse() * global_transform
	if _crowd_ground == null or not _crowd_ground.is_at(to_planet):
		_crowd_ground = CrowdGround.of(terrain.planet_data, to_planet, LayoutRoads.of(spawn_scene))
	return _crowd_ground


## The village's parked background trucks (TrafficSwitch): their bodies on the server, their drawing on a client, from the same
## plan. Once the village is a networked frame on its planet, its layout read for its ground (_register_zone); asked again,
## it does nothing unless the village moved.
func _park_trucks() -> void:
	var s := PropSync.of(self)
	if s == null or s.uuid == "" or not TrafficLayout.is_read(spawn_scene):
		return
	var ground := _ground_of_crowd()
	if ground == null:
		return
	var kind: GDScript = ParkedBodies if GameOrchestrator.is_server() else VillageParking
	var parking := get_node_or_null("Parking")
	if parking == null:
		parking = kind.new()
		parking.name = "Parking"
		add_child(parking)
	var village_seed := CrowdPlan.seed_of(s.uuid)
	if parking is ParkedBodies:
		(parking as ParkedBodies).hold(village_seed, spawn_scene, ground, CrowdPlaces.of_scene(spawn_scene),
				CrowdPlaces.routes_of_scene(spawn_scene))
	else:
		(parking as VillageParking).show_trucks(village_seed, spawn_scene, ground, CrowdPlaces.of_scene(spawn_scene),
				CrowdPlaces.routes_of_scene(spawn_scene))


## Length (s) of this village's day, for the crowd: its planet's rotation, which the sky turns by and the NPC clock counts,
## so the crowd and the NPCs are at the same hour. A planet that does not
## spin (or no planet) gives the crowd's own short day. To watch a whole day while testing, shorten the planet's
## `rotation_period_hours`.
func crowd_day_length_s() -> float:
	var planet := _planet()
	var hours: float = float(planet.get("rotation_period_hours")) if planet != null else 0.0
	return hours * 3600.0 if hours > 0.0 else CrowdPlan.DAY_LENGTH_S


## The time (s) the crowd's day is read at: the shared time, moved on to the sun of the village, so that people are up when
## it is; or at the hour the simulator's setting `crowd_hour_shift` asks for. The same on every machine.
func crowd_time() -> float:
	var now := Globals.reference_time()
	var planet := _planet()
	var ahead: float = planet.call("solar_shift_s", planet.to_local(global_position), now) if planet != null else 0.0
	return now + ahead + CrowdRules.hour_shift_of(crowd_rules) * CrowdPlan.hour_s(crowd_day_length_s())


## The world positions of the human players within reach of this village's crowd.
func _players_near_crowd() -> Array:
	var out: Array = []
	var reach := float(radius_m) + CrowdBodies.REACH_M
	for node: Node in get_tree().get_nodes_in_group("player"):
		var body := node as Node3D
		if body != null and not bool(node.get("is_npc")) and body.global_position.distance_to(global_position) <= reach:
			out.append(body.global_position)
	return out


## The vehicles in this village, as the crowd steps out of their way (CrowdAvoid.car).
func _cars_near_crowd() -> Array:
	var out: Array = []
	var inverse := global_transform.affine_inverse()
	for node: Node in get_tree().get_nodes_in_group("vehicle"):
		var vehicle := node as Vehicle
		if vehicle == null or vehicle.global_position.distance_to(global_position) > float(radius_m):
			continue
		var box := vehicle._nav_footprint_get()
		if box.has_volume():
			out.append(CrowdAvoid.car(inverse * vehicle.global_transform, box, inverse.basis * vehicle.linear_velocity))
	return out


## When the alarm now on was first raised (reference time, -1: none, or not seen): its siren starts anew when the storm is there.
var _alarm_raised := -1.0


func _note_alarm() -> void:
	if alarm == String(VillageAlarm.OFF):
		_alarm_raised = -1.0
	elif _alarm_raised < 0.0:
		_alarm_raised = alarm_since


## What the alarm makes of the crowd's day now (CrowdSnapshot.alert).
func _crowd_alert() -> CrowdSnapshot.Alert:
	var now := Globals.reference_time()
	var ahead := crowd_time() - now  # the crowd's day is told in the sun's time, the alarm in the shared one
	var raised := _alarm_raised + ahead if _alarm_raised >= 0.0 else _alarm_raised
	var alert := CrowdSnapshot.Alert.of(alarm, alarm_since + ahead, raised, now + ahead)
	if alert != null and not alert.out:
		alert.storm = _storm_side()
		alert.gust = _gust()[0]
	return alert


const VillageGust := preload("res://scenes/_universe/structures/urban/village_gust.gd")
## The wind rises this long before a dust wall is there (s), and is at its strongest GUST_FULL_S before.
const GUST_FROM_S := 28.0
const GUST_FULL_S := 4.0


## CLIENT: [how hard the wind blows ahead of the storm (0..1), how much of its dust and noise is not yet the wall's own (0..1)].
func _gust() -> Array:
	_storm_side()
	if _storm_in == INF:
		return [0.0, 0.0]
	var left := _storm_in - (Time.get_ticks_msec() / 1000.0 - _storm_from_at)
	return [1.0 - smoothstep(GUST_FULL_S, GUST_FROM_S, left), smoothstep(-8.0, 0.0, left)]


## The height of the ground at [param at] (this village's frame), INF where no dust rises: a wall, a building.
func _dust_ground_at(at: Vector3) -> float:
	var routes := CrowdPlaces.routes_of_scene(spawn_scene)
	if routes != null and routes.shelters != null and routes.shelters.is_built() and not routes.shelters.is_free(at):
		return INF
	var ground := _crowd_ground
	return ground.stand(PackedVector3Array([at]), PackedByteArray([0]))[0].y if ground != null else 0.0


## In how long the front of that wall is at the village (s) when last read; INF: it does not come.
var _storm_in := INF
var _storm_from := Vector3.ZERO
var _storm_from_at := -INF


## Where the nearest dust wall comes from, in this village's frame (flat, unit); zero when none is known. Read again every 2 s at
## most: only how the crowd looks depends on it.
func _storm_side() -> Vector3:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _storm_from_at < 2.0:
		return _storm_from
	_storm_from_at = now
	var planet := _planet()
	var weather := planet.current_weather_source() as ClimateWeather if planet != null else null
	if weather == null or weather.profile == null or planet.planet_data == null:
		return _storm_from
	var here := HEALPix.vec2lonlat(planet.local_dir_of(global_position))
	var radius := weather.profile.radius_m
	var nearest := INF
	_storm_in = INF
	for wall: Dictionary in weather.walls_at(planet, here, ClimateWeather.now(), false):
		var far := WeatherRelief.offset_m(here, Vector2(wall["lon"], wall["lat"]), radius).length()
		if far < nearest:
			nearest = far
			var gap := WeatherRelief.offset_m(Vector2(wall["lon"], wall["lat"]), here, radius)
			var run := Vector2(wall["east"], wall["north"])
			var aside := gap.dot(Vector2(-run.y, run.x))
			var half := float(wall["length_m"]) * 0.5
			_storm_in = (gap.dot(run) - WeatherRelief.front_lead_m(aside, half, wall["depth_m"])) / maxf(wall["speed_m_s"], 1.0) \
					if absf(aside) < half else INF
			var there := WeatherRelief.moved(here, -Vector2(wall["east"], wall["north"]) * 1000.0, radius)
			var way := (HEALPix.lonlat2vec(there.x, there.y) - HEALPix.lonlat2vec(here.x, here.y))
			var local := global_basis.inverse() * (planet.global_basis * way)
			_storm_from = Vector3(local.x, 0.0, local.z).normalized()
	return _storm_from


func _release_crowd_bodies() -> void:
	if _crowd_bodies != null:
		_crowd_bodies.release()
		_crowd_bodies = null
		_crowd_bodies_at = 0.0


## SERVER, admin: a drill of the alarm through the normal replication: VillageAlarm.DRILL_WARNING_S of warning,
## DRILL_DURING_S of siren, then the weather's say. Stepped at once and at each phase's end, not at the tick.
func server_alarm_drill() -> void:
	_alarm.drill(Globals.reference_time())
	server_alarm_tick()
	for at: float in [VillageAlarm.DRILL_WARNING_S, VillageAlarm.DRILL_WARNING_S + VillageAlarm.DRILL_DURING_S]:
		get_tree().create_timer(at + 0.1).timeout.connect(server_alarm_tick)


## SERVER, admin: call in a dust wall that reaches the village's centre ForcedDustWall.LEAD_S from now, running
## with the wind there (from upwind), or toward [param facing_world] (where the admin looks, world frame) in a
## calm. The alarm then forecasts it like any wall: warning at once, siren when it arrives. False when the
## village stands on no planet with weather.
func server_call_dust_wall(facing_world: Vector3) -> bool:
	var planet := _planet()
	var weather := planet.current_weather_source() as ClimateWeather if planet != null else null
	if weather == null or weather.profile == null or planet.uuid == "":
		return false
	var dir := planet.local_dir_of(global_position)
	if dir.is_zero_approx():
		return false
	var sample := weather.sample(planet, dir)
	var way := Vector2(float(sample.get("wind_east_m_s", 0.0)), float(sample.get("wind_north_m_s", 0.0)))
	if way.length() < ForcedDustWall.CALM_M_S:
		# It comes at the admin from where they look, so they see it coming.
		var axes: Array = Planet.local_axes(dir)
		var facing: Vector3 = planet.global_basis.orthonormalized().inverse() * facing_world
		way = -Vector2(facing.dot(axes[0]), facing.dot(axes[1]))
	var at_local: Vector3 = planet.global_transform.affine_inverse() * global_position
	NetworkOrchestrator.spawn_prop_authoritative(ForcedDustWall.spawn_data(planet.uuid, NetworkOrchestrator.UUID_UTIL.v4(),
			at_local, HEALPix.vec2lonlat(dir), way, ClimateWeather.now(), weather.profile.radius_m))
	get_tree().create_timer(CALLED_WALL_SEEN_S).timeout.connect(server_alarm_tick)
	return true


## Whether [param world_pos] stands in this village for the admin tools: within radius_m + ADMIN_REACH_M of
## its centre, in the same world.
func holds(world_pos: Vector3) -> bool:
	return global_position.distance_to(world_pos) <= float(radius_m) + ADMIN_REACH_M


## The body this village stands on: its nearest Planet ancestor.
func _planet() -> Planet:
	var n: Node = get_parent()
	while n != null:
		if n is Planet:
			return n as Planet
		n = n.get_parent()
	return null


## The terrain of the body this village stands on: its nearest Planet ancestor's.
func _planet_terrain() -> PlanetTerrain:
	var planet := _planet()
	return planet.planet_terrain if planet != null else null


## {type_name: [property names]} read from items_def/<type>_def.json, shared by every village.
static var _def_cache: Dictionary = {}

## The properties the item's type declares in its def, with the item's current values. Properties
## the node does not have are skipped; vectors/colours become the {x, y, z} dicts the network uses.
func _def_properties(item: Node, type_name: String) -> Dictionary:
	if not _def_cache.has(type_name):
		var path := "%s/%s%s" % [ServerPropsIO.DEFS_DIR, type_name, ServerPropsIO.DEFS_SUFFIX]
		var dj = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		if typeof(dj) != TYPE_DICTIONARY:
			push_warning("[PoiVillages] no network definition %s" % path)
		_def_cache[type_name] = ServerPropsIO.parse_def(dj) if typeof(dj) == TYPE_DICTIONARY else []
	var out: Dictionary = {}
	for prop in _def_cache[type_name]:
		var value = item.get(prop)
		if value == null and not prop in item:
			continue
		match typeof(value):
			TYPE_VECTOR3, TYPE_VECTOR3I:
				value = {"x": value.x, "y": value.y, "z": value.z}
			TYPE_VECTOR2, TYPE_VECTOR2I:
				value = {"x": value.x, "y": value.y}
			TYPE_COLOR:
				value = {"r": value.r, "g": value.g, "b": value.b, "a": value.a}
			TYPE_STRING_NAME, TYPE_NODE_PATH:
				value = str(value)
			TYPE_OBJECT:
				continue  # a node / resource reference cannot travel over the network
		out[prop] = value
	return out
