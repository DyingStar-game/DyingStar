class_name Player

extends CharacterBody3D

signal hs_client_action_move
## Server-authoritative move. `local_position` / `local_rotation` are expressed in the frame of
## whatever node this body is a child of RIGHT NOW; the frame itself is NOT a parameter — the
## receiver derives it from the tree (see Server._on_player_move). Emit it through emit_move().
signal hs_server_move(uuid: String, local_position: Vector3, local_rotation: Vector3)
signal hs_server_player_update

@warning_ignore("unused_signal")
signal client_action_requested(datas: Dictionary)

const MOVE_FORWARD: String = "move_forward"
const MOVE_BACK: String = "move_back"
const MOVE_LEFT: String = "move_left"
const MOVE_RIGHT: String = "move_right"
const JUMP: String = "jump"
## Seconds with no gravity area before we treat it as real 0g (ignores brief reparent gaps).
const ZERO_G_GRACE: float = 0.2
const CROUCH: String = "crouch"
const SPRINT: String = "sprint"
const PAUSE: String = "pause"

const UUID_UTIL = preload("res://addons/uuid/uuid.gd")

# Hand brake: a long press on the brake (Space) at low speed toggles the vehicle's hand brake.
const HANDBRAKE_HOLD_SECS: float = 0.4
const HANDBRAKE_MAX_KMH: float = 3.0
## How far below the crack-aware terrain surface counts as a fall-through
## (see _catch_if_below_surface).
const _SURFACE_CATCH_MARGIN := 3.0

# The dev spawn wheel's contents live in SpawnCatalog (scenes/props/spawn_catalog.gd): one table read
# by the client (to build the wheel) AND by the server (to validate the key and place the prop).

@export_group("Controls map names")

@export_group("Customizable player stats")
## Body mass (kg) added to a vehicle's total weight when seated. Mass is gravity-independent
## (75 kg everywhere); only the WEIGHT changes with gravity. CharacterBody3D has no built-in mass.
@export var mass: float = 75.0
## Strongest sustained shove (N) a walking body puts on a prop or a vehicle it walks into. Higher = heavier
## things slide. At 500 a 15 kg box goes, an unbraked truck rolls slowly, a pallet or a rock (friction
## × its weight is far more) does not budge. See PlayerServer._push_touched_bodies.
@export var push_force: float = 500.0

@export_subgroup("Movement")
## Default walk speed (m/s): the starting mouse-wheel tier, and the server's fallback until the owner
## picks one. Must sit between walk_speed_min and walk_speed_max.
@export var walk_speed: float = 1.5
## Walk speed is adjustable by the mouse wheel between these bounds, in walk_speed_step increments
## (GDD: 0.5-3 m/s, 6 tiers). walk_speed above is the initial/default tier and MUST sit inside these
## bounds — outside, the first wheel notch clamps into range and speed jumps instead of stepping.
@export var walk_speed_min: float = 0.5
## Fastest mouse-wheel walk tier (m/s). Also sets the walk animation's top playback rate (CharacterAnimator).
@export var walk_speed_max: float = 3.0
## Walk speed change (m/s) per mouse-wheel notch (walk_speed_up / walk_speed_down).
@export var walk_speed_step: float = 0.5
## Ground speed (m/s) while sprint is held. Still capped by crouch_speed / prone_speed in those stances;
## also sets where the animation switches from walk to sprint.
@export var sprint_speed: float = 5.0
## GDD: crouching is "limited to 2 m/s" — a CEILING, so it caps the wheel-chosen walk speed rather
## than forcing a pace (see PlayerServer: speed = minf(speed, crouch_speed)). At 2.0 a crouched
## player therefore moves at whatever tier they picked, up to 2 m/s.
@export var crouch_speed: float = 2.0
## Speed ceiling (m/s) while prone: caps the walk / sprint speed, like crouch_speed does when crouched.
@export var prone_speed: float = 0.5
## Physics capsule height (m) per stance — the standing height is read from the scene. The collider
## shrinks so a crouched/prone player fits under low obstacles; feet stay on the ground.
@export var crouch_collider_height: float = 1.2
## Physics capsule height (m) while prone (see crouch_collider_height). Also places the name tag.
@export var prone_collider_height: float = 0.6
## Standing height, captured from the scene's capsule in _ready (see stance_height).
var stand_body_height: float = 1.8
## Jump impulse as a multiple of the local gravity: take-off speed (m/s) = jump_height × gravity.
## Not a height in metres despite the name. Higher = higher jump.
@export var jump_height: float = 0.5
## Speed multiplier while something is carried in the hands (issue #124): 0.5 = half speed.
## Lower = slower with hands full.
@export var carry_speed_factor: float = 0.5
## How fast (m/s²) the horizontal velocity is steered toward the target speed, so the body ramps up
## and coasts to a stop instead of snapping. Applied ON THE FLOOR only — the GDD gives the jump no air
## control, so an airborne body keeps the velocity it took off with. 30 = a sprint reached or stopped
## in 0.17 s: at 10 the body took half a second, and the round trip came on top of it (playtest
## 2026-10-19, "the character is heavy").
@export var acceleration: float = 30.0

@export_subgroup("Vault / climb")
## Vault / climb: pressing JUMP while walking forward into a low obstacle or a ledge climbs ONTO it
## (server-decided). The clip is chosen by the obstacle's height — see the animation set's Climb group.
## A ledge lower than this (m) is just a step you walk over (no vault) — normal movement handles it.
@export var vault_min_height: float = 0.5
## Tallest ledge the body will climb onto (m). Higher = a wall, blocked.
@export var vault_max_height: float = 2.3
## Height bands (m): up to vault_low_max the short vault-over ("SafetyVault"), up to vault_climb1_max the
## "ClimbUp_1m" clip, above that "ClimbUp_2m". Read an obstacle's exact height on the debug HUD and set
## the thresholds just below it (e.g. a ~1 m pallet should read as a 1 m climb, so keep vault_low_max < 1).
@export var vault_low_max: float = 0.9
## Top of the ClimbUp_1m band (m): a taller ledge (up to vault_max_height) uses ClimbUp_2m.
@export var vault_climb1_max: float = 1.7
## How far below the detected ledge top (m) the face is checked. Probing near the LIP (not at a fixed
## knee height) lets an ELEVATED ledge — a platform with a gap under it — be vaulted too, not only
## ground obstacles, while a slope is still rejected (its face reads as walkable, not a steep wall).
@export var vault_face_margin: float = 0.15
## How far ahead (m) an obstacle is detected, and how far ONTO the ledge the body finishes.
@export var vault_reach: float = 0.6
## How far (m) past the probed ledge point a climb (1 m / 2 m) ends on top. The low vault-over uses
## vault_over_distance instead.
@export var vault_land_forward: float = 0.4
## SafetyVault (low band) is a vault-OVER: instead of ending ON TOP, the body clears the obstacle and
## lands this far forward (m) at ~ground height — so the pose stays horizontal, no rise onto the top.
@export var vault_over_distance: float = 1.3
## Vault-OVER arc: the body rises this far (m) ABOVE the obstacle top at mid-vault, then drops to the
## far-side ground — the "up and over" trajectory a root-motion clip would bake, done server-side.
@export var vault_arc_margin: float = 0.2
## Scripted climb durations (s) per clip — tune to match the actual clip lengths.
@export var vault_duration: float = 0.6
## Duration (s) of the scripted ClimbUp_1m climb.
@export var climb1_duration: float = 0.9
## Duration (s) of the scripted ClimbUp_2m climb.
@export var climb2_duration: float = 1.3
## Delay (s) after a vault before another can start, so you don't chain-climb the same ledge.
@export var vault_cooldown: float = 0.4
## Step-up: a LOW obstacle (below vault_min_height) is climbed by plain walking (Godot's CharacterBody3D
## won't step up on its own). This is how far ahead (m) a step is felt — keep it short (~capsule radius)
## so the body only lifts when it's actually against the step, not floating toward it.
@export var step_up_reach: float = 0.4
## How long (s) the smooth glide ONTO a step takes. Short so walking barely pauses; 0 would snap.
@export var step_up_duration: float = 0.12

@export_subgroup("God mode (dev)")
## God mode (dev free-flight) starting speed in m/s; the mouse wheel then doubles or halves it in flight
## (GodMode). Toggled with the `god_mode` action ('$' by default, remappable in Settings > Controls).
## A test aid to fly around a body and inspect its day/night faces: the server detaches the player from
## gravity and flies it where the camera looks, ignoring collision. Not the real EVA (below).
@export var god_mode_speed: float = 16.0
@export_subgroup("EVA / 0g")
## Weightless (no gravity area, or the dev EVA flight): the top roll rate of roll_left / roll_right about
## the view axis, in rad/s...
@export var float_roll_speed: float = 1.2
## ...reached at this angular acceleration, in rad/s². Released, the roll dies out on its own: momentum,
## not a switch. (The strafes no longer do — nothing brakes a drift in space but the eva_stabilize key.)
@export var float_roll_accel: float = 1.5
## Weightless: thrust of strafe_up / strafe_down along the body's own up, in m/s².
@export var float_vertical_thrust: float = 10.0
## Weightless: acceleration (m/s²) of the move keys' thrusters, also the stabilize brake's strength.
## PlayerServer currently forces it to 10 every 0g frame, so the Inspector value has no effect.
@export var player_thruster_force = 10

