class_name PlayerClient
extends Node


const JUMP: String = "jump"  # kept in sync with Player.JUMP
const GOD_MODE := preload("res://scenes/player/god_mode.gd")
const CRATE_GESTURE := preload("res://scenes/_universe/characters/humanoids/crate_gesture.gd")
## The dark patch behind the interaction prompt. Preloaded rather than named by its class: a client started
## before the editor has registered a new class_name must still compile the player.
const PROMPT_SHADE := preload("res://ui/hud/prompt_shade.gd")
const PROMPT_LEADER := preload("res://ui/hud/prompt_leader.gd")
## Height of the mouse button's picture in a prompt (px): a little taller than its 24 px text.
const PROMPT_ICON_PX := 30
## Piloting a ship: how fast (per second) the view swings back ahead once the free look (`ship_free_look`
## held) is let go.
const FLIGHT_VIEW_RETURN: float = 6.0
## In a ship, each seat control a truck reads, and the ship's own action read instead (_seat_key). The
## flight axes, the brake, the free look and the stick's pitch / yaw have theirs too (flight_axes, ship_*).
const SHIP_KEYS: Dictionary = {
	"exit": "ship_exit", "vehicle_reset": "ship_reset", "vehicle_ignition": "ship_ignition",
	"vehicle_lights": "ship_lights", "vehicle_speed_limiter": "ship_speed_limiter",
	"vehicle_cruise_control": "ship_cruise_control", "vehicle_limiter_up": "ship_limiter_up",
	"vehicle_limiter_down": "ship_limiter_down",
}
## Step (m) the camera pivot's offset is rounded to before it is sent to the server ("eye"): a finer one
## only sends more, the server's look ray does not need it.
const EYE_STEP_M := 0.02
## Least time (ms) between two "eye" sends: the head camera moves the pivot a little every frame while walking.
const EYE_SEND_MIN_MS := 200
## The DataPad worn on the wrist, and the owner's gesture into it -- preloaded for the same reason.
const WRIST_DATAPAD_SCENE := preload("res://scenes/_universe/props/datapad/wrist_datapad.tscn")
const WRIST_DATAPAD := preload("res://scenes/player/wrist_datapad_controller.gd")
## Settings > Debug > test notification: one at once, then one every this many seconds.
const DEBUG_NOTIFICATION_S: float = 10.0
## How long (s) a law's warning stays: what is wrong, the time left and the price are read while driving.
const WARNING_S: float = 10.0
## Hide a remote player's name tag beyond this distance from the local camera.
const NAME_TAG_MAX_DISTANCE: float = 25.0
## Gap (m) between the HEAD BONE and the label. Measured from the crown of the animated skull, not
## from the feet, so it is the one number to tweak if the tag sits too close or too far above a head.
const NAME_TAG_CLEARANCE: float = 0.45
## Name of the shared CanvasLayer under the tree root that carries every remote name tag.
const NAME_TAG_LAYER_NAME: StringName = &"PlayerNameTags"
## Remote presentation LOD, re-evaluated at this interval (s) from the avatar's distance to the camera.
## Short, because the interval is itself a distance error: at a run this used to be 1 s = ~5 m of
## lag before the shadow followed, on top of the threshold — and the lag points the opposite way
## walking away and walking back, so it READS as a much wider gap than it is.
const REMOTE_LOD_INTERVAL: float = 0.25
## Farther than this (m) the remote presentation (locomotion, footsteps, interpolation, tag, tool)
## ticks every other frame; back to every frame nearer than the EXIT value (hysteresis, no flicker).
const REMOTE_HALF_RATE_ENTER: float = 15.0
const REMOTE_HALF_RATE_EXIT: float = 12.0
## Farther than this (m) the remote puppet casts no sun shadow (unreadable at that distance in the far
## cascades, yet a full extra pass per cascade). ONE distance, deliberately: a shadow that goes out at
## 32 m and only comes back at 28 is something a player walking back and forth sees, and calls a bug.
## The half-rate switch below keeps its hysteresis because nobody can see that one flip.
const REMOTE_SHADOW_DISTANCE: float = 40.0
## What the server says of a thing that is somebody else's (_compute_carry_prompt), before and after the first press.
const THEFT_PROMPTS := {"steal": "%%HUD_STEAL", "steal_sure": "%%HUD_STEAL_SURE", "intrude": "%%HUD_INTRUDE"}
## How long (s) a refusal stays where the prompts are (_flash_prompt).
const FLASH_PROMPT_S: float = 3.0
## Farthest (m) the crosshair reaches a 3D screen from the eye (_point_screen).
const SCREEN_REACH_M: float = 1.5
## How fast the right stick turns the view, pushed all the way (rad/s). A rate in
## radians converted to a mouse delta only when applied, so camera_sensitivity does not change it.
const STICK_LOOK_RATE: float = 2.4
## How often the ground is re-probed (s). A step comes every metre or so; sampling at 60 Hz would cast
## sixty rays to answer a question that changes when you walk into another room.
const SURFACE_SAMPLE_S: float = 0.2
## Below this ground speed (m/s) the player is standing, not walking: no footsteps (see _update_footsteps).
## Well under the slowest gait (crouch/back ~1.5 m/s), well over the network + physics jitter.
const MIN_WALK_SPEED: float = 0.6
## Dust grains a footstep / a landing raises on the dustiest ground (fewer on harder ground).
const STEP_DUST_GRAINS: int = 2
const LAND_DUST_GRAINS: int = 6
## Above this vertical speed (m/s) the player is jumping / falling / riding, not walking: no footsteps.
## Generous, because a body walking on the terrain trimesh is always bobbing a little.
const MAX_STEP_CLIMB_SPEED: float = 2.5
## A jump is airborne for at least this long (s) before a slow vertical speed may count as a landing —
## otherwise the first frames of the jump, still slow, would already be read as "back on the ground".
const MIN_AIR_TIME: float = 0.2
## Vertical speed (m/s) under which an airborne player counts as landed.
const MAX_LANDED_CLIMB_SPEED: float = 1.0
## Smoothing rate (per second) for the DERIVED locomotion speed/direction. Position streams at ~30 Hz and
## the interpolator settles between updates, so raw per-frame speed is bursty and would flicker the walk
## animation on and off. Exponential smoothing at this rate keeps it steady (also stabilizes Jog direction).
const LOCO_SMOOTH_RATE: float = 8.0
## OWNER: how long (s) the keys may ask for a gait the body does not take -- walking into a wall --
## before the animation falls back on the motion measured. Above the round trip plus the smoothing of
## a pull-away, or every start would be read as blocked.
const INTENT_BLOCKED_S: float = 0.4
## OWNER: the body counts as not following the keys while it moves at less than this share of their
## gait (see INTENT_BLOCKED_S).
const INTENT_FOLLOW_SHARE: float = 0.35
## OWNER: catch-up rate (1/s) of our own drawn position on the server's. The remote avatars keep the
## interpolator's default: their updates come in bursts, ours follow our keys (see NetInterpolator).
const OWN_CATCH_UP_RATE: float = 25.0

## Client-side logic for a player — runs on every client instance, never on the server. Covers the
## OWNER (local input, camera, HUD prompts, prediction) and a REMOTE avatar (interpolation, name tag).
## Created by Player as a child node (so it gets its own _process / _unhandled_input from the engine);
## it reaches the shared body, nodes and state through `player`. (Filled in incrementally.)

const Acquaintances := preload("res://scenes/player/acquaintances.gd")

## The body / facade this role drives (a Player). Untyped ON PURPOSE: typing it `Player` would create a
## cyclic class_name dependency (Player references PlayerServer/PlayerClient, which reference Player) and
## break global script compilation. Untyped duck-typing still reaches every Player member.
## When the last "eye" was sent (Time.get_ticks_msec), see _replicate_look.
var _eye_sent_ms: int = 0
var player

## Remote player's name tag, drawn in 2D screen space (see _setup_name_tag) instead of a 3D billboard:
## at planetary world coordinates the GPU renders in single precision, so a 3D label shimmers as the
## camera moves. Projecting the head to the screen on the CPU (double precision) and drawing a plain
## 2D Label is rock-steady.
var _name_tag: Label = null
var _animator = null  # the puppet's CharacterAnimator (untyped, like in setup), null on a rig without one
## A refusal said where the prompts are, for FLASH_PROMPT_S (_flash_prompt), and until when (ms).
var _flash_text: String = ""
var _flash_until_ms: int = 0
## Whether the prompt shown this frame is "put the tool down": about nothing under the crosshair, so
## it has no line (_prompt_target).
var _drop_tool_prompt_shown: bool = false
## The 3D screen (its Gui3D) under the crosshair, and where on it (_point_screen); null when none.
var _pointed_gui: Node3D = null
## The view of the screen we hold, as last shared, and when to look for a change again (ScreenLock).
var _shared_view: Dictionary = {}
var _view_check_s: float = 0.0
var _pointed_at: Vector3 = Vector3.ZERO

## What this body says, and whom ours speaks to.
var speech: PlayerSpeech = null
## Social notifications at the top of the screen (null on a remote avatar — see setup()).
var _notifications: NotificationStack = null
## Whether the notification being pushed is money earned (ChatNetwork.is_gain): it chimes, it does not beep.
var _gain_pushed: bool = false

## Remote LOD state (see _refresh_remote_lod): far avatars tick at half rate and cast no shadow.
var _lod_elapsed: float = REMOTE_LOD_INTERVAL  # evaluate on the first frame, then every interval
var _splash := BodySplash.new()  # the water the body throws up
const BODY_SIZE := Vector3(0.6, 1.8, 0.5)
var _half_rate := HalfRateTicker.new()
var _remote_far: bool = false
## A remote VR player's hands (VrHandsCodec, "vr_hands"): its avatar's arms, built at the first hands
## received, and the hands last received ([left, right], body's frame, {} when not there).
var _remote_arms: VrArms = null
var _remote_hands: Array = [{}, {}]
var _remote_no_shadow: bool = false
var _puppet_meshes: Array[MeshInstance3D] = []  # the puppet's meshes, whose cast_shadow the LOD flips

## Audio SFX state (the exported knobs live on the Player facade — see its "Audio SFX" group).
## False until the first replicated update has been digested: the state a REMOTE player arrives with
## (torch already on…) is a snapshot, not something that just happened, and must stay silent.
var _sfx_live: bool = false
var _step_distance: float = 0.0    # metres walked since the last footstep
var _loco_last_position: Vector3 = Vector3.ZERO  # previous body position, to derive per-frame movement
var _smooth_speed: float = 0.0    # low-passed planar speed (m/s), fed to the animator AND the footsteps
var _smooth_forward: float = 0.0  # low-passed forward component (m/s, body frame): + = forward
var _smooth_right: float = 0.0    # low-passed right component (m/s, body frame): + = strafe right
var _loco_last_forward: Vector3 = Vector3.ZERO  # previous body forward, to derive the yaw rate (in-place turn)
var _smooth_yaw_rate: float = 0.0  # low-passed turn rate (rad/s) around up: + = one way, - = the other
var _sprint_sent: bool = false       # last sprint-held state sent to the server (owner) — send on change
var _vertical_sent: float = 0.0  # last strafe_up/strafe_down axis sent (weightless thrust)
var _stabilize_sent: bool = false  # last eva_stabilize state sent (weightless brake)
var _roll_sent: bool = false  # last roll_left/roll_right held state sent (EVA thrusters' hiss)
var _roll_rate: float = 0.0  # weightless roll, rad/s, with momentum (see _update_roll)
## Piloting a ship: the mouse look gathered by the render frames (player.mouse_motion units) since it was
## last turned into a look RATE (per second) by a physics tick, the render frame and time (usec) of that,
## and the last flight input sent (sent on change only). See _send_flight_input.
var _flight_look: Vector2 = Vector2.ZERO
var _flight_look_rate: Vector2 = Vector2.ZERO
var _flight_look_frame: int = -1
var _flight_look_usec: int = 0
var _flight_sent: Dictionary = {}
## Piloting a ship: a panel held the pointer last frame (FlightView.FROZEN), so the first frame back in
## control drops the mouse motion it finds (the cursor's re-capture) instead of steering with it.
var _flight_was_frozen: bool = false
## Piloting a ship, what the mouse does this frame (flight_view): FROZEN = a panel has the pointer, nothing
## steers and the view is the panel's; FREE = `aim` held, the mouse looks around; STEER = it turns the ship.
enum FlightView { FROZEN, FREE, STEER }
## Piloting a ship: pitch / yaw axis (-1..1) per unit of mouse look per second, after the player's
## camera_sensitivity. 1 = about 500 px/s of mouse for a full-rate turn at the default sensitivity.
const SHIP_MOUSE_GAIN := 1.0
## The flight axes are rounded to this step before they are compared and sent: mouse noise is not news.
const SHIP_AXIS_STEP := 0.05
## Path of the camera last caught holding the view, so the warning is printed on CHANGE only.
var _camera_thief: String = ""
var _walk_speed_target: float = 0.0  # mouse-wheel walk speed; seeded from player.walk_speed in setup()
## God mode (dev free-flight) as this client asked for it: flipped with each `god_mode` it sends. The
## server never tells (its state is not replicated), and never refuses: both sides read the same dev-tool
## switch (Globals.ENABLED_DEV_TOOLS) and roles (AdminRoles.opens_dev_tool). Trusted only while the server
## floats the body (see _in_god_mode).
var _god_mode: bool = false
var _god_mode_speed: float = 0.0  # the speed the wheel chose; seeded from player.god_mode_speed in setup()
var _god_mode_label: RichTextLabel = null  # top of the HUD while in god mode: its speed
## The ray of our own sight check (SightLine, the server's): no prompt for what stands behind a wall.
var _sight_ray: RayCast3D = null
## The server says we lie on a bed we have not found yet (woken up at home: its interior comes later).
var _bed_pending: bool = false
## The server told our posture (its spawn state always carries the seat): the spawn splash waits for it.
var _posture_known: bool = false
## The spawn splash is up (setup): the body settles behind it, the player's hands are off (_modal_open).
var _arriving: bool = false
## Dev probe of the lamps lighting the point under the crosshair (owner only, setup).
var _light_probe: LightProbe = null
## Dev: the lighting recorder (debug_light_watch, Alt+O): every change between two presses, in the log.
var _light_watch: LightWatch = null
var _step_last_sample: AudioStream = null  # last footstep played, so the library avoids repeating it
var _last_stow_action: String = ""         # last "stow:<n>" applied (events repeat until they change)
var _surface_family: StringName = &""      # ground under our feet, sampled in the physics frame
var _dust: DustEmitter = null              # the dust our feet kick up, built on the first step
var _weather_listener: WeatherListener = null  # the wind's sound at the owner (made in _process)
## The same sample with its reasoning ({family, source, detail}), for the debug panel's Ground section.
var _surface_info: Dictionary = {}
var _surface_age: float = 0.0              # seconds since that sample
var _last_jump_action: String = ""  # last "jump:<n>" seen, so a re-broadcast state is not re-played
var _last_land_action: String = ""  # last "land:<n>" seen (crisp jump-loop end on server touchdown)
var _last_emote_action: String = ""  # last "emote:<key>:<n>" seen, so a re-broadcast isn't re-triggered
var _last_crate_action: String = ""  # same, for the gesture of a crate (crate_gesture.gd)
var _last_tap_action: String = ""  # last "tap:<n>:x:y:z" seen (ScreenPoke.tap_action)
var _last_hold_action: String = ""  # last "hold:<n>:x:y:z" seen (ScreenPoke.hold_action)
var _last_blip_action: String = ""  # last "blip:<n>:x:y:z" seen (ScreenPoke.blip_action)
## OWNER: the button is held down on a screen since a tap, and when the others were last told (ms).
var _tap_holding: bool = false
var _poking: bool = false  # VR: the hand is pressing the screen it touches (_vr_poke)
var _hold_said_ms: int = 0
var _last_tap_sound: AudioStream = null  # never the same tap sound twice running
var _last_seat_action: String = ""  # last "seat:/unseat:" seen (sit pose + optimistic-entry revert)
## The seat role the last "seat:" event put this body in, "" since an "unseat": a refused exit (door shut)
## is answered with the seat we are still in, which must not rustle as if we sat down again.
var _seated_announced: String = ""
var _last_vault_action: String = ""  # last "vault:<key>:<n>" seen, so a re-broadcast isn't re-triggered
var _last_ld_action: String = ""  # last "ld:<reason>:<n>" seen (a refused level-design request)
## The level designers' kit (LdClient), or null where the level-design tool is off.
var _ld: LdClient = null
## OWNER: the server walks us back ("retreat:on|off:<n>", PlayerServer.retreat): the last one seen, and while it
## lasts, the animation follows the body's motion rather than our keys (which ask for nothing). Until when (ms): the
## "off" is one replicated action among others and may be overwritten, so it ends on its own past the longest walk.
var _last_retreat_action: String = ""
var _retreat_until_ms: int = 0
const RETREAT_SHOWN_MAX_MS := 4000
var _thruster: EvaThrusterSound = null  # the EVA hiss of this avatar, built on first use
var _last_clothes: Dictionary = {}  # whole_body (bool) -> the take of that kind played last
var _remote_carrying: bool = false  # replicated carry state of a REMOTE avatar (owner reads _owner_carrying)
var _placement_marker: CarryPlacementMarker = null  # owner-only: the carry placement disc (see setup)
var _airborne: bool = false        # jumping: no footsteps until the landing (see _update_footsteps)
var _air_time: float = 0.0         # seconds spent in the air since that jump
## OWNER: the gait the keys ask for, in the body's frame (x right, y forward, m/s), ramped like the
## server ramps the body; and how long the body has not been following it (see INTENT_BLOCKED_S).
var _intent: Vector2 = Vector2.ZERO
var _intent_blocked_s: float = 0.0
## Full-screen system chart (F2). Built at runtime for the local player only, like the admin tool:
## it is a client-side view, and no remote avatar has any use for one.
var _star_map: StarMap = null
## The crosshair on the cab's switchable screen (camera / chart / off), and the chart hosted there.
var _cab: CabScreenPointer = null
## The controls help (F1, or a long press of the chart's pad button), open until closed like the chart.
## Local player only.
var _help: ControlsHelp = null
## The place the player stands in — its banner, and its name asked of its discoverer (PlaceWatcher).
var _places: PlaceWatcher = null
## The diagnosis and repair of a broken machine (MachineRepair).
var _repairs: MachineRepair = null
## The chart's pad button is down: a short press opens the chart when it comes up, a long one opens the
## controls help instead — the pad has no free button to give the help its own.
var _map_pad_down: bool = false
var _map_pad_held_s: float = 0.0
## How long the chart's pad button is held before the controls help opens instead of the chart (s).
const HELP_HOLD_S: float = 0.35
## Full-screen services terminal (F3): the same modal treatment, for the social/mission/economy REST
## services. Local player only.
var _services: TerminalUI = null
## Where the owner's full-screen layers hang (the chart, the tablet, the notifications, the graphics
## and debug overlays): under the tree root, OUT of the body. The server reparents the body (a
## building, a truck bed, the lift's platform), and a reparent takes it out of the tree and back with
## everything under it: the tablet alone is 1 400 hidden Controls, and re-entering the UI cost
## 330 ms — the hitch stepping onto the lift (2026-10-15, test/perf/reparent_probe: 20 ms without
## them); the chart also dropped its ground's tile service each time. A CanvasLayer draws the same
## wherever it hangs. Freed with this role (see _notification).
var _screens: Node = null
## The DataPad worn on the wrist (every avatar), and, for the owner, the gesture that opens the
## terminal from it: wrist up before the eyes, the view closing in on its screen (WristDatapad).
var _wrist_model: Node3D = null  # WristDatapadModel
var _wrist: Node = null  # WristDatapad

## One-time spawn init, called by Player._ready() once `player` is wired and both are in the tree.
## Remote avatar: just a screen-space name tag. Owner: build the dev tools, place the body, take over
## the camera, then go live after a short delay. (This is the former client/remote branches of _ready.)
## Move the torch from the camera onto the head. Parented to the camera it stayed rigid while the body
## animated, so the beam came off nothing -- most visibly on other players, whose camera is not even
## driven. The mount already faces the way the body faces, so the light only needs its offset.
func _mount_torch() -> void:
	if player.head_mount == null or player.flashlight == null:
		return
	player.flashlight.reparent(player.head_mount, false)
	# Kept under the head (it goes and hides with the avatar) but placed by the animator from the view each
	# frame (CharacterAnimator.aim_torch): the head's own animation shook the beam.
	player.flashlight.top_level = true
	# The mount cancels the head bone rest AND the first-person hide scale, so this offset is plain
	# metres in body axes on every avatar: forward is -Z, exactly as it reads in the Inspector.
	player.flashlight.transform = Transform3D(Basis(), player.torch_head_offset)


## Put the DataPad on the left forearm, and tell the animator where its screen is, so the raised wrist
## turns that screen towards the eye (WristRaise).
func _mount_wrist_datapad(animator) -> void:
	if player.wrist_mount == null:
		return
	_wrist_model = WRIST_DATAPAD_SCENE.instantiate()
	_wrist_model.carries_tablet = not player.remote_player  # ours shows the tablet (setup hands it over)
	player.wrist_mount.add_child(_wrist_model)
	if animator != null:
		animator.set_wrist_screen(_wrist_model.screen_centre())


## Our own torch leaves our own body out of its shadows: worn on the head, it sits behind the
## shoulders, which cut the bottom of the beam. The body moves to its own render layer (see
## Globals.RENDER_MASK_OWN_BODY) and the torch drops that layer from its shadow casters. It still lights
## the body, and every other light (the sun, the lamps, another player's torch) still casts its shadow.
static func keep_out_of_torch_shadow(body: Node, torch: Light3D) -> void:
	if body == null or torch == null:
		return
	for mesh: Node in body.find_children("*", "GeometryInstance3D", true, false):
		(mesh as GeometryInstance3D).layers = Globals.RENDER_MASK_OWN_BODY
	torch.shadow_caster_mask &= ~Globals.RENDER_MASK_OWN_BODY


## Ends the me:<[param name]> scope begun at [param tok] and begins the next (ClientPerf, debug_perf).
func _me_mark(scope_name: String, tok: int) -> int:
	ClientPerf.scope_end("me:" + scope_name, tok)
	return ClientPerf.scope_begin()


