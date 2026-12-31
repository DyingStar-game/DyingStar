class_name CharacterAnimator
extends Node

## Drives the puppet's AnimationPlayer from the player's DERIVED movement state. The SAME controller
## runs on the local first-person body and on every remote body (DRY): both read state that already
## exists locally or is already replicated, so no animation data ever travels the network.
##
## Wired as a child of the puppet scene (human_puppet.tscn), placed AFTER the model so its _process
## runs after the AnimationPlayer applied its pose (needed for the first-person head hide).
## PlayerClient calls setup(player, is_local) once the body is in the tree.

## Jump's little state machine: ground -> launch (start) -> airborne (loop/fall) -> land -> ground.
enum JumpPhase { GROUND, START, LOOP, LAND }

## Locomotion speed tier, with hysteresis on the boundary (see _tier_for_speed).
##
## Two tiers, and that is deliberate: the whole mouse-wheel range is a WALK, played faster as the
## wheel goes up, and SPRINT is the gait the player asks for with a key. There used to be a JOG tier
## in between, entered at the last wheel notch -- so winding the wheel to the top silently changed
## gait, which reads as the character breaking into a run when the player only asked to walk faster.
enum Tier { WALK, SPRINT }

## Emote sequence: none -> (enter) -> hold (loop or one-shot) -> (exit) -> none. See _emote_clip.
enum EmotePhase { NONE, ENTER, HOLD, EXIT }

## Crossfade time (s) between clips.
const BLEND: float = 0.15
## ... into and out of a gesture that takes the whole body down to the ground (crate_gesture.gd), cut short or not.
const GESTURE_BLEND: float = CrateGesture.RISE_S
## Out of a pose taken up from somebody else (take_pose), s: arms unfold.
const TAKEN_POSE_BLEND: float = 0.5
## How many crossfades the head camera waits after a posture change with no transition clip before it
## takes the new posture's eye point (HeadCam.stance_switched): the fade itself, and a margin.
const STANCE_SWITCH_SETTLE: float = 2.0
## Time (s) seated before the seated eye is taken and held (_seated_eye): the pose's crossfade, and a margin.
const SEAT_EYE_SETTLE: float = BLEND * STANCE_SWITCH_SETTLE
## Planar speed (m/s) below which the body is standing (idle).
const MOVE_EPSILON: float = 0.3
## Where the eyes (both pupils' midpoint) sit in the Head bone's rest frame of the IMPORTED character (m),
## measured on its eye meshes (test/perf/eye_height_probe). A baked body brings its own
## (HumanBuilder.Baked.eye_in_head); this one serves until then, and on a puppet that never gets one.
const TEMPLATE_EYE_IN_HEAD := Vector3(0.0, 0.038, 0.09)
## Normalized direction component above which a strafe/diagonal direction is taken (else forward/back).
const DIR_DEADZONE: float = 0.38
## ... and the share of its speed a body goes ahead with when it goes straight (_feet_are_exact).
const AHEAD: float = 0.95
## Tiny (not zero, to avoid degenerate skinning) scale that hides our OWN head in first person.
const HEAD_HIDE_SCALE: Vector3 = Vector3(0.001, 0.001, 0.001)
## The hidden head took its shadow with it: our own body's shadow had no head (2026-10-12). A stand-in
## casts it instead (see add_head_shadow): a capsule this wide and tall (m), drawn in shadows only.
const HEAD_SHADOW_RADIUS_M: float = 0.13
const HEAD_SHADOW_HEIGHT_M: float = 0.34
## The ground speed (m/s) a gait's feet match when it plays at its own pace, unless the clip says another (its metadata,
## CharacterAnimationSet.GROUND_SPEED) or CLIP_SPEED does. Its playback is scaled by planar_speed / that (clamped), or the feet slide.
const WALK_REF_SPEED: float = 1.0
## The bought gaits that go another pace: how fast (m/s) the carrying foot of each clip goes back under the body, measured on
## the clips (test_body_ik.gd checks them). Played as if at WALK_REF_SPEED, or at their own pace whatever the body's, they slid by
## 20 to 30 cm at every step.
const CLIP_SPEED: Dictionary = {
	&"Walk_L": 0.66, &"Walk_R": 0.68,
	&"Crouch_Fwd": 0.74, &"Crouch_Bwd": 0.73, &"Crouch_Left": 0.48, &"Crouch_Right": 0.43,
	&"Crawl_Fwd": 0.61, &"Crawl_Bwd": 0.45, &"Crawl_Left": 0.29, &"Crawl_Right": 0.31,
}
## With its hips lower than this (m) over its feet, a body is not standing on them: sitting on the ground, lying.
const STANDING_HIPS_M: float = 0.35
const WARP_MIN: float = 0.4
## A walk made for several speeds (CharacterAnimationSet.walk_fwd_paces) keeps the clip it plays until the body's speed is this many
## times past the middle between two, so that a speed near it does not go back and forth.
const PACE_KEEP: float = 1.06
## ... and goes to a slower one when its speed has been that low for this long (s), none at all while it rises from a gesture: a body that
## stops goes by all of them within a few frames, and a crossfade begun again on each of them is not seen, then comes all at once.
const PACE_SLOWER_S: float = 0.35
## Absolute ceiling on the walk warp. The real cap is derived per player in setup() -- the top of the
## mouse wheel -- and this only guards against an absurd walk_speed_max in a scene.
const WARP_MAX: float = 4.0
## Speed margin (m/s) a tier boundary must be crossed by to switch tiers, so a speed sitting ON the
## boundary does not jitter between Walk and Sprint.
const TIER_HYSTERESIS: float = 0.35
## Minimum time (s) spent in a locomotion tier before it may change again. The hysteresis above
## bounds the AMPLITUDE of the speed noise; this bounds its FREQUENCY, which is what actually stops
## the flapping. Needed because `planar_speed` is DERIVED from the replicated position (30 Hz, some
## frames move 0), so it stays noisy even after the low-pass — and a body held at a constant speed
## near a boundary (an NPC, or a player parked on wheel tier 2.5) sits on it permanently instead of
## just crossing it. The first change is still instant: only a second one within this window waits.
const TIER_MIN_HOLD: float = 0.25
## An emote that walks (EmoteCatalog, "walks") is over once the body has stood, or gone this many times faster than it, for this long (s).
const EMOTE_OUTRUN: float = 1.6
const EMOTE_ASTRAY_S: float = 1.0
## Standing-idle life: how long (s, drawn between the two) the base idle plays before a random idle variation, played once.
const IDLE_GAP_MIN: float = 8.0
const IDLE_GAP_MAX: float = 18.0
## The raised-wrist rig. Preloaded rather than named by its class, so a client started before the editor
## registered the class still compiles the puppet (same as PlayerClient's PROMPT_SHADE).
const WRIST_RAISE := preload("res://scenes/_universe/characters/humanoids/wrist_raise.gd")
const CrateGesture := preload("res://scenes/_universe/characters/humanoids/crate_gesture.gd")
## How fast (per second) a finger held on a screen catches up with the crosshair: a remote one hears of
## it a few times a second (ScreenPoke.HOLD_SAY_S), and slides between rather than jumps.
const POKE_FOLLOW_HZ := 18.0
## How far from the shoulder (m) a raised wrist may be asked to go: just short of this rig's reach (two
## 0.24 m bones), so the arm never locks straight.
const DATAPAD_REACH_M: float = 0.45


## Clip names per state, grouped by family. Assign the UAL set in the puppet scene.
@export var anim_set: CharacterAnimationSet

@export_group("Rig")
## Bone the shared belt mount follows. Retargeted rigs expose the humanoid profile name ("Hips"); a raw
## Unreal-named rig calls it "pelvis". Tools holster onto player.belt_mount.
@export var belt_bone: StringName = &"Hips"

@export_group("Feet, gaze and hands")
## Put the feet where the ground is, on a slope, a step or flat, and keep them there while they carry the body (BodyIK), on
## the few bodies nearest to the camera. Off: the clips' own feet, which float a few centimetres over it and slide.
@export var feet_on_ground: bool = true
## How far (m) the hips of our OWN body may come down for both feet to reach the ground: the first-person camera stays where
## the clip has the eyes, and a body sunk far under it would show its collar. Higher = both feet reach on steeper ground.
@export_range(0.0, 0.25, 0.01) var own_hips_drop_max: float = 0.09
## How far apart a body keeps its feet while a turn clip of the set plays, as a share of that clip's stance: the bought ones have
## them wide apart, as if ready to leap. Lower = closer together, under the body, as it stands; 1 = the clip's. No turn clip: unused.
@export_range(0.2, 1.0, 0.05) var stance_width: float = 0.55
## People turn their eyes, then their head, then their chest to who speaks or comes near (BodyGaze), on the few bodies nearest
## to the camera. Off: they look straight ahead, eyes alone alive.
@export var looks_at_people: bool = true
## The hands go to the crate carried, the tool's grips, the handle or button worked, the rail stood by (BodyHands), on the few
## bodies nearest to the camera. Off: the clips' own arms.
@export var hands_on_things: bool = true

@export_group("Seated pose")
## Where the eye sits off the head bone of a body lying on its back (body frame: up from the face, back
## towards the top of the skull): the bone's origin is the base of the skull, inside the collar.
const LYING_EYE := Vector3(0.0, 0.12, 0.08)
## Body-frame shift of the whole puppet while seated, so the sit/drive pose lines up with the seat's
## SitPoint: the body origin rides the seat at STANDING height, so without this the seated mesh floats.
## Tune live in the Inspector. Applied to the puppet, and so to the seated first-person view, which is
## taken from the puppet's eyes (eye_point): the view moves with the body it is seen from.
@export var seated_puppet_offset: Vector3 = Vector3(0, 0.38, -0.34)

@export_group("Hands on the wheel")
## Seconds for a driver's hands to reach the steering wheel once seated (HandsOnWheel). Getting up lets
## go at once: the stand-up clip takes over.
@export_range(0.0, 2.0, 0.05) var hands_on_wheel_time: float = 0.35

## Body-frame shift of the puppet WHILE a climb clip plays, so each clip lines up on its obstacles — ONE
## pair PER TYPE. Total shift for a type = its base + its per_m * (obstacle height, m), so it adjusts both
## by type and by height. Default 0 = no shift. Tune live.
@export_group("Vault pose offsets")
@export_subgroup("SafetyVault")
## Base body-frame shift (m) of the puppet while the SafetyVault clip plays. 0 = no shift.
@export var vault_offset: Vector3 = Vector3.ZERO
## Extra SafetyVault shift (m) per metre of obstacle height, added to vault_offset.
@export var vault_offset_per_m: Vector3 = Vector3.ZERO
@export_subgroup("ClimbUp 1m")
## Base body-frame shift (m) of the puppet while the ClimbUp_1m clip plays. 0 = no shift.
@export var climb1_offset: Vector3 = Vector3.ZERO
## Extra ClimbUp_1m shift (m) per metre of obstacle height, added to climb1_offset.
@export var climb1_offset_per_m: Vector3 = Vector3.ZERO
@export_subgroup("ClimbUp 2m")
## Base body-frame shift (m) of the puppet while the ClimbUp_2m clip plays. 0 = no shift.
@export var climb2_offset: Vector3 = Vector3.ZERO
## Extra ClimbUp_2m shift (m) per metre of obstacle height, added to climb2_offset.
@export var climb2_offset_per_m: Vector3 = Vector3.ZERO

@export_group("EVA pose")
## Weightless, the puppet is tipped forward so the head points the way you are heading (the way the
## camera looks, where a forward thrust takes you) rather than standing up in the void. Degrees about
## the body's right axis; negative tips the head forward. The clip has a lean of its own: tune to taste.
@export_range(-180.0, 180.0, 1.0) var float_pitch_deg: float = -60.0
## Height of the pivot above the feet, in metres: the hips, so the body stays where it floats instead of
## swinging its head 1.7 m forward.
@export var float_pivot_height: float = 0.9
## How fast the tip blends in and out when gravity lets go / takes hold again, 1/s.
@export var float_blend: float = 6.0
## How far up the puppet goes while it treads water (m): that clip is drawn about the waterline. The head is out of the water.
@export var swim_idle_lift: float = 1.28
## How far up the puppet goes while it swims along (m): that clip too is drawn about the waterline. The head is half in the water.
@export var swim_fwd_lift: float = 1.42

@export_group("Head look")
## How much the Head bone tilts to follow the look PITCH (up/down), added on top of the animation so
## others see where a player aims. 1.0 = full, 0 = off, -1 = invert if it nods the wrong way.
@export var head_look_gain: float = -1.0
## Local axis the head pitches about — try (0,1,0) or (0,0,1) if the head turns sideways instead of nodding.
@export var head_look_axis: Vector3 = Vector3(1, 0, 0)
## Seated only: the body is locked, so the head also follows the look YAW (left/right). Standing, the body
## carries the yaw and this stays 0. Same calibration idea (gain sign + local axis) as the pitch.
@export var head_look_yaw_gain: float = 1.0
## Local axis the head turns about for the seated look YAW — try (0,0,1) or (1,0,0) if it nods or tilts
## instead of turning left/right.
@export var head_look_yaw_axis: Vector3 = Vector3(0, 1, 0)
## Max head deflection (degrees) from center on each axis, so the neck never snaps to an impossible angle.
@export var head_look_max_deg: float = 70.0