@export_subgroup("Carry & interaction")
## Where a carried item is MOUNTED, in BODY-local space (the item is reparented under Player and
## pinned here). Chest height, hugged against the torso: it follows the body's yaw and never the
## camera pitch, so the crate rides steadily instead of floating on the gaze. Where the crate will be
## PUT DOWN is a separate thing entirely — the placement disc on the aim ray (see CarryPlacement).
@export var carry_mount_offset: Vector3 = Vector3(0.0, 1.271, -0.301)
## Reach (m) of the interaction ray — how far you can grab / interact with an object. Applied to the
## InteractRay in _ready; the carry grab distance follows it (it reads interact_ray's length). From the
## eye, 1.62 m up: at 1.5 m a crate on the ground was in reach 0.9 m from the feet and a low rock piece
## 0.3 m, once pieces were aimed at by their own shape (playtest 2026-11-10); 2 m gives about 1.3 m.
@export var interact_ray_length: float = 2.0

@export_subgroup("Camera")
## Look sensitivity: mouse look turns 0.001 rad per pixel × this. Higher = faster look. The right-stick
## and screen-edge pan rates are compensated for it, so they do not depend on it.
@export_range(1.0, 10.0) var camera_sensitivity: float = 2.0

# --- Audio SFX — all OPTIONAL: an unassigned sound simply plays nothing -------
# Drop an audio file straight into a Sound slot; each sound then has its own volume, fade-out curve
# and audible radius (see Sfx3D, shared with the vehicle). The sounds are POSITIONAL and played by
# every client on every player body — your own AND the other players' — from state the server already
# replicates (torch, jump) or from the body's own movement (footsteps). PlayerClient drives them.
#
# The four knobs of every sound:
#   Sound       — the audio file.
#   Db          — its loudness in dB, at the Falloff distance.
#   Falloff     — reference distance (m): past it the sound starts really fading.
#   Distance    — hard cut-off (m): further away it is not computed at all (CPU saver).
#   Attenuation — HOW it fades with distance (see Sfx3D.Attenuation).
@export_group("Audio SFX")
@export_subgroup("Torch on")
## Played when the player switches the torch on.
@export var sfx_torch_on: AudioStream
## Loudness (dB) of the torch-on sound at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_torch_on_db: float = 0.0
## Reference distance (m) of the torch-on sound: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_torch_on_falloff: float = 3.0
## Hard cut-off (m) of the torch-on sound: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_torch_on_distance: float = 20.0
## How the torch-on sound fades with distance (see Sfx3D.Attenuation).
@export var sfx_torch_on_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Torch off")
## Played when the player switches the torch off.
@export var sfx_torch_off: AudioStream
## Loudness (dB) of the torch-off sound at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_torch_off_db: float = 0.0
## Reference distance (m) of the torch-off sound: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_torch_off_falloff: float = 3.0
## Hard cut-off (m) of the torch-off sound: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_torch_off_distance: float = 20.0
## How the torch-off sound fades with distance (see Sfx3D.Attenuation).
@export var sfx_torch_off_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Footsteps")
## Footstep samples PER SURFACE (see SurfaceSounds): the ground under the foot picks the family, the
## library picks a sample from it — never the same one twice in a row, so the walk does not sound like
## a machine. A family with no samples plays the library's "missing" marker, so a hole is audible
## rather than silent. Leave null for no footsteps at all.
@export var sfx_footsteps: SurfaceSounds
## Loudness (dB) of the footsteps at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_footstep_db: float = -6.0
## Reference distance (m) of the footsteps: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_footstep_falloff: float = 3.0
## Hard cut-off (m) of the footsteps: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_footstep_distance: float = 25.0
## How the footsteps fades with distance (see Sfx3D.Attenuation).
@export var sfx_footstep_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT
## One step every N metres WALKED — not every N seconds. The cadence then follows the speed on its own:
## running covers the distance faster, so the steps come faster. This is the stride length.
@export_range(0.2, 4.0, 0.05) var sfx_footstep_stride: float = 1.9

@export_subgroup("Jump")
## Played when the player jumps (the effort, not the landing).
@export var sfx_jump: AudioStream
## Loudness (dB) of the jump sound at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_jump_db: float = 0.0
## Reference distance (m) of the jump sound: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_jump_falloff: float = 3.0
## Hard cut-off (m) of the jump sound: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_jump_distance: float = 25.0
## How the jump sound fades with distance (see Sfx3D.Attenuation).
@export var sfx_jump_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Vault (over a low obstacle)")
## Played when the player vaults OVER a low obstacle (SafetyVault). See Vault / climb stats.
@export var sfx_vault: AudioStream
## Loudness (dB) of the vault sound at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_vault_db: float = 0.0
## Reference distance (m) of the vault sound: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_vault_falloff: float = 3.0
## Hard cut-off (m) of the vault sound: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_vault_distance: float = 25.0
## How the vault sound fades with distance (see Sfx3D.Attenuation).
@export var sfx_vault_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Climb 1m")
## Played when the player climbs ONTO a ~1 m ledge (ClimbUp_1m).
@export var sfx_climb_1m: AudioStream
## Loudness (dB) of the 1 m climb sound at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_climb_1m_db: float = 0.0
## Reference distance (m) of the 1 m climb sound: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_climb_1m_falloff: float = 3.0
## Hard cut-off (m) of the 1 m climb sound: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_climb_1m_distance: float = 25.0
## How the 1 m climb sound fades with distance (see Sfx3D.Attenuation).
@export var sfx_climb_1m_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Climb 2m")
## Played when the player climbs ONTO a ~2 m ledge (ClimbUp_2m).
@export var sfx_climb_2m: AudioStream
## Loudness (dB) of the 2 m climb sound at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_climb_2m_db: float = 0.0
## Reference distance (m) of the 2 m climb sound: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_climb_2m_falloff: float = 3.0
## Hard cut-off (m) of the 2 m climb sound: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_climb_2m_distance: float = 25.0
## How the 2 m climb sound fades with distance (see Sfx3D.Attenuation).
@export var sfx_climb_2m_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("EVA thrusters")
## Looped while the player's EVA thrusters fire (Player.thrusting), faded in and out (EvaThrusterSound).
@export var sfx_eva_thrust: AudioStream
## Loudness (dB) of the EVA thrusters at their Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_eva_thrust_db: float = -19.0
## Reference distance (m) of the EVA thrusters: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_eva_thrust_falloff: float = 3.0
## Hard cut-off (m) of the EVA thrusters: further away they are not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_eva_thrust_distance: float = 25.0
## How the EVA thrusters fade with distance (see Sfx3D.Attenuation).
@export var sfx_eva_thrust_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Clothes rustle")
## Short takes, one picked at random (never the same twice running), as the body starts a quick action:
## taking a crate or a tool, opening a door or a hatch.
@export var sfx_clothes_short: Array[AudioStream] = []
## Long takes, the same way, for a whole-body move: getting into or out of a seat, crouching, lying down,
## standing back up.
@export var sfx_clothes_long: Array[AudioStream] = []
## Pitch spread (±) of the clothes rustle: the same take never sounds quite the same twice.
@export_range(0.0, 0.5, 0.01) var sfx_clothes_pitch_jitter: float = 0.06
## Loudness (dB) of a SHORT rustle at its Falloff distance. Higher than the long ones: it plays with the
## sound of what is taken (a crate, a door), which covered it entirely at -18 dB (playtest 2026-10-16).
@export_range(-40.0, 12.0, 0.5) var sfx_clothes_short_db: float = -10.0
## Loudness (dB) of a LONG rustle (a whole-body move) at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_clothes_long_db: float = -18.0
## Reference distance (m) of the clothes rustle: past it the sound starts really fading.
@export_range(0.5, 200.0, 0.5) var sfx_clothes_falloff: float = 2.0
## Hard cut-off (m) of the clothes rustle: further away it is not played at all.
@export_range(1.0, 500.0, 1.0) var sfx_clothes_distance: float = 8.0
## How the clothes rustle fades with distance (see Sfx3D.Attenuation).
@export var sfx_clothes_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Screen tap")
## The finger on a screen, one picked at random each tap, heard where it touches.
@export var sfx_screen_tap: Array[AudioStream] = []
## Loudness (dB) of a screen tap at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_screen_tap_db: float = -12.0
## Reference distance (m) of a screen tap: past it the sound starts really fading.
@export_range(0.5, 50.0, 0.5) var sfx_screen_tap_falloff: float = 1.5
## Hard cut-off (m) of a screen tap: further away it is not played at all.
@export_range(1.0, 100.0, 1.0) var sfx_screen_tap_distance: float = 6.0

@export_subgroup("Screen button blip")
## The blip of a screen's button that answers a press (a lift's Call, Up, Stop, Down), heard where the
## finger is, after the tap. Null = no blip.
@export var sfx_screen_blip: AudioStream = null
## Loudness (dB) of a screen button's blip at its Falloff distance.
@export_range(-40.0, 12.0, 0.5) var sfx_screen_blip_db: float = -14.0
## Reference distance (m) of a screen button's blip: past it the sound starts really fading.
@export_range(0.5, 50.0, 0.5) var sfx_screen_blip_falloff: float = 2.0
## Hard cut-off (m) of a screen button's blip: further away it is not played at all.
@export_range(1.0, 100.0, 1.0) var sfx_screen_blip_distance: float = 12.0

