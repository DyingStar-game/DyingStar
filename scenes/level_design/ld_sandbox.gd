class_name LdSandbox
extends NetStaticBody
## The level designers' sandbox: a flat block of 5 km x 5 km, alone in open space, where people with the
## `leveldesigner` realm role build and test whitebox volumes together. Anyone may visit it (the
## `ld_teleport` key); only a level designer builds, and only in here (LdRules).
##
## WHY OPEN SPACE: nothing is streamed around it — no terrain, no village, no station — so a whole team
## can meet and build with the server and the clients doing little else. It stands 1 AU below the
## ecliptic, on the star's axis (SYSTEM_POSITION): no planet, moon or station ever comes near.
##
## ITS OWN SERVER PHYSICS WORLD (like a planet, ADR 0010): at 1.5e11 m a float32 step is 16 km, wider than
## the block, and Jolt's broadphase keeps its boxes in float32. So on the SERVER the block stands at the
## origin of a SubViewport world of its own (Server._add_to_world) and its true position is data
## (true_origin), which Server._anchor_offset adds back wherever a position is compared across worlds.
## Clients keep it at its true place: they render camera-relative and never simulate the bodies on it.
##
## It must never publish its own pose: on the server it sits at (0, 0, 0), and Horizon would move the block
## and all it holds into the star. Its PropSync has server_publishes_pose off.
##
## Created by the game server itself when it holds that point of space and nobody created it yet (ensure),
## under a stable uuid: no seed entry, no purge of the persistence.

const TYPE_NAME := "ld_sandbox"
const SCENE_PATH := "scenes/level_design/ld_sandbox.tscn"
## Where the block stands in the SYSTEM frame (metres, star at the origin, ecliptic in XZ, Y its normal):
## 1 AU below the ecliptic, on the star's axis. Tarsis's bodies orbit within 0.66 AU, inclined 12 deg at
## most, so nothing passes within ~1.1 AU. With an identity rotation the star is straight overhead.
const SYSTEM_POSITION := Vector3(0.0, -1.5e11, 0.0)
## Half the side of the floor (m). The floor's top is the block's local y = 0. The floor casts no shadow
## (ld_sandbox.tscn): a 5 km slab under a sun straight overhead shadowed itself, and its shadow acne
## flickered on the whole floor as the camera moved (LightWatch showed no light changing meanwhile).
const HALF_SIZE_M := 2500.0
## The sandbox's hour until a level designer sets one: an early afternoon.
const DEFAULT_HOUR := 14.0
## How high the sun climbs at noon (deg), and how far south its path leans (deg): shadows never vertical.
const SUN_NOON_ELEVATION_DEG := 65.0
const SUN_PATH_TILT_DEG := 25.0
## The studio lights keep this share of themselves at night: the volumes still read, the lamps rule.
const STUDIO_NIGHT_SHARE := 0.1
## Where a visitor lands, local to the block: the centre, just above the floor.
const ARRIVAL := Vector3(0.0, 0.2, 0.0)
## Visitors land spread over a disc this wide (m) around ARRIVAL, not inside one another.
const ARRIVAL_SPREAD_M := 3.0
## A body this far under the floor (m) has fallen off: it is put back at the arrival.
const RESCUE_BELOW_M := 30.0
## ...and so is one this far past the edge (m), even above the floor's height.
const RESCUE_MARGIN_M := 60.0
## How often (s) the server looks for fallen bodies.
const RESCUE_PERIOD_S := 1.0

## SERVER: where the block really is, in universe coordinates (its node sits at its world's origin).
var true_origin: Vector3 = SYSTEM_POSITION
var _rescue_timer: float = 0.0
## Who is in the sandbox and where, for the map (LdMap): [{name, x, z}], published when it changes
## (players replicate only within 200 m; the map shows the whole block).
var visitors: Array = []
## The sandbox's time of day (h, 0..24), set by a level designer, the same for everyone in it: it drives
## the sun the players see in here (PlayerSunLight asks staged_sun) and dims the studio lights at night.
var hour: float = DEFAULT_HOUR


## The uuid of the sandbox: the same on every server and every boot, so creating it twice creates it once.
static func sandbox_uuid() -> String:
	return PropSpawn.stable_uuid("level_design:sandbox:tarsis")


## The sandbox [param node] stands in (itself included), or null.
static func of(node: Node) -> LdSandbox:
	var walk: Node = node
	while walk != null:
		if walk is LdSandbox:
			return walk as LdSandbox
		if walk is SubViewport:
			return null  # the top of a world: nothing above belongs to it
		walk = walk.get_parent()
	return null