@export_group("Torch")
## How far the torch's beam rises and falls with the breath, degrees each way. Its only movement of its own:
## the walk, the head's sway and the turns of the body are left out (it aims where the view looks).
@export var torch_breath_deg: float = 0.35
## One breath of the torch's beam (in and out), seconds.
@export var torch_breath_period_s: float = 4.0

@export_group("Head camera (first person)")
## Camera catch-up rate (per second) towards its target (HeadCam): higher = snappier, lower = smoother.
## It is also how fast the view goes down or up when you change posture.
@export var head_cam_smooth: float = 12.0
## How far FORWARD (m) of the body's eyes (eye_point) the first-person camera sits. The head and neck are
## collapsed for the owner, but the throat and collar hang off the chest -- as the torso leans into a fast
## gait the camera drifts back over them, and you see them. A little margin ahead of the pupils keeps them
## behind the camera. Higher = further forward (the near plane reaches walls sooner); 0 = on the pupils.
@export_range(0.0, 0.2, 0.005) var head_cam_forward: float = 0.03
## Share (0..1) of looking DOWN that bends the neck, carrying the eyes forward and down as a real head
## does (_neck_offset), up to head_look_max_deg; the eyes do the rest. Turning on the spot, the view looked
## down into one's own collar (the neck is collapsed for the owner). Higher = the eyes come further out
## over the chest; 1 = the whole look down, 0 = the eye turns where it is. Looking up moves nothing.
@export_range(0.0, 1.0, 0.05) var head_cam_neck_pitch: float = 0.6
## Catch-up rate (per second) of the FORWARD lean alone, walking or running: lower = a gentler shift of
## the view when the gait changes. The lean is ~24 cm between a walk and a run, and followed at
## head_cam_smooth it pushed the view that far in 80 ms -- the jolt felt on every walk / run switch,
## while the stride itself moves the camera under 3 cm (MovementProbe "cam swing", playtest
## 2026-10-19). Too low and the neck shows for a moment as a run starts: head_cam_forward is the margin.
@export_range(0.5, 30.0, 0.5) var head_cam_lean_smooth: float = 5.0
## Clearance (m) kept between a wall and the corners of the camera's near plane. The eye leans out of the
## capsule (forward offset, sprint lean, crouched or prone head over the knees) and its near plane went
## into the wall in front: you saw through it. The eye is held back from any wall by the near plane's
## reach plus this. Higher = farther from walls; 0 = the near plane may just touch them.
@export_range(0.0, 0.1, 0.005) var head_cam_wall_margin: float = 0.02
## The camera's near plane (m) while a wall holds the eye back. The near plane's corners reach ~2x its
## distance (10.6 cm for 5 cm at an 85 degree view): against a wall that pulled the eye back over one's
## own collar, and the neck showed looking down (playtest 2026-12-20). Lower = the eye stays further out;
## the scene's near comes back once off the wall.
@export_range(0.005, 0.05, 0.005) var head_cam_wall_near: float = 0.02

@export_group("Wrist DataPad")
## Where the raised wrist goes, from the LEFT SHOULDER as the animation holds it, in the body's axes (m;
## -Z forward, +X right): before the chest, under the chin. From the shoulder, not the feet, so the pose
## follows the body standing, crouched or seated -- taken from the feet, a seated arm reached for a spot
## out of range and stretched (2026-10-15). Measured standing on this rig: the screen faces the eye (0.97)
## and reads level (0.98) from 0.26 m. Past the arm's reach (about 0.45 m) the arm simply stretches.
@export var datapad_wrist: Vector3 = Vector3(0.13, -0.03, -0.36)
## Where the raised elbow points, from the same shoulder in the same axes: out to the left at shoulder
## height. Moves the elbow (and so the forearm's slant: how level the screen reads), never the wrist.
@export var datapad_pole: Vector3 = Vector3(-0.73, -0.05, 0.02)
## Crouched or prone, the head leans out over the knees, a third of a metre ahead of the shoulder: a
## wrist placed from the shoulder came up beside, even behind, the eyes (yaw 108 degrees, measured). There
## it is placed from the EYE instead, by this offset (m, body axes: the standing pose seen from the eye),
## and pulled back within the arm's reach. Standing and seated keep the shoulder: steadier under a nod.
@export var datapad_wrist_from_eye: Vector3 = Vector3(-0.043, -0.292, -0.227)
## How far up the forearm from the wrist (m) the DataPad is worn.
@export_range(0.0, 0.15, 0.005) var datapad_wrist_back: float = 0.07

@export_group("Turn in place")
## Turn rate (rad/s) above which a STANDING, still player plays the in-place turn clip of the set (turn_left / turn_right, if it
## has them) instead of idle. Higher = only fast pivots trigger it; 0 disables. Flip turn_left/turn_right if the sides swap.
@export var turn_rate_threshold: float = 1.2

var _player  # the Player facade this body belongs to (untyped: typing Player would cycle, see PlayerClient)
var _is_local: bool = false
var _anim: AnimationPlayer = null
var _blend: float = BLEND  # of the next clip (s)
var _skeleton: Skeleton3D = null
var _puppet: Node3D = null  # the puppet root (our parent); shifted down while seated (see _process)
var _puppet_base_position: Vector3 = Vector3.ZERO
var _puppet_base_basis: Basis = Basis.IDENTITY  # the puppet is instanced rotated (player.tscn)
var _float_tilt: float = 0.0  # radians, blended toward float_pitch_deg while floating (see _process)
var _swim_lift: float = 0.0  # metres up, and radians along the look, blended in the water (see _swim)
var _swim_tip: float = 0.0
var _head_cam := HeadCam.new()  # first-person camera placement from the head bone (no bob), see HeadCam
var _head_bone: int = -1
var _neck_bone: int = -1
## The head's pose as the animation left it, and as we last wrote it with the look on top (see the
## head look in _process): a clip that stops writing the head is told by our own write still there.
var _head_animated: Quaternion = Quaternion.IDENTITY
var _head_written: Quaternion = Quaternion(Vector3.UP, 1.0e-3)  # never a pose at first
var _current: StringName = &""
var _current_at: float = 0.0  # how far into it (s) it was the frame before: a loop that starts over goes back
var _paces: Dictionary = {}  # the slowest clip of a walk made for several speeds -> [its clips, the speed (m/s) of each], slowest first
var _pace_past_s: float = 0.0  # how long the body's speed has been another one's (see PACE_SLOWER_S)
var _rises_s: float = 0.0  # what is left (s) of the crossfade out of a gesture that had the body down (GESTURE_BLEND)
var _idle: StringName = &""  # resolved idle clip (the set's idle, or the first clip if names don't match)
var _jump_phase: JumpPhase = JumpPhase.GROUND
var _target_speed_scale: float = 1.0  # AnimationPlayer speed_scale for the current clip (walk speed-warp)
var _current_tier: Tier = Tier.WALK  # locomotion tier, kept stable by hysteresis (see _tier_for_speed)
var _tier_held: float = 0.0  # seconds spent in _current_tier, gates changes (see TIER_MIN_HOLD)
var _shown_stance: int = 0  # stance currently ANIMATED (lags the sample during a transition)
var _stance_transition: StringName = &""  # transition one-shot playing (&"" = none); see _on_anim_finished
var _stance_transition_target: int = 0  # stance we END in when the current transition finishes
var _idle_timer: float = 0.0          # seconds spent standing idle (drives the idle variations)
var _idle_variation: StringName = &""  # variation currently playing (&"" = the base idle)
var _next_idle_gap: float = randf_range(IDLE_GAP_MIN, IDLE_GAP_MAX)
var _emote_phase: EmotePhase = EmotePhase.NONE
var _emote_enter: StringName = &""  # resolved emote clips (from the animation set) for the active emote
var _emote_idle: StringName = &""
var _emote_exit: StringName = &""
var _emote_seen: String = ""  # last player.emote_key processed, to detect a fresh request
var _emote_key: String = ""  # the emote under way, while _emote_phase is not NONE
var _emote_astray_s: float = 0.0  # how long (s) the body has not gone with an emote that walks
var _vault_clip: StringName = &""  # resolved climb clip while a vault plays (&"" = none)
var _tools_held: bool = true  # see _hold_tools
var _vault_seen: String = ""  # last player.vault_key processed, to detect a fresh vault (like emotes)
var _vault_key: String = ""  # current vault TYPE (vault / climb_1m / climb_2m), selects the pose offset
var _vault_height: float = 0.0  # obstacle height (m) of the current vault, for the height-based pose offset
var _vault_debug: Dictionary = {}  # cached VaultProbe result for the debug HUD (sampled in _physics_process)
var _step_debug: Dictionary = {}   # same, for StepProbe: what the STEP-UP made of what is ahead
## How often (s) those two probes run: the movement readout refreshes every 0.1 s (DevOverlay), so a
## probe between two refreshes is never seen.
const MOVEMENT_PROBE_S: float = 0.1
var _movement_probe_age: float = INF  # s since the last probe; INF = probe on the next physics step
var _warp_max: float = 3.0    # fastest walk playback, = walk_speed_max / WALK_REF_SPEED (see setup)
var _sprint_min: float = 4.0  # walk -> sprint boundary (m/s), midpoint of walk_speed_max and sprint_speed

var _dormant: bool = false  # frozen off-screen / hidden (see set_dormant)
var _rigs: BodyRigs = null  # the feet on the ground, the gaze, the hands on things (IK over the clips)
var _crate: CrateGesture = null  # a crate taken off the ground, or laid there, with the whole body
var _crate_asked: bool = false  # it was asked for its clip this frame: nothing more pressing has the body
var _look_down: float = 1.0  # the share of the look's pitch the head takes: none while a gesture has it look at its hands
var _hips_bone: int = -1
var _hands: HandsOnWheel = null  # a driver's hands on the steering wheel (IK), null on a rig without arms
var _hands_weight: float = 0.0  # 0 = the Driving clip alone, 1 = hands on the grips
var _wrist_raise = null  # WristRaise: the raised-wrist rig (IK + forearm twist), see _create_mounts
var _poke: ScreenPoke = null  # the right index tapping a screen, null on a rig without a right arm
var _poke_serial: int = 0  # the Player.tap_serial last played
var _poke_t: float = INF  # seconds since that tap began (INF: none playing)
var _poke_point: Vector3 = Vector3.ZERO  # where the finger is, the body's frame: tap_point, eased while held
var _lying_shown: bool = false  # the lay clips are playing for a bed (not the emote wheel)
var _bed_exit: bool = false  # getting up from a bed (the lay emote's exit): the first-person view follows the head
var _wrist_mount_xf: Transform3D = Transform3D.IDENTITY  # where the DataPad hangs on the forearm bone
var _wrist_weight: float = 0.0  # 0 = arm down (animation alone) .. 1 = wrist up before the eyes
var _wrist_shoulder: int = -1  # the left upper arm: its joint is where the raised wrist is placed from
var _wrist_elbow: int = -1  # the left lower arm and hand: read by the wrist probe only
var _wrist_hand: int = -1
var _wrist_probe_s: float = 0.0
## client.ini debug_wrist_probe=true: "[WristProbe]" lines -- the pose taken as a wrist rises, then twice a
## second how far the hand is from it and how bent the elbow is, on every avatar (a remote arm left
## straight on its first raise, playtest 2026-10-19). Off: nothing measured, nothing printed.
static var _wrist_probe_on: bool = ClientConfig.get_bool("debug_wrist_probe", false)
var _wrist_held: bool = false  # the raised pose is taken (_hold_wrist_pose), held until the arm is down
var _wrist_hold_wrist: Vector3 = Vector3.ZERO  # skeleton space: where the wrist is held
var _wrist_hold_pole: Vector3 = Vector3.ZERO  # skeleton space: where the elbow points
var _wrist_hold_eye: Vector3 = Vector3.ZERO  # skeleton space: the eye the screen faces
var _eye_sphere := SphereShape3D.new()  # swept from the body axis to the eye (see _eye_clear_of_walls)
var _eye_query := PhysicsShapeQueryParameters3D.new()
var _eye_cast := PhysicsCastMotionResult3D.new()  # the sweep's safe / unsafe fractions, reused every frame
var _body_radius: float = 0.25  # the physics capsule's radius (m), read in setup
var _wrist_screen: Variant = null  # the wrist device's screen centre (set_wrist_screen), null until named
var _eye_in_head: Vector3 = TEMPLATE_EYE_IN_HEAD  # this body's eyes in its head bone's rest frame (eye_point)
var _seat_role: int = 0  # the seat the seated eye was taken for: 0 none, 1 driver, 2 passenger
var _seat_time: float = 0.0  # time (s) seated in that role, the eye followed until SEAT_EYE_SETTLE
var _seat_eye: Vector3 = Vector3.ZERO  # the seated eye (body frame), held once taken
var _seat_eye_taken: bool = false
var _neck_applied: Vector3 = Vector3.ZERO  # the neck's bend added to the pivot last frame (_neck_offset)
var _neck_held: Vector3 = Vector3.ZERO  # the bend as the wrist DataPad was raised, kept while it is up
var _cam_near: float = -1.0  # the camera's own near plane (m), taken before a wall lowers it