@export_group("Ground dust")
## How much dust each kind of ground gives up under the feet (see SurfaceDust): a puff per step, a
## bigger one on landing. Null = no dust.
@export var dust: SurfaceDust = preload("res://scenes/common/ground_dust.tres")

@export_group("")

var client_uuid: String = ""

var player_display_name: String = ""

var input_direction: Vector2
var movement_strength: float
var mouse_motion: Vector2
var is_jumping: bool = false

## Per-frame derived locomotion of THIS body (planar/vertical speed, body-frame move direction, airborne,
## seated), computed once by PlayerClient._sample_locomotion and read by the footsteps AND the puppet's
## CharacterAnimator — so the same numbers drive both, on the owner and on every remote avatar (DRY).
var locomotion_sample: Dictionary = {}
## Owner's current mouse-wheel-chosen walk speed (m/s) — mirrored here by PlayerClient for the debug
## HUD, seeded from walk_speed in its setup() (so the HUD never reads 0 while the body walks).
var walk_speed_target: float = 0.0
## Currently requested emote KEY (see EmoteCatalog), replicated so everyone plays it on this body. ""
## = none. The animator starts it while standing and clears it (back to "") on move or when it ends.
var emote_key: String = ""
## Last vault event ("vault:<key>:<n>", key = vault / climb_1m / climb_2m), replicated like the
## emote so every body plays the matching climb clip. The counter makes each vault a fresh value; the
## animator (CharacterAnimator) plays the clip as a one-shot. "" = none yet.
var vault_key: String = ""
## Replicated seat state that drives the sit/drive POSE, for the owner AND every remote avatar (a remote
## is NOT reparented when it sits, so this is its only seat signal): "" = on foot, "driver", "passenger".
## Owner sets it locally on enter/leave (immediate); remotes read the server's "seat:/unseat:" action.
var seated_role: String = ""
## Movement stance, replicated so remotes show it: 0 = standing, 1 = crouched, 2 = prone. Server-owned —
## it caps the speed, resizes the collider, and drives the crouch/crawl animation.
var stance: int = 0
## Replicated STATE, the owner's to choose: how far their voice carries, whispered, spoken or shouted (VoiceReach).
var voice_reach: int = VoiceReach.SPEAK
## Replicated STATE, owned by the server: true while nothing holds the body — no gravity area, or the dev
## EVA flight. Every client reads it for every avatar (its own and the others'): a body that floats
## takes no steps. The server is the only one that knows: a client neither tracks another avatar's
## gravity areas nor is ever told about god_mode.
var floating: bool = false
## Replicated STATE, owned by the server: true while the weightless body's thrusters fire (a move key, the
## vertical axis, the brake while there is motion left to cancel). Every client hears it on every avatar
## (EvaThrusterSound); the owner also predicts it from its own keys, so the hiss starts with the press.
var thrusting: bool = false
## Replicated STATE, owned by the server: in deep water, 1 afloat and still, 2 swimming; 0 out of it, or on their feet in it (Swimmer).
var swimming: int = 0
## Shared belt attachment point (a BoneAttachment3D on the puppet's hip bone, created by CharacterAnimator):
## any tool holsters onto it with its own offset, so a stowed tool follows the animated body. Null on the
## dedicated server (no puppet).
var belt_mount: Node3D = null
## Shared head attachment point (a BoneAttachment3D on the puppet's head bone, created by
## CharacterAnimator, with the bone's rest rotation cancelled so a child faces the way the body faces).
## The torch rides it, so the beam follows the animated head. Null on the dedicated server (no puppet).
var head_mount: Node3D = null
## The DataPad worn on the left forearm (a node on the puppet's forearm bone, created by CharacterAnimator,
## +Y out of the arm's outer side). The wrist device's model hangs there. Null on the dedicated server.
var wrist_mount: Node3D = null
## Replicated STATE: the wrist is raised before the eyes, reading the DataPad. The owner sets it as it
## starts the gesture (WristDatapad) and tells the server, which replicates it ("datapad") so every
## avatar raises the same arm -- a late joiner included, which an event would miss.
var datapad_raised: bool = false
## The last screen tap (ScreenPoke): its point in this body's frame, and a counter that changes with
## each one -- an EVENT, which CharacterAnimator plays once. Set on the owner as it clicks, on the others
## by the server's "tap:" event.
var tap_point: Vector3 = Vector3.ZERO
var tap_serial: int = 0
## Until when (Time.get_ticks_msec) the finger stays on the screen at tap_point: the button is held down
## (ScreenPoke). 0: not held. Pushed forward on the owner while it presses, on the others by each "hold:".
var tap_hold_until_ms: int = 0
## The last thing this body's hand worked with E, a door's handle or a button (BodyHands): its point in this body's frame, and
## a counter that changes with each one -- an EVENT, which BodyRigs plays once. Set on every client by the server's word of it.
var reach_point: Vector3 = Vector3.ZERO
var reach_serial: int = 0
## Whether a remote VR player's own hands move this avatar's arms (VrArms): nothing else may.
var vr_hands_live: bool = false

var spawn_position: Vector3 = Vector3.ZERO
var spawn_up: Vector3 = Vector3.UP

var can_interact: bool = false

var health: int = 100
var stamina: int = 100
var hunger: int = 100
var thirst: int = 100
var integrity: int = 3

## Current local gravity (m/s²), recomputed each physics tick by the server from the gravity area the
## player is in (see _compute_gravity) — runtime state, not a tunable stat. 0 = zero-g fallback.
var gravity: float = 0.0
var gravity_parents: Array[Area3D]

var last_basis: Basis
var remote_player: bool = false


## The Player [param node] sits under, or null when it sits under none (the server-side bodies that
## are not a Player, a node still being built, the scene root itself).
##
## ⚠️ NOT `node.owner`: a child of player.tscn — DirectChat, the wheels, the pause menu — is an
## `instance=` of its own scene, and `Player.instantiate()` never propagates `owner` down the tree
## (server/client.gd only sets it on the Player itself). `owner` therefore points at the scene root
## for every one of them, so asking it "is my owner the Player?" is always false. Walking up and
## testing the TYPE, like [method Planet.of], is what actually identifies the body. Same walk
## [method ScreenTarget.owner_of] does, hence the same reason: `owner` is not dependable inside an editable
## instance.
static func of(node: Node) -> Player:
	var walk: Node = node
	while walk != null and not (walk is Player):
		walk = walk.get_parent()
	return walk as Player
var input_from_server: Dictionary = {
	"input_direction": Vector2.ZERO,
	"rotation": Vector3.ZERO,
	"frame": null,  # uuid of the frame `rotation` is local to on the owner's client ("" = world)
}
var new_input_from_server: bool = false
## SERVER: the number of the last move packet applied (MoveOrder): an older one arriving late is dropped.
var last_move_seq: int = -1

var client_last_input_direction = Vector2.ZERO
var client_last_global_rotation = Vector3.ZERO

# NPC (server-authoritative). Set on spawn by server.gd; PlayerServer reads these to drive movement.
## True when this Player is a server-controlled NPC instead of a networked client.
var is_npc: bool = false
## SERVER: how many lines this body has said, for whoever must know that it still talks (CrowdBorrowServer).
var lines_said: int = 0
## Server: this player asked for the clocks of its moves (client.ini debug_move_clocks, through Horizon's
## spawn of it): its positions carry servergodot_ms.
var move_clocks: bool = false
## Server: this player's Keycloak realm roles, as Horizon verified them in its token and gives them with
## every spawn of the player on a server (`roles` in its object_data). Gate admin actions on them through
## AdminRoles.grants_admin, never on anything the client says.
var roles: PackedStringArray = []
## Destination the NPC walks toward, or null when it has no goal. Set by external AI / spawn logic
## (consume-only here: PlayerServer only reads it). A Vector3 in the NPC PARENT's frame — the same frame
## as `position` — NOT world space: read it through PlayerServer._npc_target_global(), because the
## navigation agent it feeds wants a global point.
var npc_go_to_position = null
## Point the standing NPC turns to face, or null when it has no facing goal. Same frame convention as
## npc_go_to_position (NPC PARENT's frame). PlayerServer pivots the body toward it around its own up
## axis at a calm human speed, then clears it once aligned. Walking overrides it (the body faces the
## walk direction), so a new npc_go_to_position drops it.
var npc_face_position = null

# to disable player input when piloting vehicule/ship
var active = false
# Server-authoritative: true while seated in a vehicle. Blocks walking on the SERVER (which
# never sets `active` true). Set by Vehicle.server_enter / server_exit.
var piloting: bool = false

# Server-authoritative: true while in god mode, the dev free-flight (toggled by the `god_mode`
# action). The server flies the body where the camera looks, no gravity, no collision. See GodMode.
var god_mode: bool = false
## Local authoring uses the native server controller without a network client.
@export var stargrot_local_authority: bool = false
## Standalone planet tests can use the same controller without a cave authoring scene.
@export var offline_local_authority: bool = false

var hands_item: Node3D = null
## CLIENT: a crate taken off the ground, or laid there, with the whole body (crate_gesture.gd), while this one is drawn: made by
## CharacterAnimator. Null: a crate is in the arms, or down, at once.
var crate_gesture: RefCounted = null