func setup() -> void:
	# me:* (debug_perf): what our own player's setup costs as it appears, block by block (_me_mark).
	var _me: int = ClientPerf.scope_begin()
	var animator = player.puppet.get_node_or_null("CharacterAnimator")
	_animator = animator
	if animator != null:
		animator.setup(player, not player.remote_player)
	# Our own face is seen close up (a mirror) and will move: alive before its first bake (face_life).
	var looks := _looks()
	if looks != null and not player.remote_player:
		looks.set_life(true)
	speech = PlayerSpeech.new(player, _screens_root)
	speech.refused.connect(_flash_prompt)
	add_child(speech)
	_wear_default_look.call_deferred()  # deferred: a remote's uuid is set right after it enters the tree
	_mount_torch()  # every avatar, owner and remote alike: the beam belongs on the head, not on a camera
	_mount_wrist_datapad(animator)  # every avatar too, before our own body moves to its render layer
	_me = _me_mark("body", _me)
	if player.remote_player:
		player.camera.current = false
		# No shadow until the owner's TorchShadowBudget hands one out (the nearest few only).
		player.flashlight.shadow_enabled = false
		_setup_name_tag()
		speech.make_mark(_name_tag_layer(get_tree()))
		if animator != null:
			_setup_animation_dormancy(animator)
		_puppet_meshes.assign(player.puppet.find_children("*", "MeshInstance3D", true, false))
		return
	Acquaintances.recall()
	preload("res://scenes/player/loading_leftovers.gd").give_back(get_tree())
	keep_out_of_torch_shadow(player.puppet, player.flashlight)
	player._interp.speed = OWN_CATCH_UP_RATE
	if MovementProbe.wanted():
		player.move_probe = MovementProbe.new()
		if MovementProbe.csv_wanted():
			var csv_path: String = player.move_probe.open_csv()
			print("[MoveProbe] raw positions -> %s" % (ProjectSettings.globalize_path(csv_path)
					if not csv_path.is_empty() else "<cannot open the file>"))

	# Start at the scene's walk speed, mirrored for the debug HUD. It used to start at 0 as a "never
	# set" marker, so the HUD read 0.0 m/s while the body actually walked at walk_speed.
	_walk_speed_target = player.walk_speed
	player.walk_speed_target = _walk_speed_target
	_god_mode_speed = GOD_MODE.clamp_speed(player.god_mode_speed)
	_build_god_mode_label()

	_me = _me_mark("start", _me)
	# Dev spawn wheel: hold the spawn key (Alt+T) to pick what to spawn. Switched off in every build (see
	# Globals.ENABLED_DEV_TOOLS) but for an admin or a creator (AdminRoles.opens_dev_tool, on our own token:
	# the server checks the verified roles again). Not built otherwise, and everything downstream already handles a
	# null wheel (_service_wheel, _any_wheel_open), so nothing else changes.
	if Globals.is_dev_tool_enabled(&"spawn_wheel") \
			or AdminRoles.opens_dev_tool(&"spawn_wheel", PlayerServices.token_roles()):
		player._spawn_wheel = RadialMenu.new()
		player._spawn_wheel.title = "Spawn"
		player.get_node("UserInterface").add_child(player._spawn_wheel)
		player._spawn_wheel.option_selected.connect(_on_spawn_selected)

	var torch_probe_script: GDScript = load("res://scenes/player/torch_shake_probe.gd")
	if torch_probe_script.enabled():  # client.ini debug_torch_probe: what moves the beam
		var torch_probe: Node = torch_probe_script.new()
		torch_probe.name = "TorchShakeProbe"
		torch_probe.setup(player)
		player.add_child(torch_probe)
	# Shadow budget for the other players' torches: only the nearest few cast (see the class).
	var torch_budget := TorchShadowBudget.new()
	torch_budget.name = "TorchShadowBudget"
	player.add_child(torch_budget)
	# And for the lamps of the world: the nearest few cast, the atlas is never full (see the class).
	var lamp_budget := LampShadowBudget.new()
	lamp_budget.name = "LampShadowBudget"
	player.add_child(lamp_budget)
	# Dev: which lamps light the point under the crosshair, and through what (debug_light_probe).
	_light_probe = LightProbe.new()
	_light_probe.name = "LightProbe"
	_light_probe.show_line = _flash_prompt
	player.add_child(_light_probe)
	# Dev: a recording of every lighting change between two presses, for a flicker (debug_light_watch).
	_light_watch = LightWatch.new()
	_light_watch.name = "LightWatch"
	_light_watch.show_line = _flash_prompt
	player.add_child(_light_watch)
	# Dev: what "Locate on the chart" was given and where the chart went (debug_locate_probe, Alt+B).
	LocateProbe.register_action()

	# Emote wheel: hold the emote key (T) to pick an emote (the spawn wheel moved to Alt+T).
	player._emote_wheel = RadialMenu.new()
	player._emote_wheel.title = "Emote"
	player.get_node("UserInterface").add_child(player._emote_wheel)
	player._emote_wheel.option_selected.connect(_on_emote_selected)

	# Admin cleanup tool (key 2): raycast + red aim line, left click deletes the targeted
	# player-spawned prop (rock / box / depot) down to the database. Currently switched off (see
	# Globals.ENABLED_DEV_TOOLS) — never built, and its only other caller already null-checks it.
	if Globals.is_dev_tool_enabled(&"zapette"):
		player.admin_cleanup_tool = AdminCleanupTool.new()
		player.add_child(player.admin_cleanup_tool)
		player.admin_cleanup_tool.setup(player.camera, player)
	# Charpy's admin hammer (key 3, or the spawn wheel's Admin category): built for everyone, it comes out only
	# for a player whose token holds an admin role (and the server checks the role again).
	player.charpy_hammer = CharpyHammerTool.new()
	player.add_child(player.charpy_hammer)
	player.charpy_hammer.setup(player.camera, player)
	# The repair wrench (key 4): built for everyone, out only once the player owns one (taken from the ground).
	player.repair_tool = RepairTool.new()
	player.add_child(player.repair_tool)
	player.repair_tool.setup(player.camera, player)

	_me = _me_mark("wheels_budgets", _me)
	# Hauling: the white disc on the aim ray showing where E will put the carried crate down. Hides
	# itself whenever we carry nothing, so it costs a flag test the rest of the time.
	_placement_marker = CarryPlacementMarker.new()
	player.add_child(_placement_marker)
	_placement_marker.setup(player)
	# System chart (F2): every body as a plain sphere, with its orbit and current spin.
	_star_map = StarMap.new()
	# The tablet first, unbuilt: the chart builds its face in the tablet's NAVIGATION slot (StarMap.build_in).
	_services = TerminalUI.new()
	_star_map.build_in = _services.navigation_slot()
	_me = _me_mark("star_map_new", _me)
	_screens_root().add_child(_star_map)
	_me = _me_mark("star_map_enter", _me)
	_star_map.setup(player)  # so the chart can mark where you are
	_me = _me_mark("star_map", _me)
	_help = ControlsHelp.new()
	player.add_child(_help)
	_me = _me_mark("help", _me)
	# Services terminal (F3): social / mission / economie, a modal. Its NAVIGATION tab hosts
	# the chart's face: the tablet shows the tab and asks, the chart opens there (F2 opens that tab);
	# the tab left, the chart closes. The tablet never reaches for the chart on its own.
	# It is read on the wrist: it draws on the DataPad's screen, not over the game, so it lives in that
	# screen's viewport from the start (TerminalUI drops its autoload signals when it leaves the tree).
	var tablet_host: Node = _screens_root()
	if _wrist_model != null:
		# Read on the wrist, but its viewport hangs with the owner's other screens, OUT of the body: the
		# arm rides the body the server reparents, and the tablet's 1 400 Controls re-entering the tree
		# each time was the 330 ms hitch _screens removed. The arm's screen still draws it: Gui3D holds
		# the viewport itself, not a path to it.
		_wrist_model.viewport.reparent(tablet_host, false)
		tablet_host = _wrist_model.viewport
	_me = _me_mark("tablet_viewport", _me)
	tablet_host.add_child(_services)
	_me = _me_mark("tablet_enter", _me)
	_star_map.host_in(_services.navigation_slot())
	_me = _me_mark("tablet_host", _me)
	_cab = CabScreenPointer.new(_star_map, _services.navigation_slot(), _send_vehicle_action)
	_services.navigation_requested.connect(_open_navigation)
	_services.navigation_closed.connect(_close_navigation)
	# A section wants a place named on the chart (a point of interest being created): the chart
	# opens in placement mode, the point comes back the same way the chart itself does.
	_services.placement_requested.connect(_begin_placement)
	# A form pointed at a point of interest: the chart opens and goes to it. Nothing is asked of the
	# chart but to LOOK, so nothing is armed and nothing comes back.
	_services.focus_poi_requested.connect(_show_poi)
	_star_map.poi_placed.connect(_on_poi_placed)
	_me = _me_mark("tablet", _me)
	# F3 and F2 open it through the wrist: arm up, view in, tablet on, pointed with the crosshair
	# (WristDatapad).
	_wrist = WRIST_DATAPAD.new()
	_wrist.name = "WristDatapad"
	player.add_child(_wrist)
	_wrist.setup(player, _services, player.camera, player.puppet.get_node_or_null("CharacterAnimator"), _wrist_model)
	# In VR no crosshair: the middle of the HUD's panel is not where anything aims, the right hand is
	# (VrPointer).
	var crosshair_wanted: bool = player.vr_rig == null
	player.get_node("UserInterface").set_crosshair_shown(crosshair_wanted)
	_wrist.up_changed.connect(func(up: bool) -> void:
		player.get_node("UserInterface").set_crosshair_shown(crosshair_wanted and not up))
	# The wrist's light blinks while an app has news nobody opened: put away with that tab still unopened,
	# it blinks on, silent -- the wrist was read, beeping again would be a pager nobody can silence
	# (WristDatapad clears it when the tab is opened).
	_wrist.up_changed.connect(func(up: bool) -> void:
		if not up and _services.has_pending():
			_wrist_model.set_notified(true, true))
	_services.pending_changed.connect(func(any: bool) -> void:
		if not any:
			_wrist_model.set_notified(false))
	_me = _me_mark("wrist", _me)
	# Social notifications (friend requests, a friend accepting, a corporation admitting us): a
	# stack of lines at the top of the screen, clickable through to where they can be acted on.
	_notifications = NotificationStack.new()
	_screens_root().add_child(_notifications)
	_notifications.pushed.connect(_on_notification_pushed)
	_watch_debug_notification()
	_watch_debug_shadow_atlas()
	ChatNetwork.notification_received.connect(_on_notification)
	VoiceCall.current().changed.connect(_on_call_changed)
	VoiceCall.current().over.connect(_on_call_over)
	PlayerServices.mission_accepted.connect(_on_mission_accepted)
	PlayerServices.locate_requested.connect(_on_locate_requested)
	_me = _me_mark("notifications", _me)
	_places = PlaceWatcher.new()
	_places.name = "PlaceWatcher"
	add_child(_places)
	_places.setup(player, _screens_root(), _notifications.inform, _input_locked)
	# The bug report (F9) is the Screenshot autoload's, so that it answers in the menus too: from here it
	# only learns how to ask where the player stands. A method of ours: gone with us, the reporter finds
	# the Callable invalid and says nothing of a place.
	Screenshot.bug_reporter.locate = _bug_report_place
	_repairs = MachineRepair.new()
	_repairs.name = "MachineRepair"
	add_child(_repairs)
	_repairs.setup(_push_notice)
	_me = _me_mark("places_repairs", _me)
	# The two panels over the running game: graphics options (left) and debug readouts (right). AltGr
	# may take the pointer unless something already holds the input (typing in the chat, a menu); the
	# pause menu hides them.
	#
	# Not in VR, nor the play hints, nor the speaker and microphone buttons: the HUD is a panel floating
	# before the eyes there, and these stood between them and the world (playtest 2026-11-22) -- the
	# keys of the moment name pad buttons a headset's player does not read on a pad, the AltGr pointer
	# has no mouse, and the speaker and the microphone keep their keys.
	if player.vr_rig == null:
		var can_take_pointer := func() -> bool: return not _input_locked()
		var graphics : OverlayPanel = GraphicsOverlay.in_game()
		for panel: OverlayPanel in [graphics, DevOverlay.create(player,
				player.puppet.get_node_or_null("CharacterAnimator"), func() -> Dictionary: return _surface_info,
				_driven_vehicle, _star_map)]:
			_screens_root().add_child(panel.setup(can_take_pointer, _menu_open))
		# The level designers' kit (LdClient): the zapette, its wheel, strip and panel — only ever usable in
		# the sandbox with the role, and not built at all where the level-design tool is off (prod).
		if Globals.is_dev_tool_enabled(LdRules.TOOL):
			_ld = LdClient.new()
			_ld.name = "LdClient"
			player.add_child(_ld)
			_ld.setup(player, player.camera, player.get_node("UserInterface"), can_take_pointer, _menu_open)
		# Play hints (left, under the chat): the keys of the moment, each gone once learnt. Steps aside for
		# the graphics panel.
		var hints := PlayHintsPanel.new()
		hints.hidden_rule = _modal_open
		player.get_node("UserInterface").add_child(hints)
		if player.direct_chat != null:
			hints.place_under(player.direct_chat)
		hints.avoid(graphics, GraphicsOverlay.WIDTH_PX)
	else:
		var audio: Control = player.get_node_or_null(^"UserInterface/HUD/Control/AudioContainer")
		if audio != null:
			audio.hide()
	_me = _me_mark("overlays", _me)
	_offer_play_hints()
	_me = _me_mark("hints", _me)
	# The interaction prompt in a frame beside the crosshair, a line drawn to it from what it is about;
	# Settings > General can turn the frame off: the plain prompt, on a dark patch fitted to its width
	# so it reads over a bright ground.
	# In VR the prompt hangs over the target instead (VrPrompt): no frame, no patch, no line in the HUD.
	if player.vr_rig == null:
		var hud : Control = player.interact_label.get_parent()
		var shade : ColorRect = PROMPT_SHADE.new()
		hud.add_child(shade)
		hud.move_child(shade, 0)  # under the rest of the HUD
		shade.follow(player.interact_label)
		var leader : Control = PROMPT_LEADER.new()
		hud.add_child(leader)
		hud.move_child(leader, player.interact_label.get_index())  # under the prompt it draws the line to
		leader.follow(player.interact_label, player.camera, player.interact_ray, shade)
		leader.target_rule = _prompt_target

	_me = _me_mark("prompt", _me)
	player.global_position = player.spawn_position
	player.look_at(player.global_transform.origin + Vector3.FORWARD, player.spawn_up)

	player.position = player.spawn_position
	player.global_transform = Globals.align_with_y(player.global_transform, player.spawn_up)

	player.client_uuid = Globals.player_uuid
	player.set_meta("client_uuid", Globals.player_uuid)

	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	player.camera.current = true

	player.camera.make_current()
	# Client-only sun, atmosphere and moons around the player (see ClientSky).
	var sun := ClientSky.attach(player)
	(player.get_node(^"RayLight") as ClientSky.RayLightScript).tell = _notifications.inform
	_me = _me_mark("sky", _me)
	# Client-only orientation gizmos: labelled markers pointing at the star and each planet/moon,
	# toggled from Settings > General (off by default). Parented UNDER the camera so the markers live
	# in camera-local coordinates and don't swim at astronomic distances.
	var gizmos := CelestialGizmos.new()
	gizmos.name = "CelestialGizmos"
	gizmos.player = player
	player.camera.add_child(gizmos)
	# Apply the saved field of view, and follow live changes from the settings menu.
	player.camera.fov = SettingsManager.get_fov()
	SettingsManager.fov_changed.connect(_on_fov_changed)
	_me = _me_mark("gizmos", _me)
	# our own name tag is never created (only remote players get one)
	player.interact_label.hide()
	player.connect_area_detect()
	# Show the "Spawning..." splash and let the world settle BEHIND it. up_direction is only refreshed by
	# _process (which runs once active), and the gravity up steadies over a few frames after spawn — the body
	# orientation + day/night follow it. The splash (a CanvasLayer at layer 100) covers that settle, so there's
	# no visible day->night + camera-tilt snap once it lifts. The body is active (its _process orients it and
	# moves the sun) but the player's hands are off until the splash lifts (_arriving): no getting up from the
	# bed and walking out under the splash, onto a ground not drawn yet.
	_me = _me_mark("tail", _me)
	var loading := get_tree().root.get_node_or_null("Loading")
	LoadingSplash.say(get_tree(), "%%HUD_SPAWNING")
	LoadingSplash.progress(get_tree(), 0.6)

	player.update_last_basis()
	_arriving = true
	player.active = true  # _process starts orienting the body + updating the sun

	# Hold the splash a short minimum, then until every step of the arrival is done (spawn_steps): the zone
	# entry built, the body in the posture the server holds (woken up in bed: the bed's interior came), the
	# ground under us drawn with its textures, its pipelines compiled, the sun settled. Capped (SpawnReadiness.
	# MAX_S) so a stuck service never locks a player out.
	var net: Node = NetworkOrchestrator.network_agent
	var pipelines := PipelineMarker.new("spawn")
	var steps := spawn_steps(net, sun, pipelines)
	steps.poll(0.0)
	while not steps.ready_to_lift():
		LoadingSplash.status(get_tree(), steps.current_text(), steps.current_detail())
		await get_tree().process_frame
		steps.poll(get_process_delta_time())
		var shown: float = maxf(steps.fraction(), _terrain_built())
		LoadingSplash.progress(get_tree(), 0.6 + 0.4 * maxf(shown, steps.waited() / SpawnReadiness.MAX_S))

	pipelines.release()
	if loading != null:
		loading.queue_free()
	_arriving = false
	if steps.timed_out() and _notifications != null:
		_notifications.inform(tr("%%LOADING_STILL_STREAMING"))
	print("[PlayerClient] spawn splash lifted after %.1f s%s (%d zone events still to build, posture %s; held by: %s)" % [
			steps.waited(), " (timed out: %s)" % ", ".join(PackedStringArray(steps.pending())) if steps.timed_out() else "",
			net.backlog_size() if is_instance_valid(net) and net.has_method("backlog_size") else -1,
			("in bed" if is_instance_valid(player.lying_on) else ("bed not found" if _bed_pending else "standing"))
			if _posture_known else "not told", steps.held_report()])

	# The world is on screen: from here the music follows where this player is.
	MusicDirector.follow(player)

## What the spawn splash waits for, in the order the player reads it (SpawnReadiness). [param net] is the
## network agent (its zone entry backlog), [param sun] our sun light (its day/night settled), [param pipelines]
## the wait for the ground's pipelines (started once the ground is drawn; the caller releases it).
func spawn_steps(net: Node, sun: PlayerSunLight, pipelines: PipelineMarker) -> SpawnReadiness:
	var steps := SpawnReadiness.new()
	var backlog := func() -> int:
		return net.backlog_size() if is_instance_valid(net) and net.has_method("backlog_size") else 0
	steps.add(&"zone", "%%LOADING_NETWORK", func() -> bool: return backlog.call() > 0,
		func() -> String: return str(backlog.call()))
	steps.add(&"gravity", "%%LOADING_GRAVITY", func() -> bool: return player.get_current_gravity_parent() == null)
	steps.add(&"posture", "%%LOADING_POSTURE", func() -> bool: return not _posture_known)
	steps.add(&"bed", "%%LOADING_HOME", func() -> bool: return _bed_pending)
	steps.add(&"terrain", "%%LOADING_TERRAIN", func() -> bool: return not _ground_drawn(),
		func() -> String: return _terrain().built_text() if _terrain() != null else "")
	steps.add(&"textures", "%%LOADING_TEXTURES", func() -> bool: return not _ground_textured())
	steps.add(&"shaders", "%%LOADING_SHADERS", func() -> bool:
		# Asked once the ground is drawn: its pipelines were queued by the render that met it.
		if not pipelines.started() and _ground_drawn():
			pipelines.start()
		return not pipelines.done())
	steps.add(&"sun", "%%LOADING_LIGHTS", func() -> bool:
		var held: bool = is_instance_valid(player.lying_on) or is_instance_valid(player._seat_node)
		return is_instance_valid(sun) and not SpawnReadiness.light_settled(sun.settled, sun.up_settled, held))
	return steps


## The terrain of the planet we stand on, null off a planet.
func _terrain() -> PlanetTerrain:
	var planet : Planet = Planet.of(player)
	return planet.planet_terrain if planet != null else null


## Whether the ground under us is on screen (PlanetTerrain.ground_ready_at); true off a planet.
func _ground_drawn() -> bool:
	var terrain := _terrain()
	if terrain == null:
		return true
	var planet : Planet = Planet.of(player)
	var up: Vector3 = planet.global_transform.basis.inverse() * (player.global_position - planet.global_position)
	return terrain.ground_ready_at(up.normalized())


## Whether the ground under us wears its textures (PlanetTerrain.ground_textures_ready); true off a planet.
func _ground_textured() -> bool:
	var terrain := _terrain()
	return terrain == null or terrain.ground_textures_ready()


## How much of the ground asked for is on screen (0..1), for the splash's bar.
func _terrain_built() -> float:
	var terrain := _terrain()
	return terrain.built_fraction() if terrain != null else 0.0


## Per-frame client work: REMOTE avatar interpolation + name tag, or the OWNER's seat ride / camera /
## HUD prompts / mouse capture / input sampling. Runs on this role's own child node, so the engine
## calls it only on a client (never the dedicated server). Reaches the shared body through `player`.
func _process(_delta: float) -> void:
	_drop_tool_prompt_shown = false  # said again below, on foot; seated or lying it must not linger
	if player.remote_player:
		_lod_elapsed += _delta
		if _lod_elapsed >= REMOTE_LOD_INTERVAL:
			_lod_elapsed = 0.0
			_refresh_remote_lod()
		var dt: float = _half_rate.due(_delta)  # far avatar: every other frame, with both frames' time
		if dt < 0.0:
			return
		_sample_locomotion(dt)  # one shared computation for the footsteps AND the puppet animator
		_splash.update(player, dt, BODY_SIZE, 0.0)
		_update_footsteps(dt)  # remote avatars too: everyone hears everyone walk
		_update_thruster(player.thrusting, dt)
		player._interp.update(player, dt)  # entity interpolation: glide between server updates
		if player.crate_gesture != null:
			player.crate_gesture.moved()
		_sit_remote()
		_update_name_tag()
		return
	_update_controls_help(_delta)
	_update_god_mode_label()
	_sample_locomotion(_delta)
	_splash.update(player, _delta, BODY_SIZE, 0.0)
	_update_footsteps(_delta)
	# The owner's own keys start the hiss with the press; the server's state adds the brake (it alone
	# knows whether there is motion left to cancel) and wins if a key is refused.
	# God mode is the dev flight, not EVA: no thrusters (the server says the same to everyone else).
	_update_thruster(player.thrusting or (player.floating and not _in_god_mode()
			and not is_instance_valid(player._seat_node)
			and (player.input_direction != Vector2.ZERO or _vertical_sent != 0.0 or _roll_sent)), _delta)
	_weather_listener_of().buried = _places.buried() if _places != null else 0.0
	_weather_listener_of().update(_delta)
	_keep_camera_ours()  # same reason: a seated driver can lose the view too
	_keep_seat_true(_delta)  # the seat the server has us in, never one that left the game
	# Seated in a vehicle: ride the seat HERE, in sync with the vehicle's own _process
	# interpolation, so the camera stays glued to the (smoothly moving) cabin — no jitter/blur.
	if is_instance_valid(player._seat_node):
		var seated_focus: bool = _ui_focus()
		_apply_cursor_mode(seated_focus)  # a panel opened at the wheel needs the pointer, same as on foot
		if not seated_focus:
			player.mouse_motion += _stick_look(_delta, _flying_ship())  # free look at the wheel, from the stick too
		if _flying_ship():
			_update_flight_view(seated_focus, _delta)
		player._ride_seat(player._seat_node)
		_update_cab_screen(player._seat_node.vehicle() if player._seat_node.has_method("vehicle") else null)
		var seated_gravity: Area3D = player.get_current_gravity_parent()
		if seated_gravity != null:
			_refresh_up_direction(seated_gravity)  # the sunlight follows the drive
		_replicate_look()  # seated: the body is locked, so send pitch+yaw for the remote head-look
		# Seated: clear the on-foot prompts, but still let a driver/passenger close (or reopen) a door by
		# LOOKING at its handle — the handle rides the door now, so aiming works open or closed.
		player.interact_label.hide()
		player.interact_label.modulate = Color.WHITE  # no fit / remove / refusal tint carried from on foot
		var seated_handle = _aimed_door_handle()
		if seated_handle != null:
			player.interact_label.text = _door_prompt(seated_handle)
			player.interact_label.show()
		elif _cab != null and _cab.aimed():
			player.interact_label.text = _prompt(&"action", _cab.prompt_text())  # what F switches it to
			player.interact_label.show()
		# Seated, the crosshair points at screens too: a console beside the truck, a dispenser from the
		# passenger seat. It only ever pointed -- the view stays the player's, the mouse stays captured --
		# so "driving with a freed mouse", the reason seats once dropped screens, no longer holds.
		_point_screen(seated_focus)
		_share_screen_view(_delta)
		return
	_update_cab_screen(null)  # on foot: no cab screen, the chart goes home
	if not is_instance_valid(player.lying_on) and _bed_pending:
		_lie_on(_own_bed())  # woken up in bed on arrival: the bed's interior may come a few frames after
	# Lying on a bed: ride it like a seat (free look from the pillow). What the pillow reaches is used as
	# on foot -- the lamp, the switch by the bed; aimed at nothing else, the action key gets up, said
	# without a line, as dropping a load is (_prompt_target).
	if is_instance_valid(player.lying_on):
		# This path returns early like the seated one, and it too skipped the cursor: a form opened from
		# the bed (the bug report, on waking up) had no pointer to click it with (playtest 2026-11-20).
		var lying_focus: bool = _ui_focus()
		_apply_cursor_mode(lying_focus)
		if not lying_focus:
			player.mouse_motion += _stick_look(_delta)
		player._ride_bed(player.lying_on)
		_replicate_look()
		var within_reach: Interactable = _aimed_from_bed()
		player.interact_label.modulate = Color.WHITE
		player.interact_label.text = _prompt(&"action",
				tr(within_reach.label if within_reach != null else "%%HUD_BED_GET_UP"))
		player.interact_label.show()
		return
	# On foot: smooth our server-driven position (no client prediction yet) — position only, so
	# the mouse look stays immediate.
	player._interp.update_position(player, _delta, player.input_direction != Vector2.ZERO)
	if player.crate_gesture != null:
		player.crate_gesture.moved()
	# Now that the body is where it is drawn this frame: the eye out of the walls, from the server's
	# position when the glide led the body into one (see CharacterAnimator.keep_eye_out_of_walls).
	if _animator != null:
		var server_at: Vector3 = player.global_position
		if player._interp.has_target() and player.get_parent() is Node3D:
			server_at = (player.get_parent() as Node3D).to_global(player._interp.lead_target(false))
		_animator.keep_eye_out_of_walls(server_at)
	if player.move_probe != null:
		if player.camera_pivot != null:
			player.move_probe.on_camera(player.camera_pivot.position, player.input_direction != Vector2.ZERO)
		for line: String in player.move_probe.on_frame(player.position, _delta,
				player.input_direction != Vector2.ZERO, Time.get_ticks_usec()):
			print(line)
	if !player.active:
		player.interact_label.hide()
		# Not in control yet (the arrival's splash), and still a form can be up: the bug report is offered
		# over the loading screen. It gets the pointer; nothing is captured here otherwise.
		if _modal_open():
			_apply_cursor_mode(true)
		return

	# Free the mouse + freeze the camera whenever the player isn't in direct control: focused on a
	# 3D screen, the spawn wheel, OR the pause menu is open. Otherwise capture the mouse and move the
	# camera. (Without the pause case, this would re-capture every frame and hide the menu cursor.)
	var ui_focus: bool = _ui_focus()
	if not ui_focus:
		player.mouse_motion += _stick_look(_delta)

	# Mining (aim, perforation, head sync) runs in the MiningTool — but ONLY while in direct control, so
	# you can't aim or drill while a menu/wheel is up (its polled input would otherwise fire while paused,
	# and a held click would keep the tool engaged). Entering a menu cancels any in-progress action.
	# The crosshair on a 3D screen points at it (_point_screen): its click is the screen's, not the tool's.
	var pointing: bool = _point_screen(ui_focus)
	_share_screen_view(_delta)
	if ui_focus or pointing:
		player.mining_tool.cancel()
	else:
		player.mining_tool.update_local(_delta)
		if player.mining_tool.is_aiming:
			player.mouse_motion *= player.mining_tool.aim_sensitivity_factor
		if player.mining_tool.is_perforating:
			player.mouse_motion = Vector2.ZERO  # mouse frozen during perforation

	_apply_cursor_mode(ui_focus)
	if not ui_focus:
		_handle_camera_motion()
	else:
		_replicate_look()  # a panel holds the view, but the wrist gesture turns it to the DataPad: send it


	player.interact_label.hide()
	# White, but for a vehicle part: fitting it in green, taking it off in yellow, a refusal in red.
	player.interact_label.modulate = Color.WHITE
	player.can_interact = false
	# An Interactable under the crosshair (a console) says what `action` will do to it. The press itself is
	# handled with every other use of `action` (_unhandled_input), where it takes priority.
	var console: Interactable = _aimed_interactable()
	if console != null:
		player.interact_label.text = _prompt(&"action", tr(console.label))
		player.interact_label.show()
		player.can_interact = true
	elif player._carry_prompt != "intrude":
		# One that is not ours (a neighbour's door): still shown, in red, saying so. Pressed once, what a second
		# press does is said instead (below).
		var refused: Interactable = player.interact_ray.get_collider() as Interactable \
				if player.interact_ray.is_colliding() else null
		if refused != null and refused.refusal(player) != "" and _seen(refused):
			player.interact_label.text = tr(refused.refusal(player))
			player.interact_label.modulate = Color(1.0, 0.35, 0.3)
			player.interact_label.show()

	# Looking at a door handle, FROM the boarding zone (on foot) or while seated: `action` opens/closes it.
	# Priority over the seat prompt, so aiming at the handle in the zone shows the door action.
	# A handle is offered wherever it can be SEEN, not only where a seat happens to be. The seat
	# test that used to gate this was written for cab doors, which always sit beside one — and it
	# silently made every other hatch on a vehicle impossible to aim at, whatever the size or the
	# placement of its box. Priority over the seat prompt is kept by ORDER: this block runs first,
	# so aiming at a handle inside a seat zone still shows the door action.
	if not player.interact_label.visible:
		var aimed_handle = _aimed_door_handle()
		if aimed_handle != null:
			player.interact_label.text = _door_prompt(aimed_handle)
			player.interact_label.show()

	# Looking at a seat (on foot): board, or say it's taken. Behind a shut door it says nothing: the
	# door's handle offers to open it (above), and a second prompt telling to aim at the handle only
	# repeated it (playtest 2026-10-23).
	var aimed_seat: VehicleSeat = _aimed_seat() if not player.interact_label.visible else null
	if aimed_seat != null:
		var shown: bool = true
		if _seat_is_taken(aimed_seat):
			player.interact_label.text = tr("%%HUD_SEAT_TAKEN")
		elif player._owner_carrying:
			# Before the door check on purpose: hands full, the seat is refused whatever the door.
			player.interact_label.text = (InputLabel.escape(tr("%%HUD_HANDS_FULL"))
					% InputLabel.rich_for_action(&"action", PROMPT_ICON_PX))
		elif _seat_door_open(aimed_seat):
			var seat_words: String = aimed_seat.prompt_key if aimed_seat.prompt_key != "" else (
					"%%HUD_SEAT_DRIVER" if aimed_seat.is_driver_seat() else "%%HUD_SEAT_PASSENGER")
			player.interact_label.text = _prompt(&"action", tr(seat_words))
		else:
			shown = false  # behind a shut door: the handle says it
		player.interact_label.visible = shown

	# Carry/drop prompt (no other prompt showing). The SERVER decides it (it owns the collisions
	# and re-checks reachability + line of sight) and replicates _carry_prompt; we only display.
	if not player.interact_label.visible:
		if player._carry_prompt == "drop":
			player.interact_label.text = _prompt(&"action", tr("%%HUD_DROP"))
			player.interact_label.show()
		elif player._carry_prompt == "install":
			# dropping here bolts the part into a vehicle bay
			player.interact_label.text = _prompt(&"action", tr("%%HUD_FIT"))
			player.interact_label.modulate = SettingsStyle.GOOD_COLOR
			player.interact_label.show()
		elif player._carry_prompt == "cargo":
			# dropping here loads it onto the truck (sticks)
			player.interact_label.text = _prompt(&"action", tr("%%HUD_CARGO"))
			player.interact_label.show()
		elif player._carry_prompt == "shelf_full":
			# A warehouse that buys no more of what we hold: no key to press, only why -- in red.
			player.interact_label.text = tr("%%HUD_WAREHOUSE_FULL")
			player.interact_label.modulate = SettingsStyle.ALERT_COLOR
			player.interact_label.show()
		elif player._carry_prompt == "carry":
			# Name what you are about to pick up when the prop knows its own name. The server
			# decided WHETHER we can carry it; what it is called is on the object in front of us,
			# so saying it costs nothing on the wire.
			var aimed = player._aimed_carriable()
			var what: String = ""
			if aimed != null and aimed.has_method("part_name"):
				what = str(aimed.part_name())
			if aimed is VehicleComponent and (aimed as VehicleComponent).is_fitted():
				# Bolted into a vehicle: carrying it takes it OFF the vehicle — said so, in yellow.
				player.interact_label.text = _prompt(&"action", tr("%%HUD_REMOVE_NAMED") % what)
				player.interact_label.modulate = SettingsStyle.FAIR_COLOR
			elif aimed != null and CrateContent.is_stolen(aimed.get("content")):
				# Selling it is an offence: whoever takes it in good faith is told.
				player.interact_label.text = _prompt(&"action", tr("%%HUD_CARRY_STOLEN"))
				player.interact_label.modulate = SettingsStyle.FAIR_COLOR
			else:
				player.interact_label.text = _prompt(&"action",
						tr("%%HUD_CARRY_NAMED") % what if what != "" else tr("%%HUD_CARRY"))
			player.interact_label.show()
		elif player._carry_prompt in THEFT_PROMPTS:
			# Somebody else's: taking it is a theft, said before the press that does it.
			player.interact_label.text = _prompt(&"action", tr(THEFT_PROMPTS[player._carry_prompt]))
			player.interact_label.modulate = SettingsStyle.ALERT_COLOR
			player.interact_label.show()
		elif player._carry_prompt == "locked":
			# A part of a running vehicle: no key to press, only why — in red, it is a refusal.
			player.interact_label.text = tr("%%HUD_PART_ENGINE_RUNNING")
			player.interact_label.modulate = SettingsStyle.ALERT_COLOR
			player.interact_label.show()
		elif player._carry_prompt == "take":
			# A mining tool on the ground: `action` puts it in the kit, not in the arms.
			var tool = player._aimed_carriable()
			var tool_name: String = str(tool.part_name()) if tool != null and tool.has_method("part_name") else ""
			player.interact_label.text = _prompt(&"action", tr("%%HUD_TAKE_NAMED") % tool_name)
			player.interact_label.modulate = SettingsStyle.GOOD_COLOR
			player.interact_label.show()
		elif player._carry_prompt == "tool_owned":
			var owned = player._aimed_carriable()
			player.interact_label.text = tr("%%HUD_WRENCH_OWNED" if owned is ToolProp and owned.kind == ToolProp.REPAIR
					else "%%HUD_TOOL_OWNED")
			player.interact_label.modulate = SettingsStyle.ALERT_COLOR
			player.interact_label.show()
		elif player._carry_prompt == "drop_tool" and player._aimed_carriable() == null:
			# Only with nothing to take under the crosshair, as the server decides it: its word is a
			# tenth of a second late, and the look reaching an object showed "put the tool down" with
			# a line to that object for an instant (playtest 2026-11-10).
			player.interact_label.text = _prompt(&"action", tr("%%HUD_DROP_TOOL"))
			player.interact_label.show()
			_drop_tool_prompt_shown = true
		elif player._carry_prompt == "stand":
			# Crouched or prone at a vehicle part: no key to press, only why — a part is fitted or
			# taken out standing.
			player.interact_label.text = tr("%%HUD_PART_STAND_UP")
			player.interact_label.modulate = SettingsStyle.ALERT_COLOR
			player.interact_label.show()

	# Someone of the village's crowd: they can be talked to.
	if not player.interact_label.visible and not player._owner_carrying and not _chat_writing() \
			and _show_talk_prompt():
		player.interact_label.show()

	# A refusal just said (_flash_prompt), where the prompts are, while nothing else is to be said.
	if not player.interact_label.visible and Time.get_ticks_msec() < _flash_until_ms:
		player.interact_label.text = _flash_text
		player.interact_label.modulate = SettingsStyle.ALERT_COLOR
		player.interact_label.show()

	# The DataPad up on the wrist (F3, F2): no prompt over it, nothing in the world is to be used meanwhile
	# (playtest 2026-11-09: a truck bed's "carry" showed through the tablet).
	if _wrist != null and _wrist.is_up():
		player.interact_label.hide()
		player.can_interact = false

	var dir_vect = Vector3.ZERO


	if not _input_locked():  # covers the pause menu, an open wheel AND the chat (see _input_locked)
		dir_vect = Input.get_vector(player.MOVE_LEFT, player.MOVE_RIGHT, player.MOVE_FORWARD, player.MOVE_BACK)

	if dir_vect:
		player.input_direction = dir_vect
	else:
		player.input_direction = Vector2.ZERO

	# send move_direction
	# if input_direction != client_last_input_direction or global_rotation != client_last_global_rotation:
	# 	client_last_input_direction = input_direction
	# 	client_last_global_rotation = global_rotation
	# 	emit_signal("hs_client_action_move", input_direction, global_rotation)
	player.update_last_basis()

