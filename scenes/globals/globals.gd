extends Node

## Debug visuals drawn IN the 3D world (celestial markers, the cargo envelope…). The F7 photo hides
## every member for the frame it captures — the 2D debug panels it finds on its own, these it cannot
## tell from scenery. A new debug visual in the world only has to join this group.
const GROUP_DEBUG_OVERLAY := "debug_overlay"

## 3D physics collision layers (named in Project Settings → Layer Names → 3D Physics).
## `layer` = what I am; `mask` = what I scan. A pair is tested only if A.layer ∩ B.mask OR
## B.layer ∩ A.mask. Statics scan nothing (mask = 0); the movers scan `world`. Variants of one
## layer are told apart by GROUP (is_in_group), never by a dedicated layer.
## Indices are 1-based to match set_collision_layer_value / set_collision_mask_value.
const LAYER_WORLD := 1
const LAYER_PLAYER := 2
const LAYER_VEHICLE := 3
const LAYER_PROP := 4
const LAYER_ZONE := 5         # passive proximity zones: cargo, gravity, spawn (probe scans this)
const LAYER_INTERACTABLE := 6  # look-at targets: door handles, seats, consoles, carriables (InteractRay scans this)

## Precomputed bitmasks (bit = 1 << (index - 1)).
const MASK_SOLID := (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3)  # world | player | vehicle | prop
## What a planet's gravity area pulls: everything that moves, never `world` (statics would cost a Jolt
## contact each per step without moving). A dynamic body on `world` alone would float.
const MASK_MOVERS := (1 << 1) | (1 << 2) | (1 << 3)  # player | vehicle | prop
## What a DYNAMIC body (RigidBody3D, VehicleBody3D: props, rocks, vehicles) scans: MASK_SOLID minus
## `player`. A player is a CharacterBody3D, i.e. a Jolt KINEMATIC body of infinite mass, and its step-up
## and climb glides write its position through the edge of what it climbs: a dynamic body scanning it
## was thrown out of the way whatever it weighed (an 800 kg rock slid like foam, a truck flipped or spun
## under a climb onto its bed; test_kinematic_shove), and a truck's wheel rays stood on it. Not scanning
## it, Jolt gives the dynamic body an infinite mass in that contact (one-way collision, see Godot's
## JoltContactListener3D::_try_override_collision_response): the player still bumps into it (its own
## mask has `vehicle` and `prop`), and what it pushes is PlayerServer._push_touched_bodies, bounded.
const MASK_DYNAMIC := (1 << 0) | (1 << 2) | (1 << 3)  # world | vehicle | prop
const MASK_PROBE := (1 << 4)  # zone
const MASK_OBSTACLE := (1 << 0) | (1 << 2) | (1 << 3)  # world | vehicle | prop — line-of-sight / tool rays

## Back-compat alias: vehicle interaction zones (the cargo bed) sit on the `zone` layer (value 16).
## These zones are MONITORABLE-only; the player's AreaDetector is the single monitor scanning `zone`.
const VEHICLE_ZONE_LAYER := 16

## 3D RENDER layers — a SEPARATE space from the physics layers above (VisualInstance3D.layers matched
## against Light3D.light_cull_mask, not collision). Everything renders on layer 1 by default. Layer 20
## is reserved for CELESTIAL bodies: the far-LOD spheres of distant planets/moons, the only geometry
## that must be lit by the system star's shadowless 1e11 OmniLight. That OmniLight is masked to this
## layer alone, so it can never light a surface the player stands on — which is what kept night-side
## faces lit (the star casts no shadows and the planet body cannot occlude it). Local surfaces are then
## lit solely by the per-player day/night sun (PlayerSunLight).
const RENDER_MASK_LOCAL := 1  # layer 1: terrain, props, players, vehicles, vegetation
const RENDER_MASK_CELESTIAL := 1 << 19  # layer 20 (value 524288): distant-body far-LOD spheres
## Layer 19: the LOCAL player's own body, alone, so that their torch can leave it out of its shadows
## (Light3D.shadow_caster_mask): worn on the head, the torch sits behind the shoulders, which cut the
## bottom of its beam. Only that layer, because a mesh casts for a light as soon as ONE of its layers is
## in the light's shadow mask. Every other light still sees it, so it still throws its own shadow.
const RENDER_MASK_OWN_BODY := 1 << 18
## Layer 18: the double of the local player's body that the mirrors show (MirrorDouble, head and all,
## where first person hides ours). Only the mirrors' cameras see it; our own camera leaves it out.
const RENDER_MASK_MIRROR_DOUBLE := 1 << 17
## Layer 17: what fluoresces — the clear crystals of the caves (CaveMineral), alone, and only on this layer.
## The players' UV torch (Torch/UvBeam, a NEGATIVE light masked to this layer) reaches nothing else, so it
## darkens no surface; the crystal shader reads its negative colour in light() as UV and lights its
## fluorescence. The lights masked to RENDER_MASK_LOCAL_LIT (sun, moons, the crystals' own glow) skip them;
## a light with the default mask (the torch, lamps) lights them.
const RENDER_MASK_FLUORESCENT := 1 << 16
## What the per-player sun and moon lights reach: the local layer, the local player's own body, and its
## double in the mirrors.
const RENDER_MASK_LOCAL_LIT := RENDER_MASK_LOCAL | RENDER_MASK_OWN_BODY | RENDER_MASK_MIRROR_DOUBLE