func _ready() -> void:
	set_process(false)  # dormant until PlayerClient.setup() wires us — never on the dedicated server
	set_physics_process(false)
	# Realistic, opaque materials, set as overrides on this puppet's meshes (shared, cached instances): the
	# glTF's own are alpha BLEND, which kept the avatar out of the depth buffer (mine dust went through it).
	CharacterMaterials.apply(get_parent().get_node_or_null(^"Body"))
	# A baked body (HumanAppearance) moves the skeleton's joints: what was measured on the rests follows.
	var looks: Node = get_parent().get_node_or_null(^"HumanAppearance")
	if looks != null and looks.has_signal(&"appearance_applied"):
		looks.appearance_applied.connect(on_rest_changed)


## Freeze or resume the whole animation of this avatar: the AnimationPlayer stops posing the skeleton
## and this state machine stops running. For a REMOTE avatar that is off-screen or hidden — the pose
## is not seen, yet the engine kept posing 53 bones per avatar per frame (1.3 ms for 30 hidden
## puppets, test/perf/remote_players_bench `noskel`), plus this script on top (0.7 ms). Resuming
## simply continues the current clip; a one-shot (emote, vault, stance transition) waits, paused,
## and finishes once back on screen, but what it worked or climbed all unseen is not played late.
## PlayerClient drives it from a VisibleOnScreenNotifier3D.
func set_dormant(dormant: bool) -> void:
	if dormant == _dormant:
		return
	_dormant = dormant
	if _anim != null:
		_anim.active = not dormant
	if dormant and _rigs != null:
		_rigs.sleep()
	if _crate != null:
		_crate.drop()  # unseen, a crate is where the server has it; seen again, that gesture is old
	if not dormant and _player != null:
		_vault_seen = _player.vault_key
		if _player.emote_key == BodyHands.REACH_EMOTE and not _lying_shown:  # (in bed the emote under way is another)
			_end_emote()
	set_process(not dormant and _anim != null and anim_set != null)

## Called by PlayerClient once `player` and the puppet are in the tree.
func setup(player_body, is_local: bool) -> void:
	_player = player_body
	_is_local = is_local
	var capsule := _player.get_node_or_null(^"Placeholder_Collider") as CollisionShape3D
	if capsule != null and capsule.shape is CapsuleShape3D:
		_body_radius = (capsule.shape as CapsuleShape3D).radius
	_eye_query.shape = _eye_sphere
	_eye_query.collision_mask = Globals.MASK_OBSTACLE
	# Speed tiers from the player's actual stats (GDD: walk is mouse-wheel-variable 0.5-3, sprint 5).
	# The walk covers the WHOLE wheel range, sped up with the wheel; only sprint changes gait.
	# Carrying (x0.5), crouch and walking backward are all slow -> the same walk, slower.
	var wmax: float = _player.walk_speed_max
	var ss: float = _player.sprint_speed
	# The fastest playback the wheel can ask for, rather than a hand-tuned constant: the warp exists to
	# match the feet to the ground, so its ceiling IS the top walk speed. Capped by WARP_MAX so an odd
	# walk_speed_max in a scene cannot ask for a playback nobody would call walking.
	_warp_max = clampf(wmax / WALK_REF_SPEED, 1.0, WARP_MAX)
	_sprint_min = (wmax + ss) * 0.5  # sprint -> Sprint clip; the walk range never reaches it
	_puppet = get_parent() as Node3D
	if _puppet != null:
		_puppet_base_position = _puppet.position
		_puppet_base_basis = _puppet.basis
	_anim = _find_in_puppet("AnimationPlayer") as AnimationPlayer
	_skeleton = _find_posed_skeleton()
	if _skeleton != null:
		# Local: hidden in first person; every avatar: tilted to the look pitch.
		_head_bone = _resolve_bone([&"Head", &"head"])
		_neck_bone = _resolve_bone([&"Neck", &"neck"])
		# The feet and the gaze first: every rig of the arms reaches from the body as these leave it.
		_hips_bone = _resolve_bone([&"Hips", &"pelvis"])
		_rigs = BodyRigs.new(_player, _puppet, _skeleton, _is_local, _body_radius)
		# The hands on the wheel BEFORE the mounts: modifiers run in tree order, and the wrist raise (made
		# with the mounts) must come after the hands, or a driver's left hand stayed on the wheel while the
		# DataPad was read (playtest 2026-10-19). After them, it takes the left arm off the wheel as it
		# rises, blended by its own weight; the right hand keeps driving.
		_hands = HandsOnWheel.attach(_skeleton)
		_rigs.add_hands()
		_create_mounts()  # shared attachment points props hang from (they follow the animated body)
		_poke = ScreenPoke.attach(_skeleton)  # after the wrist raise: the right arm, over the clip
		if _is_local:
			add_head_shadow(_skeleton, _head_bone, _neck_bone)
		_read_eye()
		# The first frames come before the clip has posed the skeleton: at rest, its eyes 13 cm behind the
		# idle pose's, over the collar. An eye taken there, the view stood over one's own neck (2026-12-20).
		_head_cam.stance_switched(BLEND * STANCE_SWITCH_SETTLE)
	if _anim != null:
		_anim.animation_finished.connect(_on_anim_finished)
		GestureClips.add_to(_anim)
		_idle = _resolve_idle()
		_play(_idle)  # start on idle at once — never a bare T-pose, even before the state logic runs
		if _current != &"":  # somewhere in it: people who come together do not breathe together
			_anim.seek(randf() * _anim.current_animation_length)
		if anim_set != null:
			_learn_paces(anim_set.walk_fwd, anim_set.walk_fwd_paces)
			_learn_paces(anim_set.carry_move, anim_set.carry_move_paces)
			_crate = CrateGesture.new(_player, _anim, _skeleton, anim_set.carry_pick_up, anim_set.carry_put_down)
			_player.crate_gesture = _crate
			if _rigs != null:
				_rigs.crate = _crate
	set_process(_anim != null and anim_set != null)
	# Local only: sample the vault probe in the physics frame (its space state is null in _process) so the
	# debug HUD can show whether a ledge is climbable right now.
	set_physics_process(_is_local and _anim != null and anim_set != null)

## A shadow for the head first person hides (HEAD_HIDE_SCALE): a capsule the head's size, drawn in
## shadows only, at the head's rest place. Carried by the bone ABOVE the neck — the neck is collapsed too,
## so the head bone sits low. Returns the capsule, or null when the rig has no head or neck.
static func add_head_shadow(skeleton: Skeleton3D, head: int, neck: int) -> MeshInstance3D:
	if skeleton == null or head == -1 or neck == -1:
		return null
	var carrier: int = skeleton.get_bone_parent(neck)
	if carrier == -1:
		return null
	var attach := BoneAttachment3D.new()
	attach.name = "HeadShadow"
	skeleton.add_child(attach)
	attach.bone_idx = carrier
	var capsule := CapsuleMesh.new()
	var unit: float = 1.0 / maxf(skeleton.global_basis.get_scale().x if skeleton.is_inside_tree() else 1.0, 1e-6)
	capsule.radius = HEAD_SHADOW_RADIUS_M * unit
	capsule.height = HEAD_SHADOW_HEIGHT_M * unit
	var mesh := MeshInstance3D.new()
	mesh.mesh = capsule
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	mesh.layers = Globals.RENDER_MASK_OWN_BODY  # our own torch leaves our body out of its shadows
	var carrier_rest: Transform3D = skeleton.get_bone_global_rest(carrier)
	var head_rest: Transform3D = skeleton.get_bone_global_rest(head)
	var up: Vector3 = head_rest.basis.y.normalized()
	var centre: Vector3 = head_rest.origin + up * capsule.height * 0.4
	mesh.transform = carrier_rest.affine_inverse() * Transform3D(head_rest.basis.orthonormalized(), centre)
	attach.add_child(mesh)
	return mesh


## The skeleton the animations pose, once setup() found it (null before, or on a rig without one). VR
## hangs the owner's arms on it (VrArms).
func posed_skeleton() -> Skeleton3D:
	return _skeleton


## The skeleton the animations actually pose. The clips live in a library built for this character
## (addons/dyingstar/build_retargeted_animations.gd) and the AnimationPlayer names the rig they address
## through its root_node -- ask it, rather than assuming the puppet holds exactly one skeleton.
func _find_posed_skeleton() -> Skeleton3D:
	if _anim != null:
		var posed: Node = _anim.get_node_or_null(_anim.root_node)
		if posed != null:
			var found: Array[Node] = posed.find_children("*", "Skeleton3D", true, false)
			if not found.is_empty():
				return found[0] as Skeleton3D
	return _find_in_puppet("Skeleton3D") as Skeleton3D

## Create the shared attachment points on the animated body: the belt any tool holsters onto (with the
## tool's OWN offset) and the head a lamp rides on. Both move with the animation, so nothing has to be
## repositioned per frame.
func _create_mounts() -> void:
	if _skeleton == null or _player == null:
		return
	var hip: int = _resolve_bone([belt_bone, &"Hips", &"pelvis"])
	_player.belt_mount = _create_bone_mount("BeltMount", hip, false)
	_player.head_mount = _create_bone_mount("HeadMount", _head_bone, true)
	_create_wrist()

## The DataPad worn on the left forearm, and the rig that raises it before the eyes (WristRaise). The
## mount is placed from the arm's rest geometry, not its bone axes; see WristRaise.mount_transform.
func _create_wrist() -> void:
	var upper: int = _resolve_bone([&"LeftUpperArm", &"upperarm_l"])
	var lower: int = _resolve_bone([&"LeftLowerArm", &"lowerarm_l"])
	var hand: int = _resolve_bone([&"LeftHand", &"hand_l"])
	var attachment: Node3D = _create_bone_mount("WristMount", lower, false)
	if attachment == null or hand == -1:
		return
	_wrist_mount_xf = WRIST_RAISE.mount_transform(_skeleton, lower, hand, datapad_wrist_back)
	var device := Node3D.new()
	device.name = "Device"
	attachment.add_child(device)
	device.transform = _wrist_mount_xf
	_player.wrist_mount = device
	_wrist_raise = WRIST_RAISE.attach(_skeleton, upper, lower, hand)
	_wrist_shoulder = upper
	_wrist_elbow = lower
	_wrist_hand = hand

## The device worn on the wrist names where its screen is (its own frame, +Y the screen's normal), so the
## raised forearm turns that screen, and not just the arm, towards the eye.
func set_wrist_screen(screen_centre: Vector3) -> void:
	_wrist_screen = screen_centre
	if _wrist_raise != null:
		_wrist_raise.set_screen(_wrist_mount_xf, screen_centre)


## The skeleton's rests changed (HumanAppearance put another body on it): measure again everything taken
## from them -- the arms of the hands on the wheel and of the screen tap, where the DataPad sits on the
## forearm, the head's shadow capsule, the first-person eye height. Bone attachments follow by
## themselves. Before setup() nothing is measured yet: setup() takes the new rests as they are.
func on_rest_changed() -> void:
	if _skeleton == null:
		return
	if _rigs != null:
		_rigs.remeasure()
	if _hands != null:
		_hands.remeasure(_skeleton)
	if _poke != null:
		_poke.remeasure(_skeleton)
	if _wrist_raise != null and _wrist_elbow != -1 and _wrist_hand != -1:
		_wrist_mount_xf = WRIST_RAISE.mount_transform(_skeleton, _wrist_elbow, _wrist_hand, datapad_wrist_back)
		var device := _player.wrist_mount as Node3D if _player != null else null
		if device != null:
			device.transform = _wrist_mount_xf
		if _wrist_screen != null:
			_wrist_raise.set_screen(_wrist_mount_xf, _wrist_screen)
	var shadow: Node = _skeleton.get_node_or_null(^"HeadShadow")
	if shadow != null:
		_skeleton.remove_child(shadow)
		shadow.queue_free()
		add_head_shadow(_skeleton, _head_bone, _neck_bone)
	_read_eye()
	_head_cam.rest_changed()
	# The refit put every joint back at its rest: no eye is taken before the clip has posed the new body.
	_head_cam.stance_switched(BLEND * STANCE_SWITCH_SETTLE)
	_seat_role = 0  # the seated eye too, from the new body


## Take this body's eyes from its bake (HumanAppearance), or the imported character's.
func _read_eye() -> void:
	if _skeleton != null and _skeleton.has_meta(&"eye_in_head"):
		_eye_in_head = _skeleton.get_meta(&"eye_in_head")
	else:
		_eye_in_head = TEMPLATE_EYE_IN_HEAD