## Fixed-step OWNER input sampling: relay drive input while seated, else sample walking input and
## emit the move only on change. Runs on this role's own child node → only on a client (never the
## server); the remote guard keeps a replicated avatar from sampling local input.
func _physics_process(delta: float) -> void:
	# BEFORE the remote guard, and here rather than with the footsteps: a ray needs
	# direct_space_state, which only exists during a physics frame — _process gets null and every
	# probe silently answered "unknown". And remote avatars need it too: everyone hears everyone walk.
	_sample_surface(delta)
	if player.remote_player: return
	_weather_listener_of().sample_shelter(delta)
	# CLIENT-OWNER: the seated camera ride is done in _process; here we only relay drive input.
	if is_instance_valid(player._seat_node):
		# Seated: relay drive input (driver only) and skip walking. When input is locked (pause menu,
		# chat, the system chart) the truck must receive NEUTRAL, not the last throttle we sent -- else
		# the keys pressed under an open panel would keep driving it.
		if player._seat_is_driver:
			var locked: bool = _input_locked()
			if _flying_ship():
				# A ship also goes neutral under an overlay panel that holds the pointer (AltGr over the
				# graphics options): its view is frozen then (_update_flight_view), its keys are the panel's.
				locked = locked or _ui_focus()
			_send_drive_input(locked)
			if not _flying_ship():  # a ship has no hand brake: its Space is "up"
				_update_handbrake_input(delta, locked)
		return
	if !player.active: return

	if is_instance_valid(player.lying_on):
		return  # lying on a bed: the server rides the body, nothing to walk
	# Pause menu or a radial wheel is open: the owner is not in direct control -> don't move or act.
	# We still fall through so input_direction becomes ZERO and a single "stop" is emitted to the server.
	var input_locked: bool = _input_locked()
	var dir_vect = Vector3.ZERO


	if not input_locked:  # covers the pause menu, an open wheel AND the chat (see _input_locked)
		dir_vect = Input.get_vector(player.MOVE_LEFT, player.MOVE_RIGHT, player.MOVE_FORWARD, player.MOVE_BACK)

	if dir_vect:
		player.input_direction = dir_vect
		if EmoteCatalog.walks_at(player.emote_key) > 0.0:
			player.emote_key = ""  # a step of our own ends an emote that walks: we see it before the server says so
		if player.crate_gesture != null:
			player.crate_gesture.cut()  # ... and a crate lifted, or laid, with the whole body
	else:
		player.input_direction = Vector2.ZERO
	# send move_direction
	# Send the body's LOCAL rotation (relative to the planet), not global: the planet spins on the client
	# but is static on the server, so a world-frame rotation would be applied in the wrong frame and tilt
	# the body. Local rotation is frame-invariant — same convention as the local position above.
	var short_rotation = snapped(player.rotation, Vector3(0.0001, 0.0001, 0.0001))
	if player.input_direction != player.client_last_input_direction or short_rotation != player.client_last_global_rotation:
		player.client_last_input_direction = player.input_direction
		player.client_last_global_rotation = short_rotation
		player.emit_signal("hs_client_action_move", player.input_direction, short_rotation)
	player.update_last_basis()

	# Sprint (Shift held) is server-authoritative: send only when it changes (replicate what changes).
	var sprint_held: bool = Input.is_action_pressed(player.SPRINT) and not input_locked
	if sprint_held != _sprint_sent:
		_sprint_sent = sprint_held
		player.client_send_action_to_server({"action": "sprint", "held": sprint_held})
	# strafe_up / strafe_down (Space / Ctrl by default), sent on change like the sprint. The server only
	# reads it while weightless; on the ground Space is still the jump.
	# Through AltGr: Windows sends AltGr with a fake Ctrl, which read as strafe_down and sank the EVA body.
	var vertical: float = 0.0 if input_locked else AltGr.axis("strafe_down", "strafe_up")
	if vertical != _vertical_sent:
		_vertical_sent = vertical
		player.client_send_action_to_server({"action": "thrust_vertical", "value": vertical})
	# eva_stabilize (X by default): the weightless brake, held. Same wire, same rule.
	var stabilize: bool = Input.is_action_pressed("eva_stabilize") and not input_locked
	if stabilize != _stabilize_sent:
		_stabilize_sent = stabilize
		player.client_send_action_to_server({"action": "eva_stabilize", "held": stabilize})
	# roll_left / roll_right (A / E): the roll is turned here (_update_roll); the server only needs to know
	# the thrusters fire, so that everyone else hears them. Same wire, same rule.
	var rolling: bool = not input_locked and Input.get_axis("roll_left", "roll_right") != 0.0
	if rolling != _roll_sent:
		_roll_sent = rolling
		player.client_send_action_to_server({"action": "thrust_roll", "held": rolling})

	# Crouch / prone are TOGGLES, server-authoritative: each press cycles standing <-> that stance. The
	# server owns `stance`; we only request the change (from the last echoed value) and apply the reply.
	# Not while the level designer's zapette is out: its Ctrl+Z (undo) is also prone's Z, and building
	# lay the body down at every undo (Mapper, 2026-11-30).
	if not input_locked and not (_ld != null and _ld.tool_out()):
		if Input.is_action_just_pressed("crouch"):
			player.client_send_action_to_server({"action": "stance", "value": 0 if player.stance == 1 else 1})
		elif Input.is_action_just_pressed("prone"):
			player.client_send_action_to_server({"action": "stance", "value": 0 if player.stance == 2 else 2})

## Owner: send our driving input to the server (only when it changes; the server holds it).
## `locked` means a panel owns the keyboard: we then send neutral, so nothing typed under it drives.
func _send_drive_input(locked: bool) -> void:
	if _flying_ship():
		_send_flight_input(locked)
		return
	# The vehicle's own actions, not the walk's: a pad player rebinds them to the triggers alone.
	var throttle: float = 0.0 if locked else Input.get_axis("vehicle_decelerate", "vehicle_accelerate")
	var steer: float = 0.0 if locked else Input.get_axis("move_right", "move_left")
	var braking: bool = false if locked else Input.is_action_pressed("brake")
	if throttle == player._last_throttle and steer == player._last_steer and braking == player._last_brake:
		return
	player._last_throttle = throttle
	player._last_steer = steer
	player._last_brake = braking
	_send_vehicle_action("vehicle_input", {"throttle": throttle, "steer": steer, "brake": braking})


## Whether we sit at the controls of a ship (a vehicle that takes a flight input, Spaceship).
func _flying_ship() -> bool:
	return player._seat_is_driver and is_instance_valid(player._seat_vehicle_node) \
			and player._seat_vehicle_node.has_method("set_flight_input")


## What the mouse does at a ship's controls: FROZEN while a panel has the pointer ([param ui_focus]: the
## DataPad, the chart, the chat, the menu...), whatever else is held; FREE while `aim` is held
## ([param aiming]); else STEER. Pure.
static func flight_view(ui_focus: bool, aiming: bool) -> FlightView:
	if ui_focus:
		return FlightView.FROZEN
	return FlightView.FREE if aiming else FlightView.STEER


## Owner, at a ship's controls, each render frame. The look steers the SHIP (pitch / yaw, sent by
## _send_flight_input), not the view: the view stays straight ahead, through the windshield. Holding `aim`
## (right click) frees the view instead -- the seat's own free look -- and the ship keeps its course;
## released, the view swings back ahead (the user, 2026-11-26: "libérer la vue quand assis").
## A panel open freezes all of it, the view included: the DataPad aims the camera at the wrist itself
## (WristDatapad._look_at / _set_look), and the swing back ahead used to pull the camera off the screen
## every frame -- the tablet drawn beside where the cursor's ray met it, its clicks lost. Nothing gathered
## meanwhile is kept, so closing the panel does not jerk the ship.
func _update_flight_view(ui_focus: bool, delta: float) -> void:
	var mode: FlightView = flight_view(ui_focus, Input.is_action_pressed(&"ship_free_look"))
	if mode == FlightView.FROZEN or _flight_was_frozen:
		# Under the panel, and on the first frame back (the cursor's re-capture is not a look).
		_flight_look = Vector2.ZERO
		_flight_look_rate = Vector2.ZERO
		_flight_look_usec = Time.get_ticks_usec()
		player.mouse_motion = Vector2.ZERO
		_flight_was_frozen = mode == FlightView.FROZEN
		return
	if mode == FlightView.FREE:
		_flight_look = Vector2.ZERO  # _ride_seat turns the view with the mouse
		return
	_flight_look += player.mouse_motion
	player.mouse_motion = Vector2.ZERO
	player.camera_pivot.rotation = player.camera_pivot.rotation.lerp(Vector3.ZERO,
			clampf(FLIGHT_VIEW_RETURN * delta, 0.0, 1.0))


## Owner, at a ship's controls: the same "vehicle_input" message as the truck's, with the six flight axes
## (Spaceship.flight_input) -- the ship's own keys (ship_forward / ship_back, ship_strafe_*, ship_up /
## ship_down, ship_roll_*), pitch and yaw from the mouse look (and the right stick, _stick_look) gathered
## since the last tick -- and the brake on ship_brake. Sent on change.
func _send_flight_input(locked: bool) -> void:
	# The look is gathered per RENDER frame, read per physics tick: turned into a rate once per new render
	# frame, over the time it covers, and kept for the other ticks of the same frame. Read raw, a tick with
	# no frame before it read "mouse still" and the turn stuttered on and off at low frame rates.
	var frame: int = Engine.get_process_frames()
	if frame != _flight_look_frame:
		var now: int = Time.get_ticks_usec()
		var tick: float = get_physics_process_delta_time()
		var elapsed: float = clampf(float(now - _flight_look_usec) / 1000000.0, tick, 0.1)
		_flight_look_rate = _flight_look / elapsed
		_flight_look = Vector2.ZERO
		_flight_look_frame = frame
		_flight_look_usec = now
	var look: Vector2 = Vector2.ZERO if locked else _flight_look_rate
	var input: Dictionary = flight_axes(look * player.camera_sensitivity * SHIP_MOUSE_GAIN, locked)
	if input == _flight_sent:
		return
	_flight_sent = input
	_send_vehicle_action("vehicle_input", input)


## The flight input of this tick from the keys and [param look] (mouse look already scaled to axis units:
## x > 0 = turn left, y > 0 = nose up, as player.mouse_motion reads), every axis rounded to SHIP_AXIS_STEP.
## All neutral when [param locked].
static func flight_axes(look: Vector2, locked: bool) -> Dictionary:
	if locked:
		return {"throttle": 0.0, "strafe": 0.0, "lift": 0.0, "roll": 0.0, "pitch": 0.0, "yaw": 0.0, "brake": false}
	var axes: Dictionary = {
		"throttle": Input.get_axis("ship_back", "ship_forward"),
		"strafe": Input.get_axis("ship_strafe_left", "ship_strafe_right"),
		# Through AltGr, as the EVA's: Windows sends AltGr with a fake Ctrl, which would read as "down".
		"lift": AltGr.axis("ship_down", "ship_up"),
		"roll": Input.get_axis("ship_roll_left", "ship_roll_right"),
		"pitch": look.y,
		"yaw": -look.x,
	}
	for axis: String in axes:
		axes[axis] = snappedf(clampf(float(axes[axis]), -1.0, 1.0), SHIP_AXIS_STEP)
	axes["brake"] = Input.is_action_pressed("ship_brake")
	return axes

## Driver: a long press on the brake key at low speed toggles the hand brake (once per hold).
func _update_handbrake_input(delta: float, locked: bool) -> void:
	if locked or not Input.is_action_pressed("brake"):
		player._space_held_time = 0.0
		player._handbrake_sent = false
		return
	player._space_held_time += delta
	if player._handbrake_sent or player._space_held_time < player.HANDBRAKE_HOLD_SECS:
		return
	var speed_kmh: float = 999.0
	if is_instance_valid(player._seat_vehicle_node) and player._seat_vehicle_node.has_method("get_display_speed_kmh"):
		speed_kmh = player._seat_vehicle_node.get_display_speed_kmh()
	if speed_kmh > player.HANDBRAKE_MAX_KMH:
		return
	player._handbrake_sent = true
	_send_vehicle_action("vehicle_handbrake")

## Driver: the horn is HELD, so both edges are sent and the server replicates the state (everyone
## around hears it). Two horns share the key: "vehicle_horn" (H) and "vehicle_horn_special" (Alt+H).
## The presses are matched exactly (exact_match), or Alt+H would fire the plain horn too. The release
## is matched loosely on purpose: letting go while Alt changed state must never leave the horn stuck.
func _send_horn_input(event: InputEvent) -> void:
	var special: bool = event.is_action_pressed("vehicle_horn_special", false, true)
	var pressed: bool = special or event.is_action_pressed("vehicle_horn", false, true)
	var released: bool = event.is_action_released("vehicle_horn") \
			or event.is_action_released("vehicle_horn_special")
	if not pressed and not released:
		return
	_send_vehicle_action("vehicle_horn", {"pressed": pressed, "special": special})


## Driver: the speed limiter and the cruise control, exclusive. T turns the limiter on/off, Ctrl+T
## the cruise control at the speed driven, the bare wheel steps whichever holds the speed. All are
## matched EXACTLY: Godot ignores modifiers otherwise, so Ctrl+T or Alt+T (the spawn wheel) would also
## toggle the limiter. Returns true when the event was ours, so the caller stops there — a wheel
## notch spent on the limiter must not also change the walk speed.
func _handle_limiter_input(event: InputEvent) -> bool:
	if event.is_action_pressed(_seat_key("vehicle_speed_limiter"), false, true):
		_send_vehicle_action("vehicle_limiter")
		return true
	if event.is_action_pressed(_seat_key("vehicle_cruise_control"), false, true):
		_send_vehicle_action("vehicle_cruise")
		return true
	var up: bool = event.is_action_pressed(_seat_key("vehicle_limiter_up"), false, true)
	if up or event.is_action_pressed(_seat_key("vehicle_limiter_down"), false, true):
		_send_vehicle_action("vehicle_limiter_step", {"dir": 1 if up else -1})
		return true
	return false


## The ship's own action for a seat control (SHIP_KEYS) while we sit in a ship, else [param action] as is:
## a ship shares no key with the truck, so each can be rebound alone (Settings > Controls > Ship).
func _seat_key(action: String) -> String:
	return str(SHIP_KEYS.get(action, action)) if _in_ship() else action


## Whether our seat, at the controls or not, is in a ship (a vehicle that takes a flight input, Spaceship).
func _in_ship() -> bool:
	return is_instance_valid(player._seat_vehicle_node) and player._seat_vehicle_node.has_method("set_flight_input")


## Every driving control goes to the vehicle of our seat; one place builds the message.
func _send_vehicle_action(action: String, extra: Dictionary = {}) -> void:
	var message: Dictionary = {"action": action, "target_uuid": player._seat_vehicle_uuid}
	message.merge(extra)
	player.client_send_action_to_server(message)


func _is_driving() -> bool:
	return player._seat_is_driver and player._seat_vehicle_uuid != ""

## The right stick, as the mouse motion it stands for this frame: the look actions, turning the view at
## STICK_LOOK_RATE pushed all the way. Squared, so a small push is a fine aim and a full one a turn.
## Through mouse_motion, the one road the view is turned by: aiming slows it and perforating holds it
## for the stick as for the mouse, and a carried crate tumbles under it the same way.
## [param ship]: at a ship's controls, the ship's own pitch and yaw actions instead of the walk's look.
func _stick_look(delta: float, ship: bool = false) -> Vector2:
	var stick: Vector2 = InputDevice.pad_vector(&"ship_yaw_left", &"ship_yaw_right", &"ship_pitch_up",
			&"ship_pitch_down") if ship else InputDevice.pad_vector(&"look_left", &"look_right", &"look_up", &"look_down")
	if stick == Vector2.ZERO:
		return Vector2.ZERO
	return -stick * stick.length() * (STICK_LOOK_RATE * delta / maxf(player.camera_sensitivity, 0.001))


## The local vertical, from the gravity that holds the body: away from a planet's centre, or a
## station's own up. Not only for walking: PlayerSunLight measures the star's height against it — the
## colour and strength of the sunlight — so it must follow the body seated too. Left to the on-foot
## path, it froze when the player sat down: the light kept the height the star had at boarding while
## the truck drove on or the clock ran, and jumped to the real one at the exit.
func _refresh_up_direction(parent_gravity_area: Area3D) -> void:
	if parent_gravity_area.gravity_point:
		player.up_direction = parent_gravity_area.global_position.direction_to(player.global_position)
	else:
		player.up_direction = parent_gravity_area.global_basis.y


## In god mode right now: asked for, and the server floats the body (it does in god mode). The second
## half keeps a lost toggle from leaving the wheel on the flight speed while walking.
func _in_god_mode() -> bool:
	return _god_mode and player.floating


## The god mode speed, top centre of the HUD, built once and shown only in flight. Our own body is
## hidden meanwhile: flying is looking, and arms and a torch in front of the lens only get in the way.
## On this client only — the others see the avatar as before.
func _build_god_mode_label() -> void:
	_god_mode_label = RichTextLabel.new()
	_god_mode_label.name = "GodModeSpeed"
	_god_mode_label.bbcode_enabled = true
	_god_mode_label.fit_content = true
	_god_mode_label.scroll_active = false
	_god_mode_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_god_mode_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_god_mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_god_mode_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_god_mode_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_god_mode_label.position.y = 24.0
	_god_mode_label.add_theme_font_size_override("normal_font_size", 22)
	_god_mode_label.add_theme_constant_override("outline_size", 6)
	_god_mode_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.8))
	_god_mode_label.visible = false
	player.interact_label.get_parent().add_child(_god_mode_label)


func _update_god_mode_label() -> void:
	if _god_mode_label == null:
		return
	var flying := _in_god_mode()
	# The body is hidden in flight, not while its wrist is up: the DataPad is worn on it, and F2/F3 zoomed
	# in on a screen that was not drawn (playtest 2026-10-21).
	var hidden: bool = flying and not (_wrist != null and _wrist.is_up())
	if player.puppet.visible == hidden:
		player.puppet.visible = not hidden
	_god_mode_label.visible = flying
	if _god_mode_label.visible:
		_god_mode_label.text = (InputLabel.escape(tr("%%HUD_GOD_MODE_SPEED") % GOD_MODE.speed_text(_god_mode_speed))
				+ "\n" + _prompt(&"god_mode_land", tr("%%HUD_GOD_MODE_LAND")))