# Admin cleanup tool (key 2). Built at runtime for the local player only (see _ready).
var admin_cleanup_tool: AdminCleanupTool = null
# Charpy's admin hammer (key 3): blows on a vehicle, for tuning the damage. Local player only (PlayerClient).
var charpy_hammer: CharpyHammerTool = null
# The repair wrench (key 4), once owned: mends a vehicle's dents and zones (Charpy, layer 9). Local player only.
var repair_tool: RepairTool = null
# The wrench drawn in this player's hand while it is out, on every client (RepairToolHeld).
var repair_held: RepairToolHeld = null

## The player property saying whether they own a mining tool: replicated, and persisted with the
## player like every property the server sends (it is read back at login, Server.create_player).
const MINING_TOOL_KEY: String = "mining_tool"
## Whether the player owns a mining tool. Nobody starts with one any more: it is taken at an ARES
## Mining dispenser (or from the ground) and put down with `action` (ToolProp). SERVER-authoritative;
## a client mirrors it from MINING_TOOL_KEY.
var owns_mining_tool: bool = false
## The player property saying whether they own a repair wrench: replicated and persisted like MINING_TOOL_KEY.
const REPAIR_TOOL_KEY: String = "repair_tool"
## Whether the player owns a repair wrench (ToolProp of kind "repair"): taken from the ground, put down with
## `action`. SERVER-authoritative; a client mirrors it from REPAIR_TOOL_KEY.
var owns_repair_tool: bool = false
## The player property saying the wrench is out in their hand (RepairTool): replicated, not persisted.
const REPAIR_TOOL_OUT_KEY: String = "repair_tool_out"

## SERVER: where the player left from to visit the level designers' sandbox — {} when they are not away
## (LdTravel). Replicated and persisted as LdTravel.RETURN_KEY, read back at login (Server.create_player).
var ld_return: Dictionary = {}

## CLIENT: the 3D screen (its owner, ScreenTarget) the player is using — last pointed at with the
## crosshair and still within reach — or null. Written only by set_screen_in_use (PlayerClient).
var screen_in_use: Node3D = null

## Consecutive server ticks this player has been settled (no input, on floor,

# Last camera pitch ("head" player property) sent to the server, throttled.
var _last_head_sent: float = INF
# Last camera yaw ("head_yaw", non-zero only while seated) sent to the server, throttled.
var _last_head_yaw_sent: float = INF
# Last camera pivot offset ("eye", body-local, m) sent to the server, throttled. Vector3.INF = none yet.
var _last_eye_sent: Vector3 = Vector3.INF
# Seconds the player has had NO gravity area. A reparent (e.g. leaving a spawn apartment) drops all
# gravity areas for a frame or two while the body re-enters PlanetGravity; we only act on a real loss
# of gravity after it has been gone this long, so that blip changes nothing.
# Read by the owner client, which switches to the 0g control scheme (that zeroes the camera pitch, and
# the blip would snap the look back to the horizon). Which FRAME a body belongs to is no longer tied to
# gravity at all: see PlayerServer._server_update_frame.
var _no_gravity_time: float = 0.0
var _interp := NetInterpolator.new()  # smooths a REMOTE player's replicated movement
## The owner's on-foot stutter probe (client.ini debug_move_probe=true, MovementProbe); null when off.
var move_probe: MovementProbe = null
# Owner-local prediction of "am I carrying?", to stow/unstow the perforator immediately
# (the server broadcasts the stow to OTHER players; the owner doesn't echo to itself).
var _owner_carrying: bool = false

# Created lazily: a body-only ray for the server's carry line-of-sight checks (a node, so
# force_raycast_update works in any context — direct_space_state is only valid during physics).

# Carry prompt, decided by the SERVER (it owns the collisions) and replicated to the owner:
# "" / "carry" / "drop" / "cargo" (cargo = dropping here loads it onto a truck). The client only
# displays it — it never computes reachability itself.
var _carry_prompt: String = ""

# Behaviour strategy for this player (Strategy pattern), created once at spawn: PlayerServer on the
# dedicated server, PlayerClient on a client (owner + remote). Role-specific logic lives there; this
# body stays a thin facade over the shared nodes/state. Typed as Node — GDScript duck-types the calls.
var _role: Node = null

# Dev spawn wheel (radial menu), owner only — hold the spawn key to pick what to spawn.
var _spawn_wheel: RadialMenu = null
# Emote wheel (radial menu), owner only — hold the emote key (T) to pick an emote.
var _emote_wheel: RadialMenu = null

# Owner: uuid of the vehicle we are seated in ("" = on foot). Set when we take a seat.
var _seat_vehicle_uuid: String = ""
# Owner: the local vehicle replica (for the driver HUD / messages).
var _seat_vehicle_node: Node3D = null
# The VehicleSeat we occupy (driver or passenger); we ride its sit point each frame. Set
# on the client when we enter, on the server by Vehicle.server_enter. Null = on foot.
var _seat_node: Node3D = null
# True when our seat is the driver seat (drive input + HUD + R). Passenger = just rides.
var _seat_is_driver: bool = false
## The BedSpot this body lies on, ridden each frame like a seat; null when not lying. The server's word:
## set there on the use, and on the owner when the server answers "seat:bed".
var lying_on: Node3D = null
## Owner: the bed we last asked to lie on (BedSpot.interact), taken as lying_on once the server agrees.
var bed_asked: Node3D = null
## Found lying, not seen lying down: woken up in bed on arrival, or already in bed when this client
## first saw the body. The animator shows the lay clip's last pose at once (CharacterAnimator).
var lying_found: bool = false
# The Vehicle whose cargo bay we are standing in on foot (our AreaDetector reports it). Used both
# for the bed-walker weight (server) and to load a crate we drop while standing in it.
var _in_vehicle_bed: Node = null
var _last_throttle: float = INF  # last drive input sent (to send only on change)
var _last_steer: float = INF
var _last_brake: bool = false
var _space_held_time: float = 0.0  # driver: how long the brake (Space) has been held
var _handbrake_sent: bool = false  # driver: hand brake toggle already fired for this hold
var _seated_saved: bool = false
# Fallback walking-state collision (the scene sets layer=player / mask=MASK_SOLID; set_seated saves
# the real values before zeroing). Kept in sync with Globals so a restore-before-save can't fall back
# to the wrong layer.
var _saved_collision_layer: int = 1 << (Globals.LAYER_PLAYER - 1)
var _saved_collision_mask: int = Globals.MASK_SOLID


@onready var camera = $CameraPivot/Camera3D
## The owner's VR view (VrRig) when the game runs in VR, whose head-tracked camera is then `camera`;
## null otherwise, and always on a remote avatar or the server.
var vr_rig: VrRig = null

@onready var puppet: Node3D = $Puppet
@onready var interact_ray: RayCast3D = $CameraPivot/Camera3D/InteractRay
## null on the dedicated server, which frees the whole UserInterface (see _drop_server_ui).
@onready var interact_label: RichTextLabel = get_node_or_null(^"UserInterface/HUD/InteractLabel")
@onready var camera_pivot: Node3D = $CameraPivot
## The camera pivot's RESTING offset from the body, captured once from the scene.
##
## Read it, never camera_pivot.position, wherever the offset is used as a geometric constant. The pivot
## is ANIMATED at runtime -- the head camera writes the posture's eye height and the lean into it (HeadCam) --
## and _ride_seat subtracts it to place the body under a seat's eye point. Taking the live value there
## fed the animation straight back into the body position: seated, the view drifted off centre as you
## looked around, and the further the camera had been moved from its rest, the further it wandered.
@onready var camera_pivot_rest: Vector3 = $CameraPivot.position
## Where the body's origin sits relative to a seat's marker (m), as a full offset -- not just a height.
##
## _ride_seat used to derive it from camera_pivot_rest, which chains the seated body to the STANDING eye
## height: lowering the pivot by 3.7 cm to fix the on-foot view raised the seated body by exactly that,
## and the driver floated. Two unrelated settings, one number. The default is the pivot height develop
## shipped, so the seated pose is unchanged from before any of this. All THREE components matter: the
## -0.17 on Z is the pivot's own forward set-back, and dropping it slid every seated body 17 cm.
@export var seat_body_drop: Vector3 = Vector3(0.0, 1.6541, -0.17080691769016806)
## How far above the avatar's own eyes the seated view sits (m), in every seat. The seated camera is
## at the eyes of the body in the seat, head upright (CharacterAnimator._seated_eye), short or tall: 0
## looks from them. It used to be a fixed height over the camera pivot's rest, tuned for one body, which
## left every other one looking from its chin. Raise it only if a seat as a whole wants a higher view.
@export var seat_eye_height: float = 0.0
## How much higher than seat_eye_height the view sits in a PASSENGER seat (m). 0 = the passenger looks
## from its own eyes too, as the driver does: the passenger clip and the driving clip hold the head
## differently, and the measured eye already follows that. A delta, so the two stay one setting apart.
@export var passenger_eye_offset: float = 0.0

## null on the dedicated server, which frees the whole UserInterface (see _drop_server_ui).
@onready var direct_chat: DirectChat = get_node_or_null(^"UserInterface/DirectChat")