## Where this body's eyes are now (skeleton space): the head as the CLIP holds it ([param head_rotation],
## the head bone's local rotation, without the look added on top), or upright, as at rest. Built from the
## head's parent (the neck) rather than read off the head bone: on our own avatar the neck and the head
## are collapsed (see _process), which drags the head bone down into the collar and shrinks its frame.
## The neck's own position and turn are untouched by its scale, which only its children see.
func _eye_in_skeleton(head_rotation: Variant = null) -> Vector3:
	var parent: int = _skeleton.get_bone_parent(_head_bone)
	var carrier: Transform3D = _skeleton.get_bone_global_pose(parent) if parent != -1 else Transform3D.IDENTITY
	carrier.basis = carrier.basis.orthonormalized()
	var head_at: Vector3 = carrier * _skeleton.get_bone_pose_position(_head_bone)
	if head_rotation == null:  # upright: the eye off the head as at rest, in the skeleton's frame
		return head_at + _skeleton.get_bone_global_rest(_head_bone).basis * _eye_in_head
	return head_at + carrier.basis * Basis(head_rotation as Quaternion) * _eye_in_head


## Where this body's eyes are now, in the body's frame (the Player's local space): the camera pivot's
## frame. [param upright]: the head held upright (see _eye_in_skeleton), else as the clip holds it.
func eye_point(upright: bool = false) -> Vector3:
	var at: Vector3 = _eye_in_skeleton(null if upright else _head_animated)
	return _player.to_local(_skeleton.to_global(at))


## The eye of the body standing at rest, upright (body frame), with the puppet at its own place: what the
## camera holds before the body has stood on foot once (HeadCam.set_fallback), and while weightless --
## the puppet then tips about the hips, and the view must not tip with it.
func _rest_eye() -> Vector3:
	var at: Vector3 = _skeleton.get_bone_global_rest(_head_bone) * _eye_in_head
	return Transform3D(_puppet_base_basis, _puppet_base_position) * WRIST_RAISE.local_to(_skeleton, _puppet) * at

## How far the wrist is raised, 0 (down) .. 1 (before the eyes): WristDatapad waits for 1 to zoom in.
func wrist_weight() -> float:
	return _wrist_weight

## Where the torch worn on the head shines from and to: [param offset] from [param view] (the camera pivot,
## at the eyes, whose rotation is replicated, so every client places an avatar's torch alike), pointing where
## it looks, tilted by [param breath_rad] (breath_angle). The torch is top_level (PlayerClient._mount_torch):
## nothing of the head's animation reaches it. Riding the head bone, the beam swung with every step, every
## sway of the idle and every turn of the body, overshooting a turn of the mouse; aimed but still riding it,
## the head's pose of the next frame shook it at each one (TorchShakeProbe, playtest 2026-12-23); lying on a
## bed it pointed at the ceiling (playtest 2026-11-20).
static func aim_torch(torch: Node3D, view: Node3D, offset: Vector3, breath_rad: float = 0.0) -> void:
	var look: Basis = view.global_basis.orthonormalized()
	torch.global_transform = Transform3D(look * Basis(Vector3.RIGHT, breath_rad), view.global_position + look * offset)


## The beam's tilt at [param time_s]: a slow rise and fall of [param amplitude_deg] each way, one breath
## every [param period_s] seconds; 0 without a period. Pure.
static func breath_angle(time_s: float, amplitude_deg: float, period_s: float) -> float:
	if period_s <= 0.0:
		return 0.0
	return deg_to_rad(amplitude_deg) * sin(TAU * time_s / period_s)


## A point on the animated body that a prop can hang from. `body_aligned` adds a child that cancels the
## bone's rest rotation, so whatever mounts there starts out facing the way the BODY faces instead of
## wherever the artist happened to point that bone -- what a headlamp needs. A holster does not: a tool
## carries its own offset, calibrated against the bone.
func _create_bone_mount(mount_name: String, bone: int, body_aligned: bool) -> Node3D:
	if bone == -1:
		push_warning("[DyingStar] CharacterAnimator: this rig has no bone for %s." % mount_name)
		return null
	var attachment := BoneAttachment3D.new()
	attachment.name = mount_name
	_skeleton.add_child(attachment)
	attachment.bone_name = _skeleton.get_bone_name(bone)
	if not body_aligned:
		return attachment
	var aligned := Node3D.new()
	aligned.name = "BodyAligned"
	attachment.add_child(aligned)
	aligned.transform = Transform3D(_body_aligned_basis(bone), Vector3.ZERO)
	return aligned

## The local basis that leaves a mount facing the way the BODY faces at rest. Two corrections, and both
## are needed:
##
## The bone attachment lives under the skeleton, so cancelling the bone rest alone aligns the mount with
## the SKELETON. That is not the body: the puppet is instanced rotated (player.tscn), so a lamp aligned
## that way shines backwards. Going through the player transform takes that out, whatever the puppet is
## rotated by.
##
## And first person hides our own head by shrinking its bone (see _process), a scale a bone attachment
## inherits, which would leave the owner's own torch a thousand times too small. The factor is exact and
## constant, so it is folded in here rather than fought every frame -- but it has to be built INTO the
## basis: assigning `scale` afterwards makes Godot recompose the basis from a rotation/scale
## decomposition, which does not survive an inverted basis and comes out as a roll.
func _body_aligned_basis(bone: int) -> Basis:
	var to_bone: Basis = _skeleton.global_transform.basis * _skeleton.get_bone_global_rest(bone).basis
	var aligned: Basis = to_bone.inverse() * (_player as Node3D).global_transform.basis
	if _is_local:
		aligned = aligned.scaled(Vector3.ONE / HEAD_HIDE_SCALE)
	return aligned


## First of `candidates` that this rig actually carries, or -1. Rigs reach us under two naming schemes:
## the humanoid profile names Godot writes when a glTF is imported with retargeting ("Hips", "Head"), and
## the raw Unreal names of a rig imported without it ("pelvis", "head"). One lookup, used by every caller.
func _resolve_bone(candidates: Array[StringName]) -> int:
	for candidate in candidates:
		var idx: int = _skeleton.find_bone(candidate)
		if idx != -1:
			return idx
	return -1

func _process(delta: float) -> void:
	_crate_asked = false
	_play(_select_clip(delta))
	if _crate != null and not _crate_asked:
		_crate.interrupt()  # in the air, seated, afloat
		_crate.update(delta, 0.0)
	_anim.speed_scale = _target_speed_scale  # walk speed-warp (1.0 for every other clip)
	if _wrist_weight >= 1.0:
		# Reading the wrist: the clip holds still. Its breathing moved the shoulder, and so the arm, by a
		# few millimetres -- a sway, on a screen the view is closed in on (playtest 2026-10-15).
		_anim.speed_scale = 0.0
	# First person only: shrink our own head every frame (the animation rewrote the pose just before us).
	# Collapse the head AND the neck for the owner. Hiding the head alone left the throat standing, and
	# no camera height fixes that: looking up or to the side simply swept the view through it. Collapsing
	# the neck drags the head bone down into the collar: the first-person eye is built from the neck's
	# own pose instead, which its scale leaves alone (eye_point). The arms hang off the spine, not the
	# neck, so they are untouched.
	if _is_local:
		if _head_bone != -1:
			_skeleton.set_bone_pose_scale(_head_bone, HEAD_HIDE_SCALE)
		if _neck_bone != -1:
			_skeleton.set_bone_pose_scale(_neck_bone, HEAD_HIDE_SCALE)
	# Head follows the look on EVERY avatar, added on top of the animation so others see where a player
	# aims. Pitch always; yaw only matters seated (standing it is 0, the body carries the turn). Both are
	# clamped so the neck never snaps to an impossible angle. Invisible on our own hidden head, but harmless.
	if _head_bone != -1 and _player.camera_pivot != null:
		var limit: float = deg_to_rad(head_look_max_deg)
		var pitch: float = clampf(_player.camera_pivot.rotation.x * head_look_gain, -limit, limit)
		var yaw: float = clampf(_player.camera_pivot.rotation.y * head_look_yaw_gain, -limit, limit)
		if _crate != null:  # the body stays turned to what it lifts, the head alone looks away
			_look_down = move_toward(_look_down, 0.0 if _crate.moves_head() else 1.0, delta / GESTURE_BLEND)
			pitch *= _look_down
			yaw = clampf(yaw - _crate.turned(), -limit, limit)
		var animated: Quaternion = _skeleton.get_bone_pose_rotation(_head_bone)
		# A clip held on its last frame (lying in bed) no longer writes the head: what is there is our own
		# last write, and the look added on it again turned the head round and round (playtest
		# 2026-11-07). Then the clip's pose is the one kept from when it last wrote.
		if animated.is_equal_approx(_head_written):
			animated = _head_animated
		_head_animated = animated
		var look_q: Quaternion = Quaternion(head_look_yaw_axis.normalized(), yaw) \
				* Quaternion(head_look_axis.normalized(), pitch)
		_head_written = animated * look_q
		_skeleton.set_bone_pose_rotation(_head_bone, _head_written)
	if _puppet != null and _player.floating and _player.datapad_raised and _float_tilt != 0.0:
		# The wrist comes up: straight at once, before the arm takes its pose before the eye. Eased, the
		# screen swung round the camera that was already turning to it, and the view flipped.
		_float_tilt = 0.0
		_puppet.basis = _puppet_base_basis
		_puppet.position = _puppet_base_position
	_drive_wrist(delta)
	_drive_poke(delta)
	# Seated: drop the whole puppet so the sit pose sits IN the seat (the body origin rides at standing
	# height). Owner camera is a sibling of the puppet, so its first-person view is unaffected.
	if _puppet != null:
		# Body-frame pose shift: a vault aligns its clip to the obstacle height; otherwise the sit pose sits
		# in the seat; otherwise none. Vault wins (it overrides locomotion/seat while climbing).
		var offset: Vector3 = Vector3.ZERO
		if _vault_clip != &"":
			offset = _vault_pose_offset()
		elif not _player.locomotion_sample.is_empty() and bool(_player.locomotion_sample.get("seated", false)):
			offset = seated_puppet_offset
		# Weightless: tip the puppet about the hips so the head leads (see float_pitch_deg), blended in
		# and out. Rotated in the BODY's frame (left of the base basis), around a pivot at hip height.
		# Reading the wrist, the body straightens: tipped, it stood between the eye and the DataPad (god
		# mode, playtest 2026-10-21).
		var tilt_target: float = deg_to_rad(float_pitch_deg) if _player.floating and not _player.datapad_raised \
				else 0.0
		var ease_in: float = 1.0 - exp(-float_blend * delta)
		_float_tilt = lerp_angle(_float_tilt, tilt_target, ease_in)
		_swim(ease_in)
		offset.y += _swim_lift
		var tip := Basis(Vector3.RIGHT, _float_tilt + _swim_tip)
		if _crate != null:
			tip = Basis(Vector3.UP, _crate.turned()) * tip
		var pivot := Vector3(0.0, float_pivot_height * (1.0 - minf(_swim_lift, 1.0)), 0.0)
		_puppet.basis = tip * _puppet_base_basis
		_puppet.position = _puppet_base_position + offset + pivot - tip * pivot
	if _crate != null:
		_crate.follow(_anim.current_animation_position)
	_hold_tools(not (_emote_takes_hands() or (_crate != null and _crate.takes_hands())) or _player.vr_rig != null or _player.vr_hands_live)
	if _rigs != null and _puppet != null and _rigs.at_work(delta):
		if _rigs.takes_settings():
			_rigs.feet_on_ground = feet_on_ground
			_rigs.looks_at_people = looks_at_people
			_rigs.hands_on_things = hands_on_things
			_rigs.hips_drop_max = own_hips_drop_max if _is_local else BodyIK.MOST_DROP_M
		_rigs.stance = _stance_now()
		_rigs.exact_feet = _feet_are_exact()
		_rigs.gesturing = _emote_phase != EmotePhase.NONE
		_rigs.drive(delta, _on_its_feet())
	_drive_hands(delta)  # after the puppet moved: the grips are taken in the skeleton's space as it is now
	# First-person camera placed at the body's eyes (position only; the mouse still owns orientation), so
	# the view is the avatar's own, short or tall, and the animated body never clips through a fixed camera
	# -- without the stride's bob (see HeadCam). Owner only.
	if _is_local and _head_bone != -1 and _player.camera_pivot != null:
		_place_camera(delta)
	# The torch worn on that head (PlayerClient._mount_torch): placed by the view once it is placed, with the
	# breath only.
	if _player.camera_pivot != null and is_instance_valid(_player.flashlight) \
			and _player.flashlight.get_parent() == _player.head_mount:
		aim_torch(_player.flashlight, _player.camera_pivot, _player.torch_head_offset,
				breath_angle(Time.get_ticks_msec() / 1000.0, torch_breath_deg, torch_breath_period_s))

## Whether an emote under way needs the hands. The gesture at something out of their reach does not: they keep the tool, the body
## alone makes it.
func _emote_takes_hands() -> bool:
	return _emote_phase != EmotePhase.NONE and _emote_key != BodyHands.REACH_EMOTE


## The tool out in the hands stays there ([param held]), or goes to the belt for as long as an emote, or a crate, takes them: nothing
## would hold it.
func _hold_tools(held: bool) -> void:
	if held == _tools_held:
		return
	_tools_held = held
	for tool: Node in [_player.get(&"mining_tool"), _player.get(&"repair_held")]:
		if tool != null:
			tool.set(&"put_away", not held)