## Dev/test tools, keyed by their InputMap action: `true` = switched ON, `false` = switched OFF.
## A tool that is switched off keeps its code and its binding ON PURPOSE — we will need it again —
## so this is the single switch: PlayerClient skips building the tool, and the controls menu hides
## its binding (a key that does nothing must not be rebindable). Flip the value to bring a tool back,
## nothing else to change. A tool missing from this dictionary counts as OFF (see is_dev_tool_enabled).
##
## A tool with NO binding may use a plain name instead (see Teleporter.DEV_TOOL, "teleporter" —
## you walk into it, you do not press it). The controls menu simply never looks such a key up.
## What does not change is WHERE the switch is read: a tool is switched off where it RUNS. The
## teleporter is server-authoritative, so the server refuses; greying the interface out is only a
## courtesy.
const ENABLED_DEV_TOOLS: Dictionary = {
	"teleporter": true,   # test teleporter cabin — no binding: you walk into it
	"spawn_wheel": true,  # dev spawn wheel (Alt+T) — testing phase over
	"zapette": false,      # admin cleanup tool (key 2) — testing phase over
	"god_mode": true,   # god mode, the dev free-flight ($), and its wheel speed — normal play only
	"debug_time": true,    # sky clock sweep (debug_time_forward / debug_time_back)
	"debug_toggle_moon_lights": true,  # moon lights on/off (Alt+key)
	"debug_isolate_light": true,       # remove one light contributor at a time (Alt+key)
	"debug_light_probe": true,         # name the lamps lighting the aimed point (Alt+key)
	"debug_light_watch": true,         # record every lighting change between two presses (Alt+O, LightWatch)
	"debug_locate_probe": true,        # what "Locate on the chart" was given and where it went (Alt+B, LocateProbe)
	"level_design": true,              # the level designers' sandbox (LdSandbox, F5) — preprod keeps it, prod builds turn it off
	"creator_tools": true,             # a creator's flight + spawn wheel (AdminRoles) — preprod keeps it, prod builds turn it off
	# Not an InputMap action: a build switch. The chunk mesh gets its edge skirts (the curtains
	# dropped under every chunk border that hide LOD seams) only when ON — OFF bakes bare grids,
	# to see the seams themselves or measure the skirt's share of the build. Part of the mesh
	# cache key (PlanetTerrain), so flipping it re-bakes instead of serving cached skirts.
	"build_chunk_skirts": false,
}

## Simulation-time acceleration. 1.0 = REAL time: a 25 h day and a 42-day orbit are then imperceptible,
## but every body sits exactly where the network placed it (the celestial service anchors its ephemeris
## on absolute unix time too, so our local orbit and the network snapshot agree at 1.0). Raise it to
## WATCH celestial motion — e.g. 10000 makes a 42-day orbit take ~6 min and a 25 h day ~9 s — at the
## cost of fast-forwarding AWAY from that network snapshot (intended: we are speeding up the universe).
## Read identically by the rotation AND the orbit of every body, on server and client. Only the
## reference TIME crosses the network (see sync_clock), never a position: from one shared instant both
## sides derive the same universe.
var time_scale: float = 1.0
## True once a reference timestamp has been seen. While false, sim_time() runs on THIS machine's
## clock — the historical behaviour, kept as the fallback so a missing authority degrades the accuracy
## of celestial motion instead of stopping it.
var clock_synced: bool = false

var player_name: String = "I am an idiot !"
var player_uuid: String = ""
var online_mode: bool = false
var is_gut_running: bool = false

## Dev-only cave authoring guard, absent from exported games: see _ready().
const STARGROT_LIFETIME := "res://tools/stargrot/cave_native_lifetime.gd"

## Explicit offline boot mode shared by autoloads and the local player role.
static func is_stargrot_explorer() -> bool:
	return "--stargrot-explorer" in OS.get_cmdline_user_args()