## True while [param node] stands in a sandbox (is one of its descendants).
static func holding(node: Node) -> bool:
	return of(node) != null


## The create payload of the sandbox: constants only, so a second create (two servers believing they own
## the point during a split) writes the very same row in the persistence.
static func spawn_data() -> Dictionary:
	return {
		"type": TYPE_NAME,
		"uuid": sandbox_uuid(),
		"position": {"x": SYSTEM_POSITION.x, "y": SYSTEM_POSITION.y, "z": SYSTEM_POSITION.z},
		"rotation": {"x": 0.0, "y": 0.0, "z": 0.0},
		"parent_id": "",
		"scenename": SCENE_PATH,
	}


## Whether [param server] should create the sandbox now: the level-design tool is on in this build, this
## server holds its point of space, and nothing — live node or registry entry — knows its uuid yet. Pure
## on what it is given, for the tests: [param tool_on], [param owns_point], [param known].
static func should_create(tool_on: bool, owns_point: bool, known: bool) -> bool:
	return tool_on and owns_point and not known


## SERVER: create the sandbox if it is ours to create and does not exist (see should_create). Called once
## Horizon has sent every object of this server's zones (Server.initial_objects_loaded).
##
## That moment can come BEFORE Horizon has reloaded its own persistence: measured 2026-11-28, a booting
## Horizon sent initial_object_end 6 s before its first items_chunk, and the sandbox was created again.
## Harmless by construction: the payload is made of constants (spawn_data), and Horizon ignores the
## create of a uuid it already holds — whichever of the two, our create or its reload, comes first.
static func ensure(server: Node) -> void:
	if server == null or not server.has_method("owns_space_point"):
		return
	var uuid: String = sandbox_uuid()
	var known: bool = server.prop_registry.has(uuid) or server._search_parent_node(uuid) != null
	if not should_create(Globals.is_dev_tool_enabled(LdRules.TOOL), server.owns_space_point(SYSTEM_POSITION), known):
		return
	print("[LevelDesign] creating the sandbox %s at %s" % [uuid, SYSTEM_POSITION])
	NetworkOrchestrator.protected_prop_uuids[uuid] = true
	NetworkOrchestrator.spawn_prop_authoritative(spawn_data(), false)


## The server keeps the block's node at its world's origin: asked by Server._add_to_world.
func wants_own_server_world() -> bool:
	return true


## Where a visitor lands, local to the block: ARRIVAL, moved by up to ARRIVAL_SPREAD_M / 2 on the floor
## so that arrivals do not stand inside one another. [param seed_value] makes it reproducible (tests).
static func arrival_spot(seed_value: int) -> Vector3:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var angle: float = rng.randf() * TAU
	var radius: float = sqrt(rng.randf()) * ARRIVAL_SPREAD_M * 0.5
	return ARRIVAL + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)


## Where god mode's landing (the middle mouse button) sets down a body flying at block-local
## [param local]: straight under it, on the floor — kept on the block when flying past its edge.
static func landing_spot(local: Vector3) -> Vector3:
	return Vector3(clampf(local.x, -HALF_SIZE_M, HALF_SIZE_M), ARRIVAL.y, clampf(local.z, -HALF_SIZE_M, HALF_SIZE_M))


## Block-local [param local] kept within what the free flight may reach: over the block, under the
## builders' ceiling (LdRules.MAX_Y_M), never down to where a body counts as fallen.
static func flight_bounds(local: Vector3) -> Vector3:
	var edge: float = HALF_SIZE_M + RESCUE_MARGIN_M * 0.5
	return Vector3(clampf(local.x, -edge, edge), clampf(local.y, -RESCUE_BELOW_M * 0.5, LdRules.MAX_Y_M),
			clampf(local.z, -edge, edge))


## True when block-local [param local] has fallen off the block: under the floor, or past its edge.
static func has_fallen(local: Vector3) -> bool:
	var limit: float = HALF_SIZE_M + RESCUE_MARGIN_M
	return local.y < -RESCUE_BELOW_M or absf(local.x) > limit or absf(local.z) > limit


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group(&"ld_sandbox")
	if GameOrchestrator.is_server():
		set_physics_process(true)
	else:
		set_physics_process(false)
		_add_fill_light()


## Replicated data: on the SERVER, the pose Horizon holds is the true position — kept as data, and the node
## goes back to its world's origin. A client keeps the pose as PropNet applied it.
func apply_prop_data(data: Dictionary) -> void:
	if GameOrchestrator.is_server():
		server_keep_pose_as_data(data)
	else:
		_take_visitors(data)


func _take_visitors(data: Dictionary) -> void:
	if data.get("visitors") is Array:
		visitors = data["visitors"]
	if data.get("hour") is float or data.get("hour") is int:
		hour = clampf(float(data["hour"]), 0.0, 24.0)
		_light_studio()