## In deep water (Player.swimming): the swimming clips are drawn about the waterline, not the feet, so the puppet goes up to it; swimming
## down or up, it lies along the way it looks.
func _swim(ease_in: float) -> void:
	var how: int = _player.swimming if _vault_clip == &"" else 0
	var lift: float = swim_fwd_lift if how == 2 else (swim_idle_lift if how == 1 else 0.0)
	var tip: float = 0.0
	if how == 2 and _player.camera_pivot != null:
		var look: float = _player.camera_pivot.rotation.x
		tip = look * smoothstep(0.5 * Swimmer.DIVES_RAD, Swimmer.DIVES_RAD, absf(look))
	_swim_lift = lerpf(_swim_lift, lift, ease_in)
	_swim_tip = lerp_angle(_swim_tip, tip, ease_in)


## Put our own camera pivot at the body's eyes for the pose it is in (owner only, once a frame).
func _place_camera(delta: float) -> void:
	var smooth: float = 1.0 - exp(-head_cam_smooth * delta)
	# The eye as last placed, without the neck's bend: that one follows the look at once, never eased.
	var pivot: Vector3 = _player.camera_pivot.position - _neck_applied
	_neck_applied = Vector3.ZERO
	if not _head_cam.rest_captured:
		_head_cam.set_fallback(_rest_eye())
	var seated: bool = not _player.locomotion_sample.is_empty() and bool(_player.locomotion_sample.get("seated", false))
	if not seated or _player.floating:
		_seat_role = 0
	if bool(_player.locomotion_sample.get("lying", false)):
		# On a bed the lay clip takes the head a metre and more from where it stands: the eye goes
		# with it, all the way (the head cam only follows the small moves of a body on its feet).
		var head_lying: Vector3 = _player.to_local(_skeleton.to_global(
				_skeleton.get_bone_global_pose(_head_bone).origin)) + LYING_EYE
		_player.camera_pivot.position = pivot.lerp(head_lying, smooth)
		return
	if _player.floating:
		# Weightless the puppet tips about the hips, and a camera taking the head from it would pitch the
		# view with it: the eye stays where it stands.
		_player.camera_pivot.position = _head_cam.camera_base
		return
	if _player.swimming > 0:
		# In the water too: the strokes rock the head, the waves are enough for the view.
		_player.camera_pivot.position = pivot.lerp(_head_cam.camera_base, smooth)
		return
	var eased: Vector3
	if seated:
		eased = pivot.lerp(_seated_eye(delta), smooth)
	else:
		var eye_now: Vector3 = eye_point()
		var moving: bool = float(_player.locomotion_sample.get("planar_speed", 0.0)) >= MOVE_EPSILON
		_head_cam.advance(delta)
		# Getting up from a bed is one too: woken there, the body has never stood, and the view rises with it.
		var one_shot: bool = _stance_transition != &"" or _vault_clip != &"" or _bed_exit or _head_cam.switching() \
				or (_crate != null and _crate.moves_head())
		# Still = the posture's own pose: no gait, no one-shot, no emote, no idle variation, no turn on the spot
		# (each moves the head, and the eye point taken now is kept for good).
		var still: bool = not moving and not one_shot and _emote_phase == EmotePhase.NONE and _idle_variation == &"" \
				and _current != anim_set.turn_left and _current != anim_set.turn_right
		var target: Vector3 = _head_cam.target(eye_now, _shown_stance, one_shot, moving, still,
				is_instance_valid(_player.screen_in_use), head_cam_forward)
		eased = pivot.lerp(target, smooth)
		# The forward lean at its own, gentler pace (head_cam_lean_smooth), into a gait and out of it
		# to a stop alike; a posture change or a vault still moves the whole view at head_cam_smooth.
		if not one_shot:
			eased.z = lerpf(pivot.z, target.z, 1.0 - exp(-head_cam_lean_smooth * delta))
	# Reading the wrist DataPad the bend stays as it was when it was raised: the device turns the look every
	# frame to face it (WristDatapadController), and a bend following that look moved the eye with it, so the
	# image laid on the device's screen shook and slid off it (PROD report "bug data pad", 2026-12).
	if _player.datapad_raised:
		_neck_applied = _neck_held
	else:
		_neck_applied = _neck_offset(eased)
		_neck_held = _neck_applied
	if _crate != null:
		eased = _crate.clear_of(eased + _neck_applied) - _neck_applied
	_player.camera_pivot.position = eased + _neck_applied  # kept out of walls by PlayerClient, once the body moved


## How far the eye moves (body frame) as the look turns the head on its neck: the eye at [param eye] turned
## about the base of the neck, as a real head turns -- sideways by the look's yaw (seated: on foot the body
## turns, the yaw is 0), then down by head_cam_neck_pitch of its pitch, both within head_look_max_deg. A
## head looking down and to the side carries its eyes out beside the neck; turned on the spot, they looked
## down into one's own collar (playtest 2026-12-20). Zero looking level ahead, in VR (the headset is the
## head), or with no neck.
func _neck_offset(eye: Vector3) -> Vector3:
	if _neck_bone == -1 or _player.vr_rig != null:
		return Vector3.ZERO
	var look: Vector3 = _player.camera_pivot.rotation
	var limit: float = deg_to_rad(head_look_max_deg)
	var pitch: float = clampf(look.x, -limit, 0.0) * head_cam_neck_pitch
	var yaw: float = clampf(look.y, -limit, limit)
	if pitch == 0.0 and yaw == 0.0:
		return Vector3.ZERO
	var neck: Vector3 = _player.to_local(_skeleton.to_global(_skeleton.get_bone_global_pose(_neck_bone).origin))
	var arm: Vector3 = eye - neck
	arm.x = 0.0  # the eye and the neck on the body's axis
	return Basis(Vector3.UP, yaw) * (Basis(Vector3.RIGHT, pitch) * arm) - arm


## The seated eye (body frame): where the avatar's eyes are in the seat, the head held upright -- the
## passenger's clip nods, and the view must not. It is followed while the body settles into the seat
## (the pose crossfades in), then taken and held, as HeadCam holds a posture's eye: the clip's sway
## never moves the view. Taken again for another role (driver and passenger poses differ) or another
## body. On the seat's axis (x = 0): the seats are authored so. Player.seat_eye_height and
## Player.passenger_eye_offset are added on top, 0 unless a seat needs it.
func _seated_eye(delta: float) -> Vector3:
	var role: int = 1 if bool(_player.locomotion_sample.get("driver", false)) else 2
	if role != _seat_role:
		_seat_role = role
		_seat_time = 0.0
		_seat_eye_taken = false
	_seat_time += delta
	var eye: Vector3 = _seat_eye
	if not _seat_eye_taken:
		eye = eye_point(true)
		eye.x = 0.0
		if _seat_time >= SEAT_EYE_SETTLE:
			_seat_eye = eye
			_seat_eye_taken = true
	var lift: float = _player.seat_eye_height
	if role == 2:
		lift += _player.passenger_eye_offset
	return eye + Vector3(0.0, lift, 0.0)


## The first-person eye, pulled back towards the body as far as a wall in front needs: the camera's near
## plane never reaches into it. The capsule keeps walls a body radius from its axis, but the eye leans
## past that (head_cam_forward, a sprint, a crouched or prone head out over the knees), and the near
## plane reaches further still: its corners were inside the wall and the room behind showed.
## A sphere as wide as the near plane's reach is swept from the axis at eye height out to the eye; the
## camera stops where the sphere first touches. Off a wall it eases back out at head_cam_smooth, since
## the pivot keeps the pulled-back value and the next frame lerps from it.
##
## Called by the OWNER's PlayerClient once the body is where it is drawn this frame. From this node's
## _process, the body moved after the sweep and carried the eye one step into the wall. [param anchor]
## (world): the body where the SERVER has it, clear of every wall. Led ahead of the server while a move
## key is held, the drawn body runs into a wall for a few frames before the server's stop pulls it
## back, and a sweep that STARTS in the wall ignores it (cast_motion skips what it begins inside): the
## room behind showed for those frames. So the sweep starts from the drawn body only while its sphere is
## sure to sit inside the server's capsule, clear by construction; past that, from the server's body.
## Costs ~5-180 us against a building's trimesh (test/perf/eye_sweep_bench); "eye:walls" on [CPerf+].
func keep_eye_out_of_walls(anchor: Vector3) -> void:
	var cam := _player.camera as Camera3D
	if cam == null or _player.camera_pivot == null:
		return
	var tok: int = ClientPerf.scope_begin()
	if _cam_near < 0.0:
		_cam_near = cam.near
	# Not ourselves, nor what we carry: a carried box is reparented under the body.
	var exclude: Array[RID] = [_player.get_rid()]
	for child: Node in _player.get_children():
		if child is CollisionObject3D:
			exclude.append((child as CollisionObject3D).get_rid())
	_eye_query.exclude = exclude
	cam.near = _cam_near
	var held: Variant = _eye_sweep(cam, anchor)
	if held != null and head_cam_wall_near < _cam_near:
		# At a wall: a nearer near plane, and the eye swept again with its shorter reach (null: the eye
		# where it is clears the wall with it, and stays there).
		cam.near = head_cam_wall_near
		held = _eye_sweep(cam, anchor)
	if held != null:
		_player.camera_pivot.position = held
	ClientPerf.scope_end("eye:walls", tok)

## The eye (body frame) held back from a wall in front for [param cam]'s near plane as it is now, or null
## when nothing is in the way (see keep_eye_out_of_walls).
func _eye_sweep(cam: Camera3D, anchor: Vector3) -> Variant:
	# A sphere narrower than the capsule, from its axis, cannot start in a wall.
	_eye_sphere.radius = minf(_near_plane_reach(cam) + head_cam_wall_margin, _body_radius - 0.02)
	var eye_local: Vector3 = _player.camera_pivot.position
	var eye: Vector3 = _player.to_global(eye_local)
	var lift: Vector3 = _player.global_basis * Vector3(0.0, eye_local.y, 0.0)
	var body: Vector3 = _player.global_position
	if body.distance_to(anchor) > _body_radius - _eye_sphere.radius:
		body = anchor  # led too far ahead: the drawn body may be in the wall
	_eye_query.transform = Transform3D(Basis.IDENTITY, body + lift)
	_eye_query.motion = eye - (body + lift)
	if _eye_query.motion.length_squared() <= 1e-6:
		return null
	# True only when something is in the way (the fractions are reset to 1 before each sweep).
	if _player.get_world_3d().direct_space_state.cast_motion_into(_eye_query, _eye_cast):
		return _player.to_local(body + lift + _eye_query.motion * _eye_cast.safe_fraction)
	return null


## Distance (m) from the camera to the corners of its near plane: how far the view reaches into
## whatever is in front of the eye, whichever way it looks.
static func _near_plane_reach(cam: Camera3D) -> float:
	var aspect: float = 16.0 / 9.0
	var viewport := cam.get_viewport()
	if viewport != null:
		var size: Vector2 = viewport.get_visible_rect().size
		if size.y > 0.0:
			aspect = size.x / size.y
	var t: float = tan(deg_to_rad(cam.fov) * 0.5)
	var tv: float = t if cam.keep_aspect == Camera3D.KEEP_HEIGHT else t / aspect
	var th: float = tv * aspect
	return cam.near * sqrt(1.0 + tv * tv + th * th)

## How far apart this body keeps its feet now (BodyRigs.stance): as the clip has them, but turning on the spot.
func _stance_now() -> float:
	return stance_width if _current == anim_set.turn_left or _current == anim_set.turn_right else 1.0


## Whether the clip under way has its feet exactly where a flat ground is (CharacterAnimationSet.GROUNDED): a walk made for a speed,
## as long as the body goes that way, ahead, or backwards when it is played backwards.
func _feet_are_exact() -> bool:
	if not _has(_current) or not _anim.get_animation(_current).has_meta(CharacterAnimationSet.GROUNDED):
		return false
	var s: Dictionary = _player.locomotion_sample
	return float(s.get("forward", 0.0)) * signf(_target_speed_scale) > float(s.get("planar_speed", 0.0)) * AHEAD


## Does this body stand on its feet now: not seated, lying, floating, climbing or in the air, nor low on the ground?
func _on_its_feet() -> bool:
	var s: Dictionary = _player.locomotion_sample
	if s.is_empty() or s.get("airborne", false) or s.get("seated", false) or s.get("lying", false) or s.get("teleport", false):
		return false
	if _player.floating or _player.vr_rig != null or _vault_clip != &"" or _jump_phase != JumpPhase.GROUND or _shown_stance == 2:
		return false
	return _hips_bone != -1 and _skeleton.get_bone_global_pose(_hips_bone).origin.y > STANDING_HIPS_M


## A driver's hands go to the wheel's grips, faded in over hands_on_wheel_time; off the driver's seat they
## let go at once. On every avatar: the seat and the vehicle are known to every client.
func _drive_hands(delta: float) -> void:
	if _hands == null:
		return
	var wheel: Array = _wheel_in_skeleton()
	if wheel.is_empty():
		if _hands_weight > 0.0 or _hands.active:  # once, on letting go: idle avatars cost nothing
			_hands_weight = 0.0
			_hands.drive(0.0, [], Vector3.ZERO)
		return
	_hands_weight = move_toward(_hands_weight, 1.0, delta / maxf(hands_on_wheel_time, 0.01))
	_hands.left_released = _wrist_weight  # reading the DataPad: the left hand leaves the wheel
	_hands.drive(_hands_weight, [wheel[0], wheel[1]], wheel[2])