@onready var flashlight: SpotLight3D = $CameraPivot/Camera3D/Torch
## The torch's UV beam: a NEGATIVE light that only the fluorescent render layer sees (the caves' clear
## crystals, Globals.RENDER_MASK_FLUORESCENT), shown with the torch in UV mode. A child of the torch, it
## follows the head and goes out with it.
@onready var uv_beam: SpotLight3D = $CameraPivot/Camera3D/Torch/UvBeam
## The torch is in UV mode (server-authoritative, replicated as "torch_uv"): violet light and the UV beam.
var torch_uv: bool = false
var _torch_white := Color.WHITE
var _torch_white_energy := -1.0
## Where the torch shines from, in metres from the EYES (the camera pivot), in the view's axes: up (+Y)
## and forward (-Z) to clear the face instead of shining from inside it (CharacterAnimator.aim_torch).
## Tune live in the Inspector.
@export var torch_head_offset: Vector3 = Vector3(0, 0.08, -0.2)
@export_group("Torch UV")
## Visible colour of the torch in UV mode: the faint violet glow of a UV lamp (the UV itself is the beam).
@export var torch_uv_color: Color = Color(0.5, 0.3, 1.0)
## Visible energy of the torch in UV mode (the white torch's is 2): low, a UV lamp barely lights the cave.
@export_range(0.0, 4.0, 0.05) var torch_uv_energy: float = 0.5
## Strength of the UV beam on the crystals' fluorescence: higher = they blaze brighter in the cone.
@export_range(0.0, 16.0, 0.1) var torch_uv_beam_energy: float = 4.0
@export_group("")
## How long (s) the left wrist takes to come up before the eyes to read the DataPad (F3), and to go back
## down. The view then closes in on its screen (WristDatapad) before the full tablet shows.
@export_range(0.1, 1.5, 0.05) var datapad_raise_time: float = 0.4

# Mining gameplay (perforator equip, aim, perforation) is encapsulated in the
# MiningTool component (scene child). Networking stays here (see _ready wiring).
@onready var mining_tool: MiningTool = $MiningTool
## Server-only pathfinding agent, driven by PlayerServer when this body is an NPC. Present on every
## Player instance (it lives in player.tscn) but only used on the dedicated server.
@onready var navigation_agent_3d: NavigationAgent3D = $NavigationAgent3D

func _enter_tree() -> void:
	if remote_player:
		position = spawn_position
		$UserInterface.visible = false
		# Hiding it is not enough: Godot keeps calling _process and _unhandled_input on hidden nodes,
		# so every UI child of a REMOTE body kept answering the local player's keys. This scene is
		# instanced once per visible avatar, so the pause menu was running in as many copies as there
		# were players on screen — invisible ones, which is why nobody ever saw the second menu, only
		# its effects (Esc opening several menus, the next Esc consumed by one of them while another
		# stayed "open" over an unpaused game).
		#
		# Disabling the whole subtree states the rule ONCE, where the body already knows it is not
		# ours, instead of adding an "am I the local player?" guard to each UI child — and it covers
		# the next child for free. _ready() still runs, so setup-time work keeps its own guard.
		$UserInterface.process_mode = Node.PROCESS_MODE_DISABLED
		# Same rule for the zone probe: "the single active monitor of the game" is the OWNER's (see
		# connect_area_detect, the only place it gets its mask). Left at the scene default, every
		# remote avatar kept monitoring too, on the default mask (the world layer, terrain included)
		# — one world overlap query per avatar per physics step, for overlaps nobody reads.
		$AreaDetector.monitoring = false
		# No physics presence either. The server owns every collision a remote avatar takes part in,
		# and nothing on this client queries the player layer (tool and sight rays use MASK_OBSTACLE,
		# the probe scans zones only). What a body that DOES collide costs here is a broadphase pass
		# per physics step, on float32 AABBs that are kilometres wide at 8e10 m from the origin —
		# log 2026-09-22: the physics burst went from ~45 to ~120 ms a frame as 37 NPC bodies
		# streamed in, 37 -> 8 fps, with every other column flat. Layer AND mask cleared: the body
		# still exists (the capsule gives the standing height), it just meets nothing.
		collision_layer = 0
		collision_mask = 0
		# Nor its look-at ray: an enabled RayCast3D casts every physics step, and nothing on this
		# client reads what ANOTHER player is aiming at (prompts and grabs are the owner's; the server
		# keeps its own). Disabled, it still stands where the eye is, which is all others read of it.
		$CameraPivot/Camera3D/InteractRay.enabled = false
		# Don't hide CameraPivot: it still drives where a remote player is looking (its pitch is
		# replicated), and the camera is made non-current in _ready, so it never renders for us anyway.
		# The Torch used to live under it and had to stay lit; it now rides the head bone instead
		# (PlayerClient._mount_torch), so it no longer depends on this node's visibility.

	elif not OS.has_feature("dedicated_server"):
		# _enter_tree fires again on every reparent (reparent = tree exit + re-enter), but signal
		# connections survive a tree exit, so guard against re-connecting the same callable twice.
		if not NetworkOrchestrator.set_player_global_position.is_connected(_set_player_global_position):
			NetworkOrchestrator.set_player_global_position.connect(_set_player_global_position)
	else:
		# server side
		_drop_server_ui()
		$CameraPivot.visible = false

## The dedicated server never draws a screen, yet every player and NPC it creates is a full player.tscn,
## UserInterface included (HUD, chat, pause menu: 49 of the scene's 88 nodes). Hidden, that subtree
## still entered the tree and ran its _ready: 26 of the 27 ms the server spent adding a player
## (test/perf/server_ingest_bench, 2026-10-16), paid by every arrival and every hand-over. Freed here,
## before it enters; on a later reparent there is nothing left to drop.
func _drop_server_ui() -> void:
	var ui: Node = get_node_or_null(^"UserInterface")
	if ui == null:
		return
	remove_child(ui)
	ui.free()

func _ready() -> void:
	prints("Player", name, "spawned at", spawn_position, "on server" if GameOrchestrator.is_server() else "on client")

	# Standing height, read from the scene's capsule — on BOTH roles, and before PlayerServer.setup()
	# duplicates and starts shrinking that shape, so this stays the STANDING value.
	var capsule := get_node_or_null("Placeholder_Collider") as CollisionShape3D
	if capsule != null and capsule.shape is CapsuleShape3D:
		stand_body_height = (capsule.shape as CapsuleShape3D).height

	# Apply the configurable interaction reach to the ray (forward = -Z). Everything that reads
	# interact_ray (grab, line of sight, carry distance) picks this up.
	interact_ray.target_position = Vector3(0.0, 0.0, -interact_ray_length)

	# VR (`--xr-mode on`): the owner looks through the headset, whose camera takes the place of the flat
	# one -- before anything below holds on to `camera` (the mining tool, then the client role).
	if not remote_player and XRMode.is_active():
		vr_rig = VrRig.install(self)
		camera = vr_rig.camera

	# Mining tool: build its equipment mount + perforator from our camera rig, and
	# relay its replicated-state requests to the server + its aim signal to the UI.
	mining_tool.setup(camera_pivot, camera)
	repair_held = RepairToolHeld.new()
	repair_held.name = "RepairToolHeld"
	add_child(repair_held)
	repair_held.setup(camera_pivot)
	mining_tool.sync_requested.connect(client_send_action_to_server)
	if vr_rig != null:
		vr_rig.hold_tool(mining_tool)  # in VR the aiming hand holds and aims it
	var ui: Node = get_node_or_null(^"UserInterface")
	if ui != null:
		mining_tool.aiming_changed.connect(ui.set_aiming)

	# Strategy: pick this player's behaviour ONCE — authority on the dedicated server, presentation
	# (owner + remote) on a client. The role is a child node driving this body; each role's setup()
	# runs its own spawn-time init (server placement vs owner tools/camera vs remote name tag).
	var local_explorer := (stargrot_local_authority or offline_local_authority) and Globals.is_offline_planet_tool()
	_role = PlayerServer.new() if OS.has_feature("dedicated_server") or local_explorer else PlayerClient.new()
	_role.name = "Role"
	_role.player = self
	add_child(_role)
	_role.setup()

## True while this body carries a load: the server's word on the server, the owner's own (predicted,
## see PlayerClient._predict_carry_stow) on its client.
func is_carrying() -> bool:
	return hands_item != null if GameOrchestrator.is_server() else _owner_carrying


## CLIENT: whether this body still holds a load, owner or remote: a prop under it whose delete arrives
## while it does is only out of its GORC zone (client.gd delete_object keeps it); once it is put down, the
## delete is real (a wheel bolted back on its hub, gone from the hands).
func still_carries() -> bool:
	if remote_player and _role is PlayerClient:
		return (_role as PlayerClient)._remote_carrying
	return _owner_carrying


## The id Horizon knows this body by: what it writes as the occupant of a home
## (SpawnBuilding.apartments). On the server it is client_uuid; the owner's client_uuid is the local
## Globals.player_uuid, another id, so the owner answers with Horizon's (own_horizon_id).
func horizon_id() -> String:
	if not remote_player and not GameOrchestrator.is_server():
		var own: String = own_horizon_id()
		if own != "":
			return own
	return client_uuid


## CLIENT: the id Horizon gave this client's player when it connected (client.gd my_player_uuid), ""
## before that.
static func own_horizon_id() -> String:
	var agent: Node = NetworkOrchestrator.network_agent
	return str(agent.my_player_uuid) if agent != null and "my_player_uuid" in agent else ""