## Scenes that are offline planet tools by themselves, started from the editor or by path.
const OFFLINE_TOOL_SCENES: Array[String] = [
	"res://test/volcano/volcano_view.tscn",
	"res://addons/nova/nova_world.tscn",  # Nova's game view (docs/NOVA.md)
]

## Offline planet tools share the player controller, without starting game services.
static func is_offline_planet_tool() -> bool:
	if is_stargrot_explorer() or "--volcano-view" in OS.get_cmdline_user_args():
		return true
	for scene in OFFLINE_TOOL_SCENES:
		if scene in OS.get_cmdline_args():
			return true
	return false

## Seconds to add to the local clock to land on the reference one. See sync_clock().
var _clock_offset: float = 0.0


func _ready() -> void:
	# load(), never preload(): the cave authoring tool (tools/stargrot) is left out of exported games
	# (exclude_filter in export_presets.cfg), and a preload would break this autoload without it.
	if is_stargrot_explorer() and ResourceLoader.exists(STARGROT_LIFETIME):
		load(STARGROT_LIFETIME).prepare(true)
	# AltGr and its fake Ctrl, tracked from EVERY window event before any node can swallow it.
	if not OS.has_feature("dedicated_server"):
		get_tree().root.window_input.connect(AltGr.feed)
		# Keyboard and mouse, or the gamepad: what the HUD names a key after (InputDevice).
		get_tree().root.window_input.connect(InputDevice.feed)
	else:
		set_process(false)
		set_process_input(false)


## The gamepads are looked at directly: their events do not pass through the window (InputDevice).
func _process(_delta: float) -> void:
	InputDevice.poll_pads()
	InputDevice.fit_cursor()


## A pad's button, as it comes in: _input runs before any node's _unhandled_input, so the menu Start
## opens already knows it was opened from the pad — the frame's poll comes after the event, and left
## the pause menu on the mouse.
func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		InputDevice.feed(event)


func _notification(what: int) -> void:
	# Releases made in another window never arrive: forget what was held.
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		AltGr.reset()

## True only when a dev tool is listed in ENABLED_DEV_TOOLS AND switched on. An unknown tool is OFF.
static func is_dev_tool_enabled(action: StringName) -> bool:
	return ENABLED_DEV_TOOLS.get(String(action), false) == true

func print_rich_distinguished(message: String, extras: Array) -> void:
	var peer_id: int = -1
	var instance_color = "lightsteelblue"
	var instance_name = "Not instantiated yet"
	if GameOrchestrator and GameOrchestrator.current_network_role != null:
		instance_color = GameOrchestrator.distinguish_instances[GameOrchestrator.current_network_role]["instance_color"]
		instance_name = GameOrchestrator.distinguish_instances[GameOrchestrator.current_network_role]["instance_name"]
		# Logging must never crash: there is no network agent before connecting, nor after the
		# session is released on the way back to the menu.
		var agent = NetworkOrchestrator.network_agent
		if GameOrchestrator.current_network_role == GameOrchestrator.NetworkRole.PLAYER:
			peer_id = agent.peer_id if agent != null and "peer_id" in agent else 0
		else:
			peer_id = 1
	var prefix = "[color=" + instance_color + "][" + instance_name + "(" +  str(peer_id) + ")][/color]"

	var formatted_message = message

	if not extras.is_empty():
		formatted_message = message % extras

	print_rich(prefix + formatted_message)

## Create a forward RayCast3D under `camera` (length metres along -Z) with the given mask. DRY: the
## camera tools (mining aim, admin delete) share this instead of repeating RayCast3D boilerplate.
## The ray is made DISABLED: an enabled RayCast3D casts on every physics step whether or not anyone
## reads it (a 300 m cast at 8e10 m from the origin is not free), so a tool calls
## force_raycast_update() when it needs an answer (it works on a disabled ray), or enables it while
## it reads it from a frame that cannot force it (_process: the space is locked there).
func make_camera_ray(camera: Node3D, length: float, mask: int, areas := false, bodies := true) -> RayCast3D:
	var ray := RayCast3D.new()
	ray.enabled = false
	ray.target_position = Vector3(0.0, 0.0, -length)
	ray.collision_mask = mask
	ray.collide_with_areas = areas
	ray.collide_with_bodies = bodies
	camera.add_child(ray)
	return ray