## SERVER: set the hour (snapped to the quarter) and tell everyone.
func set_hour(value: float) -> void:
	hour = snappedf(clampf(value, 0.0, 24.0), 0.25)
	var sync := PropSync.of(self)
	if sync != null:
		sync.server_prop_update({"hour": hour})


## The direction of the sandbox's sun at [param at_hour], in the block's frame: rising in the east (+X)
## at 6 h, highest at noon, setting in the west at 18 h, its path leaning south (+Z). Pure, for the tests.
static func sun_direction(at_hour: float) -> Vector3:
	var a: float = (at_hour - 6.0) / 12.0 * PI
	var flat := Vector3(cos(a), sin(a) * sin(deg_to_rad(SUN_NOON_ELEVATION_DEG)), 0.0)
	return Basis(Vector3.RIGHT, deg_to_rad(SUN_PATH_TILT_DEG)) * flat.normalized()


## How much daylight there is at [param at_hour]: 0 at night, 1 in full day, a short dusk between.
static func day_strength(at_hour: float) -> float:
	return smoothstep(-0.04, 0.18, sun_direction(at_hour).y)


## CLIENT: the sun of the sandbox for a player standing in it: {to_sun (world), strength, up (world)}.
func staged_sun() -> Dictionary:
	return {"to_sun": (global_basis * sun_direction(hour)).normalized(), "strength": day_strength(hour),
			"up": global_basis.y.normalized()}


## CLIENT: the studio lights follow the day — down to STUDIO_NIGHT_SHARE at night.
func _light_studio() -> void:
	if GameOrchestrator.is_server():
		return
	var share: float = lerpf(STUDIO_NIGHT_SHARE, 1.0, day_strength(hour))
	for light_name: String in STUDIO_LIGHTS:
		var light := get_node_or_null(light_name) as DirectionalLight3D
		if light != null:
			light.light_energy = float(STUDIO_LIGHTS[light_name][2]) * share


## SERVER: [param data]'s pose becomes true_origin, and the node goes back to its world's origin.
func server_keep_pose_as_data(data: Dictionary) -> void:
	_take_visitors(data)
	if data.has("position"):
		var p: Variant = data["position"]
		if p is Dictionary:
			true_origin = Vector3(float(p.get("x", 0.0)), float(p.get("y", 0.0)), float(p.get("z", 0.0)))
		elif p is Vector3:
			true_origin = p
	position = Vector3.ZERO
	rotation = Vector3.ZERO


## SERVER: a body that fell off is put back at the arrival, a few times a second at most.
func _physics_process(delta: float) -> void:
	_rescue_timer += delta
	if _rescue_timer < RESCUE_PERIOD_S:
		return
	_rescue_timer = 0.0
	var seen: Array = []
	for child in get_children():
		if not (child is Player):
			continue
		var p := child as Player
		if has_fallen(p.position):
			print("[LevelDesign] %s fell off the sandbox: back to the arrival" % p.client_uuid)
			p.call_deferred("server_teleport_to", self, arrival_spot(Time.get_ticks_usec()))
		elif not p.is_npc:
			seen.append({"name": str(p.name), "x": snappedf(p.position.x, 0.5), "z": snappedf(p.position.z, 0.5)})
	if seen != visitors:
		visitors = seen
		var sync := PropSync.of(self)
		if sync != null:
			sync.server_prop_update({"visitors": visitors})


## The studio lighting of the whitebox: three shadowless lights of different strengths, from above and
## from two sides, so that every face of a volume gets its own shade — tops brightest, then the two
## families of walls — and a corner always reads as a corner. Out here the star is far and nothing
## scatters its light: without them every face out of the sun would be black.
## {name: [pitch deg, yaw deg, energy]}
const STUDIO_LIGHTS: Dictionary = {
	"KeyLight": [-70.0, 20.0, 0.7],
	"SideLight": [-15.0, 115.0, 0.65],
	"BackLight": [-15.0, -125.0, 0.42],
}


## CLIENT: the studio lights (STUDIO_LIGHTS), until the sandbox's own sun comes.
func _add_fill_light() -> void:
	for light_name: String in STUDIO_LIGHTS:
		var spec: Array = STUDIO_LIGHTS[light_name]
		var light := DirectionalLight3D.new()
		light.name = light_name
		light.light_energy = float(spec[2])
		light.shadow_enabled = false
		light.rotation = Vector3(deg_to_rad(float(spec[0])), deg_to_rad(float(spec[1])), 0.0)
		add_child(light)
	_light_studio()