func set_uuid(uuid: String) -> void:
	client_uuid = uuid
	self.set_meta("client_uuid", uuid)

func connect_area_detect():
	if OS.has_feature("dedicated_server"):
		print("Connecting area detector on server side")
	$AreaDetector.monitoring = true
	# The single active monitor: scan ONLY the `zone` layer, where every passive detection zone lives
	# (seats, cargo bay, gravity, spawn). They are monitorable-only; the player does all the looking.
	# Behaviour is routed by group (gravity / spawn / vehicle_seat / vehicle_cargo).
	$AreaDetector.collision_mask = Globals.MASK_PROBE
	if not $AreaDetector.area_entered.is_connected(_on_area_detector_area_entered):
		$AreaDetector.area_entered.connect(_on_area_detector_area_entered)
	if not $AreaDetector.area_exited.is_connected(_on_area_detector_area_exited):
		$AreaDetector.area_exited.connect(_on_area_detector_area_exited)

## The gravity area that holds this body now (pick_gravity_area), or null: weightless. Seated, the areas
## of the vehicle we sit in are left out: a ship's own gravity (ShipPhysicsGrid) is for whoever walks in
## it, and the pilot's up stays the world's, as before the ship had one (the sunlight is measured on it).
## Every reader of "the gravity that holds me" asks HERE, client and server alike.
func get_current_gravity_parent() -> Area3D:
	var seat_vehicle: Node = null
	if is_instance_valid(_seat_node) and _seat_node.has_method("vehicle"):
		seat_vehicle = _seat_node.vehicle()
	return pick_gravity_area(gravity_parents, seat_vehicle)


## Of the gravity areas [param areas] (in the order they were entered), the one that holds a body: the
## highest Area3D.priority; on a tie a directional area (a ship's or a station pad's PhysicsGrid) over a
## point one (a planet); then the last entered. Areas under [param skip_under] are left out.
##
## Not simply the last entered, as it was: a reparent takes the body out of the physics space and back
## in, and every area is entered again in no set order -- inside a flying ship, the planet's sphere
## could come last and pull the walker out through the floor. Pure.
static func pick_gravity_area(areas: Array, skip_under: Node = null) -> Area3D:
	var best: Area3D = null
	for area in areas:
		if not is_instance_valid(area) or not (area is Area3D):
			continue
		if skip_under != null and skip_under.is_ancestor_of(area):
			continue
		if best == null or gravity_area_beats(area, best):
			best = area
	return best


## Whether [param area], entered after [param held], takes over from it (see pick_gravity_area). Pure.
static func gravity_area_beats(area: Area3D, held: Area3D) -> bool:
	if area.priority != held.priority:
		return area.priority > held.priority
	return not (area.gravity_point and not held.gravity_point)

func update_last_basis() -> void:
	var gravity_parent = get_current_gravity_parent()
	if !gravity_parent: return

	last_basis = gravity_parent.global_transform.basis


## Disable our collision while seated so we don't shove the vehicle's physics body.
func set_seated(seated: bool) -> void:
	if seated:
		if not _seated_saved:
			_saved_collision_layer = collision_layer
			_saved_collision_mask = collision_mask
			_seated_saved = true
		collision_layer = 0
		collision_mask = 0
		set_screen_in_use(null)  # a seat is not a console
	else:
		collision_layer = _saved_collision_layer
		collision_mask = _saved_collision_mask
		_seated_saved = false


## Feed a REMOTE player its latest server transform (entity interpolation). The position is
## local (relative to the parent); the rotation arrives global, so convert it to the parent's
## frame before handing it to the interpolator (which works in local space).
## Owner on foot: feed our server-driven position so it is smoothed (position only — the
## mouse look stays immediate). No client prediction yet, so this trades a touch of lag for
## no saccades.
## [param clocks]: the trip's clocks this position came with (servergodot_ms, horizon_received_ms,
## horizon_sent_ms, unix ms), any of them -1 when not sent; empty when unknown.
func net_set_local_target(local_pos: Vector3, clocks: PackedFloat64Array = PackedFloat64Array()) -> void:
	var usec: int = Time.get_ticks_usec()
	_interp.set_position_target(self, local_pos, usec, clocks[0] if clocks.size() > 0 else -1.0)
	if move_probe != null and not is_instance_valid(_seat_node):
		move_probe.on_target(local_pos, usec, Engine.get_process_frames(), clocks)


func net_set_target(local_pos: Vector3, local_rot: Vector3) -> void:
	# rotation is replicated in the planet-LOCAL frame (see player_client send / player_server broadcast),
	# so apply it directly as the local basis — do NOT convert through the parent's global basis. The parent
	# (planet) spins on the client but is static on the server; converting through it would re-introduce the
	# spin offset and tilt remote bodies. Local rotation is frame-invariant, exactly like the local position.
	var target_basis := Basis.from_euler(local_rot)
	_interp.set_target(self, local_pos, target_basis)

## Re-snap the interpolation after a reparent (the local frame changed).
func net_reset_interp() -> void:
	_interp.snap_next()
	if move_probe != null:
		move_probe.on_snap(Time.get_ticks_usec(), str(get_parent().name) if get_parent() != null else "")

## Lying on [param bed] (a BedSpot): the body stands on its lie point, upright, and the lay clip lays it
## down along the bed (CharacterAnimator) -- the first-person view goes down with the head. The look is
## free as from a seat.
func _ride_bed(bed: Node3D) -> void:
	global_transform = bed.lie_transform()
	_seat_free_look()
	velocity = Vector3.ZERO


func _ride_seat(seat: Node3D) -> void:
	sit_on(seat)
	_seat_free_look()
	velocity = Vector3.ZERO


## Put the body on [param seat]: its eye on the seat's sit point, facing as the seat does. Every role
## places a seated body here: the server and the owner each frame they ride (_ride_seat), the other
## clients for a remote avatar (PlayerClient._sit_remote).
func sit_on(seat: Node3D) -> void:
	var veh: Node = seat.vehicle() if seat.has_method("vehicle") else null
	if veh != null and get_parent() == veh:
		# Parented to the vehicle: ride in LOCAL space so we move WITH it by transform
		# inheritance (no per-frame world fight against the parent's smoothing) — kills the jitter.
		# The seat's place is read through LOCAL transforms too (sit_in): worked out from two world
		# transforms, the body was put back some 70 µm off every frame, and whatever reads the world
		# under it shook with it -- the arm holding the DataPad, a pixel at the zoom it is read at.
		var local_eye: Transform3D
		if seat.has_method("sit_in"):
			local_eye = seat.sit_in(veh)
		else:
			local_eye = (veh as Node3D).global_transform.affine_inverse() * seat.sit_transform()
		transform.basis = local_eye.basis
		transform.origin = local_eye.origin - local_eye.basis * seat_body_drop
	else:
		var eye: Transform3D = seat.sit_transform()
		global_transform.basis = eye.basis
		global_position = eye.origin - eye.basis * seat_body_drop


## Free look from a seat or a bed: the mouse turns the camera pivot (yaw + pitch) relative to the body,
## so the view is not locked straight ahead. BOTH are clamped: a seated body can't spin its view around
## forever (unbounded yaw also flipped the replicated head to the wrong side past 180°).
func _seat_free_look() -> void:
	if vr_rig != null:
		# In VR the head looks around: the pivot stays straight ahead of the seat.
		camera_pivot.rotation = Vector3.ZERO
		mouse_motion = Vector2.ZERO
		return
	camera_pivot.rotation.y = clampf(
		camera_pivot.rotation.y + mouse_motion.x * camera_sensitivity,
		deg_to_rad(-120.0), deg_to_rad(120.0))
	camera_pivot.rotation.x = clampf(
		camera_pivot.rotation.x + mouse_motion.y * camera_sensitivity,
		deg_to_rad(-80.0), deg_to_rad(80.0))
	mouse_motion = Vector2.ZERO

## How tall this body is right now (m), or in a given stance. THE answer to that question, for both
## roles: the SERVER sizes the physics capsule from it, the CLIENT hangs the name tag above it.
##
## They used to answer it separately, and the client's answer was a constant: the tag sat 2.2 m above
## the feet whatever the stance, so a crouched or prone player kept a label floating where their head
## would have been standing. The stance is already replicated, so nothing had to travel — the number
## was simply computed in a place the client could not reach.
func stance_height(for_stance: int = -1) -> float:
	var s: int = stance if for_stance < 0 else for_stance
	if s == 1:
		return crouch_collider_height
	if s == 2:
		return prone_collider_height
	return stand_body_height

## Returns surface gravity scaled by inverse-square distance from the area centre.
## At the surface (dist == gravity_point_unit_distance) the result equals area.gravity.
func _compute_gravity(area: Area3D) -> float:
	if not area.gravity_point:
		return area.gravity
	var planet_radius := area.gravity_point_unit_distance
	var dist := global_position.distance_to(area.global_position)
	if dist <= 0.0:
		return area.gravity
	return area.gravity * (planet_radius / dist) * (planet_radius / dist)




func orient_player():
	global_transform = global_transform.interpolate_with(Globals.align_with_y(global_transform, up_direction), 0.3)