## AABB of a body's OWN collision shapes (covers CollisionShape3D / CollisionPolygon3D alike, and
## ignores child Area3D shapes — those belong to a separate CollisionObject3D, e.g. the rock mining
## sphere), expressed in `frame_from_body`: pass IDENTITY for body-local, or a
## (global⁻¹ × body.global) product for another node's local frame. Zero-size when the body has no
## collision. Shared by the vehicle cargo fit (bay fitting, debug envelope) and the carry placement
## (disc radius, resting a dropped crate on the aimed surface).
func collision_aabb(body: Node3D, frame_from_body: Transform3D) -> AABB:
	var col := body as CollisionObject3D
	if col == null:
		return AABB()
	var bounds := AABB()
	var started := false
	for owner_id in col.get_shape_owners():
		if col.is_shape_owner_disabled(owner_id):
			continue  # a disabled shape collides with nothing: it is not part of the body's bounds
		var owner_xform: Transform3D = col.shape_owner_get_transform(owner_id)  # relative to body
		for i in col.shape_owner_get_shape_count(owner_id):
			var shape: Shape3D = col.shape_owner_get_shape(owner_id, i)
			if shape == null:
				continue
			# A hull (a rock piece): its own points, so the box is the piece's in THIS frame. The corners
			# of its own box, turned, gave a box bigger than the piece: set down by it, a turned piece
			# floated over the floor and took more room than it has (playtest 2026-11-10).
			var points := PackedVector3Array()
			if shape is ConvexPolygonShape3D:
				points = (shape as ConvexPolygonShape3D).points
			if points.is_empty():
				points = _shape_corners(shape)
				if points.is_empty():
					continue
			for corner in points:
				var point: Vector3 = frame_from_body * (owner_xform * corner)
				if not started:
					bounds = AABB(point, Vector3.ZERO)
					started = true
				else:
					bounds = bounds.expand(point)
	return bounds

## Shape instance id -> [WeakRef of the shape, the 8 corners of its own box] (see _shape_corners).
var _shape_corner_cache: Dictionary = {}


## The 8 corners of [param shape]'s own box, from its dimensions or its faces, worked out once per shape
## resource; empty when it has none. A building's shapes are shared by every instance of it, and the debug
## mesh read here before was built, and sent to the renderer, for each of them only to take its box
## (the weather masks' boxes at a village arrival: 270 -> 30 ms for 18 buildings, 2026-12-20).
func _shape_corners(shape: Shape3D) -> PackedVector3Array:
	var key: int = shape.get_instance_id()
	var kept: Variant = _shape_corner_cache.get(key)
	if kept != null and (kept[0] as WeakRef).get_ref() == shape:
		return kept[1]
	var aabb := AABB()
	var known := true
	if shape is BoxShape3D:
		var size: Vector3 = (shape as BoxShape3D).size
		aabb = AABB(-size * 0.5, size)
	elif shape is SphereShape3D:
		var r: float = (shape as SphereShape3D).radius
		aabb = AABB(Vector3(-r, -r, -r), Vector3(r, r, r) * 2.0)
	elif shape is CapsuleShape3D:
		var r: float = (shape as CapsuleShape3D).radius
		var h: float = (shape as CapsuleShape3D).height
		aabb = AABB(Vector3(-r, -h * 0.5, -r), Vector3(r * 2.0, h, r * 2.0))
	elif shape is CylinderShape3D:
		var r: float = (shape as CylinderShape3D).radius
		var h: float = (shape as CylinderShape3D).height
		aabb = AABB(Vector3(-r, -h * 0.5, -r), Vector3(r * 2.0, h, r * 2.0))
	elif shape is ConcavePolygonShape3D:
		var faces: PackedVector3Array = (shape as ConcavePolygonShape3D).get_faces()
		known = not faces.is_empty()
		if known:
			aabb = AABB(faces[0], Vector3.ZERO)
			for point: Vector3 in faces:
				aabb = aabb.expand(point)
	else:
		var debug_mesh := shape.get_debug_mesh()
		known = debug_mesh != null
		if known:
			aabb = debug_mesh.get_aabb()
	var corners := PackedVector3Array()
	if known:
		for c in 8:
			corners.append(aabb.position + Vector3(
				aabb.size.x if (c & 1) else 0.0,
				aabb.size.y if (c & 2) else 0.0,
				aabb.size.z if (c & 4) else 0.0))
	_shape_corner_cache[key] = [weakref(shape), corners]
	return corners


func align_with_y(xform: Transform3D, new_y: Vector3) -> Transform3D:
	xform.basis.y = new_y
	xform.basis.x = -xform.basis.z.cross(new_y)
	xform.basis = xform.basis.orthonormalized()
	return xform

func log(message: String):
	var header = "[color=green][lb]client[rb][/color]"
	if multiplayer and GameOrchestrator.is_server():
		header = "[color=teal][lb]server[rb][/color]: "
	print_rich(header + message)