## The wheel this avatar drives, in its skeleton's space -- [left or right grip, the other grip, the rim's
## centre] -- or [] when it does not drive.
## Both are taken through the vehicle, which the driver is a child of (Vehicle.server_enter): multiplied
## up from local transforms, exact where world coordinates are not (see HandsOnWheel).
func _wheel_in_skeleton() -> Array:
	var s: Dictionary = _player.locomotion_sample
	if s.is_empty() or not bool(s.get("seated", false)) or not bool(s.get("driver", false)):
		return []
	var vehicle: Node = _player.get_parent()
	if vehicle == null or not vehicle.has_method("steering_grips"):
		return []
	var grips: Array = vehicle.steering_grips()
	var hub: Node3D = vehicle.steering_hub()
	if grips.size() != 2 or hub == null:
		return []
	var to_skeleton: Transform3D = LocalFrame.of(_skeleton, vehicle).affine_inverse()
	return [to_skeleton * LocalFrame.of(grips[0], vehicle).origin,
			to_skeleton * LocalFrame.of(grips[1], vehicle).origin,
			to_skeleton * LocalFrame.of(hub, vehicle).origin]

## Raise or lower the wrist towards Player.datapad_raised, in Player.datapad_raise_time, every avatar alike.
## A new Player.tap_serial starts the tap's envelope (ScreenPoke.envelope); its point and the elbow's
## pole go to the rig in the SKELETON's space, through local transforms only (see _hold_wrist_pose).
func _drive_poke(delta: float) -> void:
	if _poke == null or _puppet == null:
		return
	# The button held, the finger stays on the screen and slides to where the crosshair goes.
	var held: bool = Time.get_ticks_msec() < _player.tap_hold_until_ms
	if _player.tap_serial != _poke_serial:
		_poke_serial = _player.tap_serial
		_poke_t = 0.0
		_poke_point = _player.tap_point
	else:
		_poke_t = ScreenPoke.held_time(_poke_t + delta, held)
		_poke_point = _poke_point.lerp(_player.tap_point, minf(delta * POKE_FOLLOW_HZ, 1.0)) if held else _poke_point
	var weight: float = ScreenPoke.envelope(_poke_t)
	if weight <= 0.0:
		_poke.drive(0.0, Vector3.ZERO, Vector3.ZERO)
		return
	var skeleton_in_puppet: Transform3D = WRIST_RAISE.local_to(_skeleton, _puppet)
	var body_in_puppet := Transform3D(_puppet_base_basis, _puppet_base_position).affine_inverse()
	var axes: Basis = (skeleton_in_puppet.affine_inverse() * body_in_puppet).basis  # body metres -> skeleton
	var point: Vector3 = (_puppet.transform * skeleton_in_puppet).affine_inverse() * _poke_point
	_poke.drive(weight, point, _poke.shoulder() + axes * ScreenPoke.POLE_OFFSET)