func _on_area_detector_area_entered(area: Area3D) -> void:
	if area.is_in_group("gravity"):
		# Entering a gravity well says NOTHING about our frame, so nothing is announced here. We are
		# already a child of the networked node we spawned on (the apartment, then the city — see
		# Server.create_player and _safe_reparent_and_sync) and `position` is local to THAT node. The
		# old code announced the PLANET as our parent_id here without ever reparenting, publishing a
		# building-local position in the planet's frame: an offset of one planet radius. It also
		# re-fired after every reparent (a reparent drops and re-enters every area), so it kept
		# overwriting the correct declaration. Gravity is a physics concern; the frame is the tree's.
		gravity_parents.push_back(area)
		# Not even arriving from space: which body a free body belongs to is decided by its sphere of
		# influence, hundreds of thousands of km out, not by this area — see
		# PlayerServer._server_update_frame. (On the server each planet has its own physics world, so a
		# body out in the world frame could never have overlapped this area anyway.)
	elif area.is_in_group("vehicle_cargo"):
		# We stepped into a bed on foot: add our weight to the load (server-authoritative), remember
		# the bed so a dropped crate loads onto this truck, and RIDE it (become a child of the truck
		# so we don't slide). Reparent is deferred — it's illegal inside an Area3D signal callback.
		var veh := area.get_parent()
		if veh is Vehicle:
			_in_vehicle_bed = veh
			veh.add_bed_player(self)


func _on_area_detector_area_exited(area: Area3D) -> void:
	if area.is_in_group("gravity"):
		if gravity_parents.has(area):
			gravity_parents.erase(area)
	elif area.is_in_group("vehicle_cargo"):
		var veh := area.get_parent()
		if veh is Vehicle:
			if _in_vehicle_bed == veh:
				_in_vehicle_bed = null
			veh.remove_bed_player(self)
	elif area.is_in_group("spawn"):
		if not OS.has_feature("dedicated_server"):
			return
		var new_parent = area.get_parent().get_parent()
		# Deferred reparent + move sync: reparenting during the Area3D signal
		# callback is illegal ("busy adding/removing children"), and area_exited
		# can fire several times -> overlapping reparents crash the node while out
		# of tree. The move event MUST be emitted AFTER the reparent so the local
		# position is expressed in the new parent's frame; otherwise the server
		# places us with the old local position under the new parent uuid and
		# teleports us.
		call_deferred("_safe_reparent_and_sync", new_parent)
		# if gravity_parents.has(area):
		# 	gravity_parents.erase(area)

## Single writer for `screen_in_use`. Leaving a screen gives its keyboard back: a field left focused
## there would go on swallowing what the player types at the next console, and the typing lock only
## asks the screen in use.
func set_screen_in_use(screen: Node3D) -> void:
	if screen == screen_in_use:
		return
	var left: Node3D = ScreenTarget.gui_of(screen_in_use) if is_instance_valid(screen_in_use) else null
	if left != null:
		left.release_keyboard()
	screen_in_use = screen


## npc_go_to_position is stored in the PARENT's frame (see PlayerServer). reparent() preserves the
## BODY's world position but silently changes what those stored goal coordinates mean — walking out of
## the spawn building reparents building→planet, and the unconverted goal sent the NPC to a wrong world
## point. Call this immediately BEFORE any reparent of an NPC: it re-expresses the goal in the incoming
## parent's frame so the WORLD destination the AI asked for stays the same. So is what it turns to
## (npc_face_position): an NPC spoken to turned its back on the player.
func npc_goal_keep_world(new_parent: Node) -> void:
	var old_parent := get_parent() as Node3D
	if not is_npc or old_parent == null or not new_parent is Node3D:
		return
	npc_go_to_position = same_place(npc_go_to_position, old_parent, new_parent as Node3D)
	npc_face_position = same_place(npc_face_position, old_parent, new_parent as Node3D)


## The point [param at] (null: none) of [param from]'s frame, in [param to]'s.
static func same_place(at: Variant, from: Node3D, to: Node3D) -> Variant:
	return null if at == null else to.global_transform.affine_inverse() * (from.global_transform * (at as Vector3))

## The speed (m/s) the gait asks for: sprint or the wheel-chosen walk speed, capped by the stance,
## slowed while aiming or carrying, nothing while perforating. ONE rule for the server, which moves
## the body by it, and for the owner, whose animation and footsteps follow it from the keys.
func gait_speed(sprint_held: bool, walk_target: float, stance_now: int, carrying: bool) -> float:
	var speed: float = sprint_speed if sprint_held else walk_target
	if stance_now == 1:  # crouched: capped to crouch_speed (no sprint)
		speed = minf(speed, crouch_speed)
	elif stance_now == 2:  # prone: even slower
		speed = minf(speed, prone_speed)
	if mining_tool != null:
		if mining_tool.is_aiming:
			speed *= mining_tool.aim_speed_factor  # slowed down in aim mode
		if mining_tool.is_perforating:
			speed = 0.0  # frozen during perforation
	if carrying:
		speed *= carry_speed_factor  # carrying an ore slows you down (issue #124)
	return speed


## The ONE way a server-authoritative move leaves this body. Position and rotation are sampled LOCAL
## to whatever node we are a child of at this instant; the frame that goes on the wire is derived
## from that same tree by Server._on_player_move. Sampling both from the tree in the same breath is
## what makes "declared parent" and "real parent" one state instead of two: no caller can name a
## frame this body is not actually in, because no caller gets to name one.
## Typed .emit() rather than emit_signal(): the arity and the types are then checked at PARSE time,
## so nobody can quietly re-introduce a fourth "and by the way my parent is X" argument.
func emit_move() -> void:
	hs_server_move.emit(
		client_uuid,
		snapped(position, Vector3(0.001, 0.001, 0.001)),
		snapped(rotation, Vector3(0.0001, 0.0001, 0.0001))
	)

## Reparent guarded against invalid states (node/parent out of tree, already parented, repeated
## area_exited events) to avoid a server segfault, then emit the move.
## The ORDER is the contract: reparent FIRST, emit SECOND. emit_move() reads position AND (through
## the receiver) the parent from the tree, so emitting before the reparent would ship the new
## position under the old frame — and emitting a frame we have not moved into is now impossible.
func _safe_reparent_and_sync(new_parent: Node) -> void:
	if new_parent == null or not is_instance_valid(new_parent):
		return
	if not is_inside_tree() or not new_parent.is_inside_tree():
		return
	if get_parent() == new_parent:
		return
	npc_goal_keep_world(new_parent)
	reparent(new_parent)
	emit_move()

func _set_player_global_position(pos, rot):
	global_position = pos
	global_rotation = rot

# Send the properties of the player from godot server to horizon / client
# for example, the health, stamina, etc...
## SERVER: give the player a mining tool, out in their hands ([param owns] true), or take it away
## (put down): replicated and persisted as MINING_TOOL_KEY, with the tool equipped or not ("tools").
func server_set_owns_mining_tool(owns: bool) -> void:
	owns_mining_tool = owns
	var tool: String = "perforator" if owns else ""
	if mining_tool != null:
		mining_tool.server_set_tool(tool)
	server_send_properties_to_client({MINING_TOOL_KEY: owns, "tools": tool})


## Shows the torch as [member torch_uv] asks: violet with its UV beam, or its own white light. Its on/off
## stays the torch's visibility; the beam, a child of the torch, goes out with it.
func apply_torch_mode() -> void:
	if flashlight == null:
		return
	if _torch_white_energy < 0.0:
		_torch_white = flashlight.light_color
		_torch_white_energy = flashlight.light_energy
	flashlight.light_color = torch_uv_color if torch_uv else _torch_white
	flashlight.light_energy = torch_uv_energy if torch_uv else _torch_white_energy
	if uv_beam != null:
		uv_beam.light_energy = torch_uv_beam_energy
		uv_beam.visible = torch_uv


## CLIENT: what this body says and whom it speaks to, null on the server.
func speech() -> PlayerSpeech:
	return (_role as PlayerClient).speech if _role is PlayerClient else null


func server_send_properties_to_client(data: Dictionary):
	emit_signal(
		"hs_server_player_update",
		client_uuid,
		data,
	)

## Put the mining tool away. Used for tool exclusivity: selecting the admin cleanup tool
## (key 2) stows the perforator before showing itself.
func stow_mining_tool() -> void:
	if mining_tool != null:
		mining_tool.set_equipped(false)


## Put the repair wrench away (tool exclusivity, like stow_mining_tool).
func stow_repair_tool() -> void:
	if repair_tool != null:
		repair_tool.set_active(false)


## SERVER: give the player a repair wrench ([param owns] true) or take it away (put down): replicated and
## persisted as REPAIR_TOOL_KEY.
func server_set_owns_repair_tool(owns: bool) -> void:
	owns_repair_tool = owns
	var data := {REPAIR_TOOL_KEY: owns}
	if not owns:
		data[REPAIR_TOOL_OUT_KEY] = false  # put down: out of the hand too
	server_send_properties_to_client(data)


## Whether the player owns a tool of [param kind] (ToolProp.MINING or ToolProp.REPAIR).
func owns_tool(kind: String) -> bool:
	return owns_repair_tool if kind == ToolProp.REPAIR else owns_mining_tool


## Stows performed, so each one is a NEW value on the `action` field (see server_stow_tools).
var _stow_count: int = 0