## Accelerated simulation time in seconds — the REFERENCE clock, scaled by time_scale. The single clock
## behind all celestial motion (Planet._place_at_time: axial spin and Kepler orbit), on the server and
## on every client alike. Absolute (not since-boot) so it matches the service's absolute-time
## ephemeris at time_scale 1. Stays precise even at high time_scale (unix*1e4 ~ 1.7e13, well within
## float64's ~15-16 significant digits).
##
## Celestial positions are DERIVED from it rather than replicated, which is what keeps them free: no
## bandwidth, no interpolation, no stale state, and a joiner is instantly in agreement with everyone
## whatever time it connected. The price is that the agreement is only ever as good as the shared
## clock — hence sync_clock() below, and hence the fact that this must NOT be the machine's own clock.
## "1234568" -> "1 234 568". Six-figure numbers are unreadable without it, and a chart or a marker
## showing a distance is exactly where they turn up.
func format_thousands(value: float) -> String:
	var digits: String = str(absi(int(round(value))))
	var out: String = "-" if value < 0.0 else ""
	for i: int in range(digits.length()):
		if i > 0 and (digits.length() - i) % 3 == 0:
			out += " "
		out += digits[i]
	return out


## A distance a human can read at a glance, whatever its magnitude: metres under a kilometre, then
## kilometres, then millions of km once the figure would run past seven digits. Shared so a body reads
## the same on the in-game marker and in the system chart — two places, one rule.
func format_distance(metres: float) -> String:
	if metres < 1000.0:
		return "%.0f m" % metres
	var km: float = metres / 1000.0
	if km < 1.0e6:
		return "%s km" % format_thousands(km)
	return "%s million km" % format_thousands(km / 1.0e6)


## Development offset in SIMULATION seconds, added after `time_scale` so one hour is one hour of the
## planet's own day whatever the scale. Nudged by the `debug_time_forward` / `debug_time_back`
## actions.
##
## It is safe to move because the sky is a PURE FUNCTION OF TIME and everything standing on a planet
## is a CHILD of it: shifting the clock turns the star, the moons and the planets together, and turns
## the ground under nobody. The authority keeps its own time and never learns about this, which is
## why the offset lives here and not in `_clock_offset` -- sync_clock() would erase it on the next
## packet, by design.
var debug_time_offset: float = 0.0

## Seconds of simulation time one press of `debug_time_forward` is worth.
const DEBUG_TIME_STEP: float = 3600.0


func sim_time() -> float:
	return reference_time() * time_scale + debug_time_offset


## Real seconds since the unix epoch on the authority's clock ([method sync_clock]): what every machine
## agrees on, unscaled and without the client-only debug offset — for what keeps its own pace whatever
## the pace the sky is shown at (a wind turbine's rotor).
func reference_time() -> float:
	return Time.get_unix_time_from_system() + _clock_offset


## Feed a reference timestamp coming off the network (seconds since the unix epoch, as sent by the
## authority). Cheap enough to call on every message that carries one.
##
## The estimate converges from BELOW, by keeping the largest offset ever observed. That is deliberate,
## and it is what buys sub-second accuracy out of a timestamp that is only sent as whole seconds:
## an observation is `floor(T_ref) - T_local`, i.e. the true offset minus the transmission delay minus
## the truncated fraction — both of which only ever make it SMALLER. The maximum over many samples
## therefore climbs toward the true offset, reached by whichever sample had the least latency and the
## smallest fraction lost. Without this, calibrating on a whole-second timestamp would leave up to a
## second of error, which at orbital speed is 32 km.
##
## ⚠️ It never regresses, so a reference clock that steps BACKWARD is not followed. That is the right
## trade while the only timestamps available are whole seconds; revisit it the day the authority sends
## a proper sub-second time, which is the change that would make all of this exact.
func sync_clock(reference_unix_seconds: float) -> void:
	if reference_unix_seconds <= 0.0:
		return
	var observed: float = reference_unix_seconds - Time.get_unix_time_from_system()
	if clock_synced and observed <= _clock_offset:
		return
	var previous: float = _clock_offset
	_clock_offset = observed
	if not clock_synced:
		clock_synced = true
		print("[Globals] reference clock acquired: %+.3f s from this machine's own" % _clock_offset)
	elif absf(_clock_offset - previous) > 0.05:
		print("[Globals] reference clock refined: %+.3f s (was %+.3f)" % [_clock_offset, previous])


## Drop the calibration, so the next reference timestamp starts a fresh estimate. Call on disconnect:
## a new session may face a different authority, and the estimate only ever climbs.
func reset_clock() -> void:
	_clock_offset = 0.0
	clock_synced = false