## The pose is taken ONCE, as the arm starts up, then held in the SKELETON's space (it rides the puppet,
## so a seat, a vehicle, a weightless tip) until the arm is down again: the wrist stays put while the
## eyes move over its screen and the idle breathes -- a screen that swam under the crosshair could not be
## read (playtest 2026-10-15). Held there, it is handed to the rig as it is each frame (WristRaise.drive).
func _drive_wrist(delta: float) -> void:
	if _wrist_raise == null or _player.camera == null or _puppet == null:
		return
	var goal: float = 1.0 if _player.datapad_raised else 0.0
	_wrist_weight = move_toward(_wrist_weight, goal, delta / maxf(_player.datapad_raise_time, 0.01))
	if _wrist_weight <= 0.0:
		_wrist_held = false  # down: the next raise takes its pose afresh
		_wrist_raise.drive(0.0, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
		return
	if not _wrist_held:
		_hold_wrist_pose()
	_wrist_raise.drive(_wrist_weight, _wrist_hold_wrist, _wrist_hold_pole, _wrist_hold_eye)
	if _wrist_probe_on:
		_wrist_probe_s += delta
		if _wrist_probe_s >= 0.5:
			_wrist_probe_s = 0.0
			# Measured once the skeleton is POSED: read here, the bones are still the clip's -- the IK runs at
			# the end of the frame -- and every arm read 0.6 m off its target, raised or not.
			if not _skeleton.skeleton_updated.is_connected(_print_wrist_probe):
				_skeleton.skeleton_updated.connect(_print_wrist_probe, CONNECT_ONE_SHOT)


func _print_wrist_probe() -> void:
	print(_wrist_probe_line())


## The wrist probe's twice-a-second line: the hand against the target the IK was given, the elbow's bend.
func _wrist_probe_line() -> String:
	var shoulder: Vector3 = _skeleton.get_bone_global_pose(_wrist_shoulder).origin
	var elbow: Vector3 = _skeleton.get_bone_global_pose(_wrist_elbow).origin
	var hand: Vector3 = _skeleton.get_bone_global_pose(_wrist_hand).origin
	var bend: float = rad_to_deg((shoulder - elbow).angle_to(hand - elbow))
	return "[WristProbe] %s %s weight %.2f | hand %.3f m from its target | elbow %.0f deg | clip %s x%.2f" % [
			_player.name, "local" if _is_local else "remote", _wrist_weight,
			hand.distance_to(_wrist_hold_wrist), bend, _anim.current_animation, _anim.speed_scale]

## Take the raised pose from the body as it stands now, into the skeleton's space, through local
## transforms only: the wrist from the left shoulder (datapad_wrist), or from the eye when crouched or
## prone (datapad_wrist_from_eye, within reach); the elbow's pole; and the eye the screen turns to --
## our camera, or a remote avatar's head, whose camera is not placed by the seat or the head like ours is.
## The offsets are in metres along the BODY's axes: the puppet without the rotation it is instanced with.
func _hold_wrist_pose() -> void:
	var skeleton_in_puppet: Transform3D = WRIST_RAISE.local_to(_skeleton, _puppet)
	var body_in_puppet := Transform3D(_puppet_base_basis, _puppet_base_position).affine_inverse()
	var axes: Basis = (skeleton_in_puppet.affine_inverse() * body_in_puppet).basis  # body metres -> skeleton
	var shoulder: Vector3 = _skeleton.get_bone_global_pose(_wrist_shoulder).origin
	var skeleton_in_player: Transform3D = _puppet.transform * skeleton_in_puppet
	var camera_in_player: Transform3D = _player.camera_pivot.transform * (_player.camera as Node3D).transform
	var eye: Vector3 = skeleton_in_player.affine_inverse() * camera_in_player.origin
	if not _is_local and _head_bone != -1:
		# Where our own camera sits for that head: at its eyes, head_cam_forward ahead (see _place_camera).
		eye = _eye_in_skeleton(_head_animated) + axes * Vector3(0.0, 0.0, -head_cam_forward)
	var wrist: Vector3 = datapad_wrist
	if _shown_stance != 0:
		wrist = (axes.inverse() * (eye - shoulder) + datapad_wrist_from_eye).limit_length(DATAPAD_REACH_M)
	_wrist_hold_wrist = shoulder + axes * wrist
	_wrist_hold_pole = shoulder + axes * datapad_pole
	_wrist_hold_eye = eye
	_wrist_held = true
	if _wrist_probe_on:
		print("[WristProbe] %s %s hold | stance %d | target %.2f m from the shoulder | eye %.2f m | clip %s" % [
				_player.name, "local" if _is_local else "remote", _shown_stance, wrist.length(),
				eye.distance_to(shoulder), _anim.current_animation])

## Local only: cache the vault probe here — the physics space state it needs is null in _process, so the
## debug panel reads this snapshot instead. Only while the movement debug is on, and only as often as the
## panel reads it (MOVEMENT_PROBE_S): run every physics step, the probes took a client from 50 to 25 fps
## against a wall (2026-10-25) -- StepProbe tries every lift there before calling it a wall, and each
## sweep is slow this far from the world origin.
func _physics_process(delta: float) -> void:
	if not _is_local or not SettingsManager.debug.is_on(&"movement_debug"):
		_movement_probe_age = INF  # turned back on: probe at once, not a period later
		return
	_movement_probe_age += delta
	if _movement_probe_age < MOVEMENT_PROBE_S:
		return
	_movement_probe_age = 0.0
	_vault_debug = VaultProbe.probe(_player)
	# The step-up itself decides on the direction we MOVE in -- sidling along a wall steps up on the
	# wall's face, not on whatever the camera faces. But a READOUT probed that way is blank exactly
	# when you want to read it: you stop walking to look at the HUD, input_direction falls to zero,
	# and it reports "clear" while you stand against a step. So the readout falls back to the body's
	# facing when still -- the same direction VaultProbe uses on the line above.
	var move: Vector3 = _player.global_basis * Vector3(
		_player.input_direction.x, 0.0, _player.input_direction.y)
	if move.length() < 0.01:
		move = -_player.global_basis.z
	_step_debug = StepProbe.probe(_player, move, _player.vault_min_height)

## Pick the clip for the current state, highest priority first.
func _select_clip(delta: float) -> StringName:
	var s: Dictionary = _player.locomotion_sample
	_target_speed_scale = 1.0  # reset each frame; a gait plays at the pace of the body (see _paced)
	_tier_held += delta  # ages the current locomotion tier (see TIER_MIN_HOLD in _tier_for_speed)
	_pace_past_s += delta
	_rises_s -= delta
	if s.is_empty():
		return _idle
	if bool(s.get("seated", false)):
		_cancel_emote()
		_reset_idle()
		if bool(s.get("driver", false)):
			return _clip_or(anim_set.sit_driving, _clip_or(anim_set.sit_idle, _idle))
		return _clip_or(anim_set.sit_passenger, _clip_or(anim_set.sit_idle, _idle))
	# On a bed: the lay emote's clips -- lie down, held -- and its exit to get up again (BedSpot).
	if bool(s.get("lying", false)):
		_reset_idle()
		if not _lying_shown:
			_lying_shown = true
			_start_emote("lay")
			if bool(s.get("lying_found", false)):
				_hold_last_pose(_clip_or(_emote_enter, &""))
		var lay: StringName = _emote_clip(0.0)
		if lay != &"":
			return lay
	elif _lying_shown:
		_lying_shown = false
		var up: StringName = _emote_clip(MOVE_EPSILON)  # its exit clip: standing up
		if up != &"":
			_bed_exit = true
			return up
	# Weightless: one floating loop, above walking and jumping — there is no ground to walk or jump from.
	# Replicated server state (Player.floating), so every avatar floats the same way for every viewer.
	if _player.floating:
		_cancel_emote()
		_reset_idle()
		_jump_phase = JumpPhase.GROUND
		return _clip_or(anim_set.float_idle, _idle)
	if _player.swimming > 0 and _vault_clip == &"" and _player.vault_key == _vault_seen:
		_cancel_emote()
		_reset_idle()
		_jump_phase = JumpPhase.GROUND
		var still := _clip_or(anim_set.swim_idle, _clip_or(anim_set.float_idle, _idle))
		return _clip_or(anim_set.swim_fwd, still) if _player.swimming == 2 else still
	# Vault / climb-onto: a fresh server event ("vault:<key>:<n>") plays the matching climb clip as a
	# one-shot, ABOVE jump and locomotion; _on_anim_finished releases it. Same one-shot idiom as the emote.
	if _player.vault_key != _vault_seen:
		_vault_seen = _player.vault_key
		_start_vault(_player.vault_key)
	if _vault_clip != &"":
		_cancel_emote()
		_reset_idle()
		_jump_phase = JumpPhase.GROUND
		return _vault_clip
	var speed: float = float(s.get("planar_speed", 0.0))
	# Jump owns its start -> loop(fall) -> land sequence. Landing WHILE MOVING skips the land pose (no
	# forward glide before the walk resumes); _on_anim_finished advances the one-shots.
	var jump: StringName = _jump_clip(bool(s.get("airborne", false)), speed >= MOVE_EPSILON)
	if jump != &"":
		_cancel_emote()
		_reset_idle()
		# The server stands a crouched player up to jump: land in the stance the jump ended in, not
		# in a crouch-to-stand transition that read as "still crouched after the jump".
		var jump_stance: int = int(s.get("stance", 0))
		if jump_stance != _shown_stance:
			_stance_transition = &""
			_shown_stance = jump_stance
			_head_cam.stance_switched(BLEND * STANCE_SWITCH_SETTLE)
		return jump
	# A crate taken off the ground or laid there, with the whole body.
	var carrying: bool = bool(s.get("carrying", false))
	if _crate != null:
		_crate_asked = true
		if _player.emote_key != _emote_seen or int(s.get("stance", 0)) != 0:
			_crate.interrupt()
		var gesture: StringName = _crate.update(delta, speed)
		carrying = _crate.carries(carrying)
		if gesture != &"":
			_cancel_emote()
			_reset_idle()
			return gesture
	# Emote (on foot): start on a fresh request; a staged emote plays its exit when you move, else drops.
	if _player.emote_key != _emote_seen:
		_emote_seen = _player.emote_key
		if _player.emote_key == BodyHands.REACH_EMOTE and _rigs != null and _rigs.takes_reach():
			_end_emote()  # a hand goes there by itself: the clip's gesture, another arm's, is for the bodies it does not
		else:
			_start_emote(_player.emote_key)
	if _emote_phase != EmotePhase.NONE:
		var emote_clip: StringName = _emote_clip(speed, delta)
		if emote_clip != &"":
			_reset_idle()
			return emote_clip
	# Crouch / prone: enter/exit transitions + directional gait, overriding walk/sprint. A one-shot
	# transition plays out first, then the steady gait for the shown stance. _on_anim_finished commits it.
	# Standing <-> crouch/prone uses enter/exit; crouch <-> prone goes DIRECT (no standing up between) —
	# its dedicated clip doesn't exist in UAL yet, so it crossfades until crouch_to_prone/prone_to_crouch
	# are exported. Whichever clip plays, we END in `target_stance` (see _stance_transition_target).
	if _stance_transition != &"":
		_reset_idle()
		return _stance_transition
	var target_stance: int = int(s.get("stance", 0))
	if target_stance != _shown_stance:
		_reset_idle()
		var trans: StringName = &""
		if _shown_stance == 0:
			trans = _stance_enter(target_stance)                # standing -> crouch/prone
		elif target_stance == 0:
			trans = _stance_exit(_shown_stance)                 # crouch/prone -> standing
		else:
			trans = _stance_switch(_shown_stance, target_stance)  # crouch <-> prone (may be empty)
		if _has(trans):
			_stance_transition = trans
			_stance_transition_target = target_stance
			return trans
		_shown_stance = target_stance  # no transition clip -> switch directly (crossfade)
		_head_cam.stance_switched(BLEND * STANCE_SWITCH_SETTLE)
	if _shown_stance == 1:
		_reset_idle()
		_current_tier = Tier.WALK
		return _crouch_clip(speed, float(s.get("forward", 0.0)), float(s.get("right", 0.0)))
	if _shown_stance == 2:
		_reset_idle()
		_current_tier = Tier.WALK
		return _crawl_clip(speed, float(s.get("forward", 0.0)), float(s.get("right", 0.0)))
	# Carrying a box: the arms-full pose overrides the normal gait (still split standing vs moving). The
	# carried speed is capped (x0.5) so it always reads as a walk. Falls back to locomotion if unavailable.
	if speed < MOVE_EPSILON:
		_current_tier = Tier.WALK  # reset so resuming from idle starts in walk, not a stale sprint tier
		var turn: StringName = _turn_clip(float(s.get("yaw_rate", 0.0)))
		if turn != &"":
			_reset_idle()
			return turn  # standing but pivoting: play the in-place turn instead of idle
		if carrying and _has(anim_set.carry_idle):
			_reset_idle()
			return anim_set.carry_idle
		return _idle_clip(delta)
	_reset_idle()
	if carrying and _has(anim_set.carry_move):
		var carried: StringName = _paced(anim_set.carry_move, speed)
		if float(s.get("forward", 0.0)) < -DIR_DEADZONE * speed:
			_target_speed_scale = -_target_speed_scale  # backing up: the same steps, the other way round
		return carried
	return _locomotion_clip(speed, float(s.get("forward", 0.0)), float(s.get("right", 0.0)))

## Standing idle: mostly the base idle, with an occasional variation (a look aside, folded arms…) for life. A variation starts on the
## pose the idle's loop starts on, and ends on it: it waits for the loop to start over, then plays to its own end.
func _idle_clip(delta: float) -> StringName:
	if _player.datapad_raised:
		_reset_idle()  # reading the wrist: no folding the arms or looking around under it
		return _idle
	_idle_timer += delta
	var at: float = _anim.current_animation_position if _anim.is_playing() else 0.0
	var over: bool = at < _current_at  # it started over, or it was a one-shot and is done
	_current_at = at
	if _idle_variation != &"":
		if not over:
			return _idle_variation
		_reset_idle()
		_next_idle_gap = randf_range(IDLE_GAP_MIN, IDLE_GAP_MAX)
	elif over and _idle_timer >= _next_idle_gap:
		_idle_variation = _pick_idle_variation()
	return _idle_variation if _idle_variation != &"" else _idle

func _reset_idle() -> void:
	_idle_timer = 0.0
	_idle_variation = &""

## A random idle variation that actually exists on this puppet, or &"" if none are available.
func _pick_idle_variation() -> StringName:
	if anim_set == null:
		return &""
	var available: Array[StringName] = []
	for v in anim_set.idle_variations:
		if v != &"" and _anim.has_animation(v):
			available.append(v)
	return available[randi() % available.size()] if not available.is_empty() else &""

# --- Emotes (see EmoteCatalog) ------------------------------------------------------------------------
## Begin the emote for `key` ("" = none). Skipped if its clips aren't on this puppet (e.g. UAL2 not merged).
func _start_emote(key: String) -> void:
	_emote_key = key
	var def: Dictionary = EmoteCatalog.get_emote(key)
	_emote_enter = _emote_field(def, "enter")
	_emote_idle = _emote_field(def, "idle")
	_emote_exit = _emote_field(def, "exit")
	if not _has(_emote_enter) and not _has(_emote_idle):
		_emote_phase = EmotePhase.NONE
		return
	_emote_phase = EmotePhase.ENTER if _has(_emote_enter) else EmotePhase.HOLD
	_emote_astray_s = 0.0

## Resolve an emote role (enter/idle/exit) to a clip via the CharacterAnimationSet field it names.
func _emote_field(def: Dictionary, role: String) -> StringName:
	if anim_set == null or not def.has(role) or String(def[role]) == "":
		return &""
	return anim_set.get(def[role])

## Clip for the current emote, or &"" when it has just ended. Moving triggers the exit clip (or drops the
## emote if it has none), but for one that walks: that one goes at the body's pace, and is over once the body
## no longer goes with it. _on_anim_finished advances ENTER -> HOLD and ends EXIT / one-shot emotes.
func _emote_clip(speed: float, delta: float = 0.0) -> StringName:
	var walks: float = EmoteCatalog.walks_at(_emote_key)
	if walks > 0.0:
		var along: bool = speed >= MOVE_EPSILON and speed <= walks * EMOTE_OUTRUN
		_emote_astray_s = 0.0 if along else _emote_astray_s + delta
		if _emote_astray_s <= EMOTE_ASTRAY_S:
			return _paced(_emote_idle, speed)
		_end_emote()  # the server said it was over (PlayerServer), and that word was lost
		return &""
	if _emote_phase == EmotePhase.EXIT:
		return _clip_or(_emote_exit, _idle)
	if speed >= MOVE_EPSILON:  # moving cancels an ENTER/HOLD emote
		if _has(_emote_exit):
			_emote_phase = EmotePhase.EXIT
			return _emote_exit
		_end_emote()
		return &""
	if _emote_phase == EmotePhase.ENTER:
		return _clip_or(_emote_enter, _emote_idle if _has(_emote_idle) else _idle)
	return _emote_idle if _has(_emote_idle) else _clip_or(_emote_enter, _idle)  # HOLD

## Show the last pose of the emote's [param clip] at once, held (HOLD), without playing it: a body found
## lying in bed (woken up there, or already there when we arrived) did not just lie down.
func _hold_last_pose(clip: StringName) -> void:
	if clip == &"":
		return
	_emote_phase = EmotePhase.HOLD
	_anim.play(clip, 0.0)
	_anim.seek(_anim.current_animation_length, true)
	_current = clip


## Clear the emote and its request (so re-selecting the SAME emote re-triggers it).
func _end_emote() -> void:
	if _bed_exit:
		# Up from the bed: the head is still on its way into the idle pose -- the standing eye is taken once
		# it is there (HeadCam.stance_switched), not from the get-up's last frame.
		_bed_exit = false
		_head_cam.stance_switched(BLEND * STANCE_SWITCH_SETTLE)
	_emote_phase = EmotePhase.NONE
	_emote_enter = &""
	_emote_idle = &""
	_emote_exit = &""
	_emote_seen = ""
	if _player != null:
		_player.emote_key = ""

## Drop the emote at once, no exit clip (used when jumping / sitting takes over).
func _cancel_emote() -> void:
	if _emote_phase != EmotePhase.NONE:
		_end_emote()

## Begin the climb clip for a "vault:<key>:<n>" event (key = vault / climb_1m / climb_2m), resolved via
## the set's Climb group. Empty/missing -> the jump start, so a partial set still shows something.
func _start_vault(vault_key: String) -> void:
	var parts: PackedStringArray = vault_key.split(":")  # "vault:<key>:<height>:<n>"
	if parts.size() < 2:
		_vault_clip = &""
		return
	_vault_key = parts[1]  # type -> selects the per-type pose offset
	_vault_height = float(parts[2]) if parts.size() >= 3 else 0.0  # obstacle height for the pose offset
	# Resolve to a REAL clip or &"" (never a missing name that would never fire animation_finished and
	# leave the vault stuck): the Climb clip, else the jump start, else nothing.
	var clip: StringName = _clip_or(_vault_clip_for(parts[1]), anim_set.jump_start)
	_vault_clip = clip if _has(clip) else &""

## Map the server's vault key to the animation set's Climb clip (defaults to the low "Vault").
func _vault_clip_for(key: String) -> StringName:
	match key:
		"climb_1m":
			return anim_set.climb_1m
		"climb_2m":
			return anim_set.climb_2m
		_:
			return anim_set.vault

## Per-type body-frame pose shift for the current vault: base + per_m * obstacle height, chosen by type.
func _vault_pose_offset() -> Vector3:
	match _vault_key:
		"climb_1m":
			return climb1_offset + climb1_offset_per_m * _vault_height
		"climb_2m":
			return climb2_offset + climb2_offset_per_m * _vault_height
		_:
			return vault_offset + vault_offset_per_m * _vault_height

func _has(clip: StringName) -> bool:
	return clip != &"" and _anim.has_animation(clip)

func _is_looping(clip: StringName) -> bool:
	return _has(clip) and _anim.get_animation(clip).loop_mode != Animation.LOOP_NONE

## Jump state machine. Returns the jump clip to play, or &"" when grounded (locomotion takes over).
## START and LAND are one-shots; _on_anim_finished advances START -> LOOP and LAND -> GROUND.
func _jump_clip(airborne: bool, moving: bool) -> StringName:
	match _jump_phase:
		JumpPhase.GROUND:
			if airborne:
				_jump_phase = JumpPhase.START
				return _clip_or(anim_set.jump_start, anim_set.jump_loop)
			return &""
		JumpPhase.START:
			return _clip_or(anim_set.jump_start, anim_set.jump_loop)
		JumpPhase.LOOP:
			if not airborne:
				if moving:
					_jump_phase = JumpPhase.GROUND  # land on the move: straight to locomotion, no glide
					return &""
				_jump_phase = JumpPhase.LAND
				return _clip_or(anim_set.jump_land, _idle)
			return _clip_or(anim_set.jump_loop, _idle)
		JumpPhase.LAND:
			return _clip_or(anim_set.jump_land, _idle)
	return &""

## A jump one-shot finished: leave the launch pose for the fall loop, or the landing pose for the ground.
func _on_anim_finished(finished: StringName) -> void:
	# A stance transition one-shot finished: we are now in the stance it led to (enter -> that stance,
	# exit -> standing, crouch<->prone switch -> the other stance). See _stance_transition_target.
	if _stance_transition != &"" and finished == _stance_transition:
		_shown_stance = _stance_transition_target
		_stance_transition = &""
		return
	# The climb one-shot finished: release it so locomotion resumes on the ledge.
	if _vault_clip != &"" and finished == _vault_clip:
		_vault_clip = &""
		return
	if _jump_phase == JumpPhase.START:
		_jump_phase = JumpPhase.LOOP
	elif _jump_phase == JumpPhase.LAND:
		_jump_phase = JumpPhase.GROUND
	if _emote_phase == EmotePhase.ENTER:
		_emote_phase = EmotePhase.HOLD  # the enter transition is done -> hold the pose
	elif _emote_phase == EmotePhase.EXIT:
		_end_emote()
	elif _emote_phase == EmotePhase.HOLD and not _is_looping(_emote_idle):
		_end_emote()  # a one-shot emote finished -> back to idle

## Directional locomotion clip for the current speed tier, from the body-frame move (forward = -Z,
## right = +X). Walk tier = the whole mouse-wheel range, fully directional and speed-warped;
## sprint tier = sprint_speed (forward only).
func _locomotion_clip(speed: float, forward: float, right: float) -> StringName:
	var tier: Tier = _tier_for_speed(speed)
	if tier == Tier.SPRINT:
		return _clip_or(anim_set.sprint_loop, _clip_or(anim_set.run_fwd, _idle))
	var mag: float = sqrt(forward * forward + right * right)
	var nf: float = forward / mag if mag > 0.0001 else 1.0
	var nr: float = right / mag if mag > 0.0001 else 0.0
	var fs: int = (1 if nf > DIR_DEADZONE else (-1 if nf < -DIR_DEADZONE else 0))
	var rs: int = (1 if nr > DIR_DEADZONE else (-1 if nr < -DIR_DEADZONE else 0))
	# Walk tier, i.e. the entire mouse-wheel range: warp playback to the ground speed so the feet do
	# not slide. This IS the fast-walk gait at the top of the wheel -- the same walk, made faster (_paces)
	# or played faster, rather than a run. _warp_max reaches the top wheel notch, so the fastest walk still
	# plants its feet; the old 1.8 ceiling would have made them skate above 1.8 m/s.
	return _paced(_clip_or(_walk_dir(fs, rs), _clip_or(anim_set.walk_fwd, _idle)), speed)


## [param clip], or the version of it made for a speed nearer to [param speed] (m/s), played as fast as its own steps go over the
## ground at that speed.
func _paced(clip: StringName, speed: float) -> StringName:
	if _paces.has(clip):
		var clips: Array = _paces[clip][0]
		var now: int = clips.find(_current)
		var pace: int = pace_at(_paces[clip][1], speed, now)
		if now == -1 or pace == now:
			_pace_past_s = 0.0
		elif _rises_s > 0.0 or (pace < now and _pace_past_s < PACE_SLOWER_S):
			pace = now
		clip = clips[pace]
	_target_speed_scale = clampf(speed / _made_for(clip), WARP_MIN, _warp_max)
	return clip


## How fast (m/s) the feet of [param clip] go over the ground when it plays at its own pace.
func _made_for(clip: StringName) -> float:
	var speed: float = CLIP_SPEED.get(clip, WALK_REF_SPEED)
	return _anim.get_animation(clip).get_meta(CharacterAnimationSet.GROUND_SPEED, speed) if _has(clip) else speed


## Which of the paces of a walk goes with [param speed] (m/s): [param speeds] are the ones they are made for, slowest first. The nearest,
## as a ratio; [param now], the one that plays (-1: none), is kept a little past the middle between two (PACE_KEEP). Pure.
static func pace_at(speeds: PackedFloat64Array, speed: float, now: int) -> int:
	var pace: int = 0
	for i in range(1, speeds.size()):
		var middle: float = sqrt(speeds[i - 1] * speeds[i])
		if now != -1:
			middle = middle * PACE_KEEP if now < i else middle / PACE_KEEP
		if speed > middle:
			pace = i
	return pace


## Take note of the walk [param slowest] and of what there is of [param faster], its versions made for higher speeds.
func _learn_paces(slowest: StringName, faster: Array[StringName]) -> void:
	var clips: Array[StringName] = []
	clips.assign(([slowest] + faster).filter(_has))
	if clips.size() > 1 and clips[0] == slowest:
		clips.sort_custom(func(a: StringName, b: StringName) -> bool: return _made_for(a) < _made_for(b))
		_paces[slowest] = [clips, PackedFloat64Array(clips.map(_made_for))]


## Is [param clip] a pace of one of the walks made for several speeds? They all have the same foot ahead at the same share of the clip.
func _is_a_pace(clip: StringName) -> bool:
	return _paces.values().any(func(walk: Array) -> bool: return walk[0].has(clip))

## Locomotion tier with hysteresis: once in a tier, the speed must cross the boundary by TIER_HYSTERESIS
## to switch, so a speed hovering on the boundary does not jitter between Walk and Sprint.
func _tier_for_speed(speed: float) -> Tier:
	# Hold the tier for a moment after each change: see TIER_MIN_HOLD. Without it, a speed parked on
	# the boundary flaps between Walk and Sprint every few frames.
	if _tier_held < TIER_MIN_HOLD:
		return _current_tier
	var previous: Tier = _current_tier
	match _current_tier:
		Tier.WALK:
			if speed >= _sprint_min + TIER_HYSTERESIS:
				_current_tier = Tier.SPRINT
		Tier.SPRINT:
			if speed < _sprint_min - TIER_HYSTERESIS:
				_current_tier = Tier.WALK
	if _current_tier != previous:
		_tier_held = 0.0
	return _current_tier

func _walk_dir(fs: int, rs: int) -> StringName:
	if fs > 0:
		return anim_set.walk_fwd_left if rs < 0 else (anim_set.walk_fwd_right if rs > 0 else anim_set.walk_fwd)
	if fs < 0:
		return anim_set.walk_bwd_left if rs < 0 else (anim_set.walk_bwd_right if rs > 0 else anim_set.walk_bwd)
	return anim_set.walk_left if rs < 0 else (anim_set.walk_right if rs > 0 else anim_set.walk_fwd)

## Crouched directional gait: idle when still, else one of the 4 cardinal crouch clips (diagonals fall to
## forward). A missing clip falls back to crouch_fwd / the idle, so a partial set still animates.
func _crouch_clip(speed: float, forward: float, right: float) -> StringName:
	if speed < MOVE_EPSILON:
		return _clip_or(anim_set.crouch_idle, _idle)
	var mag: float = sqrt(forward * forward + right * right)
	var nf: float = forward / mag if mag > 0.0001 else 1.0
	var nr: float = right / mag if mag > 0.0001 else 0.0
	var fs: int = (1 if nf > DIR_DEADZONE else (-1 if nf < -DIR_DEADZONE else 0))
	var rs: int = (1 if nr > DIR_DEADZONE else (-1 if nr < -DIR_DEADZONE else 0))
	if fs > 0:
		return _paced(_clip_or(anim_set.crouch_fwd, _idle), speed)
	if fs < 0:
		return _paced(_clip_or(anim_set.crouch_bwd, _clip_or(anim_set.crouch_fwd, _idle)), speed)
	return _paced(_clip_or(anim_set.crouch_left if rs < 0 else anim_set.crouch_right, _clip_or(anim_set.crouch_fwd, _idle)), speed)

## Prone/crawling directional gait: idle when still, else one of the 4 cardinal crawl clips (diagonals fall
## to forward). A missing clip falls back to prone_fwd / the idle.
func _crawl_clip(speed: float, forward: float, right: float) -> StringName:
	if speed < MOVE_EPSILON:
		return _clip_or(anim_set.prone_idle, _idle)
	var mag: float = sqrt(forward * forward + right * right)
	var nf: float = forward / mag if mag > 0.0001 else 1.0
	var nr: float = right / mag if mag > 0.0001 else 0.0
	var fs: int = (1 if nf > DIR_DEADZONE else (-1 if nf < -DIR_DEADZONE else 0))
	var rs: int = (1 if nr > DIR_DEADZONE else (-1 if nr < -DIR_DEADZONE else 0))
	if fs > 0:
		return _paced(_clip_or(anim_set.prone_fwd, _idle), speed)
	if fs < 0:
		return _paced(_clip_or(anim_set.prone_bwd, _clip_or(anim_set.prone_fwd, _idle)), speed)
	return _paced(_clip_or(anim_set.prone_left if rs < 0 else anim_set.prone_right, _clip_or(anim_set.prone_fwd, _idle)), speed)

## In-place turn clip when standing still but pivoting fast enough: left/right from the yaw-rate sign, or
## &"" (too slow / clip missing / disabled). Flip turn_left/turn_right in the set if the sides feel swapped.
func _turn_clip(yaw_rate: float) -> StringName:
	if turn_rate_threshold <= 0.0 or absf(yaw_rate) < turn_rate_threshold:
		return &""
	var clip: StringName = anim_set.turn_left if yaw_rate > 0.0 else anim_set.turn_right
	return clip if _has(clip) else &""

## Enter/exit transition clips for a stance (crouch/prone), or &"" if none / standing.
func _stance_enter(stance: int) -> StringName:
	if stance == 1:
		return anim_set.crouch_enter
	if stance == 2:
		return anim_set.prone_enter
	return &""

func _stance_exit(stance: int) -> StringName:
	if stance == 1:
		return anim_set.crouch_exit
	if stance == 2:
		return anim_set.prone_exit
	return &""

## Direct crouch <-> prone transition clip (no standing up between), or &"" if not authored yet.
func _stance_switch(from_stance: int, to_stance: int) -> StringName:
	if from_stance == 1 and to_stance == 2:
		return anim_set.crouch_to_prone
	if from_stance == 2 and to_stance == 1:
		return anim_set.prone_to_crouch
	return &""

## Return `clip` if it names a real animation on this puppet, else `fallback`.
func _clip_or(clip: StringName, fallback: StringName) -> StringName:
	if clip != &"" and _anim.has_animation(clip):
		return clip
	return fallback

func _play(clip: StringName) -> void:
	var from: float = _crate.starts_at() if _crate != null else -1.0
	if clip == &"" or (clip == _current and from < 0.0) or not _anim.has_animation(clip):
		return
	var stride: float = 0.0  # a share of the clip: from one pace to another, or as a crate is taken, the stride goes on where it is
	if _anim.is_playing() and _is_a_pace(_current) and _is_a_pace(clip):
		stride = _anim.current_animation_position / _anim.current_animation_length
	var bent: bool = anim_set != null and _current in [anim_set.carry_pick_up, anim_set.carry_put_down]
	_anim.play(clip, GESTURE_BLEND if bent or from >= 0.0 else _blend)
	_blend = BLEND
	if bent:
		_rises_s = GESTURE_BLEND
		_head_cam.stance_switched(GESTURE_BLEND)  # the head comes up with the body
	if stride > 0.0:
		_anim.seek(stride * _anim.current_animation_length)
	elif from >= 0.0:
		_anim.seek(from)
	_current = clip
	_current_at = 0.0

## Take up [param clip] at [param at] (s) with no blend: the pose somebody else just left (a citizen of the crowd this
## body stands in for). The body's own clip follows, slowly blended.
func take_pose(clip: StringName, at: float) -> void:
	if _anim == null or not _anim.has_animation(clip):
		return
	set_dormant(false)  # it comes from out of view
	_anim.play(clip, 0.0)
	_anim.seek(at, true)
	_current = clip
	_current_at = at
	_blend = TAKEN_POSE_BLEND


## The puppet's size against its look's: [param width] and [param height], 1 = as it is.
func set_size(width: float, height: float) -> void:
	if _puppet != null:
		_puppet_base_basis = Basis.from_scale(Vector3(width, height, width)) * _puppet_base_basis.orthonormalized()
		_puppet.basis = _puppet_base_basis


## The idle clip if the set names one that exists, else the puppet's FIRST animation — so a name
## mismatch shows some idle rather than a bare T-pose (the diagnosis print reveals the real names).
func _resolve_idle() -> StringName:
	if anim_set != null and anim_set.idle != &"" and _anim.has_animation(anim_set.idle):
		return anim_set.idle
	for clip_name in _anim.get_animation_list():  # any real clip beats a bare T-pose
		if not String(clip_name).to_lower().contains("tpose"):
			return clip_name
	return &""

## First node of the given type inside the puppet subtree (the glb instance is our sibling).
func _find_in_puppet(type_name: String) -> Node:
	var found: Array = get_parent().find_children("*", type_name, true, false)
	return found[0] if not found.is_empty() else null

## The movement readout of the debug panel (Settings > General > Movement debug): speed, mouse-wheel
## walk target, current clip, and whether the ledge / step ahead can be climbed. Text only — the
## panel shows it (DevOverlay). The probes it quotes are cached by _physics_process while the
## option is on.
func movement_debug_text() -> String:
	if not is_instance_valid(_player):
		return "--"
	var s: Dictionary = _player.locomotion_sample
	var spd: float = float(s.get("planar_speed", 0.0)) if not s.is_empty() else 0.0
	# Vault: read the SAME probe the server acts on (DRY, cached from _physics_process) + whether a climb
	# clip plays now. The client sees prop collision but not the server-only terrain, so "can vault" is
	# exact against crates and blank against terrain ledges (debug only).
	var v: Dictionary = _vault_debug
	var can_vault: String
	if v.is_empty():
		can_vault = "…"
	elif bool(v["ok"]):
		can_vault = "%.2fm -> %s" % [float(v["height"]), v["key"]]
	elif float(v["height"]) > 0.0:
		can_vault = "%.2fm (%s)" % [float(v["height"]), v["reason"]]  # measured but not climbable
	else:
		can_vault = "— (%s)" % v["reason"]  # nothing ahead
	var mid_vault: String = ("yes (%s)" % _vault_clip) if _vault_clip != &"" else "no"
	# Step-up on its own line. The vault line says "low" for anything under its threshold, which tells
	# you nothing about whether you will actually walk up it — and a 0.21 m step climbing while a 0.18 m
	# one does not is exactly the question only the step probe can answer.
	var st: Dictionary = _step_debug
	var can_step: String
	if st.is_empty():
		can_step = "…"
	elif bool(st["ok"]):
		can_step = "%.2fm -> yes" % float(st["height"])
	elif float(st["height"]) > 0.0:
		can_step = "%.2fm REFUSE (%s)" % [float(st["height"]), st["reason"]]
	else:
		can_step = "— (%s)" % st["reason"]
	return "spd %.2f m/s   wheel %.1f   anim: %s\ncan vault: %s   mid-vault: %s\ncan step: %s" % [
		spd, _player.walk_speed_target, _current, can_vault, mid_vault, can_step]