## SERVER: put every tool away and tell everyone. Called when the player boards a vehicle — you do not
## drive with a perforator in your hands, and unlike a carried crate a tool has somewhere to go, so it
## is stowed rather than refused (see Vehicle.server_enter, which refuses a boarding with FULL hands).
##
## The state travels as the replicated `tools` property, so remote avatars drop the visible tool the
## usual way; the owner obeys the same echo (see PlayerClient.client_channel_data_update).
func server_stow_tools() -> void:
	if mining_tool == null:
		return
	# ASSERTED, not conditional. Skipping the send when the server believes nothing is equipped looks
	# like a sane optimisation and is a trap: that belief is second-hand (it is set from a client
	# update_property), so any drift in it silently cancels the stow — which is exactly what happened,
	# the perforator staying visible to everyone. Stating the state costs one property on a rare event,
	# and delta compression drops it when it truly changes nothing.
	mining_tool.server_set_tool("")
	# The counter is what makes it an EVENT. `tools` is a replicated STATE and delta compression drops
	# it when the value has not changed — and the server's idea of the current tool is second-hand, so
	# "" often looked unchanged and the stow vanished on the way out. A value that always changes always
	# gets through; the same trick the jump, the vault and the emotes already use on this very field.
	_stow_count += 1
	# ONE FRAME LATER, and that is the whole reason the first boarding used to keep the tool out.
	# Horizon MERGES the properties it receives before broadcasting, so two writes to `action` inside one
	# of its ticks leave only the last — and boarding also emits "seat:<role>:<n>" right after this. The
	# two were racing on the same field. A frame apart, both arrive; the tool state below is set at once
	# either way, so the server's own truth is never delayed.
	await get_tree().physics_frame
	if not is_inside_tree():
		return  # left the game during that frame — nothing left to tell anyone about
	server_send_properties_to_client({"tools": "", "action": "stow:%d" % _stow_count})

# Send action of the client to the server part (Horizon / godot server)
# data example:
# {
#     "action": "jump"
# }
func client_send_action_to_server(data: Dictionary):
	emit_signal(
		"client_action_requested",
		data,
	)

# receive the properties sent by the server part (Horizon / godot server)
# this function is used to update the properties of the player on the client side. Only a client ever
# receives channel data for a player (server/client.gd), so we delegate to the PlayerClient role.
func client_channel_data_update(data: Dictionary) -> void:
	_role.client_channel_data_update(data)














## How many props the look ray may pass that refuse to be picked up (an uncut rock, a block too heavy)
## to reach one behind them that would. Each one passed costs one more ray, only when one is passed.
const AIM_PASS_MAX := 4

## The carriable prop under the crosshair, or null. Shared by the SERVER (carry-prompt decision in
## PlayerServer._compute_carry_prompt) and the CLIENT (picking the target uuid to send). Checks the
## hit body itself AND its parent: a prop's collision can be the root (which carries interact(), e.g. a
## crate in a truck bed where get_parent() is the vehicle) or a child shape (parent carries interact()).
##
## The look ray meets areas, and an area reaches past what it stands for. A prop that refuses to be
## carried right now is looked THROUGH, to the first one behind it that would be (up to AIM_PASS_MAX):
## a heavy rock's area in front of a piece or a crate hid it, which then offered its prompt only from
## the sides where nothing stood between (playtest 2026-11-11). Walls still hide what is behind them:
## the server's sight check (SightLine) runs on solids. When nothing behind takes it, the first prop met
## is returned as before (a locked vehicle part, a tool: their prompts read it).
func _aimed_carriable() -> Node:
	var first: Node = _aimed_prop(interact_ray.get_collider() if interact_ray.is_colliding() else null)
	if first == null or _takes(first):
		return first
	var passed: Array[CollisionObject3D] = []
	var found: Node = null
	for _i in AIM_PASS_MAX:
		var hit := interact_ray.get_collider() as CollisionObject3D
		if hit == null:
			break
		passed.append(hit)
		interact_ray.add_exception(hit)
		interact_ray.force_raycast_update()
		if not interact_ray.is_colliding():
			break
		var behind: Node = _aimed_prop(interact_ray.get_collider())
		if behind == null:
			break  # not a prop (a handle, a seat): what the look is on, nothing further
		if _takes(behind):
			found = behind
			break
	for body in passed:
		interact_ray.remove_exception(body)
	interact_ray.force_raycast_update()  # the ray reads as before for whoever asks it next
	return found if found != null else first


## Would [param prop] be picked up right now? An Interactable's interact() is its USE (a console, a
## bed), never asked here: it is what the look stops on.
func _takes(prop: Node) -> bool:
	return prop is Interactable or bool(prop.interact(self))


## The prop an interact-ray [param hit] stands for, or null: the hit itself or its parent (see
## _aimed_carriable), not one another player carries.
func _aimed_prop(hit: Object) -> Node:
	if hit == null:
		return null
	var prop: Node = null
	if hit.has_method("interact") and "uuid" in hit:
		prop = hit
	else:
		var p = (hit as Node).get_parent() if hit is Node else null
		if p != null and p.has_method("interact") and "uuid" in p:
			prop = p
	if prop == null:
		return null
	# NOTE: no line-of-sight check here — the client has no wall collision (collisions are
	# server-side), so it can't tell a wall is in the way. The SERVER re-checks line of sight
	# before granting the grab (see server_action_received / _is_blocked_by_geometry).
	# Don't offer a prop already carried by ANOTHER player (it IS reparented under them on our
	# client, so its parent is that Player — this is knowable without collision).
	var prop_parent = prop.get_parent()
	if prop_parent is Player and prop_parent != self:
		return null
	return prop

# receive properties from the client, often the actions
## Server: an item handed over by another zone's server goes back into these hands.
func server_adopt_carried(item: Node) -> void:
	if _role != null and _role.has_method("server_adopt_carried"):
		_role.server_adopt_carried(item)

## Server: a validated use of [param bed] (BedSpot.server_use): lie on it, or get up from it.
func server_toggle_lying(bed: Node3D) -> void:
	if _role != null and _role.has_method("server_toggle_lying"):
		_role.server_toggle_lying(bed)

## What Horizon still holds of a body's last session and is over in this one: the last line it said (whoever left before it
## was wiped came back saying it, and an NPC answered it), the citizen it stood for (CrowdBorrowServer).
const OVER_AT_SPAWN := { "conversation": null, "shout": null, "lent": null }

## Server: tell Horizon and every client the posture this server holds for the body (see
## PlayerServer.spawn_state). Called once the player is registered and its updates are wired. [param is_handed_over]: it comes
## from another server in the middle of what it does, whom it stands for is not over (CrowdBorrowServer.adopt says so if it is).
func server_publish_spawn_state(is_handed_over := false) -> void:
	if _role != null and _role.has_method("spawn_state"):
		var state: Dictionary = _role.spawn_state()
		state.merge(OVER_AT_SPAWN)
		if is_handed_over:
			state.erase("lent")
		server_send_properties_to_client(state)

func server_action_received(data: Dictionary) -> void:
	# Server authority: delegate to the PlayerServer role (only the dedicated server receives this).
	_role.server_action_received(data)


## SERVER: out of the seat this body rides, where it is, before something moves it (a teleport); see
## PlayerServer.unseat_in_place. Returns what server_reseat needs, empty when not seated.
func server_unseat_in_place(ends_ride: bool = true) -> Dictionary:
	if _role == null or not _role.has_method("unseat_in_place"):
		return {}
	return _role.unseat_in_place(ends_ride)


## SERVER: back in the seat server_unseat_in_place took this body out of ([param kept]); false when
## it cannot be had again.
func server_reseat(kept: Dictionary) -> bool:
	return _role != null and _role.has_method("reseat") and _role.reseat(kept)

## SERVER: walk this body back [param distance] m along the world direction [param dir], facing the way it looks
## (a mine layer it broke falls in front of it). The client role has no such method.
func server_retreat(dir: Vector3, distance: float) -> void:
	if _role != null and _role.has_method("retreat"):
		_role.retreat(dir, distance)


## Move this body onto [param destination] at [param local_pos], expressed in that node's frame.
## Server only — the client role has no such method, and applies the reparent it is TOLD about.
##
## ⚠️ Call it DEFERRED: it reparents a CharacterBody3D, which is illegal inside a physics or Area3D
## callback. Callers use `player.call_deferred("server_teleport_to", body, pos)`.
func server_teleport_to(destination: Node, local_pos: Vector3) -> void:
	if _role == null or not _role.has_method("teleport_to"):
		return
	_role.teleport_to(destination, local_pos)


## A screen's button answers a press with its blip, at [param p] (this body's frame): on the owner as it
## clicks (ScreenTarget.blip), on the others by the server's "blip:" event.
func play_screen_blip(p: Vector3) -> void:
	if Sfx3D.muted():
		return
	Sfx3D.play_pitched(self, sfx_screen_blip, sfx_screen_blip_db, sfx_screen_blip_falloff,
			sfx_screen_blip_distance, Sfx3D.Attenuation.VERY_SHORT, 1.0, p)


## SERVER: a screen took this player's button press (a lift's call): the others hear its blip.
func server_screen_blip() -> void:
	if _role != null and _role.has_method("relay_screen_blip"):
		_role.relay_screen_blip()