## Owner camera + body orientation per frame: align to gravity (planet or 0g), apply the mouse look,
## and replicate the camera pitch ("head") to the server. Called from _process. Acts on the BODY, so
## the transform ops (global_basis / rotate_object_local) go through player, not this role node.
func _handle_camera_motion() -> void:
	var parent_gravity_area: Area3D = player.get_current_gravity_parent()

	# While carrying, holding the free-rotate button (middle mouse) makes the mouse tumble the CARRIED
	# object on all axes instead of moving the view (this is in addition to the wheel's single-axis
	# notch). Server-authoritative: we only stream the motion; the server owns the held body. Zero the
	# look for this frame so the camera stays put.
	var look: Vector2 = player.mouse_motion
	if player._owner_carrying and Input.is_action_pressed("carry_free_rotate"):
		if player.mouse_motion != Vector2.ZERO:
			player.client_send_action_to_server({
				"action": "carry_free_rotate",
				"dx": player.mouse_motion.x,
				"dy": player.mouse_motion.y,
			})
		look = Vector2.ZERO

	if parent_gravity_area:
		player._no_gravity_time = 0.0
		_roll_rate = 0.0  # gravity holds the body upright again: a roll must not resume at the next EVA
		_refresh_up_direction(parent_gravity_area)

		player.gravity = player._compute_gravity(parent_gravity_area)
		player.orient_player()
		player.global_basis = player.global_basis.rotated(player.global_basis.y, look.x * player.camera_sensitivity)
		if player.vr_rig != null:
			player.camera_pivot.rotation.x = 0.0  # in VR the head gives the pitch
		else:
			player.camera_pivot.rotate_object_local(Vector3.RIGHT, look.y * player.camera_sensitivity)
			player.camera_pivot.rotation_degrees.x = clamp(player.camera_pivot.rotation_degrees.x, -80, 80)
	else:
		# No gravity area. Ignore a brief gap (e.g. a reparent leaving a spawn apartment) — only treat
		# it as real 0g after ZERO_G_GRACE, so the camera pitch survives the transition.
		player._no_gravity_time += player.get_process_delta_time()
		if player._no_gravity_time >= player.ZERO_G_GRACE:
			# 0g movement
			player.gravity = 0.0
			# Weightless, the whole BODY turns (yaw, pitch, roll) and the camera no longer tilts on its own.
			# Hand the camera's pitch over to the body instead of dropping it: zeroed alone, the view
			# snapped back to the horizon the instant gravity let go, when leaving a platform should carry
			# on where you were looking. The same angle about the same axis: the view does not move.
			# A no-op every frame after the first, the pitch being zero from then on.
			var pitch: float = player.camera_pivot.rotation.x
			if pitch != 0.0:
				player.rotate_object_local(Vector3.RIGHT, pitch)
				player.camera_pivot.rotation.x = 0
			player.rotate_object_local(Vector3.UP, look.x * player.camera_sensitivity)
			player.rotate_object_local(Vector3.RIGHT, look.y * player.camera_sensitivity)
			_update_roll(player.get_process_delta_time())

	_replicate_look()  # send pitch (+ seated yaw) so others aim the tool + tilt the head where we look

	player.mouse_motion = Vector2.ZERO

## Replicate the look to the server, throttled: pitch ("head") always, and yaw ("head_yaw") which is 0
## while standing (the body carries the yaw) but non-zero while seated (the body is locked, so the camera
## pivot turns instead). Called both on foot (_handle_camera_motion) AND seated (_ride_seat path), so a
## seated avatar's head-look reaches remotes — the seated branch returns before the on-foot camera code.
func _replicate_look() -> void:
	var pitch: float = player.camera_pivot.rotation.x
	var yaw: float = player.camera_pivot.rotation.y
	var eye: Vector3 = player.camera_pivot.position
	if player.vr_rig != null:
		# In VR the head turns on its own, standing too: the server's look ray and the others' view of
		# our head follow the headset, not the (straight) pivot.
		pitch = player.vr_rig.head_pitch()
		yaw = player.vr_rig.head_yaw()
		eye = player.camera_pivot.transform * player.vr_rig.head_offset()
	var head_q := snappedf(pitch, 0.02)
	if head_q != player._last_head_sent:
		player._last_head_sent = head_q
		player.client_send_action_to_server({"action": "update_property", "head": head_q})
	var head_yaw_q := snappedf(yaw, 0.02)
	if head_yaw_q != player._last_head_yaw_sent:
		player._last_head_yaw_sent = head_yaw_q
		player.client_send_action_to_server({"action": "update_property", "head_yaw": head_yaw_q})
	# Where the eye IS: the head camera moves the pivot (crouched it drops ~0.6 m, it leans forward
	# walking), and the server, which casts the look ray that decides the carry prompt, kept it at its
	# rest. Crouched over a rock, both rays aimed at different things (playtest 2026-11-11).
	var eye_q: Vector3 = eye.snapped(Vector3(EYE_STEP_M, EYE_STEP_M, EYE_STEP_M))
	var now_ms := Time.get_ticks_msec()
	if eye_q != player._last_eye_sent and now_ms - _eye_sent_ms >= EYE_SEND_MIN_MS:
		player._last_eye_sent = eye_q
		_eye_sent_ms = now_ms
		player.client_send_action_to_server({"action": "update_property",
				"eye": {"x": eye_q.x, "y": eye_q.y, "z": eye_q.z}})

## The crosshair on 3D screens (ScreenTarget): the nearest screen the ray from the eye meets within
## SCREEN_REACH_M is hovered every frame, and becomes the screen in use (Player.set_screen_in_use)
## until the player steps out of ScreenTarget.USE_RANGE_M. Nothing while a panel has the pointer
## ([param ui_focus]). Seated as well as on foot: walking up to a screen used to free the cursor and
## freeze the view, which a seat could not allow while driving; the view stays the player's now, and a
## seated player reaches the consoles around the seat like anyone else. True while it points at one.
## The ray is the InteractRay's: from the eye on the flat screen, from the right hand in VR (VrPointer).
func _point_screen(ui_focus: bool) -> bool:
	var aim: Node3D = player.interact_ray if player.camera != null else null
	# VR: looked for from behind the hand, so the distance tells a touch (_vr_poke).
	var back: float = VrPointer.POKE_BACK_M if player.vr_rig != null else 0.0
	var eye: Vector3 = aim.global_position if aim != null else player.global_position
	var gui: Node3D = null
	var point: Variant = null
	var nearest: float = INF
	if not ui_focus and aim != null:
		var ray: Vector3 = -aim.global_basis.z
		eye -= ray * back
		for candidate: Node in get_tree().get_nodes_in_group(ScreenTarget.GROUP):
			var screen_gui := candidate as Node3D
			if screen_gui == null or screen_gui.global_position.distance_to(eye) > SCREEN_REACH_M + 2.0:
				continue
			var at: Variant = screen_gui.hit(eye, ray, SCREEN_REACH_M + back)
			if at != null and eye.distance_to(at) < nearest and ScreenTarget.owner_of(screen_gui) != null:
				nearest = eye.distance_to(at)
				gui = screen_gui
				point = at
	# Another player's screen: no hover, no click -- nothing says it can be used -- but still a screen
	# under the crosshair, so the tool in hand does not fire into it.
	var watched: bool = gui != null and _used_by_other(gui)
	if watched:
		gui = null
	if is_instance_valid(_pointed_gui) and _pointed_gui != gui:
		_pointed_gui.pointer_left()
	_pointed_gui = gui
	if gui != null:
		_pointed_at = point
		gui.pointer_at(point)
		player.set_screen_in_use(ScreenTarget.owner_of(gui))
	elif is_instance_valid(player.screen_in_use):
		var used: Node3D = ScreenTarget.gui_of(player.screen_in_use)
		if used == null or used.global_position.distance_to(eye) > ScreenTarget.USE_RANGE_M:
			player.set_screen_in_use(null)  # walked away: its fields give the keyboard back
	elif player.screen_in_use != null:
		player.set_screen_in_use(null)  # freed (admin delete, despawn)
	if player.vr_rig != null:
		_vr_poke(gui, nearest - back)
	_hold_tap(gui != null)
	return gui != null or watched


## VR: the hand touching the screen it points at presses it, like the click: [param tip] is how far
## (m) the front of the controller is from [param gui] (negative: through it), INF for no screen.
func _vr_poke(gui: Node3D, tip: float) -> void:
	var change: int = VrPointer.poke_change(_poking, gui != null, tip)
	if change < 0:
		_poking = false
		_press_screen(false)
	elif change > 0:
		_poking = true
		_press_screen(true)
		var hand: XRController3D = player.vr_rig.pointer.aiming_hand() if player.vr_rig.pointer != null else null
		if hand != null:
			hand.trigger_haptic_pulse(&"haptic", 120.0, 0.4, 0.03, 0.0)  # the finger feels the glass


## Whether another player is using the screen of [param gui] (ScreenLock): it is theirs to touch.
func _used_by_other(gui: Node3D) -> bool:
	return ScreenLock.used_by_other(ScreenTarget.owner_of(gui)) != ""


## The screen we hold (ScreenLock): every CHECK_S, what it shows goes to the server when it changed,
## for the players watching it.
func _share_screen_view(delta: float) -> void:
	_view_check_s -= delta
	if _view_check_s > 0.0:
		return
	_view_check_s = ScreenLock.CHECK_S
	var used: Node3D = player.screen_in_use if is_instance_valid(player.screen_in_use) else null
	if used == null or not ScreenLock.is_mine(used):
		_shared_view = {}
		return
	var ui: Node = ScreenLock.view_node(used)
	var view: Dictionary = ui.view_state() if ui != null else {}
	if not view.is_empty() and view != _shared_view:
		_shared_view = view
		ScreenTarget.send(used, {"state": ScreenLock.STATE, "view": view})


## Say [param text] where the prompts are, in red, for FLASH_PROMPT_S: a key pressed for nothing
## (the tool you do not have) answers there, where the eye already is, not in a notification.
func _flash_prompt(text: String) -> void:
	_flash_text = text
	_flash_until_ms = Time.get_ticks_msec() + int(FLASH_PROMPT_S * 1000.0)


## The `perforate` action (left click, right trigger) clicks the screen under the crosshair, before
## anything else sees it: the tool in hand must not fire into the console. While a screen's field
## holds the keyboard, the click first gives the keyboard back to the game, then acts on what is
## under the crosshair, if anything (another field takes the keyboard again). Seated too: no vehicle
## control is on the left button or the right trigger.
func _input(event: InputEvent) -> void:
	# Only buttons are ours here (the cab chart's mouse buttons, the click): a mouse motion -- a
	# thousand a second -- goes no further than this test.
	if not (event is InputEventMouseButton or event.is_action(&"perforate")):
		return
	if player.remote_player or event.is_echo() or _ui_focus():
		return
	# The crosshair on the chart a cab screen shows: every mouse button is the chart's, the wheel too
	# (not the limiter's then).
	if _cab != null and _cab.input(event):
		get_viewport().set_input_as_handled()
		return
	# The wheel over a screen scrolls the screen (its lists, its pages), and not the walk speed.
	if _is_wheel(event) and is_instance_valid(_pointed_gui):
		_pointed_gui.push_at(event as InputEventMouseButton, _pointed_at)
		get_viewport().set_input_as_handled()
		return
	if not event.is_action(&"perforate"):
		return
	if _press_screen(event.is_pressed()):
		get_viewport().set_input_as_handled()


## Press ([param pressed]) or let go of the screen under the crosshair -- the click, or in VR the finger
## (_vr_poke). True when it was the screen's (or a field let go of the keyboard).
func _press_screen(pressed: bool) -> bool:
	var typing: bool = _screen_typing()
	if typing and pressed:
		var used: Node3D = ScreenTarget.gui_of(player.screen_in_use)
		if used != null:
			used.release_keyboard()
	if is_instance_valid(_pointed_gui):
		var screen_owner: Node3D = ScreenTarget.owner_of(_pointed_gui)
		if pressed and not ScreenLock.is_mine(screen_owner):
			ScreenTarget.send(screen_owner, {"state": ScreenLock.STATE})  # ours now, the others watch
		_pointed_gui.click_at(_pointed_at, pressed)
		if pressed:
			_screen_tap(_pointed_at)
			_tap_holding = true  # until the button is let go, or the crosshair leaves the screen (_hold_tap)
			_hold_said_ms = Time.get_ticks_msec()
	return typing or is_instance_valid(_pointed_gui)


## Whether [param event] is a turn of the mouse wheel (up, down, or tilted sideways).
static func _is_wheel(event: InputEvent) -> bool:
	return event is InputEventMouseButton and (event as InputEventMouseButton).button_index in [
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]


## The arm taps the screen clicked at [param at] (world): the gesture plays here at once and the server
## tells the others. Past the arm's length the hand reaches out towards it, as far as it goes.
func _screen_tap(at: Vector3) -> void:
	var p: Vector3 = player.to_local(at)
	show_screen_tap(p)
	player.client_send_action_to_server({"action": "screen_tap", "p": {"x": p.x, "y": p.y, "z": p.z}})


## The button kept down on a screen ([param on_screen]: the crosshair is still on one): the finger stays
## on it and follows the crosshair (ScreenPoke, Player.tap_hold_until_ms), and the others are told now and
## then. Let go, or off the screen: the arm comes back.
func _hold_tap(on_screen: bool) -> void:
	if not _tap_holding:
		return
	if not on_screen or not (Input.is_action_pressed(&"perforate") or _poking):
		_tap_holding = false
		player.tap_hold_until_ms = 0
		return
	var now: int = Time.get_ticks_msec()
	var p: Vector3 = player.to_local(_pointed_at)
	player.tap_point = p
	player.tap_hold_until_ms = now + int(ScreenPoke.HOLD_KEEP_S * 1000.0)
	if now - _hold_said_ms >= int(ScreenPoke.HOLD_SAY_S * 1000.0):
		_hold_said_ms = now
		player.client_send_action_to_server({"action": "screen_hold", "p": {"x": p.x, "y": p.y, "z": p.z}})


## Play a tap at [param p] (this body's frame): the arm (CharacterAnimator reads tap_serial), and the
## finger's sound where it touches, as it touches.
func show_screen_tap(p: Vector3) -> void:
	player.tap_point = p
	player.tap_serial += 1
	var take: AudioStream = SurfaceSounds.pick_from(player.sfx_screen_tap, _last_tap_sound)
	if take == null:
		return
	_last_tap_sound = take
	get_tree().create_timer(ScreenPoke.REACH_S).timeout.connect(func() -> void:
		Sfx3D.play_pitched(player, take, player.sfx_screen_tap_db, player.sfx_screen_tap_falloff,
				player.sfx_screen_tap_distance, Sfx3D.Attenuation.VERY_SHORT, randf_range(0.95, 1.05), p))


## The mouse turns the view, unless a panel has the pointer (_ui_focus).
func _look_from(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not _ui_focus():
		player.mouse_motion = -event.relative * 0.001


## Our voice carries further, or back to a whisper: said to the others, and shown beside the microphone.
func _next_voice_reach() -> void:
	player.voice_reach = VoiceReach.next(player.voice_reach)
	player.client_send_action_to_server({"action": "update_property", "voice_reach": player.voice_reach})
	player.get_node("UserInterface").show_voice_reach(player.voice_reach, VoiceReach.range_of(player))


## Silence whoever we look at, for us alone, or hear them again. No name is said: we may not know them.
func _mute_aimed_voice() -> void:
	var agent: Node = NetworkOrchestrator.network_agent
	var camera: Camera3D = player.get_viewport().get_camera_3d()
	if camera == null or agent == null or not ("players_list" in agent):
		return
	var others: Dictionary = agent.players_list.duplicate()
	others.erase(Player.own_horizon_id())
	for id: String in others.keys():
		if others[id] == player:
			others.erase(id)
	var aimed: String = VoiceMutes.aimed(others, camera.global_position, -camera.global_basis.z,
			player.global_basis.y.normalized())
	if aimed == "":
		_push_notice(tr("%%VOICE_MUTE_NOBODY"))
	else:
		_push_notice(tr("%%VOICE_MUTED" if VoiceMutes.toggle(aimed) else "%%VOICE_UNMUTED"))


func _unhandled_input(event: InputEvent) -> void:
	if player.remote_player: return
	# Pause menu (Esc) is a hard modal: ignore EVERY player input — seated controls, radial wheels,
	# jump, torch, interaction… Nothing below runs while it is up. (Movement/camera are gated the
	# same way in _physics_process / _process via _input_locked / _ui_focus.)
	# The chat is gated the same way: the LineEdit swallows most keys, but not all of them, and
	# nothing the player types should ever reach gameplay. (NOT _input_locked() here — that one also
	# covers an open wheel, whose press/release lifecycle _handle_radial_wheels still needs to see.)
	# A 3D screen holding the keyboard is gated for the same reason as the chat, and must be gated
	# HERE rather than only in _input_locked: this handler must not consume the keys the screen's
	# fields are waiting for. Returning early leaves them unhandled, which is exactly how they reach
	# the SubViewport (Gui3D._unhandled_input pushes them in). The view stays free while typing.
	if _arriving or _menu_open() or _chat_writing(): return
	if _screen_typing():
		_look_from(event)
		return
	# The system chart is modal, like the pause menu: F2 toggles it, and while it is up NOTHING else
	# in the game reacts. It has to be handled here, above its own guard, or it could never be closed.
	# It matters most at the wheel: under the chart, Y would leave the truck and the horn would sound.
	# The speaker and the microphone, from their keys. They were shortcuts set on the two HUD buttons,
	# N and M written into the scene: a shortcut is served before the control that has the keyboard, so
	# neither letter could be typed in a search box, and neither key could be changed. As actions they
	# are read here, after whatever is being typed in has had the key, and they are in the controls page.
	if InputCombo.pressed(event, "toggle_speaker"):
		player.get_node("UserInterface").toggle_speaker()
	if InputCombo.pressed(event, "toggle_microphone"):
		player.get_node("UserInterface").toggle_microphone()
	if InputCombo.pressed(event, "voice_reach"):
		_next_voice_reach()
	if InputCombo.pressed(event, "voice_mute_player"):
		_mute_aimed_voice()
	if InputCombo.pressed(event, "star_map") and _star_map != null and _services != null:
		if _star_map_open():
			_services.close()  # the tablet goes, its NAVIGATION tab with it, the chart with the tab
		elif event is InputEventJoypadButton:
			# On the pad the press is only noted: let go soon, it opens the chart; held, the help shows.
			_map_pad_down = true
			_map_pad_held_s = 0.0
		else:
			_wrist.open(true)  # through the wrist, like F3: the tablet opens on its chart
		return
	if _map_pad_down and event is InputEventJoypadButton and event.is_action_released(&"star_map"):
		_map_pad_down = false  # let go before HELP_HOLD_S (past it, _update_controls_help took the press)
		if _wrist != null:
			_wrist.open(true)
		return
	if InputCombo.pressed(event, "controls_help"):
		_open_controls_help(InputDevice.Kind.KEYBOARD_MOUSE)
		return
	if InputCombo.pressed(event, "toggle_services") and _wrist != null:
		_wrist.toggle()  # wrist up, view in, tablet on -- or all of it back
		return
	if InputCombo.pressed(event, "datapad_missions") and _wrist != null:
		_wrist.toggle_missions()  # F4: the DataPad straight on My missions (playtest 2026-11-09)
		return
	# Writes what the last "Locate on the chart" was given and where the chart went (LocateProbe). Above
	# the chart's guard, unlike the other dev keys: a locate ends ON the chart, the DataPad up, and that
	# is when the key is pressed -- below the guard it did nothing and wrote no file (playtest 2026-11-28).
	if (LocateProbe.enabled() and InputMap.has_action(LocateProbe.ACTION)
			and InputCombo.pressed(event, LocateProbe.ACTION) and _star_map != null):
		var written: String = LocateProbe.write(_star_map.locate_probe_facts())
		if written != "":
			_flash_prompt(written)
		return
	# The debug panel shows over the DataPad and the chart too, so its key works there as well: it was
	# read with the dev keys, below the guard, and could not hide the panel the DataPad was open on
	# (playtest 2026-11-29). A field of the DataPad being typed in has had the key already. Persisted, so
	# the settings menu stays in sync with the key; the panel follows the setting's signal (DevOverlay).
	if InputCombo.pressed(event, "toggle_debug"):
		SettingsManager.debug.set_on(&"show_debug", not SettingsManager.debug.is_on(&"show_debug"))
	if _star_map_open() or _services_open(): return
	# Leave the seat we occupy (driver or passenger) with Y. We only ASK: the server owns the gate
	# (the seat's door must be open — open it first by looking at its handle) and we stand up when it
	# says so, in the `unseat` branch of _apply_replicated_action.
	#
	# This used to test the door HERE and stand up immediately. Two gates reading two copies of the
	# same door state, and a truck on preprod (2026-09-22) found the gap: the client saw the door open,
	# left the seat and cleared _seat_vehicle_uuid; the server saw it shut, refused, and kept the player
	# seated and parented to the cab. From then on the test just below could never be true again, so Y
	# was dead and the player stood inside a truck they could not leave, until they relogged.
	#
	# Asking unconditionally costs one round trip before standing up and makes the request IDEMPOTENT:
	# a refusal changes nothing here, so pressing Y again (once the door is really open) always works.
	if player._seat_vehicle_uuid != "" and InputCombo.pressed(event, _seat_key("exit")):
		_send_vehicle_action("exit_vehicle")
		return

	# Driving controls (server-authoritative; driver only). Not under a panel that owns the keys and is
	# not caught above (the controls help, a place being named, the bug report): the wheel scrolling it
	# stepped the speed limiter, its keys sounded the horn or switched the engine off.
	if _is_driving() and not _input_locked():
		if InputCombo.pressed(event, _seat_key("vehicle_reset")):
			_send_vehicle_action("reset_vehicle")  # put the vehicle back upright
		if not _flying_ship():  # a ship has no horn
			_send_horn_input(event)
		if InputCombo.pressed(event, _seat_key("vehicle_ignition")):
			_send_vehicle_action("vehicle_ignition")  # on or off at any speed; refused with no motor or no charge
		if _flying_ship() and InputCombo.pressed(event, "ship_ramp"):
			_send_vehicle_action("ship_ramp")  # the rear ramp, from the pilot's seat (it is behind them)
		if InputCombo.pressed(event, _seat_key("vehicle_lights")):
			_send_vehicle_action("vehicle_lights")
		if _handle_limiter_input(event):
			return

	if InputCombo.pressed(event, "toggle_flashlight"):
		# Toggle the player's torch — on foot AND while seated (driver or passenger), so it must
		# sit before the walk guard. U and D-pad up by default; the vehicle's head lights are L and
		# D-pad down (prone's, which is not read while seated): sharing one key, one press lit the
		# torch with the head lights.
		player.client_send_action_to_server({"action": "toggle_flashlight"})

	if InputCombo.pressed(event, "toggle_torch_uv"):
		# The torch's UV mode (Alt+U): the crystals of the caves fluoresce in its beam (CaveMineral). Ask for
		# the state we want, the server lights the torch with it.
		player.client_send_action_to_server({"action": "torch_uv", "on": not player.torch_uv})

	# A level designer keeps the free flight in the sandbox where the build turned it off (LdRules).
	if InputCombo.pressed(event, "god_mode") \
			and (Globals.is_dev_tool_enabled("god_mode") or (_ld != null and _ld.can_build())
					or AdminRoles.opens_dev_tool(&"god_mode", PlayerServices.token_roles())):
		# God mode (dev free-flight): ask for the state we want — not a bare toggle, so a missed message
		# cannot leave us flipping the wrong way for ever. The server applies it and flies the body
		# (movement is server-authoritative). Sits before the walk guard so it works in any state.
		_god_mode = not _god_mode
		player.client_send_action_to_server({"action": "god_mode", "on": _god_mode})

	if InputCombo.pressed(event, "ld_teleport") and Globals.is_dev_tool_enabled(LdRules.TOOL):
		# To the level designers' sandbox, or back from it (LdTravel): the server decides which, and says
		# why if it refuses. Anyone may visit; sits before the walk guard so a refusal is still explained.
		player.client_send_action_to_server({"action": "ld_teleport"})

	if _in_god_mode() and InputCombo.pressed(event, "god_mode_land") \
			and (GOD_MODE.landing_body(player) != null or LdSandbox.holding(player)):
		# Land on the ground right under us: the server finds it and ends the flight. Asked only where the
		# server will land us too (the same GodMode.landing_body): in open space it would refuse, and we
		# would believe the flight over while it went on.
		player.client_send_action_to_server({"action": "god_mode_land"})
		_god_mode = false

	# Mouse wheel spins a CARRIED object around its vertical axis, so you can orient a crate before
	# dropping it. Server-authoritative (it owns the held body): we only send the step. Gated on
	# actually carrying so the wheel is free for other uses otherwise.
	if player.charpy_hammer != null and player.charpy_hammer.is_active() and _is_wheel(event):
		pass  # the hammer's speed and shape (CharpyHammerTool), not the walk speed
	elif player._owner_carrying:
		if InputCombo.pressed(event, "carry_rotate_cw"):
			player.client_send_action_to_server({"action": "carry_rotate", "dir": 1})
		elif InputCombo.pressed(event, "carry_rotate_ccw"):
			player.client_send_action_to_server({"action": "carry_rotate", "dir": -1})
	elif _in_god_mode() and (
			InputCombo.pressed(event, "walk_speed_up") or InputCombo.pressed(event, "walk_speed_down")):
		# God mode: the wheel sets the flight speed instead, a notch doubling or halving it (GodMode). We
		# send the speed we want; the server clamps it again and flies at it.
		_god_mode_speed = GOD_MODE.next_speed(_god_mode_speed, 1 if event.is_action_pressed("walk_speed_up") else -1)
		player.client_send_action_to_server({"action": "god_mode_speed", "value": _god_mode_speed})
	elif player._seat_vehicle_uuid == "" and (
			InputCombo.pressed(event, "walk_speed_up") or InputCombo.pressed(event, "walk_speed_down")):
		# GDD: the mouse wheel sets the walk speed (0.5-3 m/s, 0.5 steps). Server-authoritative — we send
		# the new target; the server clamps and applies it. (Carrying uses the wheel to rotate, above.)
		# On foot only: seated, the wheel used to change a walk speed nobody was using.
		var step: float = player.walk_speed_step if event.is_action_pressed("walk_speed_up") else -player.walk_speed_step
		_walk_speed_target = clampf(_walk_speed_target + step, player.walk_speed_min, player.walk_speed_max)
		player.walk_speed_target = _walk_speed_target  # mirror for the debug HUD
		player.client_send_action_to_server({"action": "walk_speed", "value": _walk_speed_target})

	# Capture mouse look even while seated (free look in a vehicle), before the walk guard. Never while a
	# menu/wheel/screen has focus — so a held click + Esc can't keep steering the camera behind the menu.
	_look_from(event)

	# Seated (driver/passenger): E open/closes a door by LOOKING at its handle. Must run BEFORE the
	# walk guard — seated players have player.active = false, so the on-foot action block below never runs.
	if player._seat_vehicle_uuid != "" and InputCombo.pressed(event, "action"):
		player.interact_ray.force_raycast_update()
		var seated_handle = _aimed_door_handle()
		if seated_handle != null:
			_toggle_door(seated_handle)
		elif _cab != null and _cab.aimed():
			_send_vehicle_action("vehicle_screen_mode")  # the cab screen: offline -> camera -> chart
		return  # seated: `action` operates doors and the cab screen, never carry

	# Dev instruments: they only LOOK at the world, they never act on it, so they sit before the walk
	# guard. A seated player has player.active = false, which used to swallow every one of them at the
	# wheel of a truck. One guard for the whole family, inside the helper.
	_handle_dev_toggles(event)

	if !player.active: return

	# On foot. Radial wheels (emote on T, spawn on Alt+T) own their open+confirm lifecycle, so we
	# service them first, then swallow every other on-foot action while one is open.
	_handle_radial_wheels(event)
	if _any_wheel_open(): return

	if InputCombo.pressed(event, JUMP):
		player.client_send_action_to_server({"action": JUMP})

	if InputCombo.pressed(event, "toggle_tool"):
		if not player.owns_mining_tool:
			# Nobody starts with one any more: say where to get it (the server would refuse anyway).
			_flash_prompt(tr("%%HUD_NO_MINING_TOOL") % tr("%%MAP_MARKER_CHANGING_ROOMS"))
		else:
			if player.admin_cleanup_tool != null:
				player.admin_cleanup_tool.set_active(false)  # stow the admin tool when equipping the perforator
			if player.charpy_hammer != null:
				player.charpy_hammer.set_active(false)
			player.stow_repair_tool()
			player.mining_tool.toggle_equip()

	if InputCombo.pressed(event, "drop_tool") and not player._owner_carrying:
		# The tool out in the hand, put down in front of us (the server checks there is one).
		if (player.mining_tool != null and player.mining_tool.is_equipped()) \
				or (player.repair_tool != null and player.repair_tool.is_active()):
			player.client_send_action_to_server({"action": "drop_tool"})

	if InputCombo.pressed(event, "repair_tool"):
		if not player.owns_repair_tool:
			_flash_prompt(tr("%%HUD_NO_REPAIR_TOOL"))
		elif player.repair_tool != null:
			player.repair_tool.set_active(not player.repair_tool.is_active())

	if InputCombo.pressed(event, "action") and is_instance_valid(player.lying_on):
		player.interact_ray.force_raycast_update()
		var within_reach: Interactable = _aimed_from_bed()
		if within_reach != null:
			within_reach.interact(player)  # the lamp, the switch by the bed: lying changes nothing to it
		else:
			player.lying_on.interact(player)  # the server gets us up from the bed we lie on
		return
	if InputCombo.pressed(event, "action"):
		player.interact_ray.force_raycast_update()
		# A console under the crosshair takes the press, and ONLY it. It used to answer a separate `interact`
		# action bound to the same key, so one press did two things: carrying a load while using a console
		# put the load down as well.
		var console: Interactable = _aimed_interactable()
		if console != null:
			if console.worked_by_hand():
				player.client_send_action_to_server({"action": "reach", "p": _aimed_point()})
			console.interact(player)
			return
		# On foot, looking at a door handle: open/close that door (server-authoritative).
		#
		# NOT gated on standing in a boarding zone. That test was written when every door was a cab
		# door, next to a seat; it made a bay hatch impossible to OPERATE even though the prompt
		# offered it — the prompt and the action were gated in two separate places, and only one of
		# them had been lifted. Priority over boarding is kept by ORDER: this branch runs first.
		#
		# Hands free only. Carrying, `action` puts the load down (or fits it into a bay) instead of working
		# a door — the same choice the boarding branch below already makes. It is also what lets you
		# aim INTO an open hatch to fit a part: the handle's box covers the whole door, so without
		# this you would shut the hatch instead of filling it.
		var handle = _aimed_door_handle()
		if handle != null and not player._owner_carrying:
			_toggle_door(handle)
			# Heard by us only: who works a door is not replicated, the door's own sound is.
			_play_clothes_sfx(false)
			return
		# Looking at a seat: E boards — but only once the seat's gating door is open (open it first by
		# looking at the handle). A seat with no door_id boards directly. The server checks reach and
		# sight again before it seats anyone.
		# Carrying: fall through to the carry/drop handling below instead of boarding. Not merely
		# refused here -- this branch ends in a `return`, which would swallow E and leave you unable to
		# put the crate down while looking at a seat.
		var seat: VehicleSeat = _aimed_seat()
		if seat != null and not player._owner_carrying:
			if _seat_door_open(seat):
				_enter_seat(seat)
			return
		# Not into someone else's home (the server refuses it too): say so, keep the load.
		if player._owner_carrying and _placement_marker != null and SpawnBuilding.is_foreign_home(
				_placement_marker.place.get("collider") as Node, player.horizon_id()):
			_flash_prompt(tr("%%HUD_NOT_YOURS"))
			return
		# Otherwise pick up / drop. Send the uuid of the carriable under OUR crosshair so the
		# server grabs exactly that one (its own ray can be slightly off and grab a neighbour).
		var aim = player._aimed_carriable()
		if aim != null or player._owner_carrying or not (_use_foreign_furniture() or speech.talk()):
			_take_or_drop(aim)


## Under our crosshair, something of somebody else's home: say so, and ask the server, which refuses it, or warns and
## lets us do it where a law on intrusion is in force. False when there is no such thing.
func _use_foreign_furniture() -> bool:
	var target := player.interact_ray.get_collider() as FurnitureTarget if player.interact_ray.is_colliding() else null
	if target == null or target.refusal(player) == "" or not _seen(target):
		return false
	_flash_prompt(tr("%%HUD_NOT_YOURS"))
	target.interact(player)
	return true


## Take [param aim], what is under our crosshair (null: nothing), or put down what we carry.
func _take_or_drop(aim: Variant) -> void:
	var target_uuid := str(aim.uuid) if aim != null else ""
	player.client_send_action_to_server({"action": "action", "target_uuid": target_uuid})
	if player._carry_prompt in THEFT_PROMPTS:
		return  # a warning first: the server says when it is in our hands
	# Reaching for something, or putting the load down: the clothes rustle on the key, for the owner
	# (the others hear the pick-up from the replicated `carrying`). Only for what can be taken: a
	# piece still too heavy rustled as if grabbed and stayed on the ground (playtest 2026-11-10).
	if (aim != null and aim.interact()) or player._owner_carrying:
		_play_clothes_sfx(false)
	_predict_carry_stow(aim)


## True when the seat is occupied (E won't work). Only the DRIVER seat's occupancy is
## replicated (via the vehicle's pilot_uuid); a passenger seat reads as free for now.
## True if this seat is occupied (by someone other than us) — driver AND passenger, one system: the
## server replicates per-seat occupancy into the vehicle's _net_seats (see Vehicle._seat_occupancy_now).
func _seat_is_taken(seat: Node) -> bool:
	if seat == null:
		return false
	var veh: Node = seat.vehicle() if seat.has_method("vehicle") else null
	if veh == null or not ("_net_seats" in veh):
		return false
	var occupant: String = str(veh._net_seats.get(VehicleNetKey.of(seat), ""))
	return occupant != "" and occupant != str(player.client_uuid)

## Take the seat we are standing in: tell the server, lock walking, start riding locally.
func _enter_seat(seat: Node) -> void:
	var veh: Node = seat.vehicle()
	if veh == null or not ("uuid" in veh):
		return
	if _seat_is_taken(seat):
		return  # driver seat already occupied (server-replicated) — don't enter optimistically
	_bind_seat(seat)
	player.client_send_action_to_server({
		"action": "enter_vehicle",
		"target_uuid": player._seat_vehicle_uuid,
		"seat": VehicleNetKey.of(seat),
	})
	# The FRAME is not ours to choose. The server decides it and announces it as `parent_id`;
	# client.player_update then reparents us and applies the position measured in that frame,
	# atomically. This used to reparent optimistically right here, and it was invisible only
	# because the server never reparented too: with one writer, nobody could disagree.
	#
	# The moment the server started declaring the vehicle as our frame, the two raced — for the
	# round trip in between, the server was still publishing PLANET-local coordinates while we
	# already believed we were in the truck's frame. A planet-local position read as
	# truck-local is tens of thousands of kilometres off: the body left, the camera landed in
	# nothing (a grey screen) and the seat pose came out sideways.
	# See dyingstar-parenting-server-authority: the client applies the frame, never picks it.
	# The driver's readout needs no call here: the debug panel asks driven_vehicle() (DevOverlay).

## The local half of sitting in [param seat]: ride it, walking locked, the body out of the cab's way.
## Ours when we board (_enter_seat, which also asks the server), the server's when it seats us itself
## (_keep_seat_true).
func _bind_seat(seat: Node) -> void:
	var veh: Node = seat.vehicle()
	if is_instance_valid(player._seat_vehicle_node):
		_aim_past_seats(player._seat_vehicle_node, false)  # the seats of a cab we were bound to before
	player._seat_node = seat
	player._seat_vehicle_node = veh
	player._seat_vehicle_uuid = str(veh.uuid)
	player._seat_is_driver = seat.is_driver_seat()
	player.seated_role = "driver" if seat.is_driver_seat() else "passenger"  # drives the sit/drive pose
	_aim_past_seats(veh, true)
	player.active = false  # lock walking while seated
	player.set_seated(true)


## How long (ms) after the server said we left a seat its own state may still show us in it: the
## vehicle's seat map and our frame come by other messages than the "unseat". Not seated again from
## them meanwhile.
const UNSEAT_SETTLE_MS := 3000
## Seconds the walk may stay locked for a seat that is no longer in the game before we stand up.
const SEAT_LOST_S := 2.0

## When the server last said we left a seat (ms), 0 once it seats us again; and for how long (s) the
## seat we are bound to has been gone.
var _unseated_ms: int = 0
var _seat_lost_s: float = 0.0


## OWNER, every frame: sit where the SERVER has us seated, and never ride a seat that left the game.
##
## The seat is the server's to give. Its state says it twice: our frame is a vehicle (parent_id) and that
## vehicle's seat map names us. Read from there, a seat it gave us without our asking is taken (put back
## at the wheel after a teleport, Teleporter._take_out_of_seat), and so is the same seat on another
## node, the vehicle having left our zone and come back.
##
## And a seat that is gone -- freed, or on a vehicle retired from the game -- is let go of at once: the
## walk used to stay locked on it, the look with it, until the player relogged (playtest 2026-11-17).
## If the server does not seat us again within SEAT_LOST_S, we stand up.
func _keep_seat_true(delta: float) -> void:
	var given: Node = seat_given(player, _unseated_ms, Time.get_ticks_msec())
	if given != null and given != player._seat_node:
		_bind_seat(given)
	if player._seat_vehicle_uuid == "" or seat_is_live(player._seat_node):
		_seat_lost_s = 0.0
		return
	player._seat_node = null
	_seat_lost_s += delta
	if _seat_lost_s >= SEAT_LOST_S:
		push_warning("[PlayerClient] seated in %s with no seat left in the game: standing up"
				% player._seat_vehicle_uuid)
		_leave_vehicle()


## The seat the server's state has [param body] in: its frame is a vehicle whose seat map names it.
## Null on foot, and for UNSEAT_SETTLE_MS after the server said it left a seat ([param unseated_ms], 0
## for never): that state lags the word. Pure, for the tests.
static func seat_given(body: Player, unseated_ms: int, now_ms: int) -> Node:
	if unseated_ms != 0 and now_ms - unseated_ms < UNSEAT_SETTLE_MS:
		return null
	var veh := body.get_parent() as Vehicle
	var who: String = str(body.client_uuid)
	if veh == null or who == "":  # no name: every free seat of the map would be "ours"
		return null
	return veh.find_seat(veh.seat_name_of(who))


## A REMOTE avatar seated in a vehicle sits on its seat, wherever its last position put it. A seated
## body does not move in its vehicle's frame, so the server sends its place there ONCE, at boarding,
## and never again; that one move is lost when a property update of the same channel (the seat, the
## stowed tools, a head turn) overtakes it -- godot_net drops a transform older than the channel's last
## one, and every repeat of it too (`unseen` in the client's `[net] beat`). The avatar then sat where
## its owner stood to open the door, beside the cab, for the whole ride (playtest 2026-12-19). The seat
## is told by reliable state instead: the frame (parent_id), the vehicle's seat map, the seat pose.
func _sit_remote() -> void:
	if player.seated_role == "" or player.seated_role == "bed":
		return  # on foot or in bed: the network position holds
	var seat: Node = seat_given(player, 0, 0)
	if seat_is_live(seat):
		player.sit_on(seat)


## Whether [param seat] can be ridden: alive, in the tree, and not on a vehicle retired from the game
## (out of our zone, hidden and paused until it is freed: NetworkAgent._retire). Untyped: a freed seat
## is exactly what is asked about, and a freed instance cannot be passed as a Node.
static func seat_is_live(seat: Variant) -> bool:
	return is_instance_valid(seat) and seat.is_inside_tree() and seat.can_process()


## Leave the seat we occupy (driver or passenger): walk again, un-parent back into the world. NEVER
## called on our own initiative — only when the server says we are out ("unseat"), whether that is our
## own Y request granted or a seat it refused us. One writer, so the two can never disagree about who is
## sitting where; see the Y handler in _unhandled_input.
func _leave_vehicle() -> void:
	player.active = true  # walking again
	player.set_seated(false)
	player.camera_pivot.rotation = Vector3.ZERO  # restore walking look (yaw goes back on the body)
	# No un-parenting here either: server_exit puts us back in the vehicle's own frame and
	# says so. Doing it locally would re-open the same race, in the other direction.
	if is_instance_valid(player._seat_vehicle_node):  # freed with its zone: its seats went with it
		_aim_past_seats(player._seat_vehicle_node, false)
	player._seat_vehicle_uuid = ""
	player._seat_vehicle_node = null
	player._seat_node = null
	player._seat_is_driver = false
	player.seated_role = ""  # back on foot -> normal locomotion pose

## The seat under the crosshair, on foot, or null. Seated, the seats are the cab around you, not
## something to board.
func _aimed_seat() -> VehicleSeat:
	if player._seat_vehicle_uuid != "" or not player.interact_ray.is_colliding():
		return null
	var seat := player.interact_ray.get_collider() as VehicleSeat
	return seat if seat != null and _seen(seat) else null


## Seated in [param veh], the InteractRay passes through its seats ([param past]), or stops at them
## again. From the driver's eye the passenger door's inner handle lies BEHIND the passenger seat, which
## is a look-at target now: without this, the seat took the aim and that door could not be shut.
func _aim_past_seats(veh: Node, past: bool) -> void:
	if not (veh is Vehicle):
		return
	for seat in (veh as Vehicle).find_children("*", "VehicleSeat", false, false):
		if past:
			player.interact_ray.add_exception(seat)
		else:
			player.interact_ray.remove_exception(seat)


## The vehicle door handle under the crosshair (a VehicleDoorHandle Area3D on the interact layer),
## or null. Look-at detection; the actual open/close is server-authoritative (sent on E).
func _aimed_door_handle() -> VehicleDoorHandle:
	if not player.interact_ray.is_colliding():
		return null
	var hit = player.interact_ray.get_collider()
	var handle := hit as VehicleDoorHandle
	if handle == null:
		return null
	# Only the box on our current side counts: outdoor on foot, indoor when seated in this vehicle.
	# Aiming at the far-side box (the one you can't reach from where you are) is ignored.
	if not _door_side_matches(handle):
		return null
	return handle if _seen(handle) else null

## True when the handle box under the crosshair is on the player's side (outdoor on foot, indoor when
## seated in that vehicle). "" side (no boxes assigned) always matches, so an un-configured handle works.
func _door_side_matches(handle: VehicleDoorHandle) -> bool:
	var side := handle.aimed_side(player.interact_ray.get_collision_point())
	if side == "":
		return true
	var veh = handle.vehicle()
	var inside: bool = veh != null and "uuid" in veh and player._seat_vehicle_uuid == str(veh.uuid)
	return side == ("indoor" if inside else "outdoor")

## Tell the server to open/close the door this handle drives (server-authoritative, replicated back).
func _toggle_door(handle: VehicleDoorHandle) -> void:
	var veh = handle.vehicle()
	if veh == null:
		return
	player.client_send_action_to_server({
		"action": "vehicle_door",
		"target_uuid": str(veh.uuid),
		"door_id": handle.door_id,
		"side": handle.aimed_side(player.interact_ray.get_collision_point()),
		"p": _aimed_point(),
	})


## Where the interaction ray meets what it aims at, in our body's frame, as the server is told it: the hand goes there.
func _aimed_point() -> Dictionary:
	var p: Vector3 = player.to_local(player.interact_ray.get_collision_point())
	return {"x": p.x, "y": p.y, "z": p.z}


## The Interactable (a console) under the crosshair, or null. Crates answer `interact()` too — whether they
## can be carried — but only an Interactable is something `action` USES.
## What the interaction prompt is about, for its line (PromptLeader.target_rule): hands empty, what the
## look meets (null); carrying, the spot the load would be fitted or loaded into ("install", "cargo"),
## and nothing for any other prompt -- "Drop" is about the load in the arms, which needs no line.
func _prompt_target() -> Variant:
	if is_instance_valid(player.lying_on) and _aimed_from_bed() == null:
		return PROMPT_LEADER.NO_LINE  # getting up: about nothing under the crosshair
	if _drop_tool_prompt_shown:
		return PROMPT_LEADER.NO_LINE  # putting the tool down: about nothing under the crosshair
	if not player._owner_carrying:
		return null
	if player._carry_prompt in ["install", "cargo"] and _placement_marker != null:
		var spot: Node3D = _placement_marker.spot()
		if spot != null:
			return spot
	return PROMPT_LEADER.NO_LINE


func _aimed_interactable() -> Interactable:
	if not player.interact_ray.is_colliding():
		return null
	var aimed := player.interact_ray.get_collider() as Interactable
	return aimed if aimed != null and aimed.usable_by(player) and _seen(aimed) else null


## What the crosshair rests on from the bed we lie on, usable: anything but that bed (aimed at, it
## would offer to lie down on it).
func _aimed_from_bed() -> Interactable:
	var aimed: Interactable = _aimed_interactable()
	return aimed if aimed != player.lying_on else null


## The bed of our own apartment, where the server lays us on arrival (null until its interior is there).
func _own_bed() -> BedSpot:
	var home := SpawnBuilding.containing(player)
	return home.bed_of(player.horizon_id()) if home != null else null


## Lie on [param bed] as the server says we do: ride it, eyes to the ceiling. Null: not yet, the bed
## is looked for again each frame (_bed_pending).
func _lie_on(bed: Node3D) -> void:
	_bed_pending = bed == null
	if bed == null:
		return
	player.lying_on = bed
	player.seated_role = "bed"
	player.camera_pivot.rotation = Vector3(deg_to_rad(70.0), 0.0, 0.0)  # lying down: eyes to the ceiling


## Whether we see [param target] from our eye, nothing solid in between: the same check as the
## server's (SightLine), which still decides. The interaction ray only meets look-at targets, walls
## let it through: without this, a neighbour's furniture and a truck's parts were offered through them.
func _seen(target: Node) -> bool:
	if _sight_ray == null:
		_sight_ray = SightLine.make_ray(self)
	return SightLine.can_see(_sight_ray, player.interact_ray.global_position, target, player)


## The cab screen under the crosshair, from the seat in [param vehicle] (null on foot: none, and the
## chart goes home).
func _update_cab_screen(vehicle: Node) -> void:
	if _cab == null:
		return
	var cam: Camera3D = player.camera
	if cam == null:
		vehicle = null
	var eye: Vector3 = cam.global_position if cam != null else Vector3.ZERO
	var dir: Vector3 = -cam.global_basis.z if cam != null else Vector3.FORWARD
	_cab.update(vehicle, eye, dir, _services_open())


## Prompt for a door handle under the crosshair: close it if open, else open it.
## "[E] Carry", or the picture of the mouse button before "Carry" — with the key read from the
## InputMap, so a rebind is reflected instead of the HUD insisting on a key that no longer does
## anything. For a RichTextLabel (the prompt, the god mode line): the text is escaped, the key comes
## from InputLabel.rich_for_action. The layout is presentation, not language, so it stays here rather
## than inside every translated string.
func _prompt(action: StringName, text: String) -> String:
	var key : String = InputLabel.rich_for_action(action, PROMPT_ICON_PX)
	return "%s %s" % [key, InputLabel.escape(text)] if key != "" else InputLabel.escape(text)


func _door_prompt(handle: VehicleDoorHandle) -> String:
	var veh = handle.vehicle()
	var is_open: bool = veh != null and veh.has_method("is_door_open") and veh.is_door_open(handle.door_id)
	return _prompt(&"action", tr(handle.prompt_close if is_open else handle.prompt_open))

## True if a seat may be boarded right now: it has no gating door, or its door_id is currently open.
## Lets a vehicle require "open the door first" before E enters (the door is opened via its handle).
func _seat_door_open(seat) -> bool:
	if seat == null or not ("door_id" in seat) or str(seat.door_id) == "":
		return true
	var veh = seat.vehicle()
	if veh == null or not veh.has_method("is_door_open"):
		return true
	return veh.is_door_open(str(seat.door_id))

## Live camera FOV update from the settings menu (local player only).
func _on_fov_changed(fov: float) -> void:
	player.camera.fov = fov

## The vehicle we drive, or null: the debug panel's Vehicle section shows its readout.
func _driven_vehicle() -> Vehicle:
	if player._seat_is_driver and is_instance_valid(player._seat_vehicle_node):
		return player._seat_vehicle_node as Vehicle
	return null

# Dev spawn wheel selection -> spawn the chosen prop in front of the player.
## A wheel entry was picked: just NAME it to the server. Everything else — which scene, which object
## type, where it lands, which celestial frame it belongs to — is decided server-side, from the same
## catalogue (see PlayerServer's "spawn_prop"). The client used to compute the position itself, mixing
## its LOCAL position with WORLD axes, so the prop flew off in a skewed direction on a rotated parent;
## and it named the scene, which let any tampered client instance anything anywhere.
func _on_spawn_selected(key) -> void:
	if SpawnCatalog.tool_of(str(key)) == "charpy_hammer" and player.charpy_hammer != null:
		player.charpy_hammer.set_active(true)  # a tool to take in hand, nothing for the server yet
		return
	var action: String = SpawnCatalog.action_of(str(key))
	if action != "":
		player.client_send_action_to_server({"action": action})  # the server checks the role or the tool
		return
	player.client_send_action_to_server({"action": "spawn_prop", "key": str(key)})

## The spawn wheel's entries, with its Admin category for a player whose token holds an admin role.
func _build_spawn_wheel() -> Array:
	var roles: PackedStringArray = PlayerServices.token_roles()
	var withheld: Array = []
	if not Globals.is_dev_tool_enabled(&"spawn_wheel"):  # opened by a role: what that role may not run
		withheld = AdminRoles.CREATOR_WITHHELD_ACTIONS.filter(func(a: String) -> bool:
			return AdminRoles.withholds(a, roles))
	return SpawnCatalog.build_wheel(AdminRoles.grants_admin(roles), withheld)

func _on_emote_selected(key) -> void:
	player.client_send_action_to_server({"action": "emote", "key": str(key)})

## True while a radial menu (spawn OR emote) is open: the camera freezes and the cursor shows so you can
## move the mouse to reach its items (see _process). One check for both wheels (DRY).
func _any_wheel_open() -> bool:
	return (player._spawn_wheel != null and player._spawn_wheel.visible) \
		or (player._emote_wheel != null and player._emote_wheel.visible) \
		or (_ld != null and _ld.wheel_open())


## Who owns the cursor: the game (captured, drives the camera) or a panel on top of it (visible, drives
## the panel). ONE decision, shared by the on-foot and the seated paths -- the seated path returns early
## and used to skip it entirely, so the chart opened at the wheel had no pointer to click it with.
## Both writes are guarded: entering CAPTURED warps the cursor to the window centre, so it is the
## transitions that must stay rare, and the embedded game window reports a mode of its own.
func _apply_cursor_mode(ui_focus: bool) -> void:
	if _arriving and not _panel_open():
		player.mouse_motion = Vector2.ZERO  # hands off under the spawn splash; the cursor stays captured
		return
	if ui_focus:
		# Free, not captured: hidden is free too — the cursor put away while on the gamepad (InputDevice).
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or Input.mouse_mode == Input.MOUSE_MODE_CONFINED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		player.mouse_motion = Vector2.ZERO  # freeze the look while the panel has the pointer
	elif Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Development instruments, in one place: the sky clock, the moon lights, the light isolation and the
## debug panels. They read the world and change nothing in it, so they work in any state — on foot,
## seated, driving. Two rules hold for the whole family instead of being repeated on each key: a panel
## that owns the keyboard silences them (the chart's zoom shares the clock's two keys), and each one
## can be switched off for a build through Globals.
func _handle_dev_toggles(event: InputEvent) -> void:
	if _input_locked():
		return

	# Sky clock. Echo is allowed on purpose: holding the key sweeps the sky, which is the only
	# practical way to judge a sunset.
	if Globals.is_dev_tool_enabled("debug_time"):
		var step: float = 0.0
		if InputCombo.pressed(event, "debug_time_forward", true):
			step = Globals.DEBUG_TIME_STEP
		elif InputCombo.pressed(event, "debug_time_back", true):
			step = -Globals.DEBUG_TIME_STEP
		if step != 0.0:
			Globals.debug_time_offset += step
			# The planet only turns every few seconds (Planet.rotation_update_hz): show the new hour at
			# once, as before that refresh was slowed, rather than up to 4 s later.
			var body : Planet = Planet.of(player)
			if body != null:
				body.turn_now()

	# Moon lights on/off, so their contribution can be told apart from the city's own lamps.
	if (InputCombo.pressed(event, "debug_toggle_moon_lights")
			and Globals.is_dev_tool_enabled("debug_toggle_moon_lights")):
		# NOT `:=` -- `player` is untyped, so inference fails and the whole script stops parsing.
		var moons = player.get_node_or_null("MoonLights")
		if moons != null:
			moons.moon_lights_enabled = not moons.moon_lights_enabled
			moons.report_now()

	# Removes one light contributor at a time, to attribute what is lighting a surface.
	if (InputCombo.pressed(event, "debug_isolate_light")
			and Globals.is_dev_tool_enabled("debug_isolate_light")):
		var renderer = player.get_node_or_null("AtmosphereRenderer")
		if renderer != null:
			var labels := [
				"everything on",
				"NO AERIAL PERSPECTIVE: no air between the eye and the surface",
				"NO SKY REFLECTION: no specular",
				"NO SKY AMBIENT: no diffuse, the sky lights nothing",
			]
			print("[Atmosphere] %s" % labels[renderer.cycle_light_isolation()])

	# Names the lamps that light the point under the crosshair, and whether a wall stands between.
	if (InputCombo.pressed(event, "debug_light_probe")
			and Globals.is_dev_tool_enabled("debug_light_probe") and _light_probe != null):
		_light_probe.ask()
	if (InputCombo.pressed(event, "debug_light_watch")
			and Globals.is_dev_tool_enabled("debug_light_watch") and _light_watch != null):
		_light_watch.toggle()


## Open/confirm the radial wheels: emote on T, spawn on Alt+T. Called before the wheel lock in
## _unhandled_input so a wheel that is up still confirms on release. One place for both wheels (DRY).
## By default both actions sit on the same T key and differ ONLY by Alt, and Alt+T matches the plain
## T binding as well: the more precise binding owns the press (InputCombo), so one key opens one
## wheel. Without it a press opened both, the second hidden under the first, and releasing T spawned
## whatever sat under the cursor.
func _handle_radial_wheels(event: InputEvent) -> void:
	_service_wheel(event, "emote_wheel", player._emote_wheel, EmoteCatalog.build_wheel)
	_service_wheel(event, "spawn_wheel", player._spawn_wheel, _build_spawn_wheel)

## Hold-to-open / release-to-confirm lifecycle of ONE wheel. `build` supplies the entries (labels +
## keys come from the catalogue) and is only called when the wheel actually opens, so the catalogue
## is not rebuilt on every input event.
## The release is matched loosely (no exact_match) on purpose: letting go of Alt before T yields a
## release event with no Alt, which an exact match would drop and leave the spawn wheel stuck open.
## The `visible` check is what keeps a release from confirming a wheel that never opened — its press
## swallowed by a menu, a seat or an inactive player — and re-emitting a stale selection.
func _service_wheel(
	event: InputEvent, action: StringName, wheel: RadialMenu, build: Callable
) -> void:
	if wheel == null:
		return
	if InputCombo.pressed(event, action):
		wheel.open(build.call())
	elif event.is_action_released(action) and wheel.visible:
		wheel.confirm()

## The pause menu (Esc) is open, or the benchmark drives the view: a HARD modal — the game must ignore
## ALL player input (seated controls, radial wheels, jump, interaction…). Checked once at the top of
## _unhandled_input.
func _menu_open() -> bool:
	return GameOrchestrator.current_state == GameOrchestrator.GameStates.PAUSE_MENU or BenchmarkRunner.running

## The local player is typing in the chat: the keyboard belongs to the text field, not to gameplay.
## This MUST be part of the input lock, because most gameplay reads POLL the Input singleton
## (Input.is_action_just_pressed), which the focused LineEdit cannot consume — the OS keeps feeding
## it, so typing "crouch" used to actually crouch. Only event handlers (_unhandled_input) are
## shielded by the GUI swallowing the key.
func _chat_writing() -> bool:
	return player.direct_chat != null and player.direct_chat.can_write

## The 3D screen we are standing at has the keyboard — somebody is typing into one of its fields (the
## teleporter's coordinates, say). Same reason as [method _chat_writing], and the same danger: polled
## reads are not shielded by GUI focus, so typing "1750" into a height field would equip the mining
## tool (1) on the way past. Optional half of the screen contract: a screen that never takes text
## simply has no is_typing(), and nothing changes for it.
## The owner looks through the owner's camera. Always. Anything else is a bug, and this both says so
## and undoes it.
##
## ⚠️ WHY IT CAN BE STOLEN AT ALL. A Camera3D entering a viewport that has NO current camera makes
## ITSELF current — Godot does that for you. So any moment where ours stops being current hands the
## view to whichever camera happens to enter next, and the world is full of candidates: every remote
## avatar carries one (PlayerClient.setup switches it off), and every vehicle carries three for its
## mirrors. Losing it for a single frame is enough, and it never comes back on its own.
##
## Measured: a player seated in a truck that teleported ended up watching through the truck's
## rear-view camera, unable to move — the body was fine and other clients saw them correctly, so only
## the view had gone. Re-asserting costs one property read per frame.
func _keep_camera_ours() -> void:
	if player.camera == null:
		return
	# ⚠️ ASK THE VIEWPORT, never our own `current` flag. `current` is a property EACH camera carries,
	# and several can hold it at once — the viewport then renders whichever registered last. The first
	# version of this guard tested `player.camera.current`, so when somebody else's camera took the
	# view while our flag stayed true it returned immediately: no fix, and no warning either. That is
	# exactly what a driver saw, watching through an NPC's eyes with a silent log.
	var active: Camera3D = player.get_viewport().get_camera_3d()
	if active == player.camera:
		_camera_thief = ""
		return
	# Reported on CHANGE only. If a camera were to take the view back every frame, push_warning goes
	# through CustomLogger -> Obs -> the OpenTelemetry bridge and costs milliseconds a frame: the
	# probe would drown the log and the frame rate it is meant to explain.
	var who: String = str(active.get_path()) if active != null else "nobody"
	if who != _camera_thief:
		_camera_thief = who
		push_warning("[Camera] the owner's camera was taken by '%s' — taking it back" % who)
	player.camera.make_current()


func _screen_typing() -> bool:
	var screen: Node3D = player.screen_in_use
	return is_instance_valid(screen) and screen.has_method("is_typing") and screen.is_typing()

## Player input is locked: the pause menu is up, a radial wheel is open, OR the chat has the
## keyboard. No movement and no action fires (see _physics_process / _unhandled_input). A 3D screen
## does NOT lock input by merely being faced — you leave it by walking out of its zone, so movement
## must stay available while looking at one; it locks only while it actually holds the keyboard, and
## Escape gives that back (TeleporterUI._input).
func _input_locked() -> bool:
	return _modal_open() or _screen_typing()


## On the pad, the chart's button held past HELP_HOLD_S opens the controls help instead of the chart (F1
## opens it on the keyboard, see _unhandled_input). Open, it closes itself (ControlsHelp._input).
func _update_controls_help(delta: float) -> void:
	if not _map_pad_down:
		return
	_map_pad_held_s += delta
	if _map_pad_held_s >= HELP_HOLD_S:
		_map_pad_down = false  # spent: its release opens no chart
		_open_controls_help(InputDevice.Kind.GAMEPAD)


## The controls help on [param kind], in game only: not over a menu, the chat or the chart.
func _open_controls_help(kind: InputDevice.Kind) -> void:
	if _help != null and not _input_locked():
		_help.show_for(kind)


## The controls help is open: it owns the input like the chart does.
func _help_open() -> bool:
	return _help != null and _help.visible


## Where the player stands, for a bug report (BugReporter.locate): world and planet coordinates, frame.
func _bug_report_place() -> Dictionary:
	return DevReadouts.coordinates(player)


## Something MODAL owns the input: the pause menu, a radial wheel, the chat, the system chart, the
## controls help, the services terminal, a discovered place's name being typed. A 3D screen is deliberately NOT in this list — it takes the
## pointer, never the game — which is what lets the view still pan across a console while its filter
## box has the keyboard.
func _modal_open() -> bool:
	return _arriving or _panel_open()


## A panel or form is up over the game (the pause menu, a wheel, the chat, the chart, the DataPad…).
func _panel_open() -> bool:
	return _menu_open() or _any_wheel_open() or _chat_writing() or _star_map_open() or _help_open() or _services_open() \
			or (_places != null and _places.is_open()) or Screenshot.bug_reporter.is_open() \
			or (_ld != null and _ld.prompt_open())

## The play hints of our own situations (see PlayHints): on foot, floating, at the wheel or a passenger,
## carrying, the drill out. Each is a plain state of ours, asked by the panel a few times a second.
## Level 1 lines come once the basics of their situation are learnt: the speed limiter after the wheel.
func _offer_play_hints() -> void:
	var move : Array = [&"move_forward", &"move_left", &"move_back", &"move_right"]
	var seated := func() -> bool: return is_instance_valid(player._seat_node)
	PlayHints.provide(self, &"on_foot", [
		PlayHints.row(move, "%%HELP_MOVE"), PlayHints.row(&"jump"), PlayHints.row(&"sprint"),
		PlayHints.row(&"crouch"), PlayHints.row(&"toggle_flashlight"), PlayHints.row(&"star_map"),
		PlayHints.row(&"toggle_services"), PlayHints.row(&"controls_help"),
		PlayHints.row(&"prone", "", 1),
		PlayHints.row([&"walk_speed_up", &"walk_speed_down"], "%%HINT_WALK_PACE", 1),
		PlayHints.row(&"emote_wheel", "", 1), PlayHints.row(&"write_in_chat", "", 1),
		PlayHints.row(&"screenshot", "", 1),
	], func() -> bool: return not seated.call() and not player.floating and player.swimming == 0)
	PlayHints.provide(self, &"swimming", [
		PlayHints.row(move, "%%HELP_MOVE"), PlayHints.row(&"strafe_up"), PlayHints.row(&"strafe_down"), PlayHints.row(&"sprint"),
	], func() -> bool: return not seated.call() and player.swimming > 0, 5)
	PlayHints.provide(self, &"floating", [
		PlayHints.row(move, "%%HELP_MOVE"), PlayHints.row(&"strafe_up"), PlayHints.row(&"strafe_down"),
		PlayHints.row(&"eva_stabilize"),
		PlayHints.row([&"roll_left", &"roll_right"], "%%HINT_ROLL", 1),
	], func() -> bool: return not seated.call() and player.floating, 5)
	PlayHints.provide(self, &"driving", [
		PlayHints.row([&"vehicle_accelerate", &"move_left", &"vehicle_decelerate", &"move_right"], "%%HINT_DRIVE"),
		PlayHints.row(&"vehicle_ignition"), PlayHints.row(&"brake"),
		PlayHints.row(&"vehicle_lights"), PlayHints.row(&"vehicle_horn"), PlayHints.row(&"exit"),
		PlayHints.row(&"vehicle_speed_limiter", "", 1),
		PlayHints.row(&"vehicle_cruise_control", "", 1),
		PlayHints.row([&"vehicle_limiter_up", &"vehicle_limiter_down"], "%%HELP_LIMITER_SET", 1),
		PlayHints.row(&"vehicle_horn_special", "", 1), PlayHints.row(&"vehicle_reset", "", 1),
	], func() -> bool: return _is_driving() and not _flying_ship(), 10)
	# A ship's controls are not a truck's: no horn, six axes, and the mouse steers (see _send_flight_input).
	# Every key is the ship's own (ship_*, SHIP_KEYS); the limiter and the cruise control work as the
	# truck's (Spaceship maps them to flight).
	PlayHints.provide(self, &"piloting_ship", [
		PlayHints.row([&"ship_forward", &"ship_strafe_left", &"ship_back", &"ship_strafe_right"], "%%HINT_SHIP_MOVE"),
		PlayHints.row([&"ship_up", &"ship_down"], "%%HINT_SHIP_LIFT"),
		PlayHints.row([&"ship_limiter_up", &"ship_limiter_down"], "%%HINT_SHIP_SPEED"),
		PlayHints.row([&"ship_roll_left", &"ship_roll_right"], "%%HINT_ROLL"),
		PlayHints.row(&"ship_brake", "%%HINT_SHIP_BRAKE"), PlayHints.row(&"ship_free_look", "%%HINT_SHIP_FREE_LOOK"),
		PlayHints.row(&"ship_ignition"), PlayHints.row(&"ship_lights"), PlayHints.row(&"ship_ramp"),
		PlayHints.row(&"ship_exit"),
		PlayHints.row(&"ship_speed_limiter", "", 1),
		PlayHints.row(&"ship_cruise_control", "", 1),
		PlayHints.row(&"ship_reset", "", 1),
	], func() -> bool: return _is_driving() and _flying_ship(), 10)
	PlayHints.provide(self, &"passenger", [PlayHints.row(&"exit")],
			func() -> bool: return seated.call() and not _is_driving(), 10)
	PlayHints.provide(self, &"carrying", [
		PlayHints.row(&"action", "%%HUD_DROP"), PlayHints.row(&"carry_rotate_cw"),
		PlayHints.row(&"carry_free_rotate"),
	], func() -> bool: return player._owner_carrying, 20)
	PlayHints.provide(self, &"lying", [PlayHints.row(&"action", "%%HUD_BED_GET_UP")],
			func() -> bool: return is_instance_valid(player.lying_on), 20)
	PlayHints.provide(self, &"mining_tool", [
		PlayHints.row(&"aim"), PlayHints.row(&"perforate"), PlayHints.row(&"toggle_tool"),
		PlayHints.row(&"drop_tool"),
	], func() -> bool: return player.mining_tool != null and player.mining_tool.is_equipped(), 20)
	PlayHints.provide(self, &"repair_tool", [
		PlayHints.row(&"perforate", "%%HINT_REPAIR_STROKE"), PlayHints.row(&"repair_tool"),
		PlayHints.row(&"drop_tool"),
	], func() -> bool: return player.repair_tool != null and player.repair_tool.is_active(), 20)


## The system chart is modal: while it is up the mouse belongs to it, so gameplay input is frozen the
## same way a menu freezes it.
func _star_map_open() -> bool:
	# On a cab screen, the chart is part of the cab, not a screen over the game: driving goes on.
	return _star_map != null and _star_map.is_open() and not (_cab != null and _cab.hosting())

## The services terminal is modal in the same way (F3) -- and so is the gesture that brings it up, the
## wrist rising and the view closing in on it.
func _services_open() -> bool:
	return (_services != null and _services.is_open()) or (_wrist != null and _wrist.is_busy())



## The tablet's NAVIGATION tab: it closes itself and asks for the chart, which is exactly what F2
## does — one full-screen modal hands over to the other, they never stand side by side.
## The tablet shows its NAVIGATION tab: the chart, hosted there, opens; the tab left, it closes.
func _open_navigation() -> void:
	if _cab != null:
		_cab.release()  # the DataPad wants the chart: off the cab screen first
	if _star_map != null and not _star_map.is_open():
		_star_map.open()


func _close_navigation() -> void:
	if _star_map != null and _star_map.is_open():
		_star_map.close()


## A section asked for a place: show the chart in placement mode. The tablet opens its NAVIGATION
## tab, which is where the chart lives, and arms it so the right click's menu lays a mission marker
## instead of the click selecting whatever it lands on.
##
## [param radius_m] is the radius the asker's form says (0 = a point): the marker's starting width,
## and the wheel what moves it from there — the width comes back on the place itself.
func _begin_placement(radius_m: float) -> void:
	if _star_map == null or _services == null:
		return
	_wrist.open_with(_services.open_navigation)  # already up: the tablet asked, from the wrist
	_star_map.begin_poi_place(radius_m)
	_services.open_navigation()


## The chart named the place: hand it back to the form that asked (through the tablet), leave the
## placement mode, and take the player to where they can act on it — the creating form, with the
## place now shown and the name still theirs to give.
##
## When NO form asked — the player laid a marker on the chart for themselves, with no builder behind
## it — the place is theirs: it becomes a point of interest of their own (see
## [method _place_own_poi]). Offering it around instead used to lose it, or to hand it to a builder
## that had not asked for anything.
func _on_poi_placed(place: Dictionary) -> void:
	if _star_map != null:
		_star_map.end_poi_place()
	if _services == null or place.is_empty():
		return
	# The console knows which app asked for the place and hands it to that one: several forms can
	# be open, and opening the properties tab when it was the mission builder that asked is how the
	# player loses the thread of what they were doing — they land in the inventory, looking at a POI
	# form that never asked for anything.
	var app: String = _services.set_placed(place)
	if app == "":
		await _place_own_poi(place)
		return
	_services.open_placed_app(app)


## A form pointed at a point of interest: show it on the chart, which means going to the body it
## stands on and turning that body until the point faces you.
##
## Nothing is armed and nothing comes back: this is a request to look, not to pick. The chart fetches
## the point itself if the session's list does not hold it, so a point belonging to someone else's
## contract is still shown.
func _show_poi(poi_id: String) -> void:
	if _star_map == null or _services == null or poi_id == "":
		return
	_services.open_navigation()
	# Nothing armed, nothing to end: this is a request to look, not to pick. The chart fetches the
	# point itself if the session's list does not hold it, so a point belonging to someone else's
	# mission can still be shown as long as the player can READ it.
	if await _star_map.focus_service_poi(poi_id):
		return
	# It could not be shown — outside this player's reach, or on a body the chart has no data for.
	# An open chart that happens to show nothing is not an answer to a click that asked for a point.
	if _notifications != null:
		_notifications.inform(tr("%%SVC_MSG_POI_NOT_SHOWN"))


## The marker was laid on the chart with no form waiting for it: the player marked a place for
## themselves, so it becomes a point of interest of their own.
##
## It is the same shape a point placed by the mission builder gets, but owned by nobody: no `owner`
## in the body means the caller owns it, which is what the player's own list of points is made of.
## The width the wheel gave the marker is its radius, and a marker wheeled down to none is a point
## — carried by the ABSENCE of a radius, the service's own rule.
func _place_own_poi(place: Dictionary) -> void:
	var position: Variant = place.get("position", Vector3.ZERO)
	var coords: Vector3 = position as Vector3 if position is Vector3 else Vector3.ZERO
	var body := {
		"name": _marker_name(place),
		"x": coords.x,
		"y": coords.y,
		"z": coords.z,
	}
	var scene := str(place.get("scene", "")).strip_edges()
	if scene != "":
		body["scene"] = scene
	var system := str(place.get("system", "")).strip_edges()
	if system != "":
		body["system"] = system
	var radius := ServiceTypes.float_of(place.get("radiusM"))
	if radius > 0.0:
		body["radiusM"] = radius
	var result: Dictionary = await PlayerServices.poi_create(body)
	if not bool(result.get("ok", false)):
		if _star_map != null:
			_star_map.notice(HttpClient.describe_error(result))
		return
	var data: Variant = result.get("data")
	if data is Dictionary:
		MissionPoiCache.add(data as Dictionary)
	if _star_map != null:
		_star_map.notice(tr("%%SVC_MSG_POI_MARKED") % str(body["name"]))


## The name a marker gets when the player gives none: the body it stands on, so the list of the
## player's points says where each one is.
##
## The raw body key, the way the mission's own points are named ("Emplacement de mission — tarsis_3"):
## it is the one thing about the place that is always true, and a name is not worth a prompt.
func _marker_name(place: Dictionary) -> String:
	var scene := str(place.get("scene", "")).strip_edges()
	var label := scene if scene != "" and scene != "space" else tr("%%SVC_POI_OFFWORLD")
	return tr("%%SVC_POI_MARKER_DEFAULT") % label


## The mouse/camera is taken over: a menu, a wheel, the chat, the chart or the tablet is up, OR AltGr
## is held over an overlay panel (graphics options, debug readouts).
## Frees the cursor and takes the look off the mouse (see _process). One source.
func _ui_focus() -> bool:
	# A 3D screen is not in this list any more, typing included: the view stays free, the crosshair
	# points at it (_point_screen) and a click gives its keyboard back (_input).
	return _modal_open() or OverlayPanel.any_wants_pointer(get_tree())

# LOCAL DEV (do not commit): spawn a mining depot a few meters in front of the player.
func _spawn_depot() -> void:
	var spawn_pos: Vector3 = player.position + (-player.global_basis.z * 10.0)
	var parent = player.get_parent()
	# Robust to the scene layout: any parent without a uuid (SystemSandbox, a grouping node) = "".
	var parentuuid = str(parent.uuid) if "uuid" in parent else ""
	player.emit_signal(
		"client_action_requested",
		{
			"action": "spawn",
			"entity": "mining_depot",
			"position": {"x": spawn_pos.x, "y": spawn_pos.y, "z": spawn_pos.z},
			"scenename": "scenes/_universe/structures/industrial/mines/crusher.tscn",
			"parent_id": parentuuid,
		}
	)

func spawn_box(_boxscene: String, _type: String, _coeffz: float, _coeffy: float):
	# LOCAL DEV (do not commit): re-enabled to spawn mining rocks for testing.
	var item_spawn_position: Vector3 = player.position + (-player.global_basis.z * _coeffz) + player.global_basis.y * _coeffy
	var parent = player.get_parent()
	# Robust to the scene layout: any parent without a uuid (SystemSandbox, a grouping node) = "".
	var parentuuid = str(parent.uuid) if "uuid" in parent else ""
	player.emit_signal(
		"client_action_requested",
		{
			"action": "spawn",
			"entity": _type,
			"position": {
				"x": item_spawn_position[0],
				"y": item_spawn_position[1],
				"z": item_spawn_position[2]
			},
			"scenename": "scenes/props/" + _boxscene + ".tscn",
			"parent_id": parentuuid,
		}
	)

## The ONE CanvasLayer every remote name tag (and conversation line) is drawn on, created on demand
## under the tree root. Each avatar used to carry two CanvasLayers of its own; a CanvasLayer is a
## separate canvas pass for the renderer, and 60 of them cost 1.8 ms/frame with 30 players on
## screen — the same 30 labels on one layer cost nothing measurable (test/perf/remote_players_bench,
## `sharedtag`). The labels are still owned by this role: freed with it (see _notification).
static var _tag_layer: CanvasLayer = null

## The node the owner's full-screen layers hang from ([member _screens]), made on first use.
func _screens_root() -> Node:
	if _screens == null:
		_screens = Node.new()
		_screens.name = "OwnerScreens"
		# Deferred for the same reason as the tag layer below: the root may be busy setting up a scene.
		get_tree().root.add_child.call_deferred(_screens)
	return _screens


static func _name_tag_layer(tree: SceneTree) -> CanvasLayer:
	if not is_instance_valid(_tag_layer):
		_tag_layer = CanvasLayer.new()
		_tag_layer.name = NAME_TAG_LAYER_NAME
		# Deferred: an avatar built inside a scene's _ready (a bench, a test) finds the root busy
		# setting up that scene, and a plain add_child fails. The labels join the layer meanwhile and
		# enter the tree with it.
		tree.root.add_child.call_deferred(_tag_layer)
	return _tag_layer

## The prompt to talk to who is before us; false for nobody.
func _show_talk_prompt() -> bool:
	var what: String = speech.talk_prompt()
	if what != "":
		player.interact_label.text = _prompt(&"action", what)
	return what != ""


## Build what is drawn over a remote player's head: no name (one learns it when they give it, see Acquaintances), the
## place of the speech mark. The shared CanvasLayer keeps it in screen
## space (immune to the 3D camera), and _update_name_tag positions it over the head every frame.
func _setup_name_tag() -> void:
	var layer := _name_tag_layer(get_tree())
	_name_tag = ServiceStyle.over_the_world(Label.new(), 15)
	layer.add_child(_name_tag)


## Past this distance (m) a remote avatar wears the light skin and eye materials (HumanAppearance.set_detail);
## it gets the close-up ones back under the second one (a hysteresis, so it does not flicker at the edge).
const REMOTE_DETAIL_ENTER: float = 12.0
const REMOTE_DETAIL_EXIT: float = 10.0

## Whether this remote avatar currently wears its close-up materials.
var _remote_near: bool = true

## Under this distance (m) a remote avatar's face comes alive (HumanAppearance.set_life, FaceLife): it
## blinks, looks around, talks. Past the second one it is still again -- nobody sees a blink from there,
## and a live head costs a bake and ~10 MB of video memory.
const REMOTE_LIFE_ENTER: float = 7.0
const REMOTE_LIFE_EXIT: float = 9.0

## Whether this remote avatar's face is alive right now.
var _remote_alive: bool = false

## How often a live face is told how bright it is where it is (s): its pupils (FaceLife.daylight).
const REMOTE_LIGHT_CHECK_S: float = 2.0
var _light_checked_at: float = -1000.0

## Past this distance (m) a remote avatar wears its far head (HumanAppearance.set_far_head): the skin, the
## brows, the lashes and the beard, without the eyeballs -- half of the head's draws, and a head is the
## dearest part of an avatar to draw. The plain head comes back under the second one. Given for a screen of
## REMOTE_FAR_HEAD_LINES lines at REMOTE_FAR_HEAD_FOV, and scaled to the screen in use (far_head_scale).
const REMOTE_FAR_HEAD_ENTER: float = 16.0
const REMOTE_FAR_HEAD_EXIT: float = 14.0
## The screen's height (rendered lines) and the camera's vertical field of view (deg) the two distances
## above are given for: twice the lines, or a view twice as narrow, show a head twice as large.
const REMOTE_FAR_HEAD_LINES: float = 1080.0
const REMOTE_FAR_HEAD_FOV: float = 75.0

## Whether this remote avatar wears its far head right now.
var _remote_far_head: bool = false

## How long a body waits for its replicated look before wearing the one its uuid seeds (s): the look
## rides its own channel (zone 1), which enters a moment after the body's.
const LOOK_GRACE_S: float = 0.4

## Whether this avatar's look came from the network (its `appearance` property).
var _look_received: bool = false
## The look replicated for this body, and the citizen it stands for meanwhile (the `lent` property).
var _own_look: String = ""
var _stand_in := CitizenStandIn.new()


## Every avatar wears a look of its own. The one the server holds (`appearance`, see _wear_appearance)
## when it has one; else the one its uuid seeds (CharacterAppearance.from_uuid) -- the same on every
## machine, so everyone sees the same person: NPCs, and players who never made theirs. Our own body
## wears the look kept on this machine at once (CharacterStore), and an edit made offline is sent.
func _wear_default_look() -> void:
	var looks := _looks()
	if looks == null:
		return
	if not looks.appearance_applied.is_connected(_on_appearance_applied):
		looks.appearance_applied.connect(_on_appearance_applied)
	if not player.remote_player:
		# Our own face is seen in mirrors, close up: always alive, its mouth on our microphone.
		looks.set_life(true)
		var face := player.puppet.get_node_or_null(^"FaceLife") as FaceLife
		if face != null:
			face.own_voice = true
		var mine: CharacterAppearance = CharacterStore.saved()
		if mine != null:
			if not _look_received:
				looks.set_appearance(mine)
			if CharacterStore.is_pending():
				send_appearance(mine)
			return
	await get_tree().create_timer(LOOK_GRACE_S).timeout
	if _look_received or not is_instance_valid(looks):
		return
	var seed_text: String = str(player.client_uuid) if str(player.client_uuid) != "" else str(player.name)
	looks.set_appearance(CharacterAppearance.from_uuid(seed_text))


## Ask the server to make [param look] our player's look (validated there, then replicated to everyone
## and persisted). Worn here at once.
func send_appearance(look: CharacterAppearance) -> void:
	if player.remote_player or look == null:
		return
	var looks := _looks()
	if looks != null:
		looks.set_appearance(look)
	player.client_send_action_to_server({"action": "set_appearance", "appearance": look.encode()})


## The replicated `appearance` property: the look the server holds for this player. Ours is also kept
## on this machine (CharacterStore), for the menu and the next spawn.
func _wear_appearance(text: String) -> void:
	var look: CharacterAppearance = CharacterAppearance.decode(text)
	if look == null:
		push_warning("[Look] %s: replicated appearance is not a valid look, ignored" % player.client_uuid)
		return
	_look_received = true
	var looks := _looks()
	if looks != null:
		looks.set_appearance(look)
	if not player.remote_player:
		CharacterStore.confirm(text)


## This body stands for a citizen of a village's crowd ([param lent]), or no more (null).
func _stand_for_citizen(lent: Variant) -> void:
	if not _stand_in.stand_for(lent, _looks(), _animator, get_tree()):
		return
	if _wrist_model != null:
		_wrist_model.visible = not _stand_in.is_on()  # the crowd wears none
	if _stand_in.is_on():
		_look_received = true
	elif _own_look != "":
		_wear_appearance(_own_look)


func _looks() -> HumanAppearance:
	return player.puppet.get_node_or_null(^"HumanAppearance") as HumanAppearance if player.puppet != null else null


## Tell the avatar's face how bright it is where it stands, at most every [param every] s: the daylight that reaches the
## ground there, a lit room's under a roof.
func _light_the_face(every: float) -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	if now - _light_checked_at < every or player.puppet == null:
		return
	_light_checked_at = now
	var face := player.puppet.get_node_or_null(^"FaceLife") as FaceLife
	if face == null:
		return
	var light: float = FaceLife.LIT_ROOM
	var masks: Node = get_tree().get_first_node_in_group(&"weather_masks")
	if masks == null or not masks.call("inside", player.global_position):
		var planet: Planet = Planet.of(player)
		if planet != null:
			light = planet.daylight_through_weather_at(player.global_position)
	face.daylight = light


## A new body replaced the puppet's meshes: the distance LOD flips the shadows of the new ones.
func _on_appearance_applied() -> void:
	if player.remote_player:
		_puppet_meshes.assign(player.puppet.find_children("*", "MeshInstance3D", true, false))

## Distance LOD of a remote avatar, four times a second: beyond REMOTE_HALF_RATE_* its presentation
## (this role's _process and the MiningTool's) ticks every other frame — the network feeds it at
## 30 Hz anyway — and beyond REMOTE_SHADOW_DISTANCE its puppet stops casting the sun shadow. The
## half-rate switch keeps a hysteresis (invisible); the shadow uses one distance both ways, so it
## comes back exactly where it went out.
func _refresh_remote_lod() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var d: float = cam.global_position.distance_to(player.global_position)
	_remote_far = _beyond(_remote_far, d, REMOTE_HALF_RATE_ENTER, REMOTE_HALF_RATE_EXIT)
	_half_rate.enabled = _remote_far
	player.mining_tool.half_rate.enabled = _remote_far
	var near: bool = not _beyond(not _remote_near, d, REMOTE_DETAIL_ENTER, REMOTE_DETAIL_EXIT)
	if near != _remote_near:
		_remote_near = near
		if _remote_arms != null:
			_remote_arms.fingers = near  # a far VR avatar's fingers stay the clip's
	var alive: bool = not _beyond(not _remote_alive, d, REMOTE_LIFE_EXIT, REMOTE_LIFE_ENTER)
	if alive != _remote_alive:
		_remote_alive = alive
		var looks := _looks()
		if looks != null:
			looks.set_life(alive)
	if alive:
		_light_the_face(REMOTE_LIGHT_CHECK_S)
	var close_looks := _looks()
	if close_looks != null:
		close_looks.set_detail(near)  # said again each time: a complexion it was refused is asked for anew
		close_looks.near_eye(cam.global_position)
	var head_scale: float = far_head_scale(cam)
	var far_head: bool = _beyond(_remote_far_head, d, REMOTE_FAR_HEAD_ENTER * head_scale, REMOTE_FAR_HEAD_EXIT * head_scale)
	if far_head != _remote_far_head:
		_remote_far_head = far_head
		var looks := _looks()
		if looks != null:
			looks.set_far_head(far_head)
	var no_shadow: bool = d > REMOTE_SHADOW_DISTANCE
	if no_shadow != _remote_no_shadow:
		_remote_no_shadow = no_shadow
		var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if no_shadow \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for mesh in _puppet_meshes:
			if is_instance_valid(mesh):
				mesh.cast_shadow = mode

## A remote VR player's hands arrived ([param text], VrHandsCodec): its avatar's arms take them, built
## on the first ones. No time-out: Horizon sends a hand again only when it moved, so still hands are
## quiet; "" (the headset gone, or out of the hands' zone: Client.delete_player) gives them back.
func _remote_hands_in(text: String) -> void:
	var hands: Array = VrHandsCodec.decode(text)
	if hands.size() != 2:
		return
	_remote_hands = hands
	player.vr_hands_live = not (hands[0].is_empty() and hands[1].is_empty())
	if _remote_arms == null and not (hands[0].is_empty() and hands[1].is_empty()):
		_remote_arms = VrArms.new()
		_remote_arms.name = "RemoteVrArms"
		_remote_arms.setup(null, player)
		_remote_arms.source = func(side: int) -> Dictionary: return _remote_hands[side]
		_remote_arms.carrying = func() -> bool: return _remote_carrying
		_remote_arms.fingers = _remote_near
		add_child(_remote_arms)


## Threshold with hysteresis: cross `enter` to become true, fall back below `exit` to become false.
static func _beyond(current: bool, d: float, enter: float, exit: float) -> bool:
	return d > exit if current else d > enter


## How much larger than on the reference screen (REMOTE_FAR_HEAD_LINES, REMOTE_FAR_HEAD_FOV) a head shows
## through [param cam]: the far head's distances are multiplied by it. The lines are those rendered: the
## window's, times the 3D scale (a render scale of 0.5 halves them).
static func far_head_scale(cam: Camera3D) -> float:
	var view: Viewport = cam.get_viewport()
	if view == null:
		return 1.0
	var window := view as Window
	var lines: float = float(window.size.y) if window != null else view.get_visible_rect().size.y
	return head_scale_of(lines * view.scaling_3d_scale, cam.fov)


## The same from a screen's rendered lines and a vertical field of view (deg).
static func head_scale_of(lines: float, fov_deg: float) -> float:
	var reference: float = tan(deg_to_rad(REMOTE_FAR_HEAD_FOV) * 0.5)
	return lines / REMOTE_FAR_HEAD_LINES * reference / tan(deg_to_rad(clampf(fov_deg, 1.0, 179.0)) * 0.5)

## Freeze a remote avatar's animation while nobody can see it: out of the camera frustum (a
## VisibleOnScreenNotifier3D on the body, sized for every stance and a vault) or with the puppet
## hidden. Both conditions feed one refresh, so the pose resumes only when it is actually seen again.
## Not for the owner: its body is always around the camera (and its head-hide runs every frame).
func _setup_animation_dormancy(animator: Node) -> void:
	var notifier := VisibleOnScreenNotifier3D.new()
	notifier.name = "OnScreenNotifier"
	# Body frame: feet at the origin, up is +Y. Wide enough for prone and the arms of an emote, tall
	# enough for a 2 m climb — a box that is too tight would freeze a visible avatar mid-stride.
	notifier.aabb = AABB(Vector3(-1.2, -0.3, -1.2), Vector3(2.4, 2.8, 2.4))
	player.add_child(notifier)
	var refresh := func() -> void:
		if not is_instance_valid(animator) or not is_instance_valid(player.puppet):
			return
		animator.set_dormant(not notifier.is_on_screen() or not player.puppet.is_visible_in_tree())
	notifier.screen_entered.connect(refresh)
	notifier.screen_exited.connect(refresh)
	player.puppet.visibility_changed.connect(refresh)
	# is_on_screen() is only known once the renderer has culled a frame, and an avatar spawned
	# BEHIND us never gets a screen_exited (it was never on screen): check once the first frames
	# are drawn, then let the signals drive.
	_refresh_dormancy_later(refresh)

func _refresh_dormancy_later(refresh: Callable) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if is_inside_tree():
		refresh.call()

## The tag and the conversation line live on the shared layer, not under the body, so they no
## longer free with it: do it here, when this role dies with its player.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _dust != null:
			_dust.release()  # the cloud lives in the parent's frame, not under the body
		if is_instance_valid(_name_tag):
			_name_tag.queue_free()
		if is_instance_valid(_screens):
			_screens.queue_free()

## Project the head position to the screen (CPU, double precision) and place the 2D tag there,
## centered over the head and hidden when the player is behind the camera.
func _update_name_tag() -> void:
	if _name_tag == null:
		return
	var cam := get_viewport().get_camera_3d()
	# Anchored on the ANIMATED HEAD, not on a height. The tag used to sit at a fixed 2.2 m above
	# the feet, so it never moved; keying it to the stance only turned that into three discrete
	# heights, which SNAP -- a capsule height is a physics abstraction with three values, while a
	# head moves continuously, through the crouch/prone TRANSITIONS as much as through the stride.
	# head_mount is the attachment point the torch already rides, built for every avatar, so this
	# costs nothing new and is right by construction: wherever the animation puts the head, the
	# label follows. The stance height stays the fallback for the frames before the rig exists.
	var crown: Vector3 = (
		player.head_mount.global_position if is_instance_valid(player.head_mount)
		else player.global_position + player.global_transform.basis.y * player.stance_height()
	)
	var head: Vector3 = crown + player.global_transform.basis.y * NAME_TAG_CLEARANCE
	# Hide when behind the camera or farther than the cutoff (too far to read anyway).
	if cam == null or cam.is_position_behind(head) \
			or player.global_position.distance_to(cam.global_position) > NAME_TAG_MAX_DISTANCE:
		_name_tag.visible = false
		speech.place_mark(null)
		return
	_name_tag.visible = true
	_name_tag.position = cam.unproject_position(head) - _name_tag.size * 0.5
	speech.place_mark(_name_tag)

## Owner-local: predict whether the carry key picks up or drops, to stow/unstow the
## perforator right away. The server stays authoritative (it may reject, e.g. a piece
## already taken); a mismatch self-corrects on the next interaction.
func _predict_carry_stow(aim: Node) -> void:
	_expect_crate_gesture(aim)
	if player._owner_carrying:
		player._owner_carrying = false
		player.mining_tool.set_stowed(false)
		return
	# Predict with the SAME validated target we send the server (it already passed the
	# line-of-sight + not-carried-by-another checks), so the optimistic stow can't flicker
	# into a brief "[E] Drop" when the grab is actually blocked (wall / another player's prop).
	if aim != null and aim.interact():
		player._owner_carrying = true
		player.mining_tool.set_stowed(true)

## Owner-local: the crate asked for is on the ground at our feet, or is to be laid there, and we stand still: the server has us do it
## with the whole body (PlayerServer._begin_crate_gesture). Until it says so the arms stay as they are, instead of going up, or down,
## and back.
func _expect_crate_gesture(aim: Node) -> void:
	if player.crate_gesture == null or player.vr_rig != null or player.stance != 0 or player.input_direction != Vector2.ZERO:
		return
	if player._owner_carrying:
		var held: Node3D = _placement_marker.held() if _placement_marker != null else null
		if held == null or not bool(_placement_marker.place.get("on_surface", false)):
			return
		var size: Vector3 = CRATE_GESTURE.box_of(held, held.transform).size
		var spot: Vector3 = player.to_local(_placement_marker.place["position"])
		if CRATE_GESTURE.way_to(AABB(spot - Vector3(size.x * 0.5, 0.0, size.z * 0.5), size)) != Vector3.INF:
			player.crate_gesture.expect(CRATE_GESTURE.PLACE)
	elif aim is Node3D and aim.interact() and CRATE_GESTURE.way_to(CRATE_GESTURE.box_of(aim,
			player.global_transform.affine_inverse() * (aim as Node3D).global_transform)) != Vector3.INF:
		player.crate_gesture.expect(CRATE_GESTURE.LIFT)


## Apply a server->client property update (position, rotation, torch, carry prompt, mining state,
## carry reconciliation). Only a client receives this for a player; the Player facade delegates here.
func client_channel_data_update(data: Dictionary) -> void:
	# Whether this update is a live change rather than the spawn snapshot, as it was on arrival:
	# _sfx_live turns true halfway down, and a sound decided after that line must not take the
	# snapshot of a crouched or carrying avatar for a move it just made.
	var live: bool = _sfx_live
	if data.has("position"):
		player.position = Vector3(
			data["position"]["x"],
			data["position"]["y"],
			data["position"]["z"]
		)
	if data.has("rotation"):
		player.rotation = Vector3(
			data["rotation"]["x"],
			data["rotation"]["y"],
			data["rotation"]["z"]
		)
	if data.has("lent") and player.remote_player:
		_stand_for_citizen(data["lent"])  # before the look, which must not undress the citizen
	if data.has("appearance"):
		_own_look = str(data["appearance"])
		if not _stand_in.is_on():
			_wear_appearance(_own_look)
	if data.has("flashlight"):
		var torch_on := bool(data["flashlight"])  # replicated torch state (owner + remotes)
		# Click only on a REAL flip, and never on the state a remote player spawns with (a torch that
		# was already lit before we ever saw them must not click in our ears).
		if _sfx_live and torch_on != player.flashlight.visible:
			_play_torch_sfx(torch_on)
		player.flashlight.visible = torch_on
	if data.has("torch_uv"):
		player.torch_uv = bool(data["torch_uv"])  # replicated UV mode (owner + remotes)
		player.apply_torch_mode()
	if data.has("is_npc"):
		player.is_npc = bool(data["is_npc"])
	speech.receive(data, live)
	if data.has("carry_prompt") and not player.remote_player:
		player._carry_prompt = str(data["carry_prompt"])  # server-decided E prompt for the owner
	if data.has(Player.MINING_TOOL_KEY):
		var owns := bool(data[Player.MINING_TOOL_KEY])
		if _sfx_live and player.remote_player and owns and not player.owns_mining_tool:
			_play_clothes_sfx(false)  # took a tool (the owner heard it on the key: _predict_carry_stow)
		player.owns_mining_tool = owns  # the server's say, owner and remotes
	if data.has(Player.REPAIR_TOOL_KEY):
		var owns_wrench := bool(data[Player.REPAIR_TOOL_KEY])
		if _sfx_live and player.remote_player and owns_wrench and not player.owns_repair_tool:
			_play_clothes_sfx(false)
		player.owns_repair_tool = owns_wrench
		if not owns_wrench and player.repair_tool != null and not player.remote_player:
			player.repair_tool.set_active(false)  # put down: out of our hands
	if data.has(Player.REPAIR_TOOL_OUT_KEY) and player.remote_player and player.repair_held != null:
		player.repair_held.show_held(bool(data[Player.REPAIR_TOOL_OUT_KEY]))  # ours is shown at once
	if data.has("screen_event") and data["screen_event"] is Dictionary:
		# What a 3D screen near this player is doing (ScreenTarget.announce), whoever used it: every
		# client around shows it. Stamped, so a re-broadcast of an old one is ignored.
		ScreenTarget.receive(get_tree(), data["screen_event"])
	if not player.remote_player and data.has("seat"):
		# Our own bed, from the seat STATE: the "seat:bed" EVENT shares the `action` field with the
		# tools' stow sent with it, and Horizon keeps the last of the two -- read from the event, we
		# lay on the server and stood here, locked (playtest 2026-10-21).
		_posture_known = true
		var lying: bool = str(data["seat"]) == "bed"
		if lying and not is_instance_valid(player.lying_on):
			# The bed we asked to lie on (BedSpot.interact), or, arriving, our own: the server wakes us there.
			player.lying_found = not is_instance_valid(player.bed_asked)
			_lie_on(_own_bed() if player.lying_found else player.bed_asked)
		elif not lying:
			_bed_pending = false
			if is_instance_valid(player.lying_on):
				# Up from the bed: the server stood us still; tell it what we hold now, even unchanged.
				player.client_last_input_direction = Vector2.INF
				# And look ahead again, as out of a seat: the free look from the pillow (up at the ceiling,
				# turned aside) stayed on the view, and we walked one way looking another (playtest 2026-10-21).
				player.camera_pivot.rotation = Vector3.ZERO
			player.lying_on = null
		if is_instance_valid(player.lying_on):
			player.seated_role = "bed"
		elif player.seated_role == "bed":
			player.seated_role = ""
	if data.has("action"):
		# The server tags each jump "jump:<n>". "action" is a replicated STATE (Horizon merges it into
		# the player object and may re-broadcast it: new subscriber, zone re-entry…), so the same value
		# can land here several times — playing on every arrival made one jump sound like a burst. Only
		# a value we have never seen is a new jump.
		var action := str(data["action"])
		if action.begins_with(JUMP) and action != _last_jump_action:
			_last_jump_action = action
			player.is_jumping = true
			_airborne = true  # feet off the ground: no footsteps until we land (see _update_footsteps)
			_air_time = 0.0
			if _sfx_live:  # not the spawn snapshot: someone really jumped
				_play_jump_sfx()
		elif action.begins_with("land") and action != _last_land_action:
			_last_land_action = action
			if _airborne and _sfx_live:
				_kick_dust(1.0, LAND_DUST_GRAINS)  # the landing raises more than a step
			_airborne = false  # crisp: the server just touched ground -> end the jump loop now
		elif action.begins_with("tap:") and action != _last_tap_action:
			_last_tap_action = action
			# Another body tapping a screen. Ours already played on the click; an arrival sees none (old).
			var tapped: Variant = ScreenPoke.parse_tap(action)
			if player.remote_player and _sfx_live and tapped != null:
				show_screen_tap(tapped)
		elif action.begins_with("blip:") and action != _last_blip_action:
			_last_blip_action = action
			# A screen's button answered another body's press. Ours already played on the click.
			var blipped: Variant = ScreenPoke.parse_blip(action)
			if player.remote_player and _sfx_live and blipped != null:
				player.play_screen_blip(blipped)
		elif action.begins_with("hold:") and action != _last_hold_action:
			_last_hold_action = action
			# Another body keeping its finger on a screen: the arm stays out a little longer, there.
			var held_at: Variant = ScreenPoke.parse_hold(action)
			if player.remote_player and _sfx_live and held_at != null:
				player.tap_point = held_at
				player.tap_hold_until_ms = Time.get_ticks_msec() + int(ScreenPoke.HOLD_KEEP_S * 1000.0)
		elif action.begins_with(CRATE_GESTURE.WORD) and action != _last_crate_action:
			_last_crate_action = action
			if live and player.crate_gesture != null:  # (one that was under way when we came is over, or as good as)
				player.crate_gesture.begin(action)
		elif action.begins_with("emote:") and action != _last_emote_action:
			_last_emote_action = action
			var emote: String = action.split(":")[1]  # "emote:<key>:<n>" -> the emote key, "" when one is over
			if _sfx_live or emote != BodyHands.REACH_EMOTE:  # the last door worked before we came is old
				player.emote_key = emote
			var reached: Variant = BodyHands.parse_reach(action)  # with the point the hand goes to, or not
			if reached != null and _sfx_live:
				player.reach_point = reached
				player.reach_serial += 1
		elif action.begins_with("seat:") and action != _last_seat_action:
			_last_seat_action = action
			var seat_role: String = action.split(":")[1]
			if _sfx_live and seat_role != _seated_announced:
				_play_clothes_sfx(true)  # sitting down (not a refused exit telling us we still sit)
			_seated_announced = seat_role
			if player.remote_player:
				player.seated_role = action.split(":")[1]  # "seat:<role>:<n>" -> drive/passenger sit pose
			else:
				_unseated_ms = 0  # the server seats us: its state is to be believed again (_keep_seat_true)
		elif action.begins_with("unseat") and action != _last_seat_action:
			_last_seat_action = action
			_seated_announced = ""
			if _sfx_live:
				_play_clothes_sfx(true)  # getting up
			if player.remote_player:
				player.seated_role = ""  # left the seat -> normal locomotion pose
			else:
				# The server's state shows us seated a moment longer than its word (_keep_seat_true).
				_unseated_ms = Time.get_ticks_msec()
				if player._seat_vehicle_uuid != "":
					# We are out: either the seat we optimistically took was refused (occupied/blocked), or
					# the exit we asked for was granted. Both land here, and both mean the same thing.
					# Keyed on the VEHICLE uuid, not on _seat_node: the seat node dies with the vehicle when
					# it leaves our GORC radius, and a freed reference must not be what decides whether we
					# are allowed to stand up again.
					_leave_vehicle()
		elif action.begins_with("stow:") and action != _last_stow_action:
			# Boarding put our tools away. An EVENT rather than the `tools` state, because the state is
			# delta-compressed and a stow that changes nothing on the wire never arrives.
			_last_stow_action = action
			player.mining_tool.apply_authoritative_tool("")
		elif action.begins_with("retreat:") and action != _last_retreat_action:
			_last_retreat_action = action
			_retreat_until_ms = Time.get_ticks_msec() + RETREAT_SHOWN_MAX_MS if action.begins_with("retreat:on:") else 0
		elif action.begins_with("vault:") and action != _last_vault_action:
			_last_vault_action = action
			player.vault_key = action  # "vault:<key>:<height>:<n>" -> the animator plays the matching climb clip
			if _sfx_live:  # not the spawn snapshot: someone really vaulted -> the per-type sound
				_play_vault_sfx(action.split(":")[1])
		elif action.begins_with("ld:") and action != _last_ld_action:
			_last_ld_action = action
			# The server refused one of OUR level-design requests: say why. Not on the spawn snapshot.
			if not player.remote_player and _sfx_live:
				_notifications.inform(tr(LdNotices.key_of(action)))
	_sfx_live = true  # from now on, replicated changes are real events → they get their sound
	if data.has("stance"):
		var stance := int(data["stance"])
		if live and stance != player.stance:
			_play_clothes_sfx(true)  # crouching, lying down, standing back up
		player.stance = stance  # server-owned: owner reads the echo AND remotes get the pose
	if data.has("voice_reach") and (player.remote_player or not _sfx_live):  # ours: as we left it, then our key's
		player.voice_reach = VoiceReach.valid(data["voice_reach"])
		if not player.remote_player:
			player.get_node("UserInterface").show_voice_reach(player.voice_reach, VoiceReach.range_of(player))
	if data.has("floating"):
		player.floating = bool(data["floating"])  # weightless: no footsteps (see _update_footsteps)
	if data.has("thrusting"):
		player.thrusting = bool(data["thrusting"])  # EVA hiss (see _update_thruster)
	if data.has("swimming"):
		player.swimming = int(data["swimming"])  # no footsteps, the swimming clips (Swimmer)
		if player.swimming > 0:
			_airborne = false  # the water caught the fall
	# Replicated mining state (tool visibility, camera aim, perforation) is applied
	# on remote players by the MiningTool component.
	# The OWNER obeys the authoritative tool state as well. It used to be applied on remote avatars
	# only, so anything the server decided about our own hands — stowing on boarding, say — showed on
	# everyone else's screen and not on ours.
	if not player.remote_player and data.has("tools"):
		# A tool out that the player does not own is a record from before the dispensers: stays away.
		player.mining_tool.apply_authoritative_tool(str(data["tools"]) if player.owns_mining_tool else "")
	if player.remote_player:
		if data.has("head"):
			# Look pitch is a GENERAL player property: the body owns applying it to its camera pivot, and
			# every component consumes it (the puppet's head-tilt, the mining tool's aim) — one writer, DRY.
			player.camera_pivot.rotation.x = float(data["head"])
		if data.has("head_yaw"):
			player.camera_pivot.rotation.y = float(data["head_yaw"])  # seated free-look yaw (0 while standing)
		if data.has("tools") and not player.owns_mining_tool:
			data = data.duplicate()
			data["tools"] = ""  # a record from before the dispensers: no tool shown that is not owned
		player.mining_tool.apply_remote(data)
		if data.has("carrying"):
			var carrying := bool(data["carrying"])
			if live and carrying and not _remote_carrying:
				_play_clothes_sfx(false)  # took a crate (the owner heard it on the key: _predict_carry_stow)
			if carrying != _remote_carrying and player.crate_gesture != null:
				player.crate_gesture.answered()  # (its word, if any, came with it: above)
			_remote_carrying = carrying  # drives the remote avatar's carry pose
		if data.has("datapad"):
			player.datapad_raised = bool(data["datapad"])  # its wrist up, reading its DataPad (WristRaise)
		if data.has("vr_hands"):
			_remote_hands_in(str(data["vr_hands"]))
		if data.has("seat"):
			# The seat STATE ("driver" / "passenger" / ""), not the "seat:"/"unseat:" EVENT handled
			# above. Both arrive together on a live change, and only this one survives in Horizon's
			# snapshot — `action` is overwritten by the next event on that shared field. This is
			# therefore what tells a client arriving LATER (fresh connection, or the player walking
			# into its GORC zone) that the avatar it just built is sitting rather than standing.
			player.seated_role = str(data["seat"])
			player.lying_found = not live and player.seated_role == "bed"  # in bed when we first saw it
	elif data.has("carrying"):
		# Owner: reconcile the optimistic carry prediction with the server's verdict
		# (e.g. a missed pickup) so we never get stuck stowed (issue #124).
		if player.crate_gesture != null:
			player.crate_gesture.answered()
		var server_carrying := bool(data["carrying"])
		if server_carrying != player._owner_carrying:
			player._owner_carrying = server_carrying
			player.mining_tool.set_stowed(server_carrying)

# ------------------------------------------------------------------------------
# Audio SFX (client only — the game server has no audio). Sounds are positional and played on EVERY
# player body, ours and the remote avatars', so you hear the others walk, jump and click their torch.
# ------------------------------------------------------------------------------
## Derive this body's motion from its LOCAL position delta (the planet's own motion is excluded — same
## reasoning as the footsteps below) and cache it on the facade, so the footsteps AND the puppet's
## CharacterAnimator read one shared computation. Runs for the owner AND every remote avatar (a remote
## has no velocity / is_on_floor to read, only its interpolated position — exactly enough here).
func _sample_locomotion(delta: float) -> void:
	var here: Vector3 = player.position
	var moved: Vector3 = here - _loco_last_position
	_loco_last_position = here
	var dt: float = maxf(delta, 0.0001)
	var teleport: bool = moved.length() > 5.0  # spawn offset / reparent snap: not real walking
	var body_basis: Basis = player.transform.basis
	var up: Vector3 = body_basis.y.normalized()  # body's own up (gravity-oriented, in the LOCAL frame)
	var climb: float = moved.dot(up)
	var horizontal: Vector3 = moved - up * climb
	var local: Vector3 = body_basis.inverse() * horizontal  # body frame: -Z forward, +X right
	# Raw per-frame motion is bursty (30 Hz position + interpolator settling => some frames move 0), which
	# would flicker the walk animation idle<->walk. Low-pass speed/direction; the footsteps use the same
	# smoothed speed (its integral is preserved, so the step cadence is unchanged).
	if teleport:
		_smooth_speed = 0.0
		_smooth_forward = 0.0
		_smooth_right = 0.0
	else:
		var k: float = clampf(delta * LOCO_SMOOTH_RATE, 0.0, 1.0)
		_smooth_speed = lerpf(_smooth_speed, horizontal.length() / dt, k)
		_smooth_forward = lerpf(_smooth_forward, -local.z / dt, k)
		_smooth_right = lerpf(_smooth_right, local.x / dt, k)
	# Yaw rate (rad/s) around up: how fast the body pivots, for the in-place turn animation. Signed angle
	# the flattened body-forward swept since last frame, over dt. Zeroed on a teleport/reparent snap.
	var forward_now: Vector3 = -body_basis.z
	var yaw_rate: float = 0.0
	if not teleport and _loco_last_forward != Vector3.ZERO:
		var prev_flat: Vector3 = _loco_last_forward - up * _loco_last_forward.dot(up)
		var now_flat: Vector3 = forward_now - up * forward_now.dot(up)
		if prev_flat.length() > 0.01 and now_flat.length() > 0.01:
			yaw_rate = prev_flat.normalized().signed_angle_to(now_flat.normalized(), up) / dt
	_loco_last_forward = forward_now
	_smooth_yaw_rate = 0.0 if teleport else lerpf(_smooth_yaw_rate, yaw_rate, clampf(delta * LOCO_SMOOTH_RATE, 0.0, 1.0))
	var shown := Vector2(_smooth_right, _smooth_forward)  # x right, y forward (m/s)
	var shown_speed: float = _smooth_speed
	if _owner_gait_from_keys() and not teleport:
		var asked: float = player.gait_speed(_sprint_sent, _walk_speed_target, player.stance, player._owner_carrying)
		_intent = intent_step(_intent, player.input_direction, asked, player.acceleration, delta)
		var following: bool = _smooth_speed >= _intent.length() * INTENT_FOLLOW_SHARE
		_intent_blocked_s = 0.0 if following else _intent_blocked_s + delta
		if _intent_blocked_s < INTENT_BLOCKED_S:
			shown = _intent
			shown_speed = _intent.length()
	else:
		_intent = Vector2(_smooth_right, _smooth_forward)  # the keys take over from the motion as it is
		_intent_blocked_s = 0.0
	player.locomotion_sample = {
		"planar_speed": shown_speed,
		"climb_speed": absf(climb) / dt,
		"forward": shown.y,
		"right": shown.x,
		"airborne": _airborne,
		"seated": player.seated_role not in ["", "bed"],  # replicated seat state (see Player.seated_role)
		"lying": player.seated_role == "bed",  # on a bed: the lay clip (CharacterAnimator)
		"lying_found": player.lying_found,  # found in bed: its last pose at once, no lying down
		"driver": player.seated_role == "driver",
		"carrying": _remote_carrying if player.remote_player else player._owner_carrying,
		"stance": player.stance,  # 0 standing / 1 crouched / 2 prone (server-owned, drives crouch/crawl anim)
		"yaw_rate": _smooth_yaw_rate,  # turn rate (rad/s) around up, for the in-place turn animation
		"teleport": teleport,
	}

## OWNER on foot: the animation and the footsteps follow the gait OUR KEYS ask for, instead of the
## motion measured on the body -- which only moves once the server has answered (a round trip), and is
## smoothed on top (LOCO_SMOOTH_RATE) because it arrives in 30 Hz bursts. Pressing Shift showed the
## run 0.6 s later (playtest 2026-10-19). Only we see our own animation, so this guess never becomes
## state (ADR 0002); the remote avatars keep the measured motion. Not seated, weightless, in the air
## or in god mode, nor walked by the server (a mine layer falling, an emote that walks, up to a crate): there the keys do not set
## the gait.
func _owner_gait_from_keys() -> bool:
	return not player.remote_player and player.seated_role == "" and not player.floating and player.swimming == 0 \
			and not player.god_mode and not _airborne \
			and Time.get_ticks_msec() >= _retreat_until_ms and EmoteCatalog.walks_at(player.emote_key) <= 0.0 \
			and not (player.crate_gesture != null and player.crate_gesture.walks())


## The gait the keys ask for after one frame, in the body's frame (x right, y forward, m/s): from
## [param current] toward [param input] (the move axes, -y forward as the server reads them) at
## [param speed], no faster than [param acceleration] -- the ramp the server gives the body. Static and
## pure: tested without a player.
static func intent_step(current: Vector2, input: Vector2, speed: float, acceleration: float,
		delta: float) -> Vector2:
	var target: Vector2 = Vector2(input.x, -input.y).normalized() * speed if input != Vector2.ZERO else Vector2.ZERO
	return current.move_toward(target, acceleration * maxf(delta, 0.0))


## Roll (roll_left / roll_right) about the view axis, weightless only: with a gravity area the body is
## held upright by orient_player. With momentum: the key accelerates the roll, and a released roll dies out
## on its own at 0.98 a tick (the strafes no longer do: nothing brakes a drift but eva_stabilize).
## The body's rotation already goes to the server with each move, so nothing new crosses the wire.
func _update_roll(delta: float) -> void:
	var roll: float = 0.0 if _input_locked() else Input.get_axis("roll_left", "roll_right")
	_roll_rate += roll * player.float_roll_accel * delta
	_roll_rate = clampf(_roll_rate, -player.float_roll_speed, player.float_roll_speed)
	_roll_rate *= pow(0.98, delta * Engine.physics_ticks_per_second)
	if absf(_roll_rate) > 0.0001:
		player.rotate_object_local(Vector3.BACK, -_roll_rate * delta)
	else:
		_roll_rate = 0.0


## Footsteps, measured in DISTANCE WALKED rather than time: one step per `sfx_footstep_stride` metres.
## The cadence then follows the speed for free (running covers ground faster => faster steps), it works
## the same on our own body and on a remote avatar (whose position is interpolated, with no velocity or
## is_on_floor to read), and a player pushed around without walking makes no sound.
func _update_footsteps(delta: float) -> void:
	if player.sfx_footsteps == null:
		return
	var s: Dictionary = player.locomotion_sample
	if s.is_empty():
		return
	# Seated in a vehicle, a teleport / spawn snap (the whole offset in one frame), or floating — an EVA,
	# the dev flight: nothing under the feet to step on.
	if bool(s["seated"]) or bool(s["teleport"]) or player.floating or player.swimming > 0:
		_step_distance = 0.0
		return
	var climb_speed: float = float(s["climb_speed"])  # vertical part: jumping / falling / a lift
	# Airborne: no footsteps until we land. The vertical-speed test alone is NOT enough — at the top of
	# a jump the vertical speed passes through zero, so a jump made while running forward would sneak a
	# step out in mid-air. The jump event opens the window; a slow vertical speed, once we have actually
	# been in the air a moment, closes it (that is the landing).
	if _airborne:
		_air_time += delta
		if _air_time > MIN_AIR_TIME and climb_speed < MAX_LANDED_CLIMB_SPEED:
			_airborne = false
			_kick_dust(1.0, LAND_DUST_GRAINS)
		else:
			_step_distance = 0.0
			return
	if climb_speed > MAX_STEP_CLIMB_SPEED:  # falling off a ledge: no jump event, caught here
		return
	# Standing still is NOT perfectly still: the replicated position is rounded (half a centimetre) and
	# the body settles on the terrain, so a raw accumulator drifts and eventually fires a phantom step
	# while we only look around. Below a real walking speed, nothing counts and the tally resets.
	var planar_speed: float = float(s["planar_speed"])
	if planar_speed < MIN_WALK_SPEED:
		_step_distance = 0.0
		return
	_step_distance += planar_speed * delta
	if _step_distance < player.sfx_footstep_stride:
		return
	_step_distance = 0.0
	_play_footstep()

## One footstep, on the surface actually under the foot. The no-repeat draw and the pitch spread live
## in SurfaceSounds, shared with every other consumer instead of copied per caller.
func _play_footstep() -> void:
	var sample: AudioStream = player.sfx_footsteps.pick(_surface_family, _step_last_sample)
	_step_last_sample = sample
	Sfx3D.play_pitched(player, sample, player.sfx_footstep_db, player.sfx_footstep_falloff,
			player.sfx_footstep_distance, player.sfx_footstep_attenuation,
			player.sfx_footsteps.random_pitch(), Vector3.ZERO, true)
	# The foot scuffs harder at a run: from a light puff at a walk to a full one at sprint speed.
	var pace: float = float(player.locomotion_sample.get("planar_speed", 0.0)) / maxf(player.sprint_speed, 0.1)
	_kick_dust(lerpf(0.35, 1.0, clampf(pace, 0.0, 1.0)), STEP_DUST_GRAINS)

## A puff of the ground under the feet (see DustEmitter): the step's and the landing's, on the surface
## the footsteps already sampled. Nothing while floating: there is no ground to stir.
func _kick_dust(strength: float, grains: int) -> void:
	if player.dust == null or player.floating or player.swimming > 0:
		return
	if _dust == null:
		_dust = DustEmitter.new(player, player.dust, 48, 1.8)
	var up: Vector3 = player.global_basis.y.normalized()
	_dust.puff(player.global_position, _surface_family, strength, up * 0.4, grains,
			0.12 * grains, 0.35)

## Refresh the cached surface family. Called from _physics_process — the ONLY place a ray may be cast,
## since direct_space_state is null everywhere else — and throttled, because a step happens every metre
## or two while physics runs at 60 Hz.
func _sample_surface(delta: float) -> void:
	_surface_age += delta
	if _surface_age < SURFACE_SAMPLE_S:
		return
	_surface_age = 0.0
	if player.remote_player and not _remote_surface_wanted():
		return
	# The probe WITH its reasoning, once: the footsteps use the family, the debug panel the rest.
	_surface_info = SurfaceProbe.explain_under(
		player, SurfaceProbe.down_of(player), SurfaceProbe.FOOT_REACH_M, Globals.MASK_OBSTACLE)
	_surface_family = StringName(_surface_info.get("family", &""))

## Whether a REMOTE avatar's ground is worth a ray now. Every avatar drawn here casts one every
## SURFACE_SAMPLE_S, and a crowd of them multiplies it; what it feeds is the footsteps and their dust.
## Nothing to hear past the footsteps' cut-off, nothing new under feet that stay put, and nothing to
## step on in a seat: the family sampled last stands until the avatar walks within earshot again.
func _remote_surface_wanted() -> bool:
	var s: Dictionary = player.locomotion_sample
	if not _surface_info.is_empty() and not s.is_empty():
		if bool(s["seated"]) or float(s["planar_speed"]) < MIN_WALK_SPEED:
			return false
	var cam: Camera3D = player.get_viewport().get_camera_3d() if player.is_inside_tree() else null
	if cam == null:
		return true
	return cam.global_position.distance_to(player.global_position) <= player.sfx_footstep_distance


## The torch was just flipped (replicated state): click it. Silent on the spawn snapshot (see _sfx_live).
func _play_torch_sfx(on: bool) -> void:
	if on:
		Sfx3D.play(player, player.sfx_torch_on, player.sfx_torch_on_db, player.sfx_torch_on_falloff,
				player.sfx_torch_on_distance, player.sfx_torch_on_attenuation, true)
	else:
		Sfx3D.play(player, player.sfx_torch_off, player.sfx_torch_off_db, player.sfx_torch_off_falloff,
				player.sfx_torch_off_distance, player.sfx_torch_off_attenuation, true)

## The body starts an action: its clothes rustle, a [param whole_body] move (into or out of a seat, a
## stance change) with a long take, a quick one (a crate, a tool, a door) with a short take.
func _play_clothes_sfx(whole_body: bool) -> void:
	var take: AudioStream = SurfaceSounds.pick_from(
			player.sfx_clothes_long if whole_body else player.sfx_clothes_short, _last_clothes.get(whole_body))
	if take == null:
		return
	_last_clothes[whole_body] = take
	var jitter: float = player.sfx_clothes_pitch_jitter
	var db: float = player.sfx_clothes_long_db if whole_body else player.sfx_clothes_short_db
	Sfx3D.play_pitched(player, take, db, player.sfx_clothes_falloff,
			player.sfx_clothes_distance, player.sfx_clothes_attenuation, 1.0 + randf_range(-jitter, jitter),
			Vector3.ZERO, true)

## The EVA thrusters' hiss follows [param on] (built on first use, never without a stream).
func _update_thruster(on: bool, delta: float) -> void:
	if _thruster == null:
		if not on or player.sfx_eva_thrust == null or Sfx3D.muted():
			return
		_thruster = EvaThrusterSound.new()
		_thruster.setup(player.sfx_eva_thrust, player.sfx_eva_thrust_db, player.sfx_eva_thrust_falloff,
				player.sfx_eva_thrust_distance, player.sfx_eva_thrust_attenuation)
		player.add_child(_thruster)
	_thruster.update(on, delta)

## The jump effort (not the landing).
func _play_jump_sfx() -> void:
	Sfx3D.play(player, player.sfx_jump, player.sfx_jump_db, player.sfx_jump_falloff,
			player.sfx_jump_distance, player.sfx_jump_attenuation, true)

## The vault effort, one sound per type (SafetyVault / ClimbUp_1m / ClimbUp_2m). `key` comes from
## the replicated "vault:<key>:<height>:<n>" event, so every body plays it.
func _play_vault_sfx(key: String) -> void:
	match key:
		"climb_1m":
			Sfx3D.play(player, player.sfx_climb_1m, player.sfx_climb_1m_db, player.sfx_climb_1m_falloff,
					player.sfx_climb_1m_distance, player.sfx_climb_1m_attenuation, true)
		"climb_2m":
			Sfx3D.play(player, player.sfx_climb_2m, player.sfx_climb_2m_db, player.sfx_climb_2m_falloff,
					player.sfx_climb_2m_distance, player.sfx_climb_2m_attenuation, true)
		_:
			Sfx3D.play(player, player.sfx_vault, player.sfx_vault_db, player.sfx_vault_falloff,
					player.sfx_vault_distance, player.sfx_vault_attenuation, true)


## The wind's sound at the owner (WeatherListener), made on first use.
func _weather_listener_of() -> WeatherListener:
	if _weather_listener == null:
		_weather_listener = WeatherListener.new(player)
	return _weather_listener
# ---------------------------------------------------------------------------------------------
# Social notifications
# ---------------------------------------------------------------------------------------------

## A social notification arrived over MQTT. Print it, and offer the screen where it can be acted
## on. A sender the client cannot name yet is looked up first: the line names who it is from, not an
## id (playtest 2026-11-08). The lookup does not make them a contact.
func _on_notification(envelope: Dictionary) -> void:
	if _notifications == null:
		return
	var names: Dictionary = _resolved_peer_names()
	var about: Dictionary = envelope.get("data") if envelope.get("data") is Dictionary else {}
	var unknown_sender: String = _unresolved_peer_id(about)
	if unknown_sender != "":
		var found: String = await ChatNetwork.lookup_name(unknown_sender)
		if found != "":
			names[unknown_sender] = found
		if not is_instance_valid(_notifications):
			return
	var text: String = ChatNetwork.notification_text(envelope, names)
	if text == "":
		push_warning("[Notify] %s has no text to show" % str(envelope.get("type", "")))
		return
	_gain_pushed = ChatNetwork.is_gain(str(envelope.get("type", "")))
	# Which notification rang how: a sound nobody heard is looked for here first.
	print("[Notify] %s -> %s" % [str(envelope.get("type", "")), "chime" if _gain_pushed else "beep"])
	_notifications.push(text, func() -> void: _on_notification_clicked(envelope),
			WARNING_S if str(envelope.get("type", "")) == "law.warning" else 0.0)
	_gain_pushed = false
	_services.flag_app(app_of_notification(str(envelope.get("type", ""))))
	# A mission's news changed it on the service: the DataPad, open on it, reads it again.
	if str(envelope.get("type", "")).begins_with("mission."):
		PlayerServices.changed.emit("missions")
	# A squad's news (an invitation): the DataPad's squad page and the chat's Squad channel read it again.
	if str(envelope.get("type", "")).begins_with("group_"):
		PlayerServices.changed.emit("groups")



## Somebody calls: the DataPad beeps until looked at, as for any news, and has the buttons to answer.
func _on_call_changed() -> void:
	var call: VoiceCall = VoiceCall.current()
	if call.state != VoiceCall.State.RINGING:
		return
	var who: String = await ChatNetwork.lookup_name(call.peer)
	if call.state == VoiceCall.State.RINGING and is_instance_valid(_notifications):
		_notifications.push(tr("%%CALL_INCOMING") % _caller_name(who), func() -> void: _wrist.open(true))


func _on_call_over(peer_id: String, reason: String) -> void:
	var who: String = await ChatNetwork.lookup_name(peer_id)
	if is_instance_valid(_notifications):
		_push_notice(tr(reason) % _caller_name(who))


func _caller_name(found: String) -> String:
	return found if found != "" else tr(ChatNetwork.NOTIFICATION_UNKNOWN_NAME)


## Show [param text] as a notification; [param gain]: money earned or a paid job done, which chimes once
## instead of beeping until read (ChatNetwork.is_gain).
func _push_notice(text: String, gain: bool = false) -> void:
	_gain_pushed = gain
	_notifications.push(text)
	_gain_pushed = false


## A notification landed: the wrist DataPad beeps, and while it is unread blinks and beeps again every
## few seconds until it is next read (WristDatapadModel.set_notified). Being read right now -- the wrist
## up before the eyes -- the one beep is enough.
func _on_notification_pushed() -> void:
	if _wrist_model == null:
		return
	# Money earned: one chime, and the light alone says it is unread -- no beep coming back.
	if _gain_pushed:
		_wrist_model.chime()
		if _wrist == null or not _wrist.is_up():
			_wrist_model.set_notified(true, true)
		return
	if _wrist != null and _wrist.is_up():
		_wrist_model.beep()
	else:
		_wrist_model.set_notified(true)


## Settings > Debug > shadow atlas: the viewport draws its shadow atlas instead of the scene (which lights
## take a shadow slot, and how big), and the console gets the count of lights with and without shadows.
func _watch_debug_shadow_atlas() -> void:
	var follow := func(on: bool) -> void:
		get_viewport().debug_draw = Viewport.DEBUG_DRAW_SHADOW_ATLAS if on else Viewport.DEBUG_DRAW_DISABLED
		if on:
			print_light_report(get_tree().root)
	SettingsManager.debug.watch(&"shadow_atlas_debug", follow)
	if SettingsManager.debug.is_on(&"shadow_atlas_debug"):
		follow.call(true)


## Print how many visible lights of each kind stand under [param root], how many cast shadows, and which.
static func print_light_report(root: Node) -> void:
	var counts := {}
	var shadowed: Array[String] = []
	for node: Node in root.find_children("*", "Light3D", true, false):
		var light := node as Light3D
		if not light.is_visible_in_tree():
			continue
		var kind := light.get_class()
		var c: Dictionary = counts.get(kind, {"total": 0, "shadows": 0})
		c["total"] += 1
		if light.shadow_enabled:
			c["shadows"] += 1
			shadowed.append("%s | %s" % [light.get_path(), kind])
		counts[kind] = c
	print("[LightReport] ", counts)
	for line: String in shadowed:
		print("[LightReport] shadow: ", line)


## Settings > Debug > test notification: while it is on, a line now and one every DEBUG_NOTIFICATION_S,
## with its sound and the wrist's light -- the whole path of a notification, without waiting for one.
func _watch_debug_notification() -> void:
	var timer := Timer.new()
	timer.wait_time = DEBUG_NOTIFICATION_S
	timer.timeout.connect(func() -> void: _notifications.push(tr("%%DEBUG_TEST_NOTIFICATION")))
	add_child(timer)
	var follow := func(on: bool) -> void:
		if on:
			_notifications.push(tr("%%DEBUG_TEST_NOTIFICATION"))
			timer.start()
		else:
			timer.stop()
	SettingsManager.debug.watch(&"notification_debug", follow)
	if SettingsManager.debug.is_on(&"notification_debug"):
		follow.call(true)


## A screen asked for a mission's place on the chart (a kiosk's mission sheet, the DataPad):
## [param request] is MissionLocate.request's. The wrist comes up on the chart, framed on the first of its
## targets the chart can show (StarMap.focus_mission_targets); a line says so when none could be.
func _on_locate_requested(request: Dictionary) -> void:
	if _star_map == null or _services == null or _wrist == null:
		return
	LocateProbe.begin(request)
	var targets: Array = request.get("targets") if request.get("targets") is Array else []
	_wrist.open_with(func() -> void: _locate_on_chart(targets))


func _locate_on_chart(targets: Array) -> void:
	_services.open_navigation()
	var shown: bool = await _star_map.focus_mission_targets(targets)
	if not shown and _notifications != null:
		_notifications.inform(tr("%%SVC_MSG_POI_NOT_SHOWN"))


## A mission was taken somewhere else than on the tablet (a kiosk): a line says so, the wrist blinks,
## and the tablet opens on it — from the line, or the next time it is opened. Taken on the tablet, the
## player is already looking at it.
func _on_mission_accepted(mission_id: String, title: String) -> void:
	if _services == null or _notifications == null or _services.is_open():
		return
	var show_it: Callable = _services.open_mission.bind(mission_id)
	_services.open_next(show_it)
	var text: String = tr("%%MISSION_ACCEPTED_TOAST") % (title if title != "" else tr("%%SVC_LBL_UNKNOWN_MISSION"))
	_notifications.push(text, func() -> void: _wrist.open_with(show_it))
	_services.flag_app("missions")


## The DataPad app a notification of [param type] is about (its tab blinks until opened): missions
## for a mission's news, social for the rest (friends, corporations, place names).
static func app_of_notification(type: String) -> String:
	if type.begins_with("mission."):
		return "missions"
	if type.begins_with("warehouse."):
		return "economy"  # a sale: the money is in the bank
	return "social" if type != "" else ""


## Open what the notification is about, so the toast is a shortcut and not a dead end. The id is
## [param app] of TerminalUI.APPS and [param segment] the tab to land on.
func _on_notification_clicked(envelope: Dictionary) -> void:
	if _services == null:
		return
	var type := str(envelope.get("type", ""))
	if type.begins_with("mission."):
		# A mission's news: the tablet opens on that mission (its objectives, where to turn it in).
		var data: Variant = envelope.get("data")
		var mission_id := str(data.get("missionId", "")) if data is Dictionary else ""
		if mission_id != "":
			_wrist.open_with(_services.open_mission.bind(mission_id))
			return
	if type == "group_invitation_received":
		# Social › Squad › Invitations, where it is accepted or declined.
		_wrist.open_with(_services.open_app_at.bind("social", 1, 1))
		return
	var segment: int = -1
	match type:
		"friend_request_received":
			# The contacts segment carries the requests too: one page, requests at the top.
			segment = 0
		"friend_request_accepted":
			# The contacts segment: the list just gained them.
			segment = 0
		"corporation_joined":
			# No roster tab for us — the corporations segment shows the members.
			segment = 2
		_:
			# A type we do not know has no screen behind it. Open the app whose area owns it rather
			# than dropping the click: something is better than nothing, and it cannot be wrong in a
			# harmful way (the app is merely opened, nothing is sent).
			segment = -1
	# The tablet is read on the wrist: the arm comes up first, the app opens once it is there.
	_wrist.open_with(_services.open_app.bind("social", segment))


## Display names we already hold for social ids: ChatNetwork's own DM registry (a friend the player
## has spoken to) plus the profiles the services tablet has fetched this session.
func _resolved_peer_names() -> Dictionary:
	var names: Dictionary = {}
	for peer: Dictionary in ChatNetwork.dm_peers():
		names[str(peer["id"])] = str(peer["name"])
	return names


## The id in [param data] we have no name for, or "" — the one worth a background lookup.
func _unresolved_peer_id(data: Dictionary) -> String:
	var player_id := str(data.get("fromPlayerId", ""))
	if player_id == "":
		player_id = str(data.get("playerId", ""))
	if player_id == "":
		return ""
	return "" if ChatNetwork.display_name_of(player_id) != "" else player_id
