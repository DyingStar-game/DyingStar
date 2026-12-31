class_name PlayerServer
extends Node

## Server-authoritative logic for a player — runs ONLY on the dedicated game server. Owns (over the
## migration) the physics tick, input application, carry / line-of-sight, doors, spawns and the
## server_action_received dispatcher. Created by Player as a child node; it reaches the shared body,
## nodes and state through `player`. Helpers still on the Player facade are called via `player.` until
## they migrate too. (Filled in incrementally.)

const UUID_UTIL = preload("res://addons/uuid/uuid.gd")
const GOD_MODE := preload("res://scenes/player/god_mode.gd")
const LED_WALK := preload("res://scenes/player/led_walk.gd")
const CRATE_GESTURE := preload("res://scenes/_universe/characters/humanoids/crate_gesture.gd")
## How long a body waits for the ground under it before being released anyway. Generous: a cold start
## regenerates every chunk on worker threads, and being released early is exactly the bug.
const SPAWN_GROUND_TIMEOUT: float = 20.0
## Farthest (m) from the eye the server lets a client act on what it names (pick up, drill, a door handle).
## A bound against acting from afar, not the reach itself: the client's rays are 2 to 4 m long and stop on a
## surface, the server measures to an origin or an aim point, which a big body has farther in.
const REACH_GUARD_M: float = 8.0
## The same for a vehicle's door that has no handle to measure to: to the vehicle's origin, a truck's length away.
const VEHICLE_REACH_GUARD_M: float = 15.0
## What a client may write on its own player through `update_property` (client_writable): its tool out, the
## drill running, where its head and eyes look, a VR player's hands, how far its voice carries.
const CLIENT_WRITABLE: Array[String] = ["tools", "perforating", "head", "head_yaw", "eye", "vr_hands", "voice_reach"]
## Kept in sync with Player.JUMP — a `match` pattern needs a compile-time constant, so we can't read
## `player.JUMP` here.
const JUMP: String = "jump"
## Minimum gap (ms) between two step-up refusal prints.
const STEP_REPORT_MS: int = 500
## Below this horizontal speed (m/s) a player pressing forward is considered blocked, not walking.
const BLOCKED_SPEED: float = 0.15
## Yaw applied to a carried object per mouse-wheel notch (radians) — see the "carry_rotate" action.
const CARRY_ROTATE_STEP := deg_to_rad(15.0)
## Free-rotate gain: radians of object rotation per unit of streamed mouse motion. The client streams
## the same scaled motion it uses for the camera (event.relative * 0.001), so this is tuned so a
## screen-width drag is roughly a full turn — see the "carry_free_rotate" action.
const CARRY_FREE_ROTATE_GAIN := 6.0
## Dev spawn wheel: how far above / below the aimed point we look for the ground (m). Generous enough
## for a slope or a step in front of us, short enough that a miss means "there really is nothing here".
const GROUND_SEARCH := 30.0
## Seconds a dialog line stays up before the queue releases the next one (see _server_update_dialog).
const _DIALOG_LINE_INTERVAL := 4.0
## A player's next line replaces the one shown after this long (s): whoever they talk to hears it without waiting.
const _DIALOG_PLAYER_INTERVAL := 1.0
## Max distance (m) between the player and a shelf for a drop to snap into it (see _shelf_for_drop).
const _SHELF_DROP_RANGE := 4.0
## Seconds a refitted loose wheel rests on its hub before it is deleted: many replication flushes (one every
## 2 physics ticks), so every client has taken it out of the carrier's hands when the delete arrives.
const REFIT_DELETE_DELAY_S := 0.4
## Max distance (m) between the player and a garage's vehicle terminal for a "kiosk_spawn" to order a truck:
## the reach the truck kiosk it replaced had.
const _KIOSK_RANGE := 4.0
## Client actions that belong to a dev tool (Globals.ENABLED_DEV_TOOLS), and that tool. While the tool is
## off, server_action_received refuses the action before running it. A tool is switched off where it RUNS,
## not where it is triggered: the client only hides the key, so a client that asks anyway (an old build,
## a modified one) must still get nothing. A new dev-tool action is one line here.
const DEV_TOOL_OF_ACTION: Dictionary = {
	"delete_prop": &"zapette",
	"spawn_prop": &"spawn_wheel",
	"stock_ore": &"spawn_wheel",
	"god_mode": &"god_mode",
	"god_mode_speed": &"god_mode",
	"god_mode_land": &"god_mode",
	"ld_teleport": LdRules.TOOL,
	"ld_plan_create": LdRules.TOOL,
	"ld_plan_edit": LdRules.TOOL,
	"ld_plan_delete": LdRules.TOOL,
	"ld_place": LdRules.TOOL,
	"ld_edit": LdRules.TOOL,
	"ld_delete": LdRules.TOOL,
	"ld_edit_many": LdRules.TOOL,
	"ld_delete_many": LdRules.TOOL,
	"ld_array": LdRules.TOOL,
	"ld_group": LdRules.TOOL,
	"ld_ungroup": LdRules.TOOL,
	"ld_undo": LdRules.TOOL,
	"ld_prefab_save": LdRules.TOOL,
	"ld_prefab_place": LdRules.TOOL,
	"ld_prefab_delete": LdRules.TOOL,
	"ld_prefab_folder": LdRules.TOOL,
	"ld_prefab_move": LdRules.TOOL,
	"ld_prefab_folder_rename": LdRules.TOOL,
	"ld_prefab_folder_delete": LdRules.TOOL,
	"ld_import": LdRules.TOOL,
	"ld_plan_duplicate": LdRules.TOOL,
	"ld_plan_move": LdRules.TOOL,
	"ld_goto": LdRules.TOOL,
	"ld_switch": LdRules.TOOL,
	"ld_time": LdRules.TOOL,
	"ld_delete_prop": LdRules.TOOL,
}
## Client actions only an admin may run (AdminRoles.grants_admin, on the realm roles Horizon verified in the
## player's token). Refused at the top of server_action_received, whatever the client shows or sends.
const ADMIN_ACTIONS: Array[String] = ["admin_fill_shelves", "admin_village_alarm", "admin_spawn_dust_wall",
		"admin_repair_vehicle", "admin_charpy_hit", "admin_sandblast_vehicle"]
## How far (m) from a vehicle's origin an admin may stand to repair it.
const _ADMIN_REPAIR_RANGE := 12.0
## How much more sand wear (0..1) one admin sandblast gives the nearest vehicle.
const _ADMIN_SAND_STEP := 0.1
## How far (m) from a vehicle's origin an admin may stand to strike it with Charpy's hammer (its beam's reach).
const _ADMIN_HAMMER_RANGE := 300.0
## How far (m) from a vehicle's origin the hammer's point may lie: on its body, not anywhere.
const _ADMIN_HAMMER_POINT_M := 15.0
## How far (m) from a cargo depot's origin an admin may stand to fill its shelves.
const _ADMIN_DEPOT_RANGE := 300.0
## Below the ground this close (m) to a village mine's dug air, a falling player is put back on the mine's floor
## instead of on the ground above.
const _MINE_RESCUE_MARGIN_M := 40.0
## Height (m) over the mine's floor a rescued player's feet (its origin) are set at.
const _MINE_RESCUE_LIFT_M := 0.3
## A player's look is replicated at most this often (ms): a creator dragging a slider in game must not
## flood its neighbours. A look asked for sooner waits, and the last one asked for is the one sent.
const APPEARANCE_INTERVAL_MS: int = 2000

## The body / facade this role drives (a Player). Untyped ON PURPOSE: typing it `Player` would create a
## cyclic class_name dependency (Player references PlayerServer/PlayerClient, which reference Player) and
## break global script compilation. Untyped duck-typing still reaches every Player member.
var player

## Server-only: consecutive quasi-still ticks, used to throttle move_and_slide for idle players.
var _idle_settled_ticks: int = 0
var _wind := WindPush.new()  # the storm's wind on the walker
var _swimmer := Swimmer.new()  # the water they are in
var _appearance_sent_ms: int = -APPEARANCE_INTERVAL_MS  # when the last look went out
var _appearance_waiting: String = ""  # a valid look asked for too soon, sent when the interval is up

## Jumps performed by this player, replicated with the jump event so each one is a NEW value (see the
## jump in _physics_process): an identical repeated value would be swallowed by delta compression.
var _jump_count: int = 0
## Dev spawn wheel: catalogue keys asked for since the last physics tick (see _spawn_from_catalog).
var _spawn_queue: Array[String] = []
## Server-only line-of-sight ray (lazy) + carry-prompt throttle timer.
var _los_ray: RayCast3D = null
## Where a put-down tool appears, in the player's frame: in front, at waist height, from where it falls.
const TOOL_DROP_AT := Vector3(0.0, 1.0, -0.8)
var _carry_prompt_timer: float = 0.0
## How long (ms) a warning waits for the press that confirms (_confirmed).
const CONFIRM_MS := 4000
const INTRUSION_ASKED := "intrusion"
var _asked_what: String = ""
var _asked_until_ms: int = 0
## Whether the player says their repair wrench is out (RepairTool, "repair_tool_hold"): E with nothing aimed
## then puts it down. Only ever true while they own one.
var _wrench_out: bool = false
## When (ms) this player's last wrench stroke was taken: one per VehicleRepair.STROKE_S.
var _last_stroke_ms: int = -100000
## Orientation of the carried crate ON ITS MOUNT, in BODY-local space: the wheel notch and the
## middle-mouse free rotate accumulate into it, _server_update_carried_item re-applies it every tick,
## and it survives the drop as the crate's spin about the placement surface normal. Reset per pickup.
var _carry_basis: Basis = Basis.IDENTITY
## Centre of the carried body's collision box, BODY-local, measured at pickup. The mount pins this
## point — not the body origin — on carry_mount_offset: a cut rock piece keeps the WHOLE rock's
## origin, so pinning the origin held the piece off to the side. ~zero for a crate, so no change there.
var _carry_center: Vector3 = Vector3.ZERO
## Half size of the carried body's collision box, BODY-local, measured at pickup with _carry_center:
## the mount keeps the box's top under the eye whatever its rotation (carry_mount).
var _carry_half: Vector3 = Vector3.ZERO
## Gap (m) kept between the eye and the top of a carried load: the camera never ends up inside it.
const CARRY_EYE_CLEARANCE_M := 0.2
## Last resolved placement under the crosshair (see CarryPlacement.resolve). Refreshed every tick
## while carrying; feeds the E prompt. The drop re-resolves rather than trusting this.
var _place: Dictionary = {}
## Gait, set by the owner's replicated intent (see server_action_received): sprint held, and the
## mouse-wheel-chosen walk speed (0 until first set -> fall back to the default walk_speed).
var _sprint_held: bool = false
## strafe_down / strafe_up, -1..1, from the owner (sent on change, like the sprint). Only weightless
## movement reads it: on the ground Space is the jump and Ctrl nothing.
var _vertical_thrust: float = 0.0
## eva_stabilize held (X by default): the weightless brake. Only weightless movement reads it.
var _stabilizing: bool = false
var _rolling: bool = false  # roll_left / roll_right held: the roll itself is the client's, the hiss is ours
## How long the body has had no gravity area, to publish `floating` only once it is real (a reparent
## drops and re-enters every area for a frame or two).
var _weightless_time: float = 0.0
var _stance: int = 0  # 0 = standing, 1 = crouched, 2 = prone (server-authoritative, replicated as "stance")
var _stance_request: int = 0  # last stance the owner asked for; validated + applied in the physics step
var _collider: CollisionShape3D = null  # physics capsule (OWN copy — resized per stance, see setup)
var _walk_speed_target: float = 0.0  # mouse-wheel walk speed; seeded from player.walk_speed in setup()
## Landing: the server emits a "land:<n>" event (via the whitelisted `action` field, like the jump) the
## instant is_on_floor() becomes true again, so clients end the jump loop crisply. No extra replication.
var _land_count: int = 0
var _was_airborne: bool = false
## Physics frame of the last _push_touched_bodies: an idle player or an NPC slides every few steps, and
## the weight it puts down covers the steps in between.
var _push_frame: int = 0
## Emotes: replicated like the jump ("emote:<key>:<n>" on the whitelisted action field) so every client
## plays the emote on this body. The counter defeats delta compression (same emote twice in a row).
var _emote_count: int = 0
## Seat state: replicated the same way ("seat:<role>:<n>" / "unseat:<n>") so every remote avatar shows the
## sit/drive pose (a seated remote is not reparented, so this is its only seat signal).
var _seat_count: int = 0
## Screen taps relayed (ScreenPoke.tap_action), and when the last one was (ms).
var _tap_count: int = 0
var _last_tap_ms: int = -1000000
## Where the last relayed tap was (the body's frame): a screen's blip is heard there. Before any tap,
## a hand's reach in front of the chest.
var _last_tap_p: Vector3 = Vector3(0.0, 1.4, -0.5)
## Screen button blips relayed (ScreenPoke.blip_action), and when the last one was (ms).
var _blip_count: int = 0
var _last_blip_ms: int = -1000000
## When the last reach of a hand was relayed (ms): see _relay_reach.
var _last_reach_ms: int = -1000000
## Vault (climb-onto): a scripted forward+up slide over a low obstacle / ledge, replicated like the
## jump ("vault:<key>:<n>" on the whitelisted action field) so every body plays the matching climb clip.
## While _vaulting the physics step just drives the slide (gravity/input/move suspended).
var _vault_count: int = 0
## Seconds between two checks of which frame a weightless body belongs to (see _server_update_frame).
## A question of hundreds of kilometres: four times a second is plenty, and it spares a Kepler solve per
## body per tick.
const FRAME_CHECK_PERIOD := 0.25
var _frame_check_timer: float = 0.0
## A frame change is queued (deferred): do not queue a second one on top of it.
var _frame_move_pending: bool = false
## True once the terrain under this body has been seen at least once. See _hold_until_ground.
var _ground_seen: bool = false
var _ground_wait: float = 0.0
## The parent this body had on the last tick (instance id, 0 before the first): a move straight under the
## planet re-arms the ground hold (_watch_ground_on_reparent).
var _last_parent_id: int = 0
var _vaulting: bool = false
var _vault_time: float = 0.0
var _vault_duration: float = 0.6
var _vault_start: Vector3 = Vector3.ZERO  # parent-frame (local) start, same space as player.position
var _vault_end: Vector3 = Vector3.ZERO    # parent-frame (local) landing on the ledge
var _vault_arc: float = 0.0               # vault-OVER arc peak (m) above the straight path; 0 = climbs (no arc)
var _vault_up_local: Vector3 = Vector3.ZERO  # parent-frame up direction, along which the arc is added
var _vault_cooldown: float = 0.0          # seconds before another vault may start
## Step-up: a short, SILENT scripted glide onto a low obstacle (no vault clip, keeps momentum) — smooth,
## speed-independent, and no cooldown so stairs climb freely. Same parent-frame (local) convention.
var _stepping: bool = false
## The walk the server has the body do, over its owner's keys (LED_WALK; null: none), and what for: back from a mine layer that
## falls (server_retreat), along with an emote that walks (EmoteCatalog, "walks"), or up to a crate on the ground.
enum Led { RETREAT, EMOTE, CRATE }
var _led: LED_WALK = null
var _led_for: Led = Led.RETREAT
## The walk back: how fast (m/s), and for how long (s) at most.
const RETREAT_SPEED := 4.0
const RETREAT_MAX_S := 3.0
var _retreat_count := 0
## An emote's walk is over once something has held the body this long (s), less than that much further (m) meanwhile, or after so
## long (s) with no ground under it.
const EMOTE_WALK_STALL_S := 1.0
const EMOTE_WALK_STALL_M := 0.15
const EMOTE_WALK_AIR_S := 0.4
var _led_air_s: float = 0.0
## A crate taken off the ground, or laid there, with the whole body (crate_gesture.gd): how long (s) that still lasts, 0: none.
var _crate_left_s: float = 0.0
var _crate_count: int = 0
## The height of the eye then, and for how long (s) the arms are still where that has them: it goes down to the ground with the head, and
## comes back a little after the gesture, or its interruption.
var _crate_eye_y: float = 0.0
var _crate_eye_s: float = 0.0
const CRATE_EYE_BACK_S := 0.8
## The steps missing to it: how fast (m/s), for how long (s) at most; none when less than that (m) is missing. The body stops that
## far (m) after its last step.
const CRATE_WALK_SPEED := 1.0
const CRATE_WALK_MAX_S := 1.5
const CRATE_NEAR_ENOUGH_M := 0.05
const CRATE_STOPS_M := 0.02
## What it steps up on its way to it is no higher (m): a kerb, not another crate.
const CRATE_STEP_M := 0.2
## A body that goes faster than this (m/s) is not standing still.
const CRATE_STILL_MPS := 0.2
var _in_vr: bool = false  # the player's own hands are the body's: no gesture has them
## Throttle for the step-up refusal print (see _report_step_refusal): it would otherwise fire 60x/s.
var _step_report_at: int = 0
var _step_start: Vector3 = Vector3.ZERO
var _step_end: Vector3 = Vector3.ZERO
var _step_time: float = 0.0
var _step_s: float = 0.0  # how long this glide lasts
## The node the step / vault points above were sampled in (the parent at the glide's start). A glide
## spans several ticks and a reparent can land in between: walking out of the spawn building, the
## doorstep IS a step, and the building -> planet reparent fires on that very threshold. The building-
## local points then read as planet-local ones — a body a few metres from the planet's CENTRE, which the
## below-surface catch threw onto the ground thousands of km away, and the client watched from inside
## the planet. See _keep_glide_in_frame.
var _glide_frame: Node = null

# Dialog — a "dialog" action does NOT go on the wire straight away: the AI can push a whole
# conversation in one burst, and replicating it as fast as it arrives would leave only the last line
# on screen. Lines queue here instead and _server_update_dialog releases the OLDEST one every
# _DIALOG_LINE_INTERVAL seconds, so they read one after the other.
## Lines still waiting to be said, oldest first (FIFO), each as the properties to replicate: `conversation`, its
## language and who it is said to ("" where its speaker said nothing of it).
var _dialog_queue: Array[Dictionary] = []
## Seconds left before the current line is replaced by the next one (or cleared).
var _dialog_timer: float = 0.0
## True while a line is on the clients' screens, i.e. while we still owe them a clearing null. This is
## what stops the empty queue from re-sending that null every 2 s forever.
var _dialog_active: bool = false
## The property the current line is replicated in: `conversation`, or `shout`, which goes farther.
var _dialog_property := "conversation"

# NPC — the `is_npc` flag and `npc_go_to_position` target live on the Player facade (set by server.gd
# / external AI); everything below is server-only working state owned by this role.
var _npc_path_retry_timer: float = 0.0
## Server-only: consecutive idle ticks (no goal, no facing turn, settled on the floor), used to
## throttle move_and_slide for idle NPCs — the same sleep real players get (see _physics_process).
var _npc_idle_ticks: int = 0
## Same throttle for an NPC that HAS a goal but no route to walk yet (see the no-waypoint branch of
## _npc_physics_process): ticks spent standing on the floor waiting.
var _npc_hold_ticks: int = 0
var _npc_hold_miss: int = 0  # TEMP diagnostic, see [NpcHoldMiss]
## Throttle for the temporary _NPC_DEBUG report.
var _npc_debug_timer: float = 0.0
## Progress watchdog (see _npc_update_stuck): where the NPC stood when the current window opened, and
## how long that window has been running.
var _npc_progress_ref: Vector3 = Vector3.ZERO
var _npc_progress_timer: float = 0.0
## How many rungs of the recovery ladder we have climbed without regaining headway. Reset by real
## progress and by a new goal; drives _npc_try_unstick's escalation.
var _npc_recover_step: int = 0
## The "wedged off the navmesh" warning already went out for this goal: one line per NPC, not one per try.
var _npc_wedge_warned: bool = false
## Intermediate world point the ROUTE is aimed at instead of the goal while working around a blockage
## (null = none), and how long it stays valid. A detour is never a destination: arrival is always judged
## against the real goal.
var _npc_detour = null
var _npc_detour_timer: float = 0.0
## Detours taken since this goal was handed to us. Unlike _npc_recover_step it is NOT cleared by
## headway — walking to a detour IS headway, so the step counter resets every cycle and can never
## measure a goal we keep failing to reach. This one only clears on a new goal.
var _npc_detour_count: int = 0
## Last goal we saw, so a NEW one can reset the watchdog and drop a stale detour.
var _npc_goal_seen = null
## Navigation coverage comes from the SHARED per-planet NpcNavCache (one bake per 96 m box, shared by
## every NPC standing in it) instead of a private per-NPC bake. The cache owns the maps, regions and
## frames; this role only holds references and a user count on them.
var _npc_cache: NpcNavCache = null
## The box we path on (published). Nav space = its frame; every query goes through its map.
var _npc_box: NpcNavCache.NavBox = null
## A box we asked for that is still baking. We keep walking on _npc_box until it lands.
var _npc_box_pending: NpcNavCache.NavBox = null
## Tick counter for _npc_ensure_coverage's slow path (world root, cache, expiry, prefetch).
var _npc_cov_ticks: int = 0
const _NPC_COV_SLOW_EVERY: int = 30
## Safety-net repath period (s) while a valid route is being followed; a lost / exhausted route, a new
## goal or a tile landing in our block that may change the route repaths within half a second (see
## _on_npc_box_baked).
const _NPC_REPATH_S: float = 3.0
## NPCs run their tick every Nth physics step (see _physics_process_impl); `_npc_tick_phase` spreads
## the crowd evenly over the N step slots.
const _NPC_TICK_DIVIDER: int = 2
var _npc_tick_phase: int = randi() % _NPC_TICK_DIVIDER
## Current path, in NAV SPACE, and how far along it we are. Replaces NavigationAgent3D, which cannot be
## used here: it starts every query from its parent's global_position — the very 1e10 coordinate that
## breaks the navigation server's polygon connectivity (see NpcNavCache).
var _npc_path: PackedVector3Array = PackedVector3Array()
var _npc_path_idx: int = 0

## How close (m, measured in the ground plane) the NPC must get to a path waypoint before we move on to
## the next one. Must stay WELL under the clearance the mesh guarantees around geometry: the funnelled
## path hugs an obstacle corner at exactly agent_radius (0.30 m) and the capsule eats 0.265 m of that,
## so a waypoint dropped from 0.5 m away — the old value — aims the NPC at the point PAST the corner
## while it is still short of the corner, and that shortcut chord goes through the wall. This is only
## the fallback anyway: _npc_next_path_point normally advances on the passed-the-waypoint test.
const _NPC_WAYPOINT_REACHED: float = 0.15
## Beyond this ground-plane distance (m) a waypoint is never considered "passed". The passed test uses a
## plane, which extends sideways forever: a body shoved off-route (a player walking into it) must not
## silently skip the corner it still has to walk around.
const _NPC_PASSED_MAX_DIST: float = 1.5
## How far (m) an interior path corner is pushed off the geometry it hugs, see _npc_widen_path_corners.
## Enough to cover the turn overshoot at _NPC_WALK_SPEED / _NPC_TURN_SHARPNESS; it is only ever applied
## where the mesh has the room, so it cannot close a doorway.
const _NPC_CORNER_CLEARANCE: float = 0.35
## How far off the mesh (m) a pushed corner may land before the push is shrunk. One cell plus a little,
## for the closest-point query's own quantisation.
const _NPC_CORNER_ON_MESH_EPS: float = 0.12
## Interior corners widened per repath (the nearest ones): see _npc_widen_path_corners.
const _NPC_WIDEN_MAX_CORNERS: int = 4
## Ground-plane distance to the GOAL under which the NPC counts as arrived (and we notify the brain).
## Deliberately looser than _NPC_WAYPOINT_REACHED: the goal can sit slightly off the navmesh, so the last
## reachable waypoint may stop us a bit short — this must forgive that gap, or arrival never fires.
const _NPC_ARRIVED_DIST: float = 1.5
## NPC ground speed (m/s). Deliberately its OWN value, not player.walk_speed — a player's walk_speed is
## tuned for the owner (5 m/s in the scene) and made NPCs sprint; NPCs walk at this steady pace instead.
const _NPC_WALK_SPEED: float = 2.0
## How sharply the body turns toward the walk direction (exponential smoothing rate, 1/s). ~8 settles a
## 90° turn in about half a second; higher snaps, lower feels like a boat.
const _NPC_TURN_SHARPNESS: float = 8.0
## How long (s) an NPC may make no headway before the recovery ladder escalates one rung. At
## _NPC_WALK_SPEED it covers 5 m in this window, so falling under _NPC_PROGRESS_MIN means it is scraping
## geometry, orbiting a waypoint, or parked against a wall — never just walking slowly.
const _NPC_PROGRESS_WINDOW: float = 2.5
## Ground distance (m) that counts as headway over _NPC_PROGRESS_WINDOW. 1 m in 2.5 s is 20% of walking
## pace: generous enough that squeezing through a doorway is not mistaken for a wedge.
const _NPC_PROGRESS_MIN: float = 1.0
## Radius (m) of the ring the detour rung samples for an intermediate point to route through. Far enough
## to leave the dead end that trapped us, near enough to still be inside the baked coverage.
const _NPC_DETOUR_RADIUS: float = 6.0
## How many directions around the NPC the detour rung samples.
const _NPC_DETOUR_SAMPLES: int = 8
## Of the ring samples that snap onto the mesh, only the few nearest to the goal are path-checked: a
## path query scans the whole block map, and twelve of them per detour was ~40 ms.
const _NPC_DETOUR_PROBES: int = 3
## How long (s) a chosen detour stays the routing target before the NPC goes back to aiming at the real
## goal. A cap, not a schedule: reaching the detour retires it early.
const _NPC_DETOUR_TIMEOUT: float = 10.0
## Furthest the stuck recovery may teleport an NPC onto the navmesh. Kept ~a body width: the snap skips
## collision, so anything beyond "the mesh I'm already standing on" tunnels it through walls.
const _NPC_STUCK_SNAP_MAX: float = 1.5
## Physics layers the navmesh bake and the NPC debug rays treat as solid (world | vehicle | prop).
const _NPC_NAV_COLLISION_MASK: int = NpcNavCache.COLLISION_MASK
## How long (s) a stuck NPC's re-bake request leaves a freshly baked box alone: a box baked less than
## this ago is not what is wedging it, and re-baking it for every stuck NPC in a crowd is a bake storm.
const _NPC_STUCK_REBAKE_MIN_AGE: float = 30.0
## Longest wait (s) between two recovery attempts of an NPC that keeps failing. From the third rung on,
## the wait doubles after every failed attempt (5, 10, 20, 40 s, then this): a detour is 11 nav queries
## at ~0.7 ms each when the target is unreachable, and on 2026-10-01 45 NPCs wedged for good were
## retrying it every 2.5 s — with their empty-path repath every ~0.25 s, the bulk of a 10 ms NPC tick.
const _NPC_STUCK_BACKOFF_MAX: float = 60.0

## One-time spawn init, called by Player._ready() once `player` is wired and both are in the tree.
## Server placement: sit the body at its spawn position and start monitoring detection zones.
## (This is the former dedicated-server branch of Player._ready.)
func setup() -> void:
	player.position = player.spawn_position
	player.connect_area_detect()
	player.update_last_basis()
	# Horizon keeps a player's last properties across a reconnection: one who left carrying came back
	# with "carrying" true and the "drop" prompt, though nothing is in their hands here -- and the
	# prompt, unchanged as seen from here, was never sent again (playtest 2026-11-07: "Drop" stuck on).
	if not player.is_npc and player.hands_item == null:
		player._carry_prompt = ""
		player.server_send_properties_to_client.call_deferred({"carrying": false, "carry_prompt": ""})
		# Same for the hands of one who left in VR (VrHandsSender): none until their headset says.
		player.server_send_properties_to_client.call_deferred({"vr_hands": ""})
	if player.is_npc:
		_npc_trim()
	# Start at the scene's walk speed, so the wheel tier is a real speed from the very first frame
	# (it used to start at 0 as a "never set" marker, which the HUD then displayed as 0.0 m/s).
	_walk_speed_target = player.walk_speed
	# Give the physics collider its OWN capsule so shrinking it for crouch/prone doesn't also shrink the
	# AreaDetector (gravity / seat / zone detection), which shares the scene's capsule resource.
	_collider = player.get_node_or_null("Placeholder_Collider") as CollisionShape3D
	if _collider != null and _collider.shape is CapsuleShape3D:
		_collider.shape = _collider.shape.duplicate()

## Physics-capsule height (m) for a stance. Delegated: Player.stance_height is the single answer,
## shared with the client, which hangs the name tag at that height (see PlayerClient._update_name_tag).
func _stance_height(stance: int) -> float:
	return player.stance_height(stance)

## Shrink/restore the physics capsule for the stance, keeping its bottom (feet) on the ground.
func _apply_stance_collider(stance: int) -> void:
	if _collider == null or not (_collider.shape is CapsuleShape3D):
		return
	var h: float = _stance_height(stance)
	(_collider.shape as CapsuleShape3D).height = h
	_collider.position.y = h * 0.5  # capsule is centered on its node: bottom stays at the body origin

## Standing up (to a TALLER stance) needs clearance: a ray from the current head up to the taller head
## must hit nothing solid overhead, else we stay low (can't stand under a ceiling).
func _has_headroom(target_stance: int) -> bool:
	if _collider == null or not (_collider.shape is CapsuleShape3D):
		return true
	var current_h: float = (_collider.shape as CapsuleShape3D).height
	var target_h: float = _stance_height(target_stance)
	if target_h <= current_h:
		return true
	var up: Vector3 = player.up_direction
	return not _solid_ray(player.global_position + up * current_h, player.global_position + up * (target_h + 0.05))

## The headroom ray and the NPC debug report's, each hit read before the next cast.
static var _ray := ReusableRay.new()


## Whether a solid obstacle (MASK_OBSTACLE) stands between two world points, our own body ignored;
## _ray.hit describes it on true.
func _solid_ray(from_pos: Vector3, to_pos: Vector3) -> bool:
	return _ray.cast(player.get_world_3d().direct_space_state, from_pos, to_pos, Globals.MASK_OBSTACLE,
			[player.get_rid()])

## The posture this server holds, published when it takes the player (Player.server_publish_spawn_state)
## even at its defaults. Stance, floating and seat are replicated only on a CHANGE, and a new body starts
## standing, not floating, on foot: Horizon and the client still held the last session's crouch, EVA or
## driver's seat, the client asked to stand up, the server was standing already and answered nothing —
## stuck crouched. A body handed over seated is re-seated first, and says so.
func spawn_state() -> Dictionary:
	var seat: Node = player._seat_node
	var role: String = "" if not is_instance_valid(seat) \
			else ("driver" if seat.is_driver_seat() else "passenger")
	if is_instance_valid(player.lying_on):
		role = "bed"
	return {"stance": _stance, "floating": player.floating, "thrusting": player.thrusting, "swimming": player.swimming, "seat": role}

## Physics step: apply a pending stance change now that the space state is valid. Standing up to a taller
## stance needs headroom (else we drop the request and stay low). Replicates only on an actual change.
func _process_stance_request() -> void:
	if _swimmer.swims:
		_stance_request = 0  # nothing to crouch on
	if _stance_request == _stance:
		return
	if _stance_height(_stance_request) > _stance_height(_stance) and not _has_headroom(_stance_request):
		_stance_request = _stance  # blocked overhead: drop the stand-up
		return
	_stance = _stance_request
	_apply_stance_collider(_stance)
	player.stance = _stance
	if _stance != 0 and player.hands_item != null:  # crouch/prone can't hold a carried box -> drop it
		_server_drop_carried_item()
	player.server_send_properties_to_client({"stance": _stance})

## True when [param action] may run: it belongs to no dev tool, or its tool is on (DEV_TOOL_OF_ACTION),
## or its tool opens for [param player_roles] where it is off (AdminRoles.opens_dev_tool: an admin's spawn
## wheel, a creator's flight and spawn wheel) and the action is not withheld from them (AdminRoles.withholds).
## [param is_tool_enabled] takes a tool name and answers; the game passes Globals.is_dev_tool_enabled.
static func is_action_allowed(action: String, is_tool_enabled: Callable, player_roles: Variant = null) -> bool:
	var tool: StringName = DEV_TOOL_OF_ACTION.get(action, &"")
	if tool == &"" or bool(is_tool_enabled.call(tool)):
		return true
	var creator_switch_on := bool(is_tool_enabled.call(AdminRoles.CREATOR_SWITCH))
	return AdminRoles.opens_dev_tool(tool, player_roles, creator_switch_on) and not AdminRoles.withholds(action, player_roles)

## True when [param action] may run for a player with [param player_roles]: it is no admin action, or the
## player holds an admin role (ADMIN_ACTIONS).
static func is_admin_action_allowed(action: String, player_roles: Variant) -> bool:
	return not ADMIN_ACTIONS.has(action) or AdminRoles.grants_admin(player_roles)

## Authoritative dispatcher for a client action, called by the network layer through Player (only the
## dedicated server ever receives it). Every branch reads/writes the shared body via `player`.
func server_action_received(data: Dictionary) -> void:
	var action: String = str(data.get("action", ""))
	if not is_action_allowed(action, Globals.is_dev_tool_enabled, player.roles) \
			and not (LdRules.SANDBOX_KEPT_ACTIONS.has(action)
					and LdRules.keeps_in_sandbox(action, player.roles, LdSandbox.holding(player))):
		push_warning("[DevTools] %s asked for '%s', but its dev tool is switched off: refused"
				% [player.client_uuid, action])
		return
	if not is_admin_action_allowed(action, player.roles):
		push_warning("[Admin] %s asked for '%s' without an admin role: refused" % [player.client_uuid, action])
		return
	if LdRules.handles(action):
		# The level designers' sandbox: building is for a level designer standing in it (LdRules).
		if not LdRules.is_allowed(action, player.roles, LdSandbox.holding(player)):
			push_warning("[LevelDesign] %s asked for '%s' without the role or outside the sandbox: refused"
					% [player.client_uuid, action])
			ld_refuse("not_allowed")
			return
		_ld_action(action, data)
		return
	match data["action"]:
		JUMP:
			player.is_jumping = true
			# A jump stands up first: crouched or prone, it used to jump in the crouch and land in it
			# (playtest 2026-11-29). The physics step applies the stand-up (headroom checked) before the
			# jump, and drops the jump if there is no room to stand.
			if _stance != 0 and player.is_on_floor():
				_stance_request = 0
			# Jumping drops what you carry — a jump that HAPPENS, from the ground. Weightless, Space is also
			# strafe_up (the same key), and floating with a load is allowed: going up must not drop it.
			if player.hands_item != null and player.is_on_floor():
				_server_drop_carried_item()
		"sprint":
			_sprint_held = bool(data.get("held", false))  # Shift held: run at sprint_speed
		"thrust_vertical":
			_vertical_thrust = clampf(float(data.get("value", 0.0)), -1.0, 1.0)  # weightless up / down
		"eva_stabilize":
			_stabilizing = bool(data.get("held", false))  # weightless brake
		"thrust_roll":
			_rolling = bool(data.get("held", false))  # EVA roll keys (only heard: see Player.thrusting)
		"stance":
			# Movement stance toggle (0 standing / 1 crouched / 2 prone). Server-authoritative: we set it,
			# cap the speed + resize the collider from it, and replicate so remotes show the pose. We run in
			# _process (the headroom ray needs the physics space state, null here) -> just record the
			# request; the physics step validates + applies it (see _process_stance_request).
			_stance_request = clampi(int(data.get("value", 0)), 0, 2)
		"walk_speed":
			# Mouse-wheel-chosen walk speed (owner intent), clamped to the allowed range.
			_walk_speed_target = clampf(float(data.get("value", player.walk_speed)),
				player.walk_speed_min, player.walk_speed_max)
		"emote":
			_server_play_emote(str(data.get("key", "")))
		"toggle_flashlight":
			# Server-authoritative: flip the state and replicate it so the owner AND other players
			# see the torch (replicated as a state, not the action — a missed event can't desync it).
			player.flashlight.visible = not player.flashlight.visible
			player.server_send_properties_to_client({"flashlight": player.flashlight.visible})
		"torch_uv":
			# The UV mode the owner asks for (a state, not a toggle); switching it on lights the torch too.
			player.torch_uv = bool(data.get("on", false))
			if player.torch_uv:
				player.flashlight.visible = true
			player.apply_torch_mode()
			player.server_send_properties_to_client({"torch_uv": player.torch_uv,
				"flashlight": player.flashlight.visible})
		"datapad":
			# The wrist raised to read the DataPad (or lowered): the state the owner asks for, replicated as
			# a state so every avatar, a late joiner included, holds the same arm up (WristRaise).
			player.datapad_raised = bool(data.get("on", false))
			# The wrist comes up to read it: what was carried in both hands goes down first (playtest
			# 2026-11-09), as a jump or a crouch drops it.
			if player.datapad_raised and player.hands_item != null:
				_server_drop_carried_item()
			player.server_send_properties_to_client({"datapad": player.datapad_raised})
		"god_mode":
			# God mode (dev free-flight): flip the authoritative state; _physics_process then flies
			# the body where the camera looks with no gravity. Zero the velocity so leaving EVA doesn't
			# fling the player. State-replicated (not the event) so a dropped toggle can't desync it.
			# Switched off with its dev tool by the gate at the top (DEV_TOOL_OF_ACTION): movement is
			# server-authoritative, so that refusal, not the client's hidden key, is the check that counts.
			# The state the client asks for ("on"); a bare toggle from an older client flips it.
			cancel_scripted_motion()
			player.god_mode = bool(data.get("on", not player.god_mode))
			player.velocity = Vector3.ZERO
			player.server_send_properties_to_client({"god_mode": player.god_mode})
		"god_mode_speed":
			# The owner's mouse wheel in god mode: the speed it wants, clamped again here (GodMode).
			player.god_mode_speed = GOD_MODE.clamp_speed(float(data.get("value", player.god_mode_speed)))
		"god_mode_land":
			_god_mode_land()
		"screen_state":
			# A 3D screen (mining depot, teleporter, component dispenser) button was pressed. The client
			# NAMES the screen (ScreenTarget.address_of); we find it again and check the
			# player is within reach of it, so a tampered client reaches no screen it is not at.
			var screen: Node3D = ScreenTarget.resolve(_find_deletable_prop(str(data.get("target_uuid", ""))),
					data, player.interact_ray.global_position)
			if screen != null and str(data.get("state", "")) == ScreenLock.STATE:
				ScreenLock.serve(screen, player, data)  # a claim, or the view its holder now sees
			elif screen != null and not ScreenLock.claim(screen, player):
				pass  # another player is using it: theirs until they step away (ScreenLock)
			elif screen != null and MachineBreakdown.of(screen) != null and MachineBreakdown.of(screen).is_broken():
				# Broken down (services ADR 0020): the machine answers nothing but its repair.
				if str(data.get("state", "")) == MachineBreakdown.REPAIR_STATE:
					MachineBreakdown.of(screen).server_repair(player)
			elif screen != null:
				# Hand the ACTOR over when the screen asks for one: WHOSE action this is must never be read
				# from the payload, which the client wrote. Screens that do not care are untouched.
				if screen.has_method("set_screen_actor"):
					screen.set_screen_actor(player)
				screen.update_screen(data)
			else:
				# Not silent: the client showed a screen and sent its button, so a server that cannot find
				# it within reach is a disagreement between the two (or a tampered client).
				push_warning("[Screen] %s pressed '%s' on '%s' but no such screen is within reach"
						% [player.client_uuid, str(data.get("state", "")), str(data.get("screen", ""))])
		"place_name_propose":
			# The discoverer of a place proposes its name (PlaceWatcher). WHO proposes is the player Horizon
			# authenticated, never a field of the payload: only the discoverer's own proposal is taken.
			var agent: Node = NetworkOrchestrator.network_agent
			if agent != null and "discoveries" in agent:
				var refused: String = agent.discoveries.propose(str(player.client_uuid), str(data.get("uuid", "")),
						str(data.get("name", "")))
				if refused != "":
					push_warning("[Discoveries] %s proposed a name for %s: refused, %s"
							% [player.client_uuid, str(data.get("uuid", "")), refused])
		"set_appearance":
			_set_appearance(str(data.get("appearance", "")))
		"crowd_talk":
			# A player asks to talk to a citizen of a village's background crowd: the server checks it against the
			# plan and lends the citizen to a parleur NPC (CrowdBorrowServer). Never from an NPC.
			var agent: Node = NetworkOrchestrator.network_agent
			if not player.is_npc and agent != null and "crowd_borrow" in agent:
				agent.crowd_borrow.talk(player, data)
		"crowd_settle":
			# An NPC stands for a citizen for good (CrowdBorrowServer.settle). Never from a player.
			var agent: Node = NetworkOrchestrator.network_agent
			if player.is_npc and agent != null and "crowd_borrow" in agent:
				agent.crowd_borrow.settle(player, data)
		"update_property":
			# Generic player-property update (tech-debt A): apply the authoritative side-effects we
			# know about, then replicate every property to nearby clients.
			var props: Dictionary = client_writable(data)
			if props.has("tools"):
				if str(props["tools"]) != "" and not player.owns_mining_tool:
					props["tools"] = ""  # no tool to take out: the owner's client is told it stays away
				player.mining_tool.server_set_tool(str(props["tools"]))
			if props.has("head"):
				# Apply on the server too so the interaction ray + carried item follow the gaze
				# (planet only; in 0g the body orientation is used instead).
				player.camera_pivot.rotation.x = float(props["head"])
			if props.has("head_yaw"):
				player.camera_pivot.rotation.y = float(props["head_yaw"])  # seated free-look yaw
			if props.has("eye"):
				_apply_eye(props["eye"])
				props.erase("eye")  # the server's look ray needs it, nobody else does
			if props.has("vr_hands") and not VrHandsCodec.valid(props["vr_hands"]):
				props.erase("vr_hands")  # a VR player's hands are 40 characters or nothing (VrHandsCodec)
			if props.has("vr_hands"):
				_in_vr = str(props["vr_hands"]) != ""
			if props.has("voice_reach"):
				props["voice_reach"] = VoiceReach.valid(props["voice_reach"])
				player.voice_reach = props["voice_reach"]
			if not props.is_empty():
				player.server_send_properties_to_client(props)
		"perforate_rock":
			# Authoritative fracture: cut the targeted rock along the aimed fault.
			var rock = _find_mining_rock(str(data.get("uuid", "")))
			if rock and rock.has_method("server_perforate") and player.owns_mining_tool:
				var hit_local := vector_of(data.get("hit"))
				# The point the client says it drilled, where the server has the rock: within reach of the eye.
				if rock is Node3D and _in_reach((rock as Node3D).to_global(hit_local)):
					rock.server_perforate(hit_local, vector_of(data.get("dir")))
		"perforate_mine_face":
			# Authoritative layer fall: the mine checks the layer, the fault and the reach (MineSite).
			var mine := MineSite.find(str(data.get("uuid", "")))
			if mine == null:
				push_warning("[MineSite] %s perforated a face of mine '%s', not live on this server"
						% [player.client_uuid, str(data.get("uuid", ""))])
			elif player.owns_mining_tool:
				var mh: Dictionary = data.get("hit", {})
				mine.server_perforate_face(player, int(data.get("gallery", -1)), int(data.get("step", -1)),
						Vector3(mh.get("x", 0.0), mh.get("y", 0.0), mh.get("z", 0.0)))
		"delete_prop":
			# Admin cleanup tool (dev tool "zapette", refused at the top while it is off): permanently
			# remove a player-spawned prop.
			var del_type: String = str(data.get("type", ""))
			var del_uuid: String = str(data.get("uuid", ""))
			var deletable := ["miningrock", "box", "mining_depot", "crate_container", "vehicle",
					"vehicle_component", "food", "tool"]
			if del_uuid == "" or not (del_type in deletable):
				print("🗑️ Admin delete refused: type=%s uuid=%s" % [del_type, del_uuid])
			elif NetworkOrchestrator.protected_prop_uuids.has(del_uuid):
				# World infrastructure placed by designers (e.g. a depot in the city): keep it.
				print("🗑️ Admin delete refused: %s is protected world infrastructure" % del_uuid)
			else:
				print("🗑️ Admin delete: %s %s" % [del_type, del_uuid])
				_server_delete_prop(_find_deletable_prop(del_uuid), del_type, del_uuid)
		"spawn_prop":
			# Dev spawn wheel (dev tool "spawn_wheel", refused at the top while it is off, unless the player
			# is an admin — AdminRoles.DEV_TOOLS): the client only
			# NAMES what it wants; we own everything else.
			_spawn_from_catalog(str(data.get("key", "")))
		"kiosk_spawn":
			# The garage's old truck kiosk, which the NPC service's truck routine (drive_to_factory) still
			# presses: the vehicle terminal that took its place, at the same spot, serves the order. The
			# kiosk path the NPC sends no longer exists; the building's terminal is found by its catalogue.
			var terminal: ItemDispenser = ItemDispenser.vehicle_terminal_of(
					_find_deletable_prop(str(data.get("target_uuid", ""))))
			if terminal != null and player.global_position.distance_to(terminal.global_position) <= _KIOSK_RANGE:
				terminal.server_order_first(player)
			else:
				print("[Kiosk] spawn refused: no vehicle terminal in reach of %s" % player.client_uuid)
		"admin_fill_shelves":
			# Admin (refused at the top without an admin role): stock the shelves of the depot we stand in.
			_admin_fill_shelves()
		"admin_village_alarm":
			# Admin: a drill of the storm alarm of the village we stand in (warning, siren, off).
			_admin_village_alarm()
		"admin_spawn_dust_wall":
			# Admin: a dust wall called in upwind of the village we stand in, arriving in ForcedDustWall.LEAD_S.
			_admin_spawn_dust_wall()
		"admin_repair_vehicle":
			# Admin: the nearest vehicle as new (Charpy damage cleared), until field and workshop repairs exist.
			_admin_repair_vehicle()
		"admin_sandblast_vehicle":
			# Admin: the nearest vehicle worn by a storm's sand, from our side (Charpy, layer 10: a test).
			_admin_sandblast_vehicle()
		"drop_tool":
			# The tool out in the hand put down in front of the player (G): the perforator or the wrench.
			if not _server_drop_tool():
				_server_drop_wrench()
		"repair_tool_hold":
			# The wrench taken out or put away (RepairTool): only says what E with nothing aimed does.
			_wrench_out = bool(data.get("out", false)) and player.owns_repair_tool
			player.server_send_properties_to_client({Player.REPAIR_TOOL_OUT_KEY: _wrench_out})  # seen in hand
		"repair_stroke":
			# A stroke of the repair wrench on a vehicle (Charpy, layer 9): checked, then VehicleRepair.mend.
			_repair_stroke(data)
		"admin_charpy_hit":
			# Admin: Charpy's hammer, a blow of a chosen shape and speed on the aimed vehicle (CharpyHammer).
			_admin_charpy_hit(data)
		"stock_ore":
			# Dev spawn wheel (refused at the top while it is off): crates of crushed ore shelved in the depot
			# we stand in, as if delivered.
			_dev_stock_ore()
		"screen_tap":
			# The arm taps a screen (ScreenPoke): an EVENT for the others to see and hear, nothing to
			# validate but its bounds -- within an arm's reach of the body, no faster than a finger.
			var p_data = data.get("p")
			if p_data is Dictionary:
				var p := Vector3(float(p_data.get("x", 0.0)), float(p_data.get("y", 0.0)), float(p_data.get("z", 0.0)))
				var now: int = Time.get_ticks_msec()
				if may_relay_tap(p, now - _last_tap_ms):
					_last_tap_ms = now
					_last_tap_p = p
					_tap_count += 1
					player.server_send_properties_to_client({"action": ScreenPoke.tap_action(_tap_count, p)})
		"reach":
			# A hand goes to what E works (BodyHands): an EVENT for all to see, within the same bounds as a screen tap.
			_relay_reach(_point_in(data))
		"screen_hold":
			# The finger kept on the screen, the button held (ScreenPoke): the same event, the same bounds.
			var held_data = data.get("p")
			if held_data is Dictionary:
				var held_p := Vector3(float(held_data.get("x", 0.0)), float(held_data.get("y", 0.0)),
						float(held_data.get("z", 0.0)))
				var held_now: int = Time.get_ticks_msec()
				if may_relay_tap(held_p, held_now - _last_tap_ms):
					_last_tap_ms = held_now
					_tap_count += 1
					player.server_send_properties_to_client({"action": ScreenPoke.hold_action(_tap_count, held_p)})
		"furniture_use":
			# A door, drawer, lamp or bed of a home: the client names it (building uuid + path inside it),
			# the server checks the player lives there, reaches it and sees it.
			var home: Node = _find_deletable_prop(str(data.get("target_uuid", "")))
			var part: Node = home.get_node_or_null(NodePath(str(data.get("part", "")))) \
					if home != null else null
			var refused: String = "unknown part" if not (part is FurnitureTarget) \
					else ("" if part == player.lying_on else _furniture_refusal(part as FurnitureTarget))
			if refused == "":
				var intrusion: bool = part != player.lying_on and _is_intrusion(part as FurnitureTarget)
				data["intrusion"] = intrusion  # said by the server, whatever the client sent
				(part as FurnitureTarget).server_use(player, data)
				if intrusion:
					# The building, which has an id: the laws take nothing else for an object.
					LawWatch.report(LawWatch.INTRUSION, player.client_uuid, str(data.get("target_uuid", "")),
							player, {"object": intrusion_object(part)})
			else:
				print("🛏️ Furniture use refused for %s: %s (%s)" % [player.client_uuid, refused,
						str(data.get("part", ""))])
		"enter_vehicle":
			var veh = _find_vehicle(str(data.get("target_uuid", "")))
			if veh != null and veh.has_method("server_enter"):
				# The client boards the seat it LOOKS at: within reach and in sight, checked here again —
				# the seat boxes beside the cab used to be a client-side courtesy the server never asked
				# about, so any client could sit in any truck from anywhere.
				var seat_in: Node = veh.find_seat(str(data.get("seat", ""))) if veh.has_method("find_seat") else null
				if seat_in is VehicleSeat and _can_board(seat_in as VehicleSeat):
					veh.server_enter(player, str(data.get("seat", "")))
				if is_instance_valid(player._seat_node):  # enter succeeded (seat free, door open)
					_seat_count += 1
					var role := "driver" if player._seat_node.is_driver_seat() else "passenger"
					# The driver is NOT a passenger to service-mission: it counts a disembark as the
					# end of a passenger transport only for a non-driver seat.
					MissionHeartbeat.on_player_seated(player.client_uuid, role == "driver")
					# `seat` is the STATE, `action` the EVENT, and both ride ONE message so Horizon cannot
					# interleave them. The event is what makes a live observer switch pose now; the state is
					# the only thing a LATER arrival ever reads. `action` is a single field shared by seven
					# event kinds and Horizon keeps just the last, so the seat used to be erased from the
					# snapshot one frame later by server_stow_tools' "stow:<n>" — a seated player was then
					# replicated STANDING to anyone joining or entering the zone afterwards.
					player.server_send_properties_to_client(
						{"action": "seat:%s:%d" % [role, _seat_count], "seat": role}
					)
				else:  # refused (seat occupied / door blocked) -> undo the client optimistic entry
					_seat_count += 1
					player.server_send_properties_to_client({"action": "unseat:%d" % _seat_count, "seat": ""})
		"exit_vehicle":
			var veh_out = _find_vehicle(str(data.get("target_uuid", "")))
			if veh_out != null and veh_out.has_method("server_exit"):
				veh_out.server_exit(player)
				# ANSWER WHAT IS TRUE NOW, not what was asked. server_exit refuses a seat whose door is
				# shut and returns in silence, so the request alone says nothing about the outcome: read
				# the seat again AFTER the call and reply with that. Every request gets an answer, so a
				# confirmation lost on the way is repaired by simply pressing Y again.
				#
				# Announcing "unseat" on a REFUSAL is what locked a player inside a truck on preprod
				# (2026-09-22): the client had stood up on its own, the server still held them seated and
				# parented to the cab, and the reply cemented the split instead of healing it.
				_seat_count += 1
				if not is_instance_valid(player._seat_node):
					# A real disembark: the player asked to get out and is out. This is the ONLY place
					# that is true — GameServer._unseat_for_transfer nulls the same seat on a zone
					# crossing, and feeding that here would end a passenger transport at every border.
					MissionHeartbeat.on_player_dismounted(player.client_uuid)
					player.server_send_properties_to_client({"action": "unseat:%d" % _seat_count, "seat": ""})
				else:
					# Refused (door shut). Re-announce the seat we are STILL in, so a client that believes
					# otherwise — and every observer around it — is put back on the truth.
					var exit_role := "driver" if player._seat_node.is_driver_seat() else "passenger"
					player.server_send_properties_to_client(
						{"action": "seat:%s:%d" % [exit_role, _seat_count], "seat": exit_role}
					)
		"vehicle_input":
			var veh_in = _piloted_vehicle(data)
			if veh_in != null and veh_in.has_method("set_flight_input"):
				# A ship (Spaceship): the same message carries its six axes and the brake (flight_input).
				veh_in.set_flight_input(data)
			elif veh_in != null and veh_in.has_method("set_drive_input"):
				veh_in.set_drive_input(
					float(data.get("throttle", 0.0)),
					float(data.get("steer", 0.0)),
					bool(data.get("brake", false)))
		"reset_vehicle":
			var veh_r = _piloted_vehicle(data)
			if veh_r != null and veh_r.has_method("reset_upright"):
				veh_r.reset_upright()
		"vehicle_handbrake":
			var veh_h = _piloted_vehicle(data)
			if veh_h != null and veh_h.has_method("toggle_handbrake"):
				veh_h.toggle_handbrake()
		"vehicle_limiter":
			# T: speed limiter on/off. The limit itself is kept, so the same one comes back. Exclusive
			# with the cruise control: switching the limiter on switches the cruise off.
			var veh_sl = _piloted_vehicle(data)
			if veh_sl != null and "limiter" in veh_sl:
				veh_sl.limiter.toggle()
				if veh_sl.limiter.enabled:
					veh_sl.cruise.cancel()
		"vehicle_cruise":
			# Ctrl+T: cruise control on at the speed driven, or off. Exclusive with the limiter.
			var veh_cc = _piloted_vehicle(data)
			if veh_cc != null and "cruise" in veh_cc:
				veh_cc.cruise.toggle(veh_cc.forward_speed_kmh())  # signed: no cruise backing up
				if veh_cc.cruise.enabled:
					veh_cc.limiter.enabled = false
		"vehicle_limiter_step":
			# Wheel: one step (5 km/h) up or down of whichever holds the speed -- the cruise control
			# when it is on, else the limiter (on or off alike, so the limit is set before it is used).
			var veh_ss = _piloted_vehicle(data)
			if veh_ss != null and "limiter" in veh_ss:
				var dir: int = int(signf(float(data.get("dir", 0))))
				if veh_ss.cruise.enabled:
					veh_ss.cruise.step(dir)
				else:
					veh_ss.limiter.step(dir)
		"vehicle_screen_mode":
			# F at the cab's switchable screen: offline -> chart -> camera -> offline. Anyone seated in the
			# vehicle, driver or passenger: the screen is the cab's, not the driver's.
			# A dark screen (engine off, battery flat) is not switched: there is nothing on it to change.
			var veh_sm = _boarded_vehicle(data)
			if veh_sm != null and "screen_mode" in veh_sm and veh_sm.screens_powered():
				veh_sm.screen_mode.cycle()
		"vehicle_chart_view":
			# The chart on the cab screen, handled by someone seated: everyone aboard sees that view.
			var veh_cv = _boarded_vehicle(data)
			if veh_cv != null and "chart_view" in veh_cv and data.get("view") is Dictionary:
				veh_cv.chart_view.set_view(data["view"])
		"carry_rotate":
			# Spin the carried object around the vertical by one notch. The crate is pinned to its mount
			# each tick, so the rotation goes into _carry_basis (body-local) rather than the body's own
			# transform. Vector3.UP in that frame IS the player's up_direction (the body is aligned to
			# gravity), so the crate stays upright on a planet.
			var step: float = CARRY_ROTATE_STEP * signf(float(data.get("dir", 1)))
			_rotate_held(Basis(Vector3.UP, step))
		"carry_free_rotate":
			# Hold the middle mouse button and move the mouse to tumble the carried object on all axes, in
			# addition to the wheel's single-axis notch. Yaw about the body's up from mouse X; pitch about
			# its right axis from mouse Y (the camera pivot only pitches, so its right IS the body's), so
			# a drag maps to what the player sees.
			var dxr: float = float(data.get("dx", 0.0)) * CARRY_FREE_ROTATE_GAIN
			var dyr: float = float(data.get("dy", 0.0)) * CARRY_FREE_ROTATE_GAIN
			_rotate_held(Basis(Vector3.UP, dxr) * Basis(Vector3.RIGHT, dyr))
		"vehicle_ignition":
			var veh_i = _piloted_vehicle(data)
			if veh_i != null and veh_i.has_method("toggle_engine"):
				veh_i.toggle_engine()  # at any speed; the vehicle refuses a start with no motor or no charge
		"vehicle_horn":
			var veh_n = _piloted_vehicle(data)
			if veh_n != null and veh_n.has_method("set_horn"):
				veh_n.set_horn(bool(data.get("pressed", false)), bool(data.get("special", false)))
		"vehicle_lights":
			var veh_l = _piloted_vehicle(data)
			if veh_l != null and veh_l.has_method("toggle_headlights"):
				veh_l.toggle_headlights()
		"ship_ramp":
			# The pilot opens or shuts the rear ramp from the seat (it is behind them): pilot only, like the
			# lights. On foot, the ramp is a door handle like any other ("vehicle_door").
			var veh_rp = _piloted_vehicle(data)
			if veh_rp != null and veh_rp.has_method("server_toggle_ramp"):
				veh_rp.server_toggle_ramp()
		"vehicle_door":
			# A door handle is operated on foot by anyone nearby - NOT gated on the driver. Server-
			# authoritative: (1) the box it aimed at must match the player's side (outdoor on foot, indoor
			# when seated in this vehicle), and (2) that box must have a clear sightline (see _can_see).
			var veh_d = _find_vehicle(str(data.get("target_uuid", "")))
			if veh_d != null and veh_d.has_method("server_toggle_door"):
				var handle_d: Node3D = veh_d.get_door_handle(str(data.get("door_id", ""))) \
						if veh_d.has_method("get_door_handle") else null
				var inside_d: bool = veh_d.has_method("is_occupied_by") and veh_d.is_occupied_by(player)
				var claimed_side: String = str(data.get("side", ""))
				var side_ok: bool = claimed_side == "" or claimed_side == ("indoor" if inside_d else "outdoor")
				# On foot the handle is within reach as well as in sight: sight alone has no length, and a door
				# shut from afar locks its occupants in (server_exit refuses behind a shut door).
				var near_d: bool = inside_d or _in_reach(
						handle_d.global_position if handle_d != null else (veh_d as Node3D).global_position,
						REACH_GUARD_M if handle_d != null else VEHICLE_REACH_GUARD_M)
				if side_ok and near_d and (handle_d == null or _can_see(handle_d)):
					var door_id: String = str(data.get("door_id", ""))
					if inside_d:
						veh_d.server_toggle_door(door_id, true)  # from the seat: at once; a jammed door is shoved open
					else:
						# On foot: the reach-out gesture for everyone, and the door moves when the hand gets
						# there -- not the instant the key is pressed, ahead of the arm. What the press asked
						# for is kept: if the wind slams the door meanwhile, the hand does not reopen it.
						_relay_reach(_point_in(data), true)
						var want_open: bool = not veh_d.is_door_open(door_id)
						get_tree().create_timer(DOOR_REACH_S).timeout.connect(func() -> void:
							if is_instance_valid(veh_d) and veh_d.is_door_open(door_id) != want_open:
								veh_d.server_toggle_door(door_id))
		"npc_go_to_position":
			# Server-authoritative: set the NPC's target position (the AI sets it on the Player facade,
			# then this role drives the body toward it). The AI can change it at any time, and the NPC
			# will re-path to it. Only for a player spawned as an NPC (server.gd, from Horizon's
			# object_data): the action itself never makes one, or any client could turn into a bot.
			if player.is_npc:
				# Walking owns the body orientation (_npc_face): drop any pending facing goal.
				player.npc_face_position = null
				var pos: Dictionary = data.get("position", {})
				var ref_uuid = data.get("uuid", null)
				var npc_position = Vector3(pos.get("x", 0.0), pos.get("y", 0.0), pos.get("z", 0.0))
				if ref_uuid == null or str(ref_uuid) == "":
					# No reference given: the position already is in the NPC's own referential.
					player.npc_go_to_position = npc_position
				else:
					# The position is local to the referenced object (a building, a vehicle, ...):
					# rebase it onto the NPC parent's referential so the target and the body share a frame.
					var ref_node := _node_by_uuid(str(ref_uuid))
					if ref_node is Node3D:
						var world_pos: Vector3 = (ref_node as Node3D).global_transform * npc_position
						var npc_parent = player.get_parent()
						player.npc_go_to_position = (npc_parent as Node3D).global_transform.affine_inverse() * world_pos \
								if npc_parent is Node3D else world_pos
					else:
						push_warning("npc_go_to_position: no Node3D found for uuid %s" % str(ref_uuid))
		"npc_face_position":
			# Server-authoritative: pivot the STANDING NPC toward a point. Same payload contract
			# as npc_go_to_position ({uuid, position}: position local to the referenced object).
			# The turn itself runs in _npc_update_face_target — around the body's own up axis, so
			# it stays upright in any gravity frame; the brain sending absolute Euler rotations
			# is exactly what used to lay the body down.
			if player.is_npc:
				var fpos: Dictionary = data.get("position", {})
				var fref = data.get("uuid", null)
				var face_position = Vector3(fpos.get("x", 0.0), fpos.get("y", 0.0), fpos.get("z", 0.0))
				if fref == null or str(fref) == "":
					player.npc_face_position = face_position
				else:
					var fref_node := _node_by_uuid(str(fref))
					if fref_node is Node3D:
						var face_world: Vector3 = (fref_node as Node3D).global_transform * face_position
						var face_parent = player.get_parent()
						player.npc_face_position = (face_parent as Node3D).global_transform.affine_inverse() * face_world \
								if face_parent is Node3D else face_world
					else:
						push_warning("npc_face_position: no Node3D found for uuid %s" % str(fref))
		"npc_arrived_ack":
			# The brain confirms it consumed the arrival notice. npc_arrived is a MERGED property (a
			# state, not an event), so it stays true until cleared — reset it and replicate the clear,
			# otherwise the next journey would start with a stale npc_arrived == true. See
			# _npc_notify_arrived.
			if player.is_npc:
				player.server_send_properties_to_client({"npc_arrived": false})
		"claim_reception":
			# A magasinier PNJ asks to take the reception role at a depot ({uuid: depot}). The depot
			# grants it only when free (atomic on this single-threaded server); the PNJ learns the
			# outcome from the replicated reception_owner property, so no reply is sent here.
			if player.is_npc:
				var depot_uuid = data.get("uuid", null)
				if depot_uuid != null and str(depot_uuid) != "":
					var depot := _node_by_uuid(str(depot_uuid))
					if depot != null and depot.has_method("try_claim_reception"):
						depot.try_claim_reception(player.client_uuid)
					else:
						push_warning("claim_reception: no depot with try_claim_reception for uuid %s" % str(depot_uuid))
		"release_reception":
			# The owning PNJ hands the reception role back (going off-shift, to a meal…). No-op on the
			# depot unless this PNJ is the current owner.
			if player.is_npc:
				var rel_uuid = data.get("uuid", null)
				if rel_uuid != null and str(rel_uuid) != "":
					var rel_depot := _node_by_uuid(str(rel_uuid))
					if rel_depot != null and rel_depot.has_method("release_reception"):
						rel_depot.release_reception(player.client_uuid)
		"dialog":
			# Queue only — _server_update_dialog owns the pacing and the actual send. Player and NPC go through
			# the same check (SayMessage.check); a rejected line is reported to its speaker, never dropped silently.
			var text = data.get("text", null)
			if text != null:
				_server_say(str(text), SayMessage.language_of(data.get("lang", null)), str(data.get("to", "")),
						data.get("shout", false) == true)
		"action":
			print("action key pressed by player")
			if player.hands_item != null:
				if _aims_into_foreign_home():
					# Not into someone else's home: keep it, and set back the client that predicted the drop.
					player.server_send_properties_to_client({"carrying": true})
				elif _warehouse_refuses(_shelf_of_drop()):
					# Nor onto the shelf of a warehouse that buys no more of it (the prompt says why): kept
					# in hand rather than given away for nothing.
					player.server_send_properties_to_client({"carrying": true})
				else:
					# In hands (always solid now): release it (drop / bed-load). Shared with the auto-drop.
					_server_drop_carried_item()
			else:
				# Pick up the carriable the CLIENT aimed at: it sends the uuid under its crosshair, so we
				# grab exactly that one (our own server ray can be a hair off — pitch is throttled). (#124)
				var parent_node = _find_carriable(str(data.get("target_uuid", "")))
				var picked_up := false
				# Somebody else's: said first, taken on the second press only.
				var theft: String = WarehouseDelivery.theft_of(parent_node, player) if parent_node != null else ""
				var steals: bool = theft != "" and _may_reach(parent_node) and _confirmed(str(parent_node.uuid))
				if steals and theft == "warehouse":
					_server_steal(parent_node)
				# Server-authoritative: same gate as the client — grabbable (not already carried) AND a
				# clear line of sight, so a thin wall can't be exploited to grab through it.
				# ... and within reach, on foot: the sight ray has no length and sees whatever nothing hides (a
				# crate on another body, across ground whose collision is not loaded), so sight alone let a
				# client take any carriable it could name.
				var can_grab: bool = _stance == 0 and parent_node != null and parent_node.has_method("interact") \
						and not player.piloting and parent_node is Node3D and _in_reach(_aim_point_of(parent_node)) \
						and not _component_locked(parent_node) \
						and parent_node.interact(player) and not _is_blocked_by_geometry(parent_node) \
						and (theft == "" or steals)
				if can_grab and theft == "vehicle":
					WarehouseDelivery.steal_from_vehicle(parent_node, parent_node.get_parent(), player)
				# A tool is not carried: it goes into the kit (ToolProp), and the client's predicted stow is
				# undone. It is put down with its own key (`drop_tool`), not this one.
				var kit_handled: bool = false
				if can_grab and parent_node is ToolProp:
					kit_handled = _server_take_tool(parent_node)
					can_grab = false
				if kit_handled:
					picked_up = true
					player.server_send_properties_to_client({"carrying": false})
				if can_grab:
					_server_grab(parent_node)
					picked_up = true
				if not picked_up:
					# TEMPORARY (battery carry diagnosis): which gate refused the grab.
					print("[carry] refused target=%s found=%s stance=%d locked=%s interact=%s blocked=%s" % [
						str(data.get("target_uuid", "")), str(parent_node),
						_stance,
						str(parent_node != null and _component_locked(parent_node)),
						str(parent_node != null and parent_node.has_method("interact") and parent_node.interact(player)),
						str(parent_node != null and _is_blocked_by_geometry(parent_node))])
					# Grabbed nothing: tell the owner to undo its optimistic stow (issue #124).
					player.server_send_properties_to_client({"carrying": false})

## SERVER: take [param parent_node] in the player's arms, every check passed.
func _server_grab(parent_node: Node) -> void:
	# If it's secured in a vehicle bed or stored on a shelf, take it out of there first: the
	# carrier frees the load / the slot (retrieval).
	var prev_parent = parent_node.get_parent()
	if prev_parent is Shelf:
		WarehouseDelivery.on_taken(parent_node, prev_parent, player)  # out of the depot's stock
	WarehouseDelivery.note_taken(parent_node, prev_parent, player)
	if prev_parent.has_method("release_cargo"):
		prev_parent.release_cargo(parent_node)
	# A part taken back out of a bay frees it, the same way a crate frees a shelf slot.
	if parent_node.has_meta("component_slot_ref"):
		var fitted_slot = parent_node.get_meta("component_slot_ref")
		parent_node.remove_meta("component_slot_ref")
		if is_instance_valid(fitted_slot) and fitted_slot.vehicle() != null:
			fitted_slot.vehicle().bays.remove(fitted_slot)
	# Mount it RIGIDLY on the body: reparented under the player and pinned at
	# carry_mount_offset, it rides the player through the scene tree instead of being
	# steered there by velocity — no bobbing, no fighting the geometry, and a constant local
	# pose on the wire. Frozen KINEMATIC so it follows a moving parent (a STATIC frozen body
	# gets its world transform rewritten every physics frame instead), and made PHANTOM
	# (layer/mask 0) so a crate held against a wall can't shove its carrier or plough through
	# props. Both restored on drop.
	parent_node.set_meta("pre_carry_layer", parent_node.collision_layer)
	parent_node.set_meta("pre_carry_mask", parent_node.collision_mask)
	parent_node.collision_layer = 0
	parent_node.collision_mask = 0
	parent_node.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	parent_node.freeze = true
	parent_node.linear_velocity = Vector3.ZERO
	parent_node.angular_velocity = Vector3.ZERO
	# Make sure its replication is active: a crate that sat in a bed may have had its
	# _physics_process paused, which would stop PropNet from replicating a later drop.
	parent_node.set_physics_process(true)
	parent_node.server_parent_change(player)
	# Each pickup starts unrotated; the wheel / middle-mouse then accumulate into it.
	_carry_basis = Basis.IDENTITY
	_place = {}  # the first physics tick fills it; nothing stale from the last carry
	_measure_carried(parent_node)
	# Off the ground, with the whole body: turned as little as it takes to hold it square.
	var lifted: String = _begin_crate_gesture(CRATE_GESTURE.LIFT, parent_node)
	if _crate_left_s > 0.0:
		_carry_basis = CRATE_GESTURE.squared(parent_node.basis, CarryPlacement.is_a_box(parent_node))
	parent_node.transform = _carry_mount_transform()
	#  send reparent to client
	parent_node.send_properties_to_client(player.client_uuid)
	player.hands_item = parent_node
	# Generic: mark carriables (e.g. a fault-less ore) as taken so nobody else can grab
	# them while in hands (issue #124).
	if parent_node.has_method("set_carried"):
		parent_node.set_carried(true)
	# Mark as carrying on all clients (perforator stows) (issue #124).
	player.server_send_properties_to_client({"carrying": true} if lifted == "" else {"carrying": true, "action": lifted})


## SERVER: steal [param crate] off the shelf of a warehouse (WarehouseDelivery.steal), then take it if it is still there,
## within reach, and the hands still empty.
func _server_steal(crate: Node) -> void:
	if await WarehouseDelivery.steal(crate, player, func() -> bool: return is_instance_valid(player) \
			and player.is_inside_tree() and player.hands_item == null and _may_reach(crate)):
		_server_grab(crate)


## Whether the player stands within reach and in sight of [param crate], which nobody holds, hands and feet free.
func _may_reach(crate: Node) -> bool:
	return _stance == 0 and not player.piloting and crate.has_method("at_hand") and crate.at_hand(player) \
			and _in_reach(_aim_point_of(crate)) and not _is_blocked_by_geometry(crate)


## Whether the player confirms what they were just warned about ([param what]): true on the second press, within
## CONFIRM_MS of the first.
func _confirmed(what: String) -> bool:
	if _is_asked(what):
		_asked_what = ""
		return true
	_asked_what = what
	_asked_until_ms = Time.get_ticks_msec() + CONFIRM_MS
	_carry_prompt_timer = 0.0  # said at once
	return false


## Whether the player was just asked to confirm [param what].
func _is_asked(what: String) -> bool:
	return _asked_what == what and Time.get_ticks_msec() < _asked_until_ms


## Hand-over from another zone's server: [param item] was in this player's hands there and has
## just been (re)parented under them here. Mount it the way a pickup does — minus the grab checks,
## the other server already made that decision — so the carry keeps working on this side.
func server_adopt_carried(item: Node) -> void:
	if item == null or not (item is RigidBody3D):
		return
	if player.hands_item == item:
		return
	if not item.has_meta("pre_carry_layer"):
		item.set_meta("pre_carry_layer", item.collision_layer)
		item.set_meta("pre_carry_mask", item.collision_mask)
	item.collision_layer = 0
	item.collision_mask = 0
	item.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	item.freeze = true
	item.linear_velocity = Vector3.ZERO
	item.angular_velocity = Vector3.ZERO
	item.set_physics_process(true)
	_carry_basis = Basis.IDENTITY
	_place = {}
	_measure_carried(item)
	item.transform = _carry_mount_transform()
	if item.has_method("send_properties_to_client"):
		item.send_properties_to_client(player.client_uuid)
	player.hands_item = item
	if item.has_method("set_carried"):
		item.set_carried(true)
	player.server_send_properties_to_client({"carrying": true})
	print("[zone] player %s carries %s again after the hand-over" % [player.client_uuid, item.uuid if "uuid" in item else item.name])

## Find a spawned mining rock by its uuid (server-side).
## Walk up from a raycast hit to the vehicle node it belongs to (group "vehicle"), else null.
## The vehicle an action targets, but ONLY when this player is the one driving it: every driving
## control (pedals, horn, lights, limiter…) is the pilot's alone. null otherwise.
func _piloted_vehicle(data: Dictionary) -> Node:
	var veh = _find_vehicle(str(data.get("target_uuid", "")))
	if veh != null and veh._pilot == player:
		return veh
	return null

## The vehicle an action targets, but ONLY when this player sits in it (any seat): what the cab
## offers everyone aboard, its screens. null otherwise.
func _boarded_vehicle(data: Dictionary) -> Node:
	var veh = _find_vehicle(str(data.get("target_uuid", "")))
	var seat: Node = player._seat_node
	if veh != null and is_instance_valid(seat) and seat.has_method("vehicle") and seat.vehicle() == veh:
		return veh
	return null

func _find_vehicle(target_uuid: String) -> Node:
	if target_uuid == "":
		return null
	for v in get_tree().get_nodes_in_group("vehicle"):
		if "uuid" in v and str(v.uuid) == target_uuid:
			return v
	return null

func _find_mining_rock(rock_uuid: String) -> Node:
	if rock_uuid == "":
		return null
	for r in get_tree().get_nodes_in_group("miningrock"):
		if "uuid" in r and str(r.uuid) == rock_uuid:
			return r
	return null

## Find a player-spawned prop by uuid for the admin cleanup tool (server-side). Looks in the
## prop registry (any type) first, then the "carriable" group (rocks/boxes), so it works
## regardless of how the prop was registered.
func _find_deletable_prop(target_uuid: String) -> Node:
	if target_uuid == "":
		return null
	for ptype in NetworkOrchestrator.props_list.keys():
		if NetworkOrchestrator.props_list[ptype].has(target_uuid):
			var n = NetworkOrchestrator.props_list[ptype][target_uuid]
			if is_instance_valid(n):
				return n
	for n in get_tree().get_nodes_in_group("carriable"):
		if "uuid" in n and str(n.uuid) == target_uuid:
			return n
	# Fallback: scan the tree for ANY node carrying this uuid (depots / persisted props that
	# aren't in props_list nor the carriable group). The node has a collision body, so it IS
	# in the tree -> we find it and can free it (otherwise its collision lingers as a ghost).
	return _find_node_by_uuid(get_tree().get_root(), target_uuid)

# ------------------------------------------------------------------------------
# Dev spawn wheel (key T) — SERVER-AUTHORITATIVE. The client only sends a catalogue key; the scene,
# the object type, the celestial frame and the placement are all decided here.
# ------------------------------------------------------------------------------
## A wheel key arrived. Validate it against the catalogue and QUEUE it: placing a prop needs a ground
## raycast, and the physics space can only be queried during the physics step (this runs on a network
## message, outside it). _flush_spawn_queue does the work on the next tick.
func _spawn_from_catalog(key: String) -> void:
	if SpawnCatalog.entry(key).is_empty():
		print("🌱 Spawn refused: unknown catalogue key '%s'" % key)  # a tampered / stale client
		return
	_spawn_queue.append(key)

## Spawn everything the wheel asked for since the last tick (we are inside the physics step here).
func _flush_spawn_queue() -> void:
	while not _spawn_queue.is_empty():
		_spawn_prop(_spawn_queue.pop_front())

## Place ONE catalogue prop in front of the player and hand it to the network.
##
## The whole placement is computed in WORLD space (global_position, global_basis, up_direction — the
## server's own vectors) and converted to the parent's frame ONCE, at the end. Mixing a LOCAL position
## with WORLD axes — what the old client-side code did — silently skews the result as soon as the
## parent frame is rotated, which the planet/city always is.
func _spawn_prop(key: String) -> void:
	var entry: Dictionary = SpawnCatalog.entry(key)
	if entry.is_empty():
		return
	var forward: Vector3 = -player.global_basis.z  # where the player faces, in world space
	var aim: Vector3 = player.global_position + forward * float(entry["distance"])
	var spawn_world: Vector3 = aim
	var basis: Basis = player.global_basis
	# On a planet: drop the prop ON the ground, standing up along the local vertical. In zero g there
	# is no ground and no vertical: leave it floating in front of the eyes, facing as we do.
	var gravity_area: Node3D = player.get_current_gravity_parent()
	if gravity_area != null:
		var up: Vector3 = player.up_direction
		var ignore: Array[RID] = [player.get_rid()]  # don't let our own body catch the ray
		var ground: Variant = PropSpawn.ground_point(
				player.get_world_3d().direct_space_state, aim, up, GROUND_SEARCH, ignore)
		if ground != null:
			spawn_world = (ground as Vector3) + up * float(entry["origin_height"])
		else:
			# Nothing under the crosshair (a hole, a cliff edge): keep the prop at our own height
			# rather than dropping it into the void.
			spawn_world = aim + up * float(entry["origin_height"])
		basis = Globals.align_with_y(Transform3D(player.global_basis, Vector3.ZERO), up).basis
	# Express the placement in the frame of the planet/city we stand on: a prop left in world
	# coordinates is pinned in space while its planet moves away at ~3e10 (it drifts out of sight).
	var net_parent: Node = PropSpawn.find_net_parent(player)
	var local_pos: Vector3 = PropSpawn.to_parent_local(net_parent, spawn_world)
	var local_rot: Vector3 = _to_parent_rotation(net_parent, basis)
	var data := {
		"type": str(entry["type"]),
		"uuid": UUID_UTIL.v4(),
		"position": {"x": local_pos.x, "y": local_pos.y, "z": local_pos.z},
		"rotation": {"x": local_rot.x, "y": local_rot.y, "z": local_rot.z},
		"scenename": str(entry["scene"]).trim_prefix("res://"),
		"parent_id": PropSpawn.net_parent_uuid(net_parent),
	}
	# A full test crate of the ore chain: its goods are minted to the player, as the Crusher would.
	var content := SpawnCatalog.test_crate(entry, str(player.client_uuid), str(player.name))
	if not content.is_empty():
		data["content"] = content
		MissionHeartbeat.credit_mined(str(player.client_uuid), CrateContent.good_type(content), int(content["units"]))
	NetworkOrchestrator.spawn_prop_authoritative(data)
	print("🌱 Spawn '%s' (%s) for %s" % [key, entry["type"], player.client_uuid])

## Dev spawn wheel: stock the cargo depot nearest the player with crates of crushed gold, shelved as if
## delivered (CargoDepot.server_stock_ore): something for a transport mission to load (playtest 2026-11-08).
func _dev_stock_ore() -> void:
	var depot: Node3D = _admin_depot()
	if depot == null:
		print("[Admin] %s: no cargo depot within %d m to stock" % [player.client_uuid, int(_ADMIN_DEPOT_RANGE)])
		return
	var count: int = await depot.server_stock_ore(SpawnCatalog.STOCK_CRATES)
	print("[Dev] %s stocked %s: %d crates of crushed ore" % [player.client_uuid, depot.name, count])


## The cargo depot nearest the player within _ADMIN_DEPOT_RANGE, in their world; null when none.
func _admin_depot() -> Node3D:
	var depot: Node3D = null
	var best_d := _ADMIN_DEPOT_RANGE * _ADMIN_DEPOT_RANGE
	for node in get_tree().get_nodes_in_group("cargo_depots"):
		if not (node is Node3D) or not node.has_method("server_fill_shelves") \
				or (node as Node3D).get_world_3d() != player.get_world_3d():
			continue
		var d: float = (node as Node3D).global_position.distance_squared_to(player.global_position)
		if d < best_d:
			best_d = d
			depot = node
	return depot


## Admin: fill the shelves of the cargo depot nearest the player (within _ADMIN_DEPOT_RANGE) with hauling
## boxes, a random number of free slots per shelf (CargoDepot.server_fill_shelves).
func _admin_fill_shelves() -> void:
	var depot: Node3D = _admin_depot()
	if depot == null:
		print("[Admin] %s: no cargo depot within %d m to fill" % [player.client_uuid, int(_ADMIN_DEPOT_RANGE)])
		return
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var count: int = depot.server_fill_shelves(rng)
	print("[Admin] %s filled the shelves of %s: %d hauling boxes" % [player.client_uuid, depot.name, count])


## The village the player stands in (poi_villages.gd: its holds()), the nearest when two overlap, in their
## world; null when none.
func _admin_village() -> Node3D:
	var village: Node3D = null
	var best_d := INF
	for node in get_tree().get_nodes_in_group(&"poi_villages"):
		if not (node is Node3D) or not node.has_method("holds") or (node as Node3D).get_world_3d() != player.get_world_3d() \
				or not node.holds(player.global_position):
			continue
		var d: float = (node as Node3D).global_position.distance_squared_to(player.global_position)
		if d < best_d:
			best_d = d
			village = node
	return village


## Admin: a drill of the storm alarm of the village the player stands in, through the normal replication
## (poi_villages.server_alarm_drill).
func _admin_village_alarm() -> void:
	var village: Node3D = _admin_village()
	if village == null:
		print("[Admin] %s: in no village, no alarm to drill" % player.client_uuid)
		return
	village.server_alarm_drill()
	print("[Admin] %s drills the storm alarm of %s" % [player.client_uuid, village.name])


## Admin: the vehicle nearest the player (within _ADMIN_REPAIR_RANGE, in their world) as new: every zone
## at full health, no dent (vehicle.server_repair, replicated and stored like any change of its state).
func _admin_repair_vehicle() -> void:
	var target := _admin_nearest_damageable("repair")
	if target != null:
		CharpyWatch.receiver(target).server_repair()
		print("[Admin] %s repaired %s" % [player.client_uuid, target.name])


## Admin: the vehicle nearest the player worn by _ADMIN_SAND_STEP more of a storm's sand, blowing from the
## player's side (as CharpyWeathering would, without waiting for a storm).
func _admin_sandblast_vehicle() -> void:
	var target := _admin_nearest_damageable("sandblast")
	if target != null:
		var taker := CharpyWatch.receiver(target)
		taker.charpy_weather(_ADMIN_SAND_STEP, target.to_local(player.global_position).normalized())
		print("[Admin] %s sandblasted %s: %d %%" % [player.client_uuid, target.name,
				roundi(float(taker.damage.sand()) * 100.0)])


## The damageable body (a vehicle, a prop with a CharpyBody) nearest the player within _ADMIN_REPAIR_RANGE,
## in their world; null (and a log line saying what for: [param what]) when there is none.
func _admin_nearest_damageable(what: String) -> Node3D:
	var found: Node3D = null
	var best_d := _ADMIN_REPAIR_RANGE * _ADMIN_REPAIR_RANGE
	for node in CharpyBody.all_in(get_tree()):
		if node.get_world_3d() != player.get_world_3d():
			continue
		var d: float = node.global_position.distance_squared_to(player.global_position)
		if d < best_d:
			best_d = d
			found = node
	if found == null:
		print("[Admin] %s: nothing damageable within %d m to %s" % [player.client_uuid, int(_ADMIN_REPAIR_RANGE),
				what])
	return found


## The damageable body (CharpyBody.all_in) of network [param uuid] in this server, or null.
func _charpy_target_by_uuid(uuid: String) -> Node3D:
	if uuid == "":
		return null
	for node in CharpyBody.all_in(get_tree()):
		if CharpyBody.uuid_of(node) == uuid:
			return node
	return null


## Admin: Charpy's hammer (CharpyHammerTool). The client names the vehicle, the shape, the speed, and the
## point, outward normal and look in the vehicle's frame; we check each, make the blow (CharpyHammer) and
## hand it to the vehicle as CharpyWatch would -- dents, sound, doors and lamps follow, replicated and stored.
func _admin_charpy_hit(data: Dictionary) -> void:
	var vehicle := _charpy_target_by_uuid(str(data.get("uuid", "")))
	var shape := str(data.get("shape", ""))
	var p := _vec_of(data.get("p"))
	var n := _vec_of(data.get("n"))
	var d := _vec_of(data.get("d"))
	if vehicle == null or vehicle.get_world_3d() != player.get_world_3d() \
			or vehicle.global_position.distance_to(player.global_position) > _ADMIN_HAMMER_RANGE:
		print("[Admin] %s: hammer refused, nothing damageable of that uuid in reach" % player.client_uuid)
		return
	if not CharpyHammer.SHAPES.has(shape) or p.length() > _ADMIN_HAMMER_POINT_M or n.length_squared() < 1e-6:
		print("[Admin] %s: hammer refused, shape '%s' point %s" % [player.client_uuid, shape, str(p)])
		return
	var kmh := clampf(float(data.get("kmh", 0.0)), CharpyHammer.MIN_KMH, CharpyHammer.MAX_KMH)
	var basis := vehicle.global_transform.basis
	var impact := CharpyHammer.impact_of(vehicle, shape, kmh, vehicle.to_global(p), basis * n, basis * d)
	CharpyWatch.receiver(vehicle).charpy_impact(impact)
	InfraDamages.after_blow(vehicle, "")  # an admin's blow: reported, nobody fined
	print("[Admin] %s: hammer %s at %d km/h on %s (%.0f kJ)" % [player.client_uuid, shape, roundi(kmh),
			vehicle.name, float(impact.energy_j) / 1000.0])


## A stroke of the repair wrench (RepairTool) on a damageable body (a vehicle, a prop with a CharpyBody): the
## player owns one, the body is in this world, the point (its frame) on it and within VehicleRepair.REACH_M of
## the player, no faster than STROKE_S. Back to the wrench's ceiling, ARES Infra hears of it (InfraDamages).
func _repair_stroke(data: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	if not player.owns_repair_tool or now - _last_stroke_ms < int(VehicleRepair.STROKE_S * 1000.0) - 50:
		return
	if is_instance_valid(player._seat_node):  # seated: the wrench does not reach out of the cab
		return
	var target := _charpy_target_by_uuid(str(data.get("uuid", "")))
	if target == null or target.get_world_3d() != player.get_world_3d():
		return
	var p := _vec_of(data.get("p"))
	if p.length() > _ADMIN_HAMMER_POINT_M \
			or target.to_global(p).distance_to(player.global_position) > VehicleRepair.REACH_M + 0.5:
		return
	_last_stroke_ms = now
	if VehicleRepair.mend_target(target, p):
		print("[Repair] %s: a stroke on %s (worst part %d %%)" % [player.client_uuid, target.name,
				roundi(CharpyHealth.of(target) * 100.0)])
		InfraDamages.note_mended(target, player.client_uuid)


## {x, y, z} from a client as a Vector3 (zero when it is anything else).
static func _vec_of(value: Variant) -> Vector3:
	if not (value is Dictionary):
		return Vector3.ZERO
	return Vector3(float(value.get("x", 0.0)), float(value.get("y", 0.0)), float(value.get("z", 0.0)))


## Admin: a dust wall called in upwind of the village the player stands in (poi_villages.server_call_dust_wall),
## coming from where they look in a calm.
func _admin_spawn_dust_wall() -> void:
	var village: Node3D = _admin_village()
	if village == null:
		print("[Admin] %s: in no village, no dust wall called in" % player.client_uuid)
		return
	if village.server_call_dust_wall(-player.global_basis.z):
		print("[Admin] %s called a dust wall on %s" % [player.client_uuid, village.name])
	else:
		print("[Admin] %s: no weather over %s, no dust wall" % [player.client_uuid, village.name])

## A WORLD orientation expressed in the parent's frame, as the euler angles the network carries.
func _to_parent_rotation(net_parent: Node, world_basis: Basis) -> Vector3:
	if net_parent is Node3D:
		var parent_basis: Basis = (net_parent as Node3D).global_basis
		return (parent_basis.inverse() * world_basis).orthonormalized().get_euler()
	return world_basis.orthonormalized().get_euler()

## uuid -> node found by a tree walk, shared by every PlayerServer: the NPC brain names the same few
## buildings for all its NPCs. Entries are re-checked on read (freed or out of the tree = walk again).
static var _uuid_walk_cache: Dictionary = {}

## The node (spatial host) carrying [param target_uuid] on this server, or null.
func _node_by_uuid(target_uuid: String) -> Node:
	return node_by_uuid(get_tree().get_root(), NetworkOrchestrator.network_agent, target_uuid)

## [method _node_by_uuid] with its sources given: [param server]'s `props_list` (type -> uuid -> node,
## every object Horizon materialised here) first, then the walk cache, and only then a walk from
## [param root]. The walk alone cost 5 ms per call at 41 000 nodes (200 NPCs), paid by every
## npc_go_to_position the brain sends: 290 ms of each second on preprod.
static func node_by_uuid(root: Node, server: Object, target_uuid: String) -> Node:
	if target_uuid == "":
		return null
	if server != null and "props_list" in server:
		for ptype in server.props_list:
			var indexed = server.props_list[ptype].get(target_uuid)
			if is_instance_valid(indexed) and indexed is Node and (indexed as Node).is_inside_tree():
				return indexed
	var cached = _uuid_walk_cache.get(target_uuid)
	if is_instance_valid(cached) and (cached as Node).is_inside_tree():
		return cached
	var found: Node = _find_node_by_uuid(root, target_uuid)
	if found != null:
		_uuid_walk_cache[target_uuid] = found
	else:
		_uuid_walk_cache.erase(target_uuid)
	return found

## Recursive search for a node whose `uuid` matches (server-side helper). Walks the whole subtree:
## prefer [method _node_by_uuid].
static func _find_node_by_uuid(node: Node, target_uuid: String) -> Node:
	if "uuid" in node and str(node.uuid) == target_uuid:
		# The uuid now lives on the PropSync component (a plain Node); callers
		# want the spatial host, so hop to its Node3D parent.
		if node is PropSync:
			return node.get_parent()
		return node
	for child in node.get_children():
		var found: Node = _find_node_by_uuid(child, target_uuid)
		if found != null:
			return found
	return null

## Remove a networked prop for good: free the node (its collision body) AND tell Horizon to drop it
## from the GORC and the database. Both are needed: queue_free alone may not replicate the delete, and
## the GORC delete alone leaves a collision ghost. [param prop] may be null (not held here, e.g. only in
## the database): Horizon is told all the same.
func _server_delete_prop(prop: Node, type: String, uuid: String) -> void:
	if prop != null and is_instance_valid(prop):
		_reparent_children_of_prop(prop)
		prop.queue_free()
	if NetworkOrchestrator.network_agent.has_method("_on_prop_delete"):
		NetworkOrchestrator.network_agent._on_prop_delete(uuid, type)


## SERVER: delete [param prop] (no child props: a loose wheel) once [param delay_s] has passed, so the updates
## queued for it reach the clients first. Held by its uuid and a weak reference, never by this player, who may
## leave before the timer runs.
static func _delete_prop_later(prop: Node, type: String, delay_s: float) -> void:
	var uuid := str(prop.uuid)
	var prop_ref: WeakRef = weakref(prop)
	prop.get_tree().create_timer(delay_s, false).timeout.connect(func() -> void:
		var node := prop_ref.get_ref() as Node
		if node != null:
			node.queue_free()
		if NetworkOrchestrator.network_agent.has_method("_on_prop_delete"):
			NetworkOrchestrator.network_agent._on_prop_delete(uuid, type))


## SERVER: a refitted loose wheel waiting to be deleted sits still on its hub, touching nothing (it lies inside
## the wheel well) and taken by nobody (still marked carried).
static func _park_refitted_wheel(wheel: RigidBody3D) -> void:
	wheel.collision_layer = 0
	wheel.collision_mask = 0
	wheel.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	wheel.freeze = true
	wheel.linear_velocity = Vector3.ZERO
	wheel.angular_velocity = Vector3.ZERO
	if wheel.has_method("set_carried"):
		wheel.set_carried(true)


## A part its bay will not give back right now (VehicleComponentBays.removal_refused): any part, while
## the engine runs. Checked before interact(), which would mark it carried.
func _component_locked(part: Node) -> bool:
	if not part.has_meta("component_slot_ref"):
		return false
	var slot = part.get_meta("component_slot_ref")
	return is_instance_valid(slot) and slot.vehicle() != null and slot.vehicle().bays.removal_refused(slot) != ""

## Find a carriable (group "carriable") by its uuid (server-side). Used to pick up
## exactly the object the client aimed at. (#124)
func _find_carriable(target_uuid: String) -> Node:
	if target_uuid == "":
		return null
	for n in get_tree().get_nodes_in_group("carriable"):
		if "uuid" in n and str(n.uuid) == target_uuid:
			return n
	return null

func _reparent_children_of_prop(prop: Node) -> void:
	if prop == null or not is_instance_valid(prop):
		return
	var parent = prop.get_parent()
	for child in prop.get_children():
		if is_instance_valid(child):
			if child.has_method("client_parent_change"):
				child.server_parent_change(parent)
			elif child.has_method("_safe_reparent_and_sync"):
				child._safe_reparent_and_sync(parent)
			else:
				print("WARNING: child %s of prop %s has no client_parent_change method" % [child.name, prop.name])


## Server physics tick — applies replicated input, gravity, carry float + throttled carry prompt, then
## replicates the position. Runs on THIS role's own child node, so the engine calls it only on the
## dedicated server. Reads/writes the shared body through `player`; carry/LOS helpers still live on the
## Player facade for now (2d) and are reached via `player.`.
func _physics_process(delta: float) -> void:
	if not PropNet.prof_on:
		_physics_process_impl(delta)
		return
	var _t0: int = Time.get_ticks_usec()
	_physics_process_impl(delta)
	PropNet.prof_player_usec += Time.get_ticks_usec() - _t0
	PropNet.prof_player_calls += 1

func _physics_process_impl(delta: float) -> void:
	var _tp: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	_flush_spawn_queue()  # the wheel's spawns wait for the physics step: they need a ground raycast
	_process_stance_request()  # apply a queued crouch/stand here: the headroom ray needs the space state
	if _led != null and not _may_be_led():
		_end_led_walk(false)  # seated, in bed, weightless, swimming, flying: what the body does now tells everyone it is over
	if player.is_jumping and _stance != 0:
		player.is_jumping = false  # crouched under something: the stand-up was refused, so is the jump
	_server_update_carried_item(delta)
	if not player.is_npc:
		# The E-prompt only exists for a human owner's HUD; for an NPC it would still cost a forced
		# raycast every 0.1 s per NPC (measured hot with many NPCs), replicated to nobody.
		_server_update_carry_prompt(delta)
	if PropNet.prof_on:
		PropNet.prof_p_pre_usec += Time.get_ticks_usec() - _tp
	_server_update_frame(delta)  # before every early-return below: EVA is exactly who leaves
	_watch_ground_on_reparent()
	if _hold_until_ground(delta):
		return  # nothing under us yet: hold still rather than fall through
	if _vault_cooldown > 0.0:
		_vault_cooldown = maxf(0.0, _vault_cooldown - delta)
	if _vaulting:
		_server_update_vault(delta)  # a climb is in progress: it owns the body until it lands
		return
	if _stepping:
		_server_update_step(delta)  # a smooth step-up glide is in progress
		return
	# Before the seat / NPC early-returns below: an NPC returns out of this function, and an NPC is
	# precisely who does the talking.
	_say_since_last += delta
	_server_update_dialog(delta)
	if is_instance_valid(player.lying_on):
		# Lying on a bed: the body on its lie point, the lay clip lays it down (BedSpot).
		player._ride_bed(player.lying_on)
		player.new_input_from_server = false
		player.emit_move()
		return
	if player.piloting and is_instance_valid(player._seat_node):
		# Seated in a vehicle: ride its seat. Server-authoritative; the emitted position replicates so
		# the player follows the vehicle (camera rides too).
		player._ride_seat(player._seat_node)
		_replicate_thrusting(false)  # seated: the vehicle moves us, not our thrusters
		_swimmer.leave()
		_replicate_swimming(0)
		player.new_input_from_server = false
		player.emit_move()
		return

	# NPC: server-driven pathfinding replaces client input. Runs in its own branch because an NPC never
	# sets new_input_from_server (that flag only fires for real replicated client input).
	if player.is_npc:
		# NPCs tick at 60 / _NPC_TICK_DIVIDER Hz, interleaved so each physics step carries the same
		# share of the crowd. Measured with 47 NPCs: the full 60 Hz NPC tick was 10.7 ms of a 16.7 ms
		# physics step (move_and_slide 4.8, replication 1.5, gravity/orientation 1.1...) and the step
		# overran, which locks the server into 8 catch-up steps per frame — the 5 fps. Half the ticks
		# is the same walk (velocity scaled for move_and_slide, see _npc_move_and_slide) at half the cost.
		if (Engine.get_physics_frames() + _npc_tick_phase) % _NPC_TICK_DIVIDER != 0:
			return
		var _tn: int = Time.get_ticks_usec() if PropNet.prof_on else 0
		_npc_physics_process(delta * float(_NPC_TICK_DIVIDER))
		if PropNet.prof_on:
			PropNet.prof_npc_usec += Time.get_ticks_usec() - _tn
			PropNet.prof_npc_calls += 1
		return

	if player.new_input_from_server:
		player.input_direction = player.input_from_server["input_direction"]
		_apply_client_rotation(player.input_from_server["rotation"], player.input_from_server["frame"])
		if player.piloting:
			player.input_direction = Vector2.ZERO  # seated in a vehicle: no walking
	if _crate_eye_s > 0.0:
		_server_watch_crate_gesture(delta)
	if _led != null:
		_server_update_led_walk(delta)  # it holds the walk key, over whatever the owner sends

	if player.god_mode:
		# God mode (dev free-flight): fly the body where the camera looks, gravity off, collision off.
		# Skips the whole walk/gravity/idle-sleep path below, then replicates like the normal tick.
		_replicate_floating(true)
		_replicate_thrusting(false)  # dev flight, not EVA: no thrusters
		_swimmer.leave()
		_replicate_swimming(0)
		_server_god_mode_move(delta)
		player.new_input_from_server = false
		player.emit_move()
		return

	# Server-side "sleep" for settled players: once quasi-still for ~0.5 s, run the full move_and_slide
	# only every 10th tick (6 Hz keeps the floor contact honest). Any input/velocity resets the counter,
	# and so does a floor that goes somewhere (a wreck afloat): it is move_and_slide that takes us along.
	if not player.new_input_from_server and player.input_direction == Vector2.ZERO \
			and player.is_on_floor() and player.velocity.length_squared() < 0.0001 \
			and player.get_platform_velocity().length_squared() < 0.0001:
		_idle_settled_ticks += 1
		if _idle_settled_ticks > 30 and (_idle_settled_ticks % 10) != 0:
			return
	else:
		_idle_settled_ticks = 0

	var parent_gravity_area: Area3D = player.get_current_gravity_parent()
	_weightless_time = 0.0 if parent_gravity_area != null else _weightless_time + delta
	_replicate_floating(_weightless_time >= player.ZERO_G_GRACE)

	if parent_gravity_area:
		if parent_gravity_area.gravity_point:
			player.up_direction = parent_gravity_area.global_position.direction_to(player.global_position)
		else:
			player.up_direction = parent_gravity_area.global_basis.y
		player.gravity = player._compute_gravity(parent_gravity_area)
		player.motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	else:
		# 0g movement
		player.gravity = 0.0
		player.camera_pivot.rotation.x = 0
		player.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
		var dir = Vector3(player.input_direction.x, 0, player.input_direction.y)
		player.player_thruster_force = 10
		player.velocity += player.global_basis * dir * player.player_thruster_force * delta
		# strafe_up / strafe_down: along the body's OWN up, which is whatever way it floats.
		player.velocity += player.global_basis.y * _vertical_thrust * player.float_vertical_thrust * delta
		# Beside a station, the orbit we share with it keeps acting: higher drifts behind, lower ahead
		# (Clohessy-Wiltshire, OrbitalStation.relative_acceleration). Nothing to add elsewhere: no station,
		# no orbit modelled.
		var station: OrbitalStation = OrbitalStation.of(player)
		if station != null:
			player.velocity += station.relative_acceleration(player.global_position, player.velocity) * delta
		# No drag: there is no air up here, and a hidden brake (it used to be x0.98 a tick, 70 % of the speed
		# gone every second) erased that orbital drift. You keep your speed until you push against it —
		# which is what the brake does: the thrusters fire against the motion, with their usual authority,
		# until you are still RELATIVE TO YOUR FRAME (the station, when beside one: station-keeping).
		if _stabilizing:
			player.velocity = player.velocity.move_toward(Vector3.ZERO, player.player_thruster_force * delta)
	# On the debounced `floating`, not the raw lack of a gravity area: a reparent drops every area for a
	# tick or two, and a player walking through one (a lift, a truck bed) blipped a hiss for everyone.
	_replicate_thrusting(player.floating and eva_thrusting(
			player.input_direction, _vertical_thrust, _rolling, _stabilizing, player.velocity.length()))

	var move_direction = (player.global_transform.basis * Vector3(player.input_direction.x, 0, player.input_direction.y)).normalized()

	# Vault / climb: the PLAYER asks for it, by pressing jump while walking into a low obstacle or a
	# ledge. It used to fire on its own, which took the choice away -- you could not walk up to a crate
	# without being hoisted onto it. Space against nothing still jumps: the request is only spent on a
	# climb when the probe finds something to climb.
	# Server-authoritative; runs before the jump/gravity/move so the normal step never fights the slide.
	var _tv: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	if parent_gravity_area:
		_swimmer.update(player, delta)
	else:
		_swimmer.leave()
	var _vault_started: bool = (player.is_on_floor() or _swimmer.swims) and player.is_jumping and _try_start_vault()
	if PropNet.prof_on:
		PropNet.prof_p_vault_usec += Time.get_ticks_usec() - _tv
	if _vault_started:
		_swimmer.leave()
		_replicate_swimming(0)
		_server_update_vault(delta)
		return

	# Owner-driven gait: sprint (Shift held) or the mouse-wheel-chosen walk speed (Player.gait_speed,
	# the same rule the owner's animation follows from its keys).
	var speed: float = player.gait_speed(_sprint_held, _walk_speed_target, _stance, player.hands_item != null)
	if _led != null:
		speed = _led.speed
	# A storm's wind along the ground: zero in ordinary weather, indoors and in orbit.
	var wind: Vector3 = _wind.update(player, delta).slide(player.up_direction) if parent_gravity_area else Vector3.ZERO

	# GDD: no air control. Only the grounded branch below steers the horizontal velocity; once airborne
	# we leave it alone, so a jump carries the run-up momentum and its distance follows the take-off
	# speed. The airborne case used to ADD move_direction * speed * delta every frame with no target and
	# no cap — unlike the grounded move_toward, which is bounded by `speed` — so every sprint-jump banked
	# about +5 m/s for good and repeated hops climbed to the 60 m/s anti-tunnelling ceiling below.
	if _swimmer.swims:
		# In the water: it carries, holds back and lifts; the strokes go where the camera looks.
		var to := _swimmer.wish(player.camera_pivot.global_basis.orthonormalized(), player.input_direction, _vertical_thrust, player.up_direction)
		player.velocity = _swimmer.stroke(player.velocity, to, Swimmer.SPRINT if _sprint_held else Swimmer.SPEED,
				player.up_direction, player.gravity, delta)
		player.is_jumping = false
		_replicate_swimming(2 if to.length_squared() > 0.01 else 1)
	elif player.is_on_floor():
		# Accelerate/decelerate the HORIZONTAL velocity toward the target at `acceleration` (m/s²), so the
		# player ramps up to speed and coasts to a stop instead of snapping. The vertical component
		# (gravity / jump, along up_direction) is preserved untouched.
		var up: Vector3 = player.up_direction
		var vertical: Vector3 = up * player.velocity.dot(up)
		var target: Vector3 = move_direction * speed if player.input_direction else Vector3.ZERO
		if wind != Vector3.ZERO:
			target = WindPush.on_foot(target, wind, WindPush.hold_ms(_stance, _wind.density, player.gravity, player.mass))
		target = _swimmer.wade(target, up, player.gravity, player.mass)
		var horizontal: Vector3 = (player.velocity - vertical).move_toward(target, player.acceleration * delta)
		player.velocity = horizontal + vertical
	elif wind != Vector3.ZERO:
		player.velocity += WindPush.in_the_air(player.velocity, wind, player.up_direction, _wind.density, player.mass) * delta

	if _swimmer.swims:
		pass
	elif player.is_on_floor() and player.is_jumping:
		player.velocity += player.up_direction * player.jump_height * player.gravity
		player.is_jumping = false
		# Tell the clients the jump actually HAPPENED (a request while airborne is ignored above, and
		# would otherwise still be heard). They play the jump sound on it — ours and the other players'.
		# The counter is what makes it an EVENT: "action" is a replicated state, delta-compressed, so
		# sending the same "jump" twice in a row would be dropped as "unchanged" and the second jump
		# would be silent. A value that always changes always gets through.
		_jump_count += 1
		player.server_send_properties_to_client({"action": "%s:%d" % [JUMP, _jump_count]})
	# Add gravity ALWAYS (even on the floor) so the capsule stays pressed onto the terrain trimesh and
	# is_on_floor() stays true — gating it on "not is_on_floor()" caused a ~1 cm idle "dancing".
	else:
		player.velocity -= player.up_direction * player.gravity * 2.0 * delta
		player.is_jumping = false

	# Cap fall speed to avoid tunneling through the thin trimesh terrain (move_and_slide has no CCD).
	var _terminal_velocity: float = 60.0
	if player.velocity.length() > _terminal_velocity:
		player.velocity = player.velocity.normalized() * _terminal_velocity

	# LOW obstacle right ahead (below the vault threshold): glide the body onto it (Godot's CharacterBody3D
	# won't step up on its own). Taller obstacles are the vault's job. Started here, then driven by
	# _server_update_step for a smooth, speed-independent climb.
	var _ts: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	if not _swimmer.swims:
		_replicate_swimming(0)
	# A slope reads as steps too, and the glide goes up it at 3.3 m/s whatever the gait: a slow walk the server leads takes a step only
	# when something holds it.
	var _step_started: bool = not _swimmer.swims and player.is_on_floor() and player.input_direction != Vector2.ZERO \
			and (_led == null or _led_for == Led.RETREAT or _led.is_held()) and _try_start_step_up(move_direction)
	if PropNet.prof_on:
		PropNet.prof_p_step_usec += Time.get_ticks_usec() - _ts
	if _step_started:
		_server_update_step(delta)
		return

	# What this tick puts on the props and vehicles we touch (see _push_touched_bodies): the walk we ASK
	# for, not `velocity`, which the last slide already cut down against the very crate we push.
	var _fall_speed: float = maxf(0.0, -player.velocity.dot(player.up_direction)) if _was_airborne else 0.0
	var _want: Vector3 = move_direction * speed if player.is_on_floor() and player.input_direction else Vector3.ZERO
	var _tm: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	player.move_and_slide()
	_push_touched_bodies(_want, _fall_speed)
	if PropNet.prof_on:
		PropNet.prof_p_move_usec += Time.get_ticks_usec() - _tm
		# A settled contact resolves in one iteration; an unstable one makes move_and_slide re-cast up
		# to max_slides times, which is the shape this cost has (0.18 ms -> 3.30 ms when walking).
		PropNet.prof_slide_count += player.get_slide_collision_count()
		PropNet.prof_slide_ticks += 1

	# Movement trace (server.ini [debug] movement=true): what the body stands on and slides against,
	# every 200 ms while it moves or is airborne — the step-up probe only speaks when it fires, and a
	# body that hops by itself never asks it anything.
	if SettingsManager.debug.is_on(&"movement_debug"):
		_report_move()

	# Landing: the instant we are back on the floor after being airborne, emit a "land:<n>" event so
	# clients end the jump loop crisply (it can't overstay). The counter defeats delta compression.
	var grounded_now: bool = player.is_on_floor()
	if grounded_now and _was_airborne:
		_land_count += 1
		player.server_send_properties_to_client({"action": "land:%d" % _land_count})
	_was_airborne = not grounded_now

	# Safety net: catch a fast fall that tunneled clearly below the planet surface.
	if parent_gravity_area and parent_gravity_area.gravity_point \
			and parent_gravity_area.name == "PlanetGravity":
		_catch_if_below_surface(parent_gravity_area)

	player.update_last_basis()
	player.new_input_from_server = false

	var _te: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	player.emit_move()
	if PropNet.prof_on:
		PropNet.prof_p_emit_usec += Time.get_ticks_usec() - _te


## The force a walking body puts on the props and vehicles its last move_and_slide touched — the ONLY
## one: they do not scan the player layer (Globals.MASK_DYNAMIC), because a CharacterBody3D is a Jolt
## kinematic body of infinite mass, and the step-up / climb glides drove it through their edges: they
## were thrown out of its way whatever they weighed (a rock slid like foam, a truck flipped or spun
## under a climb onto its bed). Here it is a body's worth:
## - standing on it: our weight (mass × local gravity), and on the landing tick the fall it stops;
## - walking into it: a shove of at most player.push_force, and never past the speed we walk at, so
##   friction decides what moves (a box yes, a rock no, an unbraked truck slowly);
## - and the push comes back on what we stand on (our feet push it the other way): shoving the bed
##   wall of a truck we stand in moves nothing, as it should.
## [param want] is the walk asked for (m/s, horizontal), [param fall_speed] the speed (m/s) we land at,
## 0 when we did not just land.
func _push_touched_bodies(want: Vector3, fall_speed: float) -> void:
	var frame: int = Engine.get_physics_frames()
	# Two steps at most: a body asleep under an idle player gets nothing anyway (see the weight below).
	var dt: float = float(clampi(frame - _push_frame, 1, 2)) / float(Engine.physics_ticks_per_second)
	_push_frame = frame
	var count: int = player.get_slide_collision_count()
	if count == 0:
		return
	var up: Vector3 = player.up_direction
	var floor_cos: float = cos(player.floor_max_angle)
	# Pass 1: what we stand on, and where.
	var floor_rb: RigidBody3D = null
	var floor_at: Vector3 = Vector3.ZERO
	for i in count:
		var kc: KinematicCollision3D = player.get_slide_collision(i)
		if kc.get_normal().dot(up) >= floor_cos:
			floor_rb = kc.get_collider() as RigidBody3D
			floor_at = kc.get_position()
			break
	if floor_rb != null and floor_rb.freeze:
		floor_rb = null
	# A body we are a CHILD of carries us by the tree (a ship we walk in, ShipInteriorRider): it gets no
	# weight from us. Pressed on every tick, the hover holding the ship at its own weight let it sink.
	if floor_rb != null and floor_rb != player.get_parent():
		var arm: Vector3 = floor_at - floor_rb.global_position
		# Weight: on a body that is awake. A sleeping one is at rest under it, as it would stay (and
		# waking it every tick would keep a truck someone stands in out of sleep for good). The share
		# of a body lighter than us is its own weight: it is crushed against the ground, not launched.
		var weight: float = 0.0
		if not floor_rb.sleeping:
			weight = minf(player.mass, floor_rb.mass) * player.gravity * dt
		# Landing: the momentum two bodies share in a dead stop (reduced mass), capped like a hard jump.
		var landing: float = player.mass * floor_rb.mass / (player.mass + floor_rb.mass) * minf(fall_speed, 10.0)
		if weight + landing > 0.0:
			floor_rb.apply_impulse(-up * (weight + landing), arm)
	if want == Vector3.ZERO:
		return
	# Our walk is relative to what we stand on (move_and_slide adds its motion): so is the push. A crate
	# riding in the bed of a moving truck is not 10 m/s ahead of us.
	var base: Vector3 = Vector3.ZERO
	if floor_rb != null:
		base = floor_rb.linear_velocity + floor_rb.angular_velocity.cross(floor_at - floor_rb.global_position)
	# Pass 2: the walls we walk into (once per body).
	var pushed: Dictionary = {}
	for i in count:
		var kc: KinematicCollision3D = player.get_slide_collision(i)
		var rb: RigidBody3D = kc.get_collider() as RigidBody3D
		if rb == null or rb.freeze or rb == floor_rb or pushed.has(rb):
			continue
		var n: Vector3 = kc.get_normal()
		if n.dot(up) >= floor_cos:
			continue
		var dir: Vector3 = -(n - up * n.dot(up))
		if dir.length_squared() < 0.0001:
			continue
		dir = dir.normalized()
		var into: float = want.dot(dir)
		if into <= 0.0:
			continue
		pushed[rb] = true
		var arm: Vector3 = kc.get_position() - rb.global_position
		var body_speed: float = (rb.linear_velocity + rb.angular_velocity.cross(arm) - base).dot(dir)
		var impulse: float = minf(player.push_force * dt, rb.mass * (into - body_speed))
		if impulse <= 0.0:
			continue
		rb.apply_impulse(dir * impulse, arm)
		if floor_rb != null:
			floor_rb.apply_impulse(-dir * impulse, floor_at - floor_rb.global_position)

## The owner's body rotation, sent LOCAL to the frame the body has on its client ([param frame], its
## uuid; null from a client that does not say, taken as ours).
##
## The two frames differ for a round trip after every server-side reparent: boarding a vehicle lift's
## platform (or a truck bed) moves the body under the carrier here first, and the client keeps sending
## rotations local to the planet until it hears of it. Applied as local to the carrier, they turned the
## body by the turn between the two frames — a backflip for everyone watching — and walked it partly
## into the deck, slowly, until the next rotation came in. Same planet: converted through the global
## bases. Anything else (a frame not here, across planet and space, whose "global" differ on the
## server): ignored — the reparent kept the body's own, and the client sends again once it follows.
func _apply_client_rotation(rot: Vector3, frame: Variant) -> void:
	if frame == null or str(frame) == PropSpawn.parent_frame_uuid(player):
		player.rotation = rot
		return
	var server = NetworkOrchestrator.network_agent
	if server == null or not server.has_method("_search_parent_node"):
		return
	var node: Node = server._search_parent_node(str(frame))
	var planet: Planet = Planet.of(player)
	if node is Node3D and (node as Node3D).is_inside_tree() and planet != null and Planet.of(node) == planet:
		player.global_basis = (node as Node3D).global_basis.orthonormalized() * Basis.from_euler(rot)


## Hold a freshly created body still until the terrain under it actually exists. Returns true while
## it is being held, and the caller must then do nothing else this tick.
##
## The server builds terrain collision chunk by chunk, on worker threads, and only around bodies that
## already exist — so there is unavoidably a window after creation where there is nothing underneath.
## Released into it, a body meets only the planet-wide fallback shells 100-200 m BELOW the playable
## surface: it falls, _catch_if_below_surface teleports it back to the theoretical surface without any
## real contact (so is_on_floor() stays false), gravity resumes next frame, and it falls again —
## forever. That loop is what "spawned in the air, bouncing in the void" actually was.
##
## Only the FIRST moments are gated. Once the ground has been seen, it is never checked again: a body
## walking off the edge of loaded terrain is a different problem, and the fallback shells plus
## _catch_if_below_surface are what handle that.
##
## It cannot deadlock: pinning walks players_list and asks for the chunk under each of them whether
## they move or not, so being held does not stop the ground being built. And SPAWN_GROUND_TIMEOUT
## releases the body regardless — a player frozen forever would be worse than the bug being fixed.
func _hold_until_ground(delta: float) -> bool:
	if player.god_mode:
		return false
	if _ground_seen:
		return false
	var cave_body := Planet.of(player.get_parent())
	if cave_body != null and CavePlanetRegistry.contains(cave_body.planet_data,
			cave_body.to_local(player.global_position)):
		_ground_seen = true
		return false
	# Down a village mine the ground is its rock, built around the people near it (MineCells).
	var mine := MineSite.mine_at(player.global_position)
	if mine != null and mine.rock_ready_at(player.global_position):
		_ground_seen = true
		return false
	var terrain: PlanetTerrain = null
	var body: Planet = Planet.of(player.get_parent())
	# In orbit (a station) the nearest body is hundreds of kilometres down: its terrain will never be
	# "under" us, and waiting for it froze an arriving player for the full timeout.
	if body != null and body.within_ground_reach(player.global_position):
		terrain = body.planet_terrain
	if terrain == null:
		# Not on a celestial body at all (EVA, a body in transit, a station): nothing to wait for.
		_ground_seen = true
		return false
	if mine == null and (terrain.has_collision_under(player.global_position) or Swimmer.is_over_water(player)):
		_ground_seen = true  # deep water holds a body as well as the ground does
		return false
	_ground_wait += delta
	if _ground_wait >= SPAWN_GROUND_TIMEOUT:
		push_warning("[Spawn] %s: no terrain collision after %.0f s, releasing anyway"
				% [player.client_uuid, _ground_wait])
		_ground_seen = true
		return false
	# Held: no gravity, no move_and_slide, no velocity to carry over when we are let go.
	player.velocity = Vector3.ZERO
	return true


## Which frame a weightless body belongs to — the body whose SPHERE OF INFLUENCE holds it — and the
## move into it when that changes. The physics decides, not the top of an atmosphere: 400 km up gravity
## is still 89 % of the ground's, and SandBox rules out to 516 000 km (Planet.sphere_of_influence_m).
##
## Staying in the planet's frame is what keeps a body with its planet: that frame carries it along the
## planet's orbit, 33 km/s. Released at the top of the air, as it used to be, a body lost that motion on
## the spot — the planet ran away under it, its atmosphere left the sky, and the client purged everything
## around it. One rule covers every crossing: planet to moon, moon to planet, out to the star's space
## and back in (which the old gravity-area adoption never could on the server, each planet having a
## physics world of its own).
##
## Only a WEIGHTLESS body is asked: one in a gravity well — standing, walking, falling — belongs to what
## the tree says (a building, a city, a station's deck), and one riding belongs to its ride. Checked as
## STATE a few times a second, never on an area event: a reparent drops and re-enters every area.
func _server_update_frame(delta: float) -> void:
	if not player.gravity_parents.is_empty() or player.piloting or is_instance_valid(player._seat_node) \
			or player._in_vehicle_bed != null:
		_frame_check_timer = 0.0
		return
	_frame_check_timer += delta
	if _frame_check_timer < FRAME_CHECK_PERIOD or _frame_move_pending:
		return
	_frame_check_timer = 0.0
	var target: Node = _frame_for_here()
	if target != null:
		_frame_move_pending = true
		call_deferred("_move_to_frame", target)


## The frame this body should move into now, or null when the one it is in is right.
##
## Beside a station, the station's frame holds out to its EVA radius (OrbitalStation.holds): both are on
## the same orbit. Past it, the station's planet. Anywhere else, the innermost sphere of influence holding
## the body (Server.soi_body_at), or the star's space — the world frame — when none does.
func _frame_for_here() -> Node:
	var server = NetworkOrchestrator.network_agent
	if server == null or not server.has_method("soi_body_at"):
		return null
	var station: OrbitalStation = OrbitalStation.of(player)
	if station != null:
		return null if station.holds(player.global_position) else Planet.of(station.get_parent())
	var t: float = Globals.sim_time()
	var ruler: Planet = server.soi_body_at(server.system_transform_of(player, t).origin, t)
	if ruler == Planet.of(player):
		return null
	return ruler if ruler != null else _world_frame_above(player.get_parent())


## Hand the body over to [param frame] (a planet, a moon, or the world) WHERE IT IS.
##
## A plain reparent keeps the global transform — and on the server that is a lie: the planet sits at
## the origin of its own physics world, so "global" there means planet-local. Carried into the world as
## is, 6 400 km from a planet became 6 400 km from the star: leaving a planet dropped the body in the
## middle of the system. The real place is the planet's pose NOW (from the clock, as the clients have
## it) times where the body stood on it, re-expressed in the new frame. Set BEFORE the move is sent, so
## the one declaration of the new parent already carries the right position.
func _move_to_frame(frame: Node) -> void:
	_frame_move_pending = false
	if not is_instance_valid(frame) or not frame.is_inside_tree() or not player.is_inside_tree() \
			or player.get_parent() == frame:
		return
	var server = NetworkOrchestrator.network_agent
	if server == null or not server.has_method("system_transform_of"):
		player._safe_reparent_and_sync(frame)  # nothing to convert with: the old behaviour
		return
	var t: float = Globals.sim_time()
	var in_system: Transform3D = server.system_transform_of(player, t)
	var frame_pose: Transform3D = Transform3D.IDENTITY
	if frame is Planet:
		frame_pose = server.planet_system_pose(frame as Planet, t)
	var turned_from: Basis = player.global_basis.orthonormalized()
	player.npc_goal_keep_world(frame)
	player.reparent(frame)
	var frame_global: Transform3D = (frame as Node3D).global_transform if frame is Node3D else Transform3D.IDENTITY
	player.global_transform = frame_global * (frame_pose.affine_inverse() * in_system)
	# The velocity turns WITH the body. It is relative to the frame just left, and with no drag up here it
	# lasts: kept in the old axes, a drift away from a station came out pointing anywhere. The frame's own
	# motion (an orbit, a spin) is not added — this model gives frames no velocity (see _frame_for_here).
	player.velocity = (player.global_basis.orthonormalized() * turned_from.inverse()) * player.velocity
	player.emit_move()


## The world frame — the star's space — above the nearest celestial ancestor of [param frame]: where a
## body goes once no sphere of influence holds it. Null when there is no such ancestor — we are already
## in the world frame, or under something that is not a celestial body.
##
## Walks UP because a body is rarely a direct child of its planet: leaving the spawn building parents
## it to the CITY, itself a prop on the planet. Testing the direct parent found nothing and the body
## stayed glued to the planet all the way into space.
##
## A moon's planet is NOT what this returns (every body has a world of its own, all under the root):
## leaving a moon for its planet is Server.soi_body_at's answer, not this walk's.
static func _world_frame_above(frame: Node) -> Node:
	var node: Node = frame
	while node != null:
		if node is Planet:
			# Since the ORIGIN REBASE a planet sits at the origin of its OWN physics world, held by a
			# SubViewport (Server.create_planet). Its parent is therefore that viewport, not the universe
			# root — and stepping a single level would leave a body that has just LEFT the planet inside
			# the planet's world, which is the one place it must not be.
			var above: Node = node.get_parent()
			while above is SubViewport:
				above = above.get_parent()
			return above
		node = node.get_parent()
	return null


## Vault / climb, on the player's own jump request: standing and walking forward into a low obstacle or
## a climbable ledge, start a scripted climb-onto and tell clients which clip to play. Returns true when
## a vault begins, and then the jump request is SPENT -- the body climbs instead of hopping. Gameplay
## guards live here; the geometry (trace-based mantle) is the shared VaultProbe, so the debug HUD reads
## the SAME probe.
func _try_start_vault() -> bool:
	if _vaulting or _vault_cooldown > 0.0 or _stance != 0:
		return false  # only from a standing, settled state
	# `is_jumping` is the pending jump REQUEST, and it is what brought us here -- so it is not a guard
	# any more. Hands full still forbids a climb (the jump handler already dropped what was carried).
	if player.hands_item != null or not (player.is_on_floor() or _swimmer.swims):
		return false  # not with hands full, or off the ground
	if player.mining_tool.is_perforating:
		return false
	if player.input_direction == Vector2.ZERO or player.input_direction.y > -0.3:
		return false  # only while actually walking forward (get_vector: forward = y < 0)
	var p: Dictionary = VaultProbe.probe(player, _stance_height(0))  # shared geometry (see the debug HUD)
	if not bool(p["ok"]):
		return false
	var key: String = p["key"]
	_vault_duration = player.vault_duration
	if key == "climb_2m":
		_vault_duration = player.climb2_duration
	elif key == "climb_1m":
		_vault_duration = player.climb1_duration
	var frame: Node = player.get_parent()
	_glide_frame = frame
	_vault_start = player.position  # parent-frame (local); the slide stays robust to a moving planet frame
	var landing: Vector3 = p["landing"]
	_vault_end = (frame as Node3D).to_local(landing) if frame is Node3D else landing
	# Vault-OVER (SafetyVault) arcs UP over the obstacle then back down to the far-side ground; the climbs
	# go straight to the top (no arc). The arc is added along the body's up, expressed in the parent frame.
	if key == "vault":
		_vault_arc = float(p["height"]) + player.vault_arc_margin
		var up_world: Vector3 = player.up_direction
		if frame is Node3D:
			_vault_up_local = ((frame as Node3D).global_transform.basis.inverse() * up_world).normalized()
		else:
			_vault_up_local = up_world.normalized()
	else:
		_vault_arc = 0.0
	_vault_time = 0.0
	_vaulting = true
	# The jump request is SPENT on the climb. Left standing, it would fire the moment we land on the
	# ledge and send the body hopping off it.
	player.is_jumping = false
	_vault_count += 1
	# "vault:<key>:<height>:<n>" — the height lets the animator align the pose to the obstacle (see
	# CharacterAnimator vault_puppet_offset); the counter defeats delta compression, like the jump.
	player.server_send_properties_to_client({"action": "vault:%s:%.2f:%d" % [key, float(p["height"]), _vault_count]})
	return true

## Advance the scripted climb: slide the body from its start to the ledge landing over _vault_duration,
## gravity/input/collision suspended (the position is written directly, like EVA). Replicates the pose each
## tick; on arrival, releases control and starts the cooldown. The clip plays client-side off the event.
func _server_update_vault(delta: float) -> void:
	if not _keep_glide_in_frame():
		_vaulting = false
		_vault_cooldown = player.vault_cooldown
		return
	_vault_time += delta
	var s: float = clampf(_vault_time / maxf(_vault_duration, 0.01), 0.0, 1.0)
	var pos: Vector3 = _vault_start.lerp(_vault_end, smoothstep(0.0, 1.0, s))
	if _vault_arc > 0.0:
		pos += _vault_up_local * (_vault_arc * sin(PI * s))  # up over the obstacle, back to ground far side
	player.position = pos
	player.velocity = Vector3.ZERO
	_emit_move()
	if s >= 1.0:
		_vaulting = false
		_vault_cooldown = player.vault_cooldown

## Detect a LOW obstacle we walk into (below vault_min_height, so no vault fires) and, if there is a
## walkable top within that height with clearance above, START a short glide onto it (see
## _server_update_step). Returns true if a step-up began. Reuses the vault threshold (no gap between "walk
## up" and "vault") and the shared _solid_ray. The short step_up_reach keeps it from firing before the step.
func _try_start_step_up(move_dir: Vector3) -> bool:
	# Geometry lives in the shared StepProbe, so the debug HUD reads the SAME probe the server acts on.
	var most_m: float = CRATE_STEP_M if _led != null and _led_for == Led.CRATE else player.vault_min_height
	var p: Dictionary = StepProbe.probe(player, move_dir, most_m)
	if not bool(p["ok"]):
		_report_step(p)
		return false
	_report_step(p)
	var landing: Vector3 = p["landing"]
	var frame: Node = player.get_parent()
	_glide_frame = frame
	_step_start = player.position
	_step_end = (frame as Node3D).to_local(landing) if frame is Node3D else landing
	_step_time = 0.0
	_step_s = player.step_up_duration
	if _led != null:  # at its own pace
		_step_s = maxf(_step_s, (landing - player.global_position).slide(player.up_direction).length() / _led.speed)
	_stepping = true
	_drop_vertical_speed()  # the glide owns the height now
	return true


## The speed along up goes: a step glide moves the body itself, so no collision ever cancels the gravity
## added on the ticks between two steps. Walking up a slope that reads as steps, it piled up to 20 m/s
## (measured) and was waiting to fling the body as soon as a tick moved it again.
func _drop_vertical_speed() -> void:
	player.velocity = player.velocity.slide(player.up_direction)

## One `[Move]` line per 200 ms while the body moves or is in the air: floor state, vertical speed
## along up, and every slide collision of the last move (collider name, its normal's tilt from up,
## penetration depth). A body hopping on the spot shows here as alternating on_floor=true/false with a
## collider whose tilt is near the floor angle, or two colliders answering for the same ground.
var _move_report_at: int = 0
func _report_move() -> void:
	var now: int = Time.get_ticks_msec()
	if now - _move_report_at < 200:
		return
	var up: Vector3 = player.up_direction
	var vel: Vector3 = player.get_real_velocity()
	var vup: float = vel.dot(up)
	var horizontal: float = (vel - up * vup).length()
	var on_floor: bool = player.is_on_floor()
	if on_floor and horizontal < BLOCKED_SPEED and absf(vup) < 0.05:
		return  # standing still on the ground: nothing to say
	_move_report_at = now
	var cols := ""
	for i in player.get_slide_collision_count():
		var kc: KinematicCollision3D = player.get_slide_collision(i)
		var col := kc.get_collider()
		var cname: String = String(col.name) if col is Node else str(col)
		var tilt: float = rad_to_deg(acos(clampf(kc.get_normal().dot(up), -1.0, 1.0)))
		cols += " [%s tilt=%.1f depth=%.3f]" % [cname, tilt, kc.get_depth()]
	var alt: float = -1.0
	var grav: Area3D = player.get_current_gravity_parent()
	if grav and grav.gravity_point:
		alt = (player.global_position - grav.global_position).length()
	print("[Move] on_floor=%s vup=%+.2f vh=%.2f floor_tilt=%.1f alt=%.2f pos=%s%s" % [
			str(on_floor), vup, horizontal,
			rad_to_deg(acos(clampf(player.get_floor_normal().dot(up), -1.0, 1.0))) if on_floor else -1.0,
			alt, str(player.global_position.snapped(Vector3(0.01, 0.01, 0.01))), cols])


## Say ON THE SERVER why a step was turned down, when the movement debug is on.
##
## The client's readout cannot answer this one: terrain collision is server-only (residency is driven
## from server.gd alone), so a probe run on a client is blank against every terrain step — which is
## exactly the kind we are chasing. Rate-limited, because the refusal repeats every physics frame while
## you stand against the obstacle, and "clear" is skipped: nothing ahead is not a refusal.
## Reports the ACCEPTED case as well, not only refusals: an instrument that speaks only on failure
## leaves silence meaning two different things -- nothing ahead, or this code never ran -- and telling
## those apart is half of what we are trying to find out.
func _report_step(p: Dictionary) -> void:
	if not SettingsManager.debug.is_on(&"movement_debug"):
		return
	var reason: String = String(p["reason"])
	# "clear" means the probe found nothing ahead. While you are walking that is simply true, and
	# printing it every frame would bury everything else. But when you are PUSHING FORWARD AND NOT
	# MOVING, "nothing ahead" is the most interesting reading there is: it says the obstacle stopping
	# you is invisible to the probe. That case is exactly what silence used to hide.
	# get_real_velocity(), not velocity: this runs BEFORE move_and_slide, so `velocity` still holds what
	# the input ASKED for this tick and reads as full walking speed even with your nose against a wall.
	# get_real_velocity() is what the last move actually achieved -- the only one that knows you are stuck.
	var vel: Vector3 = player.get_real_velocity()
	var horizontal: float = (vel - player.up_direction * vel.dot(player.up_direction)).length()
	if reason == "clear" and horizontal > BLOCKED_SPEED:
		return
	# Plain walking on flat ground: the body rose, crossed the WHOLE reach unobstructed, and came back
	# down to where it started. Nothing was in the way, so there is nothing to report -- and reporting it
	# anyway buried the two dozen readings that matter under five hundred that did not.
	if reason == "too low" and float(p["face_dist"]) >= player.step_up_reach - 0.01:
		return
	var now: int = Time.get_ticks_msec()
	if now - _step_report_at < STEP_REPORT_MS:
		return
	_step_report_at = now
	var verdict: String = "MONTE " if bool(p["ok"]) else "refuse"
	print("[StepUp] %s: %-11s montee=%.3f  avance=%.3f  hauteur=%.3f  plat=%.2f (arete %.2f)  sur=%s" % [
			verdict, reason, float(p["rise"]), float(p["face_dist"]), float(p["height"]),
			float(p["flatness"]), float(p["edge_flatness"]), String(p["surface"])])


## Advance the smooth step-up glide: ease the body from its start to the step top over step_up_duration.
## No clip and no cooldown (stairs climb freely); the velocity is left untouched, so walking resumes with
## its momentum the instant the glide ends.
func _server_update_step(delta: float) -> void:
	if not _keep_glide_in_frame():
		_stepping = false  # the frame it was measured in is gone: let the normal walk take over
		return
	_step_time += delta
	var s: float = clampf(_step_time / maxf(_step_s, 0.01), 0.0, 1.0)
	player.position = _step_start.lerp(_step_end, smoothstep(0.0, 1.0, s))
	_emit_move()
	if s >= 1.0:
		_stepping = false
		_drop_vertical_speed()

## Keep the glide's points (step and vault) in the frame the body is in NOW. They are parent-local, so a
## reparent since the glide began (see _glide_frame) re-expresses them through the two frames' global
## transforms: the same world points, read from the new parent. False when that cannot be done — the old
## frame was freed, or the new parent is no 3D node — and the caller then drops the glide.
func _keep_glide_in_frame() -> bool:
	var frame: Node = player.get_parent()
	if frame == _glide_frame:
		return true
	var old: Node = _glide_frame
	_glide_frame = frame
	if not is_instance_valid(old) or not (old is Node3D) or not old.is_inside_tree() or not (frame is Node3D):
		return false
	var to_new: Transform3D = (frame as Node3D).global_transform.affine_inverse() * (old as Node3D).global_transform
	_step_start = to_new * _step_start
	_step_end = to_new * _step_end
	_vault_start = to_new * _vault_start
	_vault_end = to_new * _vault_end
	_vault_up_local = (to_new.basis * _vault_up_local).normalized()
	return true

## Network parent to attach to every replicated move while the origin rebase has this player
## parented DIRECTLY to a Planet (server.gd create_player routes unparented spawns there; every
## Horizon-driven parent — apartment, vehicle seat, teleport target — is a non-Planet node).
##
## Sent on EVERY move, exactly like PropNet re-sends position+parent_id for carried props: the
## client's player_update applies parent_id + the parent-LOCAL position ATOMICALLY (reparent +
## net_set_local_target in the same payload), and repeating it makes Horizon's record converge
## even if one message is lost mid-registration. The two broken alternatives are documented
## history: sending the parent_id ONCE at spawn lost the race with Horizon's registration (GORC
## then read planet-local coords as universe → empty world), and sending ABSOLUTE positions with
## parent "" collided with the GORC zone-enter that reparents the client under the planet (the
## absolute vector was applied planet-LOCAL → player 3.3e10 m into deep space; measured both,
## 2026-08-19).
func _net_parent_uuid():
	var parent: Node = player.get_parent()
	if parent is Planet:
		return str((parent as Planet).uuid)
	return null

## Replicate the body's current pose to clients (server-authoritative move). Shared by the scripted glides
## (vault, step-up) so they emit exactly like the normal tick.
##
## It leaves new_input_from_server alone: those glides return before the input is read, so a "stop" that
## came in during one was marked read without ever being applied — a key released mid-step kept the
## player walking (on a slope, climbing it step after step) with nobody on the keys (measured
## 2026-10-04). The flag is cleared where the input is taken, at the end of the normal tick.
func _emit_move() -> void:
	# NOTE: this used to send global_rotation while every other sender sent the LOCAL rotation the
	# client contract expects (see Player.net_set_target) — identical only while the parent's basis is
	# identity, wrong the moment it is not. Going through Player.emit_move() removes the divergence.
	player.emit_move()

## Publish `floating` when it changes — a replicated STATE (see Player.floating), never every tick.
func _replicate_floating(now: bool) -> void:
	if now == player.floating:
		return
	player.floating = now
	player.server_send_properties_to_client({"floating": now})


## Seconds between pressing a door's handle on foot and the door moving: the reach-out gesture
## ("emote:interact") gets the hand to the handle first.
const DOOR_REACH_S := 0.35
## Shortest time (ms) between two relayed screen taps.
const TAP_MIN_MS := 150
## Farthest a tapped point may be from the body's origin (m): its eye's height and a screen's reach
## (PlayerClient.SCREEN_REACH_M), with a margin.
const TAP_BODY_REACH_M := 3.5

## Below this speed (m/s) the EVA brake has nothing left to cancel: held at rest, it fires nothing.
const STABILIZED_SPEED := 0.05


## Whether a weightless body's thrusters fire: a move key, the vertical axis, a roll key, or the brake
## while there is still motion to cancel. Pure, for the tests.
static func eva_thrusting(move: Vector2, vertical: float, rolling: bool, stabilizing: bool, speed: float) -> bool:
	return move != Vector2.ZERO or vertical != 0.0 or rolling or (stabilizing and speed > STABILIZED_SPEED)


## Publish `swimming` when it changes — a replicated STATE (see Player.swimming), never every tick.
func _replicate_swimming(now: int) -> void:
	if now == player.swimming:
		return
	player.swimming = now
	player.server_send_properties_to_client({"swimming": now})


## Publish `thrusting` when it changes — a replicated STATE (see Player.thrusting), never every tick.
func _replicate_thrusting(now: bool) -> void:
	if now == player.thrusting:
		return
	player.thrusting = now
	player.server_send_properties_to_client({"thrusting": now})


## God mode integration (dev free-flight). Moves the body straight along the camera's look
## direction at god_mode_speed by writing the position directly — NO move_and_slide, so hundreds of m/s
## can't tunnel the thin terrain trimesh or trip the below-surface catch, and no gravity is applied
## (this tick returns before the walk path). Same input mapping as walking, but in the CAMERA frame
## so looking up/down climbs/dives — the server holds the replicated camera pitch on camera_pivot.
## Stops crisply with no input, to line up a steady view of a body's day/night face.
func _server_god_mode_move(delta: float) -> void:
	var look: Basis = player.camera_pivot.global_transform.basis
	var wish: Vector3 = look * Vector3(player.input_direction.x, _vertical_thrust, player.input_direction.y)
	# In the level designers' sandbox the flight stays over the block, at a builder's pace.
	var sandbox: LdSandbox = LdSandbox.of(player)
	var speed: float = player.god_mode_speed if sandbox == null \
			else minf(player.god_mode_speed, LdRules.MAX_FLIGHT_SPEED)
	if wish.length_squared() > 0.0001:
		player.velocity = wish.normalized() * speed
	else:
		player.velocity = Vector3.ZERO
	player.global_position += player.velocity * delta
	if sandbox != null:
		player.global_position = sandbox.to_global(LdSandbox.flight_bounds(sandbox.to_local(player.global_position)))

## An NPC is a full player.tscn instance, and on the server most of it is dead weight that still runs
## every frame (the UI is already gone: Player._drop_server_ui frees it on every server body): the mining tool with its
## equipment mount and the perforator GLB (two Skeleton3D each, processed every frame), two RayCast3D
## (interaction + camera aim, one physics cast per tick each) and a NavigationAgent3D the server path
## never uses. Measured with 47 NPCs: ~0.7 ms of TIME_PROCESS per NPC, i.e. 30-70 ms per frame, which
## is what held the server at 5 fps once the navmesh bakes were shared. Idempotent.
var _npc_trimmed: bool = false

func _npc_trim() -> void:
	if _npc_trimmed:
		return
	_npc_trimmed = true
	for path in ["MiningTool", "NavigationAgent3D"]:
		var n: Node = player.get_node_or_null(path)
		if n != null:
			n.process_mode = Node.PROCESS_MODE_DISABLED
	for ray in player.find_children("*", "RayCast3D", true, false):
		(ray as RayCast3D).enabled = false  # SightLine uses force_raycast_update: unaffected

## move_and_slide integrates `velocity` over the ENGINE physics step (1/60 s), not over the delta we
## were handed: an NPC ticking every _NPC_TICK_DIVIDER steps would cover 1/N of its speed. Scale the
## velocity up for the call and back down after, so the body travels the full interval's distance
## and `velocity` keeps its true meaning everywhere else (idle bleed, replication).
func _npc_move_and_slide() -> void:
	var _want: Vector3 = player.velocity - player.up_direction * player.velocity.dot(player.up_direction)
	if _NPC_TICK_DIVIDER == 1:
		player.move_and_slide()
		_push_touched_bodies(_want, 0.0)
		return
	var _k: float = float(_NPC_TICK_DIVIDER)
	player.velocity *= _k
	player.move_and_slide()
	player.velocity /= _k
	_push_touched_bodies(_want, 0.0)

## NPC server tick: keep the body on the floor under gravity, then steer it along the nav path toward
## player.npc_go_to_position (baking walkable coverage around it on demand) with stuck recovery. Drives
## the body from the NavigationAgent3D instead of replicated client input. Gravity-frame aware: "down"
## is player.up_direction (radial on a planet), so steering happens in the ground plane, not world XZ.
func _npc_physics_process(delta: float) -> void:
	# Server-side "sleep" for settled idle NPCs — the same throttle real players get (see the
	# idle-settled block in _physics_process): once an NPC has nothing to do (no goal, no pending
	# facing turn, resting on the floor, no residual velocity), run the full gravity + move_and_slide
	# only every 10th tick (6 Hz keeps the floor contact honest). Like the player path, the check runs
	# BEFORE this tick's gravity is applied, so on skipped ticks the velocity stays at its settled ~0.
	if player.npc_go_to_position == null and player.npc_face_position == null \
			and player.is_on_floor() and player.velocity.length_squared() < 0.0001:
		_npc_idle_ticks += 1
		if _npc_idle_ticks > 30 and (_npc_idle_ticks % 10) != 0:
			if PropNet.prof_on:
				PropNet.prof_npc_state[0] += 1
			return
	else:
		_npc_idle_ticks = 0
	var _tg: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	# Gravity, mirroring the non-NPC setup so the NPC settles onto whatever body it stands on.
	var grav_area: Node3D = player.get_current_gravity_parent()
	if grav_area:
		if grav_area.gravity_point:
			player.up_direction = grav_area.global_position.direction_to(player.global_position)
		else:
			player.up_direction = grav_area.global_basis.y
		player.gravity = player._compute_gravity(grav_area)
	else:
		player.up_direction = Vector3.UP
		player.gravity = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
	# Stand the NPC up along its local up. Nothing else does it: orient_player() is called by the
	# OWNING CLIENT for its own body (player_client.gd), and the resulting rotation is what every
	# other machine replicates — but an NPC has no owning client, so nobody was ever righting it.
	#
	# The NPC service sends a plain heading, which is correct in the planet's own frame and completely
	# wrong on the ground: the city sits on the flank of the sphere, 5640 m up and far from the
	# planet's Y axis, so a heading-only rotation leaves the body LYING FLAT on the floor. That is the
	# whole of the "the magasiniers are lying down" bug — a perfectly oriented body, in the wrong frame.
	#
	# align_with_y keeps basis.z, so the heading the service asked for survives: only the vertical is
	# rebuilt. Same lerp as the on-foot path, so an NPC rights itself exactly as a player does.
	player.orient_player()
	# Apply gravity ALWAYS (even on the floor) so the capsule stays pressed onto the terrain trimesh and
	# is_on_floor() stays true — this is the SAME fix the on-foot path uses (see the "Add gravity ALWAYS"
	# block above). Gating gravity on "not is_on_floor()" and zeroing the downward velocity on the floor
	# makes a near-zero-motion move_and_slide lose floor contact for a tick, drop one dose of gravity,
	# re-contact, zero again — the ~1 cm idle "dance" that made every NPC bob in place forever.
	player.velocity -= player.up_direction * player.gravity * 2.0 * delta
	if PropNet.prof_on:
		PropNet.prof_npc_grav_usec += Time.get_ticks_usec() - _tg

	var _vertical: Vector3 = player.up_direction * player.velocity.dot(player.up_direction)

	# No destination: bleed off horizontal speed, keep gravity, turn toward a
	# pending facing goal, replicate.
	if player.npc_go_to_position == null:
		var _horiz: Vector3 = (player.velocity - _vertical).move_toward(Vector3.ZERO, _NPC_WALK_SPEED)
		player.velocity = _horiz + _vertical
		var _tm0: int = Time.get_ticks_usec() if PropNet.prof_on else 0
		if PropNet.prof_on:
			PropNet.prof_npc_state[1] += 1
		_npc_move_and_slide()
		_npc_update_face_target(delta)
		if PropNet.prof_on:
			PropNet.prof_npc_move_usec += Time.get_ticks_usec() - _tm0
			_tm0 = Time.get_ticks_usec()
		_npc_emit_move()
		if PropNet.prof_on:
			PropNet.prof_npc_emit_usec += Time.get_ticks_usec() - _tm0
		return

	# A NEW goal invalidates everything the watchdog has learned about the last one (and any detour it
	# picked for it), so notice the change before anything else reads that state.
	if _npc_goal_seen == null or _npc_goal_seen != player.npc_go_to_position:
		_npc_goal_seen = player.npc_go_to_position
		_npc_reset_recovery()
		# Spread the 1 s repath cadence: a crowd spawned in one burst would otherwise issue all its
		# map_get_path calls in the same physics frame, every second, for ever.
		_npc_path_retry_timer = randf()

	# Make sure there is baked coverage around / ahead of us to path on.
	var _tc: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	_npc_ensure_coverage()
	if PropNet.prof_on:
		PropNet.prof_npc_cov_usec += Time.get_ticks_usec() - _tc
	# Drop the detour once it has served its purpose, so we aim at the real goal again.
	_npc_update_detour(delta)

	if _NPC_DEBUG:
		_npc_debug_timer -= delta
		if _npc_debug_timer <= 0.0:
			_npc_debug_timer = 2.0
			_npc_debug_report()

	# Re-issue the route when we have none (mesh still baking last time, goal moved, tile switched) —
	# immediately, on a short randomised delay — and otherwise only every _NPC_REPATH_S as a safety net.
	# On a block map a path query costs ~1.5 ms (it scans every tile of the block): 93 NPCs repathing
	# every second was 2 ms of every physics step for routes that were already right.
	_npc_path_retry_timer -= delta
	if _npc_path_retry_timer <= 0.0:
		_npc_path_retry_timer = _NPC_REPATH_S if _npc_path_idx < _npc_path.size() else randf() * 0.5
		if _npc_recover_step >= 3:
			# Failing for a while: no faster than the recovery itself (see _npc_stuck_window).
			_npc_path_retry_timer = maxf(_npc_path_retry_timer, _npc_stuck_window())
		_npc_repath()

	var _next = _npc_next_path_point()
	if _next == null:
		# No more waypoints. This fires BOTH on real arrival AND when there is simply no route yet (mesh
		# still baking / goal genuinely unreachable), so we can't treat it as "arrived" on its own — gate
		# on the actual ground-plane distance to the goal before notifying.
		var _arrived: bool = _npc_ground_dist_to_goal() <= _NPC_ARRIVED_DIST
		if _arrived:
			_npc_notify_arrived()
		# Either way, bleed off horizontal speed and hold (gravity still owns the vertical axis).
		var _idle: Vector3 = (player.velocity - _vertical).move_toward(Vector3.ZERO, _NPC_WALK_SPEED)
		player.velocity = _idle + _vertical
		var _tm1: int = Time.get_ticks_usec() if PropNet.prof_on else 0
		# Waiting with a goal but no route (box still baking, or wedged between two back-off attempts —
		# up to 60 s): standing still on the floor, so the same 1-in-10 sleep as an idle NPC instead of
		# a full move_and_slide per tick. On a skipped tick the velocity goes back to the settled zero a
		# floor contact would leave, or this tick's gravity dose would pile up and slam the next slide.
		if not _arrived and player.is_on_floor() and _idle.length_squared() < 0.0001:
			_npc_hold_ticks += 1
			_npc_hold_miss = 0
		else:
			_npc_hold_ticks = 0
			# TEMP diagnostic (2026-10-01): waiting NPCs that never fall asleep in the loaded scene.
			_npc_hold_miss += 1
			if PropNet.prof_on and not _arrived and _npc_hold_miss == 60:
				var _c: KinematicCollision3D = player.get_last_slide_collision()
				print("[NpcHoldMiss] %s on_floor=%s on_wall=%s horiz=%.4f m/s vert=%.3f floor_angle=%.1f° slides=%d collider=%s local=%s" % [
						player.name, player.is_on_floor(), player.is_on_wall(), _idle.length(),
						_vertical.dot(player.up_direction),
						rad_to_deg(player.get_floor_angle(player.up_direction)) if player.is_on_floor() else -1.0,
						player.get_slide_collision_count(),
						(_c.get_collider() as Node).get_path() if _c != null and _c.get_collider() is Node else "none",
						player.position])
		if _npc_hold_ticks > 3 and (_npc_hold_ticks % 10) != 0:
			player.velocity = Vector3.ZERO
			if PropNet.prof_on:
				PropNet.prof_npc_state[2] += 1
		else:
			_npc_move_and_slide()
			if PropNet.prof_on:
				PropNet.prof_npc_state[3] += 1
		if PropNet.prof_on:
			PropNet.prof_npc_move_usec += Time.get_ticks_usec() - _tm1
			_tm1 = Time.get_ticks_usec()
		# NOT arrived and no route: the NPC is parked short of a goal it cannot path to — the exact case
		# the watchdog exists for, and the one it used to miss entirely because this branch returned
		# before ever reaching the _npc_update_stuck call at the end of the walking path.
		if not _arrived:
			_npc_update_stuck(delta)
		if PropNet.prof_on:
			PropNet.prof_npc_stuck_usec += Time.get_ticks_usec() - _tm1
			_tm1 = Time.get_ticks_usec()
		_npc_emit_move()
		if PropNet.prof_on:
			PropNet.prof_npc_emit_usec += Time.get_ticks_usec() - _tm1
		return

	_npc_hold_ticks = 0  # walking again: the next wait starts its sleep count from scratch
	if PropNet.prof_on:
		PropNet.prof_npc_state[4] += 1
	# Steer toward the next path point in the ground plane; gravity owns the vertical axis.
	var _to_dest: Vector3 = (_next as Vector3) - player.global_position
	_to_dest -= player.up_direction * _to_dest.dot(player.up_direction)
	var _direction := _to_dest.normalized()
	_npc_face(_direction, delta)
	player.velocity = _direction * _NPC_WALK_SPEED + _vertical
	var _tm2: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	_npc_move_and_slide()
	# A sill the capsule cannot roll over on its own: the round bottom (r 0.265 m) only climbs ~8 cm
	# before the contact is steeper than floor_max_angle and reads as a wall. Every building door on a
	# TerrainPad has one (the pad levels the ground 10 cm under the floor slab), so the depot's workers
	# stood forever at its staff door. Same glide as a player's (_physics_process picks it up next
	# step); probed only once a slide has hit something, since the probe is several shape sweeps.
	if player.is_on_floor() and player.is_on_wall():
		_try_start_step_up(_direction)
	if PropNet.prof_on:
		PropNet.prof_npc_move_usec += Time.get_ticks_usec() - _tm2
		_tm2 = Time.get_ticks_usec()
	_npc_update_stuck(delta)
	if PropNet.prof_on:
		PropNet.prof_npc_stuck_usec += Time.get_ticks_usec() - _tm2
		_tm2 = Time.get_ticks_usec()
	_npc_emit_move()
	if PropNet.prof_on:
		PropNet.prof_npc_emit_usec += Time.get_ticks_usec() - _tm2

## NPC pathing diagnostics — prints every 2 s while an NPC has a goal it has not reached (mesh/island
## reachability, bake box, reparent frames...). Costs several nav queries per report: keep off outside
## debugging sessions.
const _NPC_DEBUG: bool = false
## The full report on an NPC's 6th detour: ~75 nav path queries and a dozen prints in ONE physics step,
## 150-240 ms on a 45-player preprod pod (2026-10-25) — a jerk every player of the pod felt, every
## 30-60 s. So its own switch, `[debug] npc_nav_report=true` or DS_NPC_NAV_REPORT=1, never part of
## `perf`. -1 = not read yet: SettingsManager is an autoload, not there when a static initializer runs.
static var _npc_nav_report: int = -1

## Dump why the NPC is (not) pathing. The decisive numbers are `target off navmesh` — the target is not
## on any baked polygon, so map_get_path can only return a PARTIAL path and the NPC stops at the nearest
## reachable spot (a wall) — and `up vs +Y`: Recast always bakes assuming +Y is up IN THE REGION'S FRAME,
## so on a planet, ground far from where radial up meets +Y rasterizes as an unwalkable slope.
func _npc_debug_report() -> void:
	if _npc_box == null or not _npc_box.published:
		print("[NPC %s] no published nav box yet (pending=%s, cache boxes=%d, queued=%d, in flight=%d)" % [
				player.name, _npc_box_pending != null,
				_npc_cache.box_count() if _npc_cache else 0,
				_npc_cache.queued_count() if _npc_cache else 0,
				_npc_cache.in_flight_count() if _npc_cache else 0])
		return
	var map: RID = _npc_map()
	var target: Vector3 = _npc_target_global()
	var near_npc := _npc_from_nav(NavigationServer3D.map_get_closest_point(map, _npc_to_nav(player.global_position)))
	var near_target := _npc_from_nav(NavigationServer3D.map_get_closest_point(map, _npc_to_nav(target)))
	var polys: int = 0
	if _npc_box.mesh != null:
		polys = _npc_box.mesh.get_polygon_count()
	var path := NavigationServer3D.map_get_path(map, _npc_to_nav(player.global_position), _npc_to_nav(target), true)
	var path_end_gap := -1.0
	if path.size() > 0:
		path_end_gap = _npc_from_nav(path[path.size() - 1]).distance_to(target)
	var parent_name: String = str(player.get_parent().name) if player.get_parent() else "<none>"
	# Recast's up is +Y IN THE FRAME IT BAKES IN — so measure against the bake frame's +Y, not the world's.
	# (Measuring against Vector3.UP is meaningless here: the planet is tilted in the universe, so it reads
	# ~65 deg even when the bake frame is perfectly aligned with the ground.)
	var up_err: float = rad_to_deg(player.up_direction.angle_to(_npc_box.frame.global_transform.basis.y))
	# Is the goal actually inside the box we path on? If not the route aims at the box edge and the next
	# box carries the NPC further (see NpcNavCache.clamped_goal_local).
	var goal_in_box := "yes" if _npc_box.covers(target, 0.0) else "NO <-- goal outside this box (route aims at the edge)"
	print("    goal inside our nav box: %s   box users=%d age=%.0fs dirty=%s pending=%s" % [goal_in_box,
			_npc_box.users, _npc_debug_now() - _npc_box.baked_at, _npc_box.dirty, _npc_box_pending != null])
	print("[NPC %s] parent=%s  goal(parent-local)=%s  goal(global)=%s" % [
			player.name, parent_name, player.npc_go_to_position, target])
	print("    npc_pos=%s  dist_to_goal=%.2f  regions_in_map=%d  our_navmesh_polys=%d" % [
			player.global_position, player.global_position.distance_to(target),
			NavigationServer3D.map_get_regions(map).size(), polys])
	print("    navmesh under NPC : %.2f m away   |   navmesh under GOAL: %.2f m away %s" % [
			near_npc.distance_to(player.global_position), near_target.distance_to(target),
			"  <-- GOAL IS OFF THE NAVMESH (partial path -> stops at wall)" if near_target.distance_to(target) > 1.0 else ""])
	# What is the NPC physically standing on, and where is its nearest navmesh relative to that? A mesh
	# well BELOW the NPC means the surface it stands on produced NO navmesh (no collider on it, so a
	# STATIC_COLLIDERS bake cannot see it) and the NPC snapped down to whatever lies underneath — which,
	# inside a building, is a patch fenced in by that building's own shell and >agent_max_climb (0.4 m)
	# below the doorway, hence an island it can never leave.
	# Raycast rather than slide collisions: a resting body reports no slides, so slides read "airborne"
	# for a stationary NPC. This asks the physics world directly what surface is under it, and whether
	# that surface is even in the layer mask the bake voxelizes.
	var _floor_desc := "<nothing within 3 m>"
	var _space = player.get_world_3d().direct_space_state
	if _ray.cast(_space, player.global_position + player.up_direction * 0.5,
			player.global_position - player.up_direction * 3.0, _NPC_NAV_COLLISION_MASK, [player.get_rid()]):
		var _cn = _ray.hit.collider
		_floor_desc = "%s [%s] layer=%s  %.2f m below the NPC" % [_cn.name, _cn.get_class(),
				str(_cn.collision_layer) if "collision_layer" in _cn else "?",
				(player.global_position - _ray.hit.position).dot(player.up_direction)]
	var _off: Vector3 = near_npc - player.global_position
	var _vert: float = _off.dot(player.up_direction)
	var _horiz: float = (_off - player.up_direction * _vert).length()
	print("    standing on: %s" % _floor_desc)
	# Physics-vs-bake probe: what does the PHYSICS world contain along the route where the bake found
	# nothing? Distinguishes "terrain collider not resident" (pin/streaming problem: ray hits NOTHING or
	# only a body far below) from "collider present but not baked" (parse/filter problem: ray hits ground
	# near 0 m yet the navmesh coverage line shows X there).
	var _proot := _npc_nav_world_root()
	if _proot != null and "planet_terrain" in _proot and _proot.planet_terrain != null:
		var _pt = _proot.planet_terrain
		print("    terrain chunks: resident=%d loading=%d queued=%d pinned=%d" % [
				_pt._server_collision_chunks.size(), _pt._server_chunk_tasks.size(),
				_pt._server_chunk_queue.size(), _pt._pinned_chunks.size()])
	var _probe_line := ""
	for i in 9:
		var _pp: Vector3 = player.global_position.lerp(target, float(i) / 8.0)
		if not _ray.cast(_space, _pp + player.up_direction * 20.0, _pp - player.up_direction * 60.0,
				_NPC_NAV_COLLISION_MASK, [player.get_rid()]):
			_probe_line += "[%d/8: NOTHING] " % i
		else:
			var _pdy: float = (_ray.hit.position - _pp).dot(player.up_direction)
			_probe_line += "[%d/8: %s %+.1f m] " % [i, _ray.hit.collider.name, _pdy]
	print("    physics ground along route (ray 20 m up -> 60 m down): %s" % _probe_line)
	print("    nearest navmesh is %.2f m %s the NPC and %.2f m sideways  (agent_max_climb=0.40) %s" % [
			absf(_vert), "BELOW" if _vert < 0.0 else "ABOVE", _horiz,
			"  <-- NPC is not on its own navmesh" if absf(_vert) > 0.4 else ""])
	print("    path_points=%d  path_ends_%.2f m_from_goal %s" % [path.size(), path_end_gap,
			"  <-- PARTIAL PATH" if path_end_gap > 1.0 else ""])
	# Which region actually owns the mesh under each end? "Both on mesh" means nothing if they are on
	# two DIFFERENT regions — a query across unconnected regions returns exactly this 2-point stub.
	var our_rid: RID = _npc_box.region
	var own_npc: RID = NavigationServer3D.map_get_closest_point_owner(map, _npc_to_nav(player.global_position))
	var own_goal: RID = NavigationServer3D.map_get_closest_point_owner(map, _npc_to_nav(target))
	print("    mesh owner: NPC=%s  GOAL=%s" % [
			"ours" if own_npc == our_rid else "OTHER REGION", "ours" if own_goal == our_rid else "OTHER REGION"])
	# Sample the straight line NPC->goal. Two DIFFERENT questions, and only the second one matters:
	#   coverage    — is there mesh near this point? (proximity; blind to a wall splitting the mesh)
	#   reachable   — can the NPC actually WALK there? (connectivity; this is what pathing needs)
	# Mesh can be continuous by proximity and still be two islands with a wall between them.
	var _steps := 24
	var _map_line := ""
	var _reach_line := ""
	var _first_block := -1.0
	var _last_ok := 0.0
	for i in _steps + 1:
		var _p: Vector3 = player.global_position.lerp(target, float(i) / float(_steps))
		var _c := _npc_from_nav(NavigationServer3D.map_get_closest_point(map, _npc_to_nav(_p)))
		var _o := NavigationServer3D.map_get_closest_point_owner(map, _npc_to_nav(_p))
		if _c.distance_to(_p) > 1.5:
			_map_line += "X"          # no navmesh here at all
		elif _o == our_rid:
			_map_line += "."          # our baked mesh
		else:
			_map_line += "o"          # a different region's mesh
		var _pth := NavigationServer3D.map_get_path(map, _npc_to_nav(player.global_position), _npc_to_nav(_c), true)
		var _ok: bool = _pth.size() > 0 and _npc_from_nav(_pth[_pth.size() - 1]).distance_to(_c) < 1.0
		_reach_line += "." if _ok else "X"
		if _ok:
			_last_ok = player.global_position.distance_to(_p)
		elif _first_block < 0.0:
			_first_block = player.global_position.distance_to(_p)
	print("    coverage    ('.'=ours 'o'=other 'X'=none)   over %.0f m: %s" % [
			player.global_position.distance_to(target), _map_line])
	print("    REACHABILITY('.'=can walk 'X'=cannot)        over %.0f m: %s" % [
			player.global_position.distance_to(target), _reach_line])
	if _first_block >= 0.0:
		print("    NPC can walk out to %.1f m; first UNREACHABLE point is %.1f m away  <-- the barrier is there" % [
				_last_ok, _first_block])
	# Navmesh height along the route, relative to the NPC (measured along up). A STEP larger than
	# agent_max_climb splits the mesh into islands you cannot walk between — mesh exists on both sides, so
	# coverage looks perfect while reachability dies. This is the shape of a doorway sill / a building
	# floor sitting proud of the terrain outside it.
	var _prof := ""
	var _prev := 0.0
	var _max_step := 0.0
	var _step_at := 0.0
	for i in _steps + 1:
		var _p: Vector3 = player.global_position.lerp(target, float(i) / float(_steps))
		var _c := _npc_from_nav(NavigationServer3D.map_get_closest_point(map, _npc_to_nav(_p)))
		var _dy: float = (_c - player.global_position).dot(player.up_direction)
		if i > 0 and absf(_dy - _prev) > _max_step:
			_max_step = absf(_dy - _prev)
			_step_at = player.global_position.distance_to(_p)
		_prev = _dy
		_prof += "%+.1f " % _dy
	print("    navmesh height along route (m, rel. NPC): %s" % _prof)
	# Where does the baked mesh actually live, and how big is the island the NPC is standing on? The
	# route samples only look along one line; a ring shows the island's true size in every direction.
	if _npc_box.mesh != null:
		var _vs := _npc_box.mesh.get_vertices()
		if _vs.size() > 0:
			var _vb := AABB(_vs[0], Vector3.ZERO)
			for _v in _vs:
				_vb = _vb.expand(_v)
			print("    navmesh lives at (nav space) pos=%s size=%s  [must be near 0,0,0 - NPC is at %s]" % [
					_vb.position.round(), _vb.size.round(), _npc_to_nav(player.global_position).round()])
	var _ring := ""
	var _island := 0.0
	for _r in [1.0, 2.0, 4.0, 8.0, 16.0, 32.0]:
		var _hits := 0
		for _a in 8:
			var _dir: Vector3 = Vector3.RIGHT.rotated(Vector3.UP, TAU * float(_a) / 8.0)
			var _wp: Vector3 = player.global_position + (_npc_box.frame.global_transform.basis * _dir) * _r
			var _cc := _npc_from_nav(NavigationServer3D.map_get_closest_point(map, _npc_to_nav(_wp)))
			var _pp := NavigationServer3D.map_get_path(map, _npc_to_nav(player.global_position), _npc_to_nav(_cc), true)
			if _pp.size() > 0 and _npc_from_nav(_pp[_pp.size() - 1]).distance_to(_cc) < 1.0:
				_hits += 1
		_ring += "%dm:%d/8  " % [int(_r), _hits]
		if _hits > 0:
			_island = _r
	print("    reachable ring around NPC: %s  -> island reaches ~%.0f m" % [_ring, _island])
	print("    biggest step %.2f m at %.1f m from the NPC (agent_max_climb=%.2f) %s" % [
			_max_step, _step_at, 0.4,
			"  <-- OVER max climb: this is what splits the mesh" if _max_step > 0.4 else ""])
	print("    up_direction=%s  angle_vs_BAKE_FRAME_up=%.1f deg %s" % [player.up_direction, up_err,
			"  <-- bake frame is not aligned to the ground; it rasterizes as a slope" if up_err > 30.0 else ""])

## The NPC destination in GLOBAL space. player.npc_go_to_position is stored in the NPC PARENT's frame
## (so a destination stays glued to the planet it was given on, instead of drifting when the planet moves
## or the origin rebases), but NavigationAgent3D.target_position and every global_position comparison are
## world-space — so convert on each read rather than caching a global that goes stale.
func _npc_target_global() -> Vector3:
	var _parent = player.get_parent()
	if _parent is Node3D:
		return (_parent as Node3D).global_transform * player.npc_go_to_position
	return player.npc_go_to_position

## Ground-plane distance from the body to the goal. Height is projected out (gravity owns the vertical
## axis, and the goal may sit a bit above/below the exact ground the NPC settles on) so it can't gate
## arrival. Caller must have already checked player.npc_go_to_position != null.
func _npc_ground_dist_to_goal() -> float:
	var _d: Vector3 = _npc_target_global() - player.global_position
	_d -= player.up_direction * _d.dot(player.up_direction)
	return _d.length()

## The NPC reached its destination: clear the goal (so _npc_physics_process stops re-baking / re-pathing
## and idles) and tell the brain, ONCE. Clearing the goal is what makes this edge-triggered — the arrival
## branch can't be reached again until a new npc_go_to_position arrives.
##
## npc_arrived goes out as a MERGED property, i.e. a sticky state, not a one-shot event: it stays true on
## the brain's side until the brain acks it with the "npc_arrived_ack" action, which resets it to false
## (see server_action_received). Without that ack the next journey would begin with a stale true.
func _npc_notify_arrived() -> void:
	player.npc_go_to_position = null
	# Forget the goal we were tracking rather than comparing against it: the brain may well send the very
	# same position again (re-dispatched to the same workplace), and an unchanged value would not look
	# like a new goal — the next journey would then inherit this one's detour count and watchdog state.
	_npc_goal_seen = null
	player.server_send_properties_to_client({"npc_arrived": true})

# Constant angular speed of the stand-and-face turn (rad/s): half a turn per second, a calm human
# pivot. The walk turn (_npc_face) keeps its own exponential smoothing.
const _NPC_FACE_TURN_SPEED: float = PI

## Pivot the standing NPC toward player.npc_face_position at constant speed, rotating around its own
## up axis so the body stays upright in any gravity frame (a planet included). Cleared once aligned.
## Runs from the no-destination branch of _npc_physics_process; the emit_move right after it
## replicates each step, so clients see the same smooth turn.
func _npc_update_face_target(delta: float) -> void:
	if player.npc_face_position == null:
		return
	var _parent = player.get_parent()
	var target: Vector3 = (_parent as Node3D).global_transform * player.npc_face_position \
			if _parent is Node3D else player.npc_face_position
	var up: Vector3 = player.up_direction
	# Both the goal direction and the current forward, projected on the ground plane: facing is a
	# yaw-only affair, the head pitch handles the vertical component.
	var to: Vector3 = target - player.global_position
	to = to - up * to.dot(up)
	var fwd: Vector3 = -player.global_basis.z
	fwd = fwd - up * fwd.dot(up)
	if to.length_squared() < 0.0001 or fwd.length_squared() < 0.0001:
		# Standing on (or gimbal-locked against) the target: nothing sane to face.
		player.npc_face_position = null
		return
	to = to.normalized()
	fwd = fwd.normalized()
	var ang: float = fwd.signed_angle_to(to, up)
	var max_step: float = _NPC_FACE_TURN_SPEED * delta
	if absf(ang) <= max_step:
		player.global_basis = Basis.looking_at(to, up).orthonormalized()
		player.npc_face_position = null
		return
	player.global_basis = Basis.looking_at(fwd.rotated(up, clampf(ang, -max_step, max_step)), up) \
			.orthonormalized()

## Turn the NPC's body toward its walk direction (a real player's rotation comes from client input,
## which an NPC has none of). -Z faces the direction — the same convention the input path uses
## (forward input is Vector3(0,0,-1) through global_basis) — with the body kept upright along
## up_direction, so it works on a planet where "up" is radial. Smoothed with an exponential factor so
## corners turn naturally instead of snapping; frame-rate independent.
func _npc_face(direction: Vector3, delta: float) -> void:
	if direction.length_squared() < 0.0001:
		return
	var _target := Basis.looking_at(direction, player.up_direction)
	var _t: float = 1.0 - exp(-_NPC_TURN_SHARPNESS * delta)
	player.global_basis = player.global_basis.orthonormalized().slerp(_target, _t)

## Forget everything the watchdog has learned. Called when the NPC is handed a NEW goal: the old
## recovery state describes a journey that is over, and a detour picked for it would drag the NPC the
## wrong way.
func _npc_reset_recovery() -> void:
	_npc_progress_ref = player.global_position
	_npc_progress_timer = 0.0
	_npc_recover_step = 0
	_npc_detour = null
	_npc_detour_timer = 0.0
	_npc_detour_count = 0
	_npc_wedge_warned = false

## How long the watchdog waits before judging headway again. The first rungs (re-bake, snap, first
## detour) come every _NPC_PROGRESS_WINDOW; past them the wait doubles per failed attempt, up to
## _NPC_STUCK_BACKOFF_MAX — an NPC that cannot get out stays cheap instead of re-querying forever.
func _npc_stuck_window() -> float:
	if _npc_recover_step < 3:
		return _NPC_PROGRESS_WINDOW
	return minf(_NPC_PROGRESS_WINDOW * pow(2.0, float(_npc_recover_step - 2)), _NPC_STUCK_BACKOFF_MAX)

## Progress watchdog. An NPC that covers less than _NPC_PROGRESS_MIN of ground in _NPC_PROGRESS_WINDOW
## is not getting anywhere — wedged on geometry, orbiting a waypoint, or parked at the closest reachable
## point to a goal it cannot actually reach — so climb one rung of the recovery ladder.
##
## Measured over a WINDOW, not per frame. The previous test (moved less than 5 cm since the last frame
## that moved 5 cm) only ever caught a body at a dead stop: an NPC scraping along a wall at 0.3 m/s
## reset the timer every single frame and stayed stuck forever.
func _npc_update_stuck(delta: float) -> void:
	if _npc_box_pending != null or _npc_box == null or not _npc_box.published:
		# Waiting for a nav box to bake (the next cell along the route, or the first one): standing
		# still is the right thing to do, not a wedge — escalating here snapped and detoured NPCs
		# that were merely early at a cell edge.
		_npc_progress_timer = 0.0
		_npc_progress_ref = player.global_position
		return
	_npc_progress_timer += delta
	if _npc_recover_step > 0 and _npc_progress_timer < _npc_stuck_window() \
			and player.global_position.distance_to(_npc_progress_ref) >= _NPC_PROGRESS_MIN:
		# Moving again in the middle of a long back-off wait (unblocked, pushed): back to normal NOW,
		# not at the end of a 60 s window.
		_npc_progress_timer = 0.0
		_npc_progress_ref = player.global_position
		_npc_recover_step = 0
		return
	if _npc_progress_timer < _npc_stuck_window():
		return
	var _moved: float = player.global_position.distance_to(_npc_progress_ref)
	_npc_progress_timer = 0.0
	_npc_progress_ref = player.global_position
	if _moved >= _NPC_PROGRESS_MIN:
		_npc_recover_step = 0  # walking normally again: the ladder starts from the bottom next time
		return
	_npc_recover_step += 1
	_npc_try_unstick()

## One rung of recovery for an NPC that has stopped making headway, escalating with _npc_recover_step so
## the cheap and safe fixes are tried before the disruptive ones:
##   1. re-bake and re-path — a stale mesh, a goal that moved, or a bake that was still running;
##   2. snap back onto the navmesh — a body wedged just off its own mesh (tightly gated, see below);
##   3+ detour — abandon the direct route and walk to a reachable intermediate point first. This is the
##      rung that gets an NPC out of a dead end, or around an obstacle its direct route keeps hugging,
##      at the cost of a longer walk.
## Rungs 3+ repeat with a rotating sample phase, so successive attempts explore different sides instead
## of re-picking the direction that just failed.
func _npc_try_unstick() -> void:
	if _npc_recover_step == 1:
		_npc_request_fresh_coverage()
		_npc_repath()
		return
	if _npc_recover_step == 2:
		_npc_snap_onto_mesh()
		_npc_repath()
		return
	if not _npc_pick_detour():
		# Nothing reachable to detour through — the NPC is walled in, or the mesh around it is stale.
		# Fall back to the cheap rungs rather than standing still.
		_npc_request_fresh_coverage()
		_npc_snap_onto_mesh()
	_npc_repath()

## Rung 1 of the ladder: ask the cache for a re-bake of the ground under us. Shared box, so this is
## gated: a box baked recently is not stale, and an NPC merely waiting for its NEXT box at the edge of
## the current one is not stuck — re-baking would only delay the bake it is waiting for.
func _npc_request_fresh_coverage() -> void:
	if _npc_cache == null or _npc_box_pending != null:
		return
	_npc_cache.invalidate_around(player.global_position, 8.0, _NPC_STUCK_REBAKE_MIN_AGE)
	_npc_ensure_coverage()

## Pick a reachable intermediate point to route through, so a blocked NPC takes a different way round
## even if it is longer. Stores it in _npc_detour and returns true on success.
##
## Candidates sit on a ring of _NPC_DETOUR_RADIUS around the NPC. Being ON the mesh is not enough — the
## point must be on OUR side of the walls, so each one is probed with a real path query and kept only if
## the route actually ENDS there (an unreachable target yields a stub that stops against the geometry in
## between). Among the survivors we take the one closest to the real goal, which keeps the detour
## purposeful instead of sending the NPC wandering.
func _npc_pick_detour() -> bool:
	var _map: RID = _npc_map()
	if _map == RID() or NavigationServer3D.map_get_iteration_id(_map) == 0:
		return false
	var _here_nav: Vector3 = _npc_to_nav(player.global_position)
	var _goal: Vector3 = _npc_target_global()
	# Rotate the ring between attempts so a repeat does not re-pick the direction that just failed.
	var _phase: float = float(_npc_recover_step) * 0.7
	var _best = null
	var _best_score: float = INF
	var _tq: int = Time.get_ticks_usec() if PropNet.prof_on else 0
	# Snap the ring onto the mesh first (cheap-ish), keep the candidates nearest the goal, and only
	# path-check those: reachability is the expensive question.
	var _cands: Array = []
	for i in range(_NPC_DETOUR_SAMPLES):
		var _ang: float = TAU * float(i) / float(_NPC_DETOUR_SAMPLES) + _phase
		# Nav space has +Y up by construction (see NpcNavCache._surface_frame), so the ring lies in XZ.
		var _cand: Vector3 = _here_nav + Vector3(cos(_ang), 0.0, sin(_ang)) * _NPC_DETOUR_RADIUS
		var _on_mesh: Vector3 = NavigationServer3D.map_get_closest_point(_map, _cand)
		var _world: Vector3 = _npc_from_nav(_on_mesh)
		if player.global_position.distance_to(_world) < _NPC_DETOUR_RADIUS * 0.5:
			continue  # snapped back to roughly where we already stand: not a different route
		_cands.append([_world.distance_to(_goal), _on_mesh, _world])
	_cands.sort_custom(func(a, b): return a[0] < b[0])
	for k in mini(_NPC_DETOUR_PROBES, _cands.size()):
		var _on_mesh: Vector3 = _cands[k][1]
		var _probe := NavigationServer3D.map_get_path(_map, _here_nav, _on_mesh, true)
		if _probe.size() < 2 or _probe[_probe.size() - 1].distance_to(_on_mesh) > 1.0:
			continue  # cannot actually get there from here
		_best = _cands[k][2]
		_best_score = _cands[k][0]
		break
	if PropNet.prof_on:
		PropNet.prof_npc_nav_usec += Time.get_ticks_usec() - _tq
		PropNet.prof_npc_detour_usec += Time.get_ticks_usec() - _tq
		PropNet.prof_npc_nav_queries += _NPC_DETOUR_SAMPLES + _NPC_DETOUR_PROBES
	if _best == null:
		return false
	_npc_detour = _best
	_npc_detour_timer = _NPC_DETOUR_TIMEOUT
	_npc_detour_count += 1
	if _npc_detour_count == 6:
		# Loud once per goal, not per detour. Six different ways round and still no arrival: the goal is
		# very likely unreachable (sealed room, wrong side of a wall) rather than merely awkward. The NPC
		# keeps trying regardless — it just does so on the record, so the schedule stalling upstream has
		# a visible cause.
		push_warning("NPC %s has taken %d detours without reaching goal %s; it may be unreachable"
				% [player.name, _npc_detour_count, player.npc_go_to_position])
		if _npc_nav_report < 0:
			_npc_nav_report = 1 if SettingsManager._server_ini_flag("debug", "npc_nav_report") else 0
		if _npc_nav_report == 1:
			# One full diagnostic for THIS failure (coverage / reachability along the route, physics
			# ground, box state): the only way to tell an unreachable goal from a coverage hole.
			_npc_debug_report()
	return true

## Retire the active detour once it has been reached or has run out of time, so the NPC goes back to
## aiming at its real goal.
func _npc_update_detour(delta: float) -> void:
	if _npc_detour == null:
		return
	_npc_detour_timer -= delta
	var _d: Vector3 = (_npc_detour as Vector3) - player.global_position
	_d -= player.up_direction * _d.dot(player.up_direction)
	if _npc_detour_timer <= 0.0 or _d.length() <= _NPC_ARRIVED_DIST:
		_npc_detour = null
		_npc_repath()

## Where the ROUTE currently aims: the active detour if there is one, else the real goal. Arrival keeps
## being judged against the real goal (_npc_ground_dist_to_goal), so a detour can never be mistaken for
## the destination and acked to the brain.
func _npc_route_target_global() -> Vector3:
	if _npc_detour != null:
		return _npc_detour
	return _npc_target_global()

## Nudge a wedged NPC back onto the navmesh. This ASSIGNS global_position, i.e. it moves the body with no
## collision test whatsoever — the one and only way an NPC can end up on the far side of a solid wall. So
## every snap is gated: an unchecked one teleports the NPC THROUGH the hab it is leaning on, which both
## looks like "the NPC walked through the wall" and hides the pathing bug that wedged it in the first
## place. When in doubt, leave it stuck — a visibly stuck NPC is a bug report; a tunnelling one is a
## mystery.
func _npc_snap_onto_mesh() -> void:
	if _npc_box == null or not _npc_box.published:
		return
	var _nav_map: RID = _npc_map()
	# A query against a map that has not synced yet (or holds no region) does NOT fail loudly — it
	# quietly returns Vector3.ZERO. Snapping to that teleports the NPC to the world origin.
	if NavigationServer3D.map_get_iteration_id(_nav_map) == 0:
		return
	# Bias the search below the NPC (along -up) so we land on ground mesh rather than a roof directly
	# overhead that is also horizontally walkable.
	var _ground_search: Vector3 = player.global_position - player.up_direction * 50.0
	var _nearest_nav := NavigationServer3D.map_get_closest_point(_nav_map, _npc_to_nav(_ground_search))
	if _nearest_nav == Vector3.ZERO:
		return  # query failed; see above
	var _nearest := _npc_from_nav(_nearest_nav)
	var _gap: float = player.global_position.distance_to(_nearest)
	# Only accept mesh we are essentially standing on already. A far snap means the NPC is pressed
	# against geometry its path wrongly crosses, and the nearest mesh is THROUGH that geometry.
	if _gap > 0.3 and _gap <= _NPC_STUCK_SNAP_MAX:
		player.global_position = _nearest + player.up_direction * 0.05
	elif _gap > _NPC_STUCK_SNAP_MAX and not _npc_wedge_warned:
		_npc_wedge_warned = true
		push_warning("NPC %s wedged %.1f m off the navmesh; refusing to snap (it would tunnel through geometry)"
				% [player.name, _gap])

## Replicate the NPC's authoritative pose to clients (same emitter the input path uses, so the
## frame it declares is derived from the tree in one place — see Player.emit_move). Only when the
## pose actually changed at the wire's own precision: the server handler drops unchanged moves
## anyway, but 47 NPCs standing still paid the signal + handler (~20 us each) every tick to be
## dropped. A reparent replicates through _safe_reparent_and_sync, which emits unconditionally.
var _npc_emitted_pos: Vector3 = Vector3.INF
var _npc_emitted_rot: Vector3 = Vector3.INF

func _npc_emit_move() -> void:
	var pos: Vector3 = snapped(player.position, Vector3(0.001, 0.001, 0.001))
	var rot: Vector3 = snapped(player.rotation, Vector3(0.0001, 0.0001, 0.0001))
	if pos == _npc_emitted_pos and rot == _npc_emitted_rot:
		return
	_npc_emitted_pos = pos
	_npc_emitted_rot = rot
	player.emit_move()
## Make sure the NPC has a nav box to path on: the shared per-planet cache hands out a box covering
## the NPC (and, when possible, its goal), baking a new one AHEAD of the NPC when it walks out of the
## usable area of the current one. Cheap enough to run every tick: the common case is one AABB test.
##
## Two references are kept. `_npc_box` is what we PATH on and is always published; `_npc_box_pending`
## is a box we asked for that is still baking — the NPC keeps walking its current path on the old box
## until the cache signals the new one, then switches. A box switch changes NAV SPACE (the frame), so
## the path is dropped and re-issued against the new map.
func _npc_ensure_coverage() -> void:
	# FAST PATH, every tick: one frame-local transform and two flag reads. Cache / root resolution,
	# expiry and the request itself only run when something changed or every _NPC_COV_SLOW_EVERY
	# ticks — at 47 NPCs the full path cost 1.6 ms per physics step, a tenth of the whole NPC tick.
	_npc_cov_ticks += 1
	if _npc_cache != null and _npc_box != null and _npc_box_pending == null \
			and (_npc_cov_ticks % _NPC_COV_SLOW_EVERY) != 0 \
			and not _npc_box.freed and not _npc_box.dirty:
		var _l: Vector3 = _npc_box.to_local(player.global_position)
		if _npc_box.covers_local(_l, NpcNavCache.INNER):
			PropNet.prof_npc_cov[0] += 1
			return
		PropNet.prof_npc_cov[6] += 1
		if not _npc_box.covers_local(_l, 0.0):
			_npc_drop_box()  # left the box entirely (teleport): its path points are meaningless now
	elif PropNet.prof_on:
		if _npc_cache == null:
			PropNet.prof_npc_cov[1] += 1
		elif _npc_box == null:
			PropNet.prof_npc_cov[2] += 1
		elif _npc_box_pending != null:
			PropNet.prof_npc_cov[3] += 1
		elif _npc_box.freed or _npc_box.dirty:
			PropNet.prof_npc_cov[4] += 1
		else:
			PropNet.prof_npc_cov[5] += 1
	var _root: Node3D = _npc_nav_world_root()
	if _root == null:
		return
	var _cache := NpcNavCache.for_root(_root)
	if _cache != _npc_cache:
		# New world (planet change): boxes belong to a cache; nothing carries over.
		_npc_release_boxes()
		if _npc_cache != null and is_instance_valid(_npc_cache) \
				and _npc_cache.box_baked.is_connected(_on_npc_box_baked):
			_npc_cache.box_baked.disconnect(_on_npc_box_baked)
		_npc_cache = _cache
		if not _npc_cache.box_baked.is_connected(_on_npc_box_baked):
			_npc_cache.box_baked.connect(_on_npc_box_baked)
	var _pos: Vector3 = player.global_position
	if _npc_box != null and (_npc_box.freed or not _npc_box.covers(_pos, 0.0)):
		_npc_drop_box()
	var _now: float = _npc_cache.clock.call()
	if _npc_box != null and _npc_box_pending == null and _npc_box.covers(_pos, NpcNavCache.INNER) \
			and _npc_box.is_fresh(_now, NpcNavCache.box_ttl_s):
		return  # well inside a live box (slow-path re-check: expiry, world root)
	_npc_adopt_box(_npc_cache.request_box(_pos, _npc_target_global(), player.up_direction))

## Take `box` from the cache: switch now if it is published, else wait for it (see _on_npc_box_baked).
func _npc_adopt_box(box: NpcNavCache.NavBox) -> void:
	if box == _npc_box:
		# Same box (the cache may just have re-queued it): a stale pending request is moot.
		if _npc_box_pending != null:
			_npc_cache.release(_npc_box_pending)
			_npc_box_pending = null
		return
	if box.published:
		_npc_switch_box(box)
		return
	if box == _npc_box_pending:
		return
	if _npc_box_pending != null:
		_npc_cache.release(_npc_box_pending)
	_npc_box_pending = box
	_npc_cache.acquire(box)

## Path on `box` from now on: release what we held, drop the path (it was in the old frame), repath.
func _npc_switch_box(box: NpcNavCache.NavBox) -> void:
	if _npc_box_pending != null and _npc_box_pending != box:
		_npc_cache.release(_npc_box_pending)
	_npc_box_pending = null
	if _npc_box != null and _npc_box != box:
		_npc_cache.release(_npc_box)
	if _npc_box != box:
		_npc_cache.acquire(box)
	_npc_box = box
	_npc_path = PackedVector3Array()
	_npc_path_idx = 0
	_npc_repath()

func _npc_drop_box() -> void:
	if _npc_box != null and _npc_cache != null and is_instance_valid(_npc_cache):
		_npc_cache.release(_npc_box)
	_npc_box = null
	_npc_path = PackedVector3Array()
	_npc_path_idx = 0

## Let go of every box reference (despawn / world change). Never touches `player`.
func _npc_release_boxes() -> void:
	if _npc_cache != null and is_instance_valid(_npc_cache):
		if _npc_box != null:
			_npc_cache.release(_npc_box)
		if _npc_box_pending != null:
			_npc_cache.release(_npc_box_pending)
	_npc_box = null
	_npc_box_pending = null
	_npc_path = PackedVector3Array()
	_npc_path_idx = 0

## The cache published a bake. Ours to switch to, or a re-bake of the box we stand on: either way the
## path was computed against a previous mesh, so re-issue it — on a randomised short delay, so fifty
## NPCs sharing the box do not all query in this one frame.
func _on_npc_box_baked(box: NpcNavCache.NavBox) -> void:
	if box == _npc_box_pending:
		_npc_switch_box(box)
		_npc_path_retry_timer = randf() * 0.5
	elif _npc_box != null and box.block == _npc_box.block:
		# Our own tile or a NEIGHBOUR tile of the block landed. Re-route only when that can change the
		# route: the world changed in a tile our route crosses (a truck parked on it), or our route does
		# not reach its target yet (the map just grew: the way round the building may exist now). A TTL
		# refresh of an unchanged world changes nothing, and dropping every NPC's path on each landing
		# was the whole block repathing at ~3 ms a query (preprod 2026-10-20: 74-123 queries/s, 30 tps).
		if (box.world_changed and _npc_route_crosses(box)) or _npc_route_incomplete():
			_npc_path = PackedVector3Array()
			_npc_path_idx = 0
			_npc_path_retry_timer = randf() * 0.5

## True when there is no route left to follow, the one we have stops short of its target (partial path
## against a wall, a gap in the map), or the recovery ladder is running (the route is not working).
func _npc_route_incomplete() -> bool:
	if _npc_path_idx >= _npc_path.size() or _npc_recover_step > 0 or player.npc_go_to_position == null:
		return true
	var _d: Vector3 = _npc_from_nav(_npc_path[_npc_path.size() - 1]) - _npc_route_target_global()
	_d -= player.up_direction * _d.dot(player.up_direction)
	return _d.length() > _NPC_ARRIVED_DIST

## True when a leg of the rest of our route may cross `box`'s cell: each leg's XZ bounding rectangle is
## tested against the cell (nav space, same sector), so a leg cutting a corner of the cell with no
## waypoint inside it still counts. Conservative: a long diagonal leg may count without crossing.
## Same block, so the path points and the cell centre are both in the block's sector frame.
func _npc_route_crosses(box: NpcNavCache.NavBox) -> bool:
	var _h: float = NpcNavCache.HALF
	for i in range(maxi(_npc_path_idx - 1, 0), _npc_path.size()):
		var _a: Vector3 = _npc_path[i]
		var _b: Vector3 = _npc_path[mini(i + 1, _npc_path.size() - 1)]
		if minf(_a.x, _b.x) <= box.centre.x + _h and maxf(_a.x, _b.x) >= box.centre.x - _h \
				and minf(_a.z, _b.z) <= box.centre.z + _h and maxf(_a.z, _b.z) >= box.centre.z - _h:
			return true
	return false

func _npc_debug_now() -> float:
	return _npc_cache.clock.call() if _npc_cache != null else 0.0

## The map every NPC nav query must go through: our box's private one. RID() before we have a box —
## NEVER the world map: its designer regions live at raw 1e10 coordinates where queries are meaningless,
## and _npc_snap_onto_mesh could snap onto a city navmesh we have no path on.
func _npc_map() -> RID:
	if _npc_box != null and not _npc_box.freed:
		return _npc_box.map
	return RID()

## World point → NAV SPACE (our box's frame), and back. EVERY navigation query and result must go
## through these — see NpcNavCache for why the mesh must live near the origin (21-bit PointKeys).
func _npc_to_nav(world_point: Vector3) -> Vector3:
	if _npc_box == null or _npc_box.freed:
		return world_point
	return _npc_box.to_local(world_point)

func _npc_from_nav(nav_point: Vector3) -> Vector3:
	if _npc_box == null or _npc_box.freed:
		return nav_point
	return _npc_box.from_local(nav_point)

## Ask the server for a fresh route to the goal, in nav space. Re-issued on a timer; over the server's
## path-query budget of this tick (NpcNavCache.take_path_query) the route we have is kept and the
## query is retried on our next tick.
func _npc_repath() -> void:
	if _npc_box == null or not _npc_box.published or _npc_box.freed or player.npc_go_to_position == null:
		_npc_path = PackedVector3Array()
		_npc_path_idx = 0
		return
	if NavigationServer3D.map_get_iteration_id(_npc_box.map) == 0:
		_npc_path = PackedVector3Array()
		_npc_path_idx = 0
		return  # map not synced yet (async iteration); queries would silently return nothing
	if not NpcNavCache.take_path_query():
		_npc_path_retry_timer = 0.0
		return
	_npc_path_idx = 0
	var _tq: int = Time.get_ticks_usec()
	_npc_path = NavigationServer3D.map_get_path(_npc_box.map,
			_npc_to_nav(player.global_position), _npc_to_nav(_npc_route_target_global()), true)
	NpcNavCache.spent_path_query(Time.get_ticks_usec() - _tq)
	if PropNet.prof_on:
		var _tq2: int = Time.get_ticks_usec()
		PropNet.prof_npc_nav_usec += _tq2 - _tq
		PropNet.prof_npc_nav_queries += 1
		PropNet.prof_npc_path_usec += _tq2 - _tq
		_tq = _tq2
	_npc_widen_path_corners()
	if PropNet.prof_on:
		PropNet.prof_npc_nav_usec += Time.get_ticks_usec() - _tq
		PropNet.prof_npc_widen_usec += Time.get_ticks_usec() - _tq

## Push the path's interior corners off the geometry they hug.
##
## map_get_path funnels the corridor, so every interior corner sits exactly ON a navmesh vertex — and
## the mesh boundary is agent_radius (0.30 m) from the wall, of which the capsule (0.265 m) eats all but
## ~3 cm. Walking that line, the slightest turn overshoot scrapes the wall, which is the "NPC wedged on
## the corner of a wall" bug. Each corner is therefore nudged along the OUTWARD bisector of its two legs
## (`in - out` points away from the vertex the path wraps around) by _NPC_CORNER_CLEARANCE.
##
## The nudge is validated, never blind: a candidate that leaves the mesh is halved, then quartered, then
## dropped. That is what keeps narrow openings working — inside a 0.9 m door the corridor is only 0.3 m
## wide once eroded, so there is nowhere to push and the corner simply stays where the funnel put it.
## Do NOT "fix" corner scraping by raising agent_radius instead: 0.3 is already the widest radius a
## 0.9 m door can pass (0.9 - 2*0.3 = 0.3 m of corridor left, i.e. 3 cells at cell_size 0.1).
func _npc_widen_path_corners() -> void:
	if _npc_path.size() < 3:
		return
	# Every bisector is measured on the ORIGINAL path, never on the partly-widened one. Recast chamfers a
	# convex corner into two vertices ~0.2 m apart, so with in-place reads the second corner takes its
	# incoming leg from the already-moved first one — the bisector then points along the wall instead of
	# away from it, and the push lands INSIDE the geometry (measured: straight into the wall it was
	# supposed to clear).
	var _src := PackedVector3Array(_npc_path)
	# Only the corners we will reach before the next repath: each probe scans the whole block map
	# (~1.8 ms at the depot), and a 100 m route can have twenty corners we never walk.
	for i in range(1, mini(_src.size() - 1, 1 + _NPC_WIDEN_MAX_CORNERS)):
		var _cur: Vector3 = _src[i]
		# Nav space has +Y up by construction (see NpcNavCache._surface_frame), so the ground plane is XZ and no
		# projection along up_direction is needed here.
		var _in: Vector3 = _cur - _src[i - 1]
		var _out: Vector3 = _src[i + 1] - _cur
		_in.y = 0.0
		_out.y = 0.0
		if _in.length_squared() < 0.0001 or _out.length_squared() < 0.0001:
			continue
		var _push: Vector3 = _in.normalized() - _out.normalized()
		if _push.length_squared() < 0.0001:
			continue  # straight through: not a corner, nothing to widen
		_push = _push.normalized()
		for _f in [1.0, 0.5, 0.25]:
			var _cand: Vector3 = _cur + _push * (_NPC_CORNER_CLEARANCE * _f)
			var _snap: Vector3 = NavigationServer3D.map_get_closest_point(_npc_map(), _cand)
			if _snap.distance_to(_cand) <= _NPC_CORNER_ON_MESH_EPS:
				_npc_path[i] = _snap  # the snapped point, so the waypoint is guaranteed ON the mesh
				break

## Next point to steer at, in WORLD space, or null when there is no usable path left. Consumes waypoints
## we have already reached.
##
## A waypoint is only dropped once we are standing on it (_NPC_WAYPOINT_REACHED) or have walked PAST it
## — past the plane through it, perpendicular to the leg that led there. Dropping it any earlier means
## steering at the waypoint that follows the corner from before the corner: a shortcut straight into the
## wall, with only ~3 cm of clearance to absorb it. See _NPC_WAYPOINT_REACHED.
func _npc_next_path_point():
	while _npc_path_idx < _npc_path.size():
		var _p: Vector3 = _npc_from_nav(_npc_path[_npc_path_idx])
		# Compare in the ground plane: gravity owns the vertical axis, so height must not gate arrival.
		var _d: Vector3 = _p - player.global_position
		_d -= player.up_direction * _d.dot(player.up_direction)
		var _dist: float = _d.length()
		if _dist <= _NPC_WAYPOINT_REACHED:
			_npc_path_idx += 1
			continue
		# Passed it? Needs a leg to measure along (path[0] is our own position, so it has none) and only
		# counts from nearby — see _NPC_PASSED_MAX_DIST.
		if _npc_path_idx > 0 and _dist < _NPC_PASSED_MAX_DIST:
			var _leg: Vector3 = _p - _npc_from_nav(_npc_path[_npc_path_idx - 1])
			_leg -= player.up_direction * _leg.dot(player.up_direction)
			if _leg.length_squared() > 0.0001 and _d.dot(_leg.normalized()) < 0.0:
				_npc_path_idx += 1
				continue
		return _p
	return null

## Let go of our nav boxes when the NPC is destroyed. Deliberately NOT _exit_tree: this role is a child
## node, and Node.reparent() (leaving a building, a teleport) takes it out of the tree and back — the
## old per-NPC bake was freed and fully redone on every reparent that way.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_npc_release_boxes()
		if _npc_cache != null and is_instance_valid(_npc_cache) \
				and _npc_cache.box_baked.is_connected(_on_npc_box_baked):
			_npc_cache.box_baked.disconnect(_on_npc_box_baked)

## The node the bake TRAVERSES for source geometry: the whole world the NPC can walk around in.
##
## Emphatically NOT player.get_parent(). A player is parented to the APARTMENT it spawned in (the spawn
## event sends parent_id == spawn_appartment_id, e.g. "tarsis_3-1002"), so grouping the parent parses
## that one apartment's collider and nothing else — measured: 38 polys of apartment floor, identical
## under every bake setting, leaving the NPC able to walk only as far as its own wall. The planet is the
## node that actually holds the terrain chunks AND the city (the city spawns with the planet as parent).
func _npc_nav_world_root() -> Node3D:
	# The body the NPC belongs to (not the grandparent of its gravity area, which is only the planet
	# while that area is PlanetGravity).
	var _planet: Planet = Planet.of(player)
	if _planet != null:
		return _planet
	# In space, or no gravity area registered yet: fall back to the whole scene. Broader parse than we
	# want, but correct — better than silently baking one room.
	return get_tree().get_current_scene() as Node3D

## True when a screen tap at [param p] (the body's frame, from its feet) [param since_ms] after the last
## one may be relayed: within the eye's height plus an arm's reach, not faster than TAP_MIN_MS. Pure.
static func may_relay_tap(p: Vector3, since_ms: int) -> bool:
	return since_ms >= TAP_MIN_MS and p.length() <= TAP_BODY_REACH_M


## The point (the body's frame) a client's [param data] says as "p", null when it says none.
static func _point_in(data: Dictionary) -> Variant:
	var p: Variant = data.get("p")
	return Vector3(float(p.get("x", 0.0)), float(p.get("y", 0.0)), float(p.get("z", 0.0))) if p is Dictionary else null


## The reach-out gesture, for all to see: the body's clip, and the hand on [param at] (the body's frame) when that is known and
## within bounds. Without a point it plays only if [param anyway].
func _relay_reach(at: Variant, anyway: bool = false) -> void:
	var now: int = Time.get_ticks_msec()
	if at == null or not may_relay_tap(at, now - _last_reach_ms):
		if not anyway:
			return
		at = null
	_last_reach_ms = now
	_stop_gesture()
	_emote_count += 1
	player.server_send_properties_to_client({"action": BodyHands.reach_action(_emote_count, at)})


## A screen took this player's button press (a lift's Call, Up, Stop, Down): an EVENT for the others to
## hear, where the finger last tapped, at a tap's pace. The owner's client played it on the click
## (ScreenTarget.blip); no client asks for it, a screen's own server side does (Player.server_screen_blip).
func relay_screen_blip() -> void:
	var now: int = Time.get_ticks_msec()
	if not may_relay_tap(_last_tap_p, now - _last_blip_ms):
		return
	_last_blip_ms = now
	_blip_count += 1
	player.server_send_properties_to_client({"action": ScreenPoke.blip_action(_blip_count, _last_tap_p)})

## A bed was used (BedSpot.server_use): lie on it with empty hands when nobody does, or get up from it
## when lying there -- standing at its stand point, solid again. Replicated as the seat state ("bed"),
## so the others' avatars and a later arrival see the body lying.
func server_toggle_lying(bed: BedSpot) -> void:
	_seat_count += 1
	if player.lying_on == bed:
		player.lying_on = null
		bed.occupant = null
		player.global_transform = bed.free_stand_transform(_collider.shape, _collider.transform, [player]) \
				if _collider != null else bed.stand_point.global_transform.orthonormalized()
		player.set_seated(false)
		# Standing still: the keys held as we lay down are not the keys held now. Lying, every move the
		# client sent was dropped -- the last kept walked the body off the bed (playtest 2026-10-21); the
		# client says what it holds once it stands (PlayerClient, leaving the bed).
		player.input_direction = Vector2.ZERO
		player.input_from_server["input_direction"] = Vector2.ZERO
		player.server_send_properties_to_client({"action": "unseat:%d" % _seat_count, "seat": ""})
	elif not is_instance_valid(player.lying_on) and not is_instance_valid(bed.occupant) \
			and player.hands_item == null and not is_instance_valid(player._seat_node):
		player.lying_on = bed
		bed.occupant = player
		player.set_seated(true)
		player.server_stow_tools()
		player.server_send_properties_to_client({"action": "seat:bed:%d" % _seat_count, "seat": "bed"})

## Why this player may not use [param target] now, or "" when they may: it must be in their own home,
## within its reach of the eye, and in sight.
## In somebody else's home it is an intrusion, which only a law really in force opens, and on the second press.
func _furniture_refusal(target: FurnitureTarget) -> String:
	var foreign: bool = target.refusal(player) != ""
	if foreign and (player.is_npc or not target.is_lived_in() or not LawWatch.in_force(LawWatch.INTRUSION, player)):
		var home := target.building() as SpawnBuilding
		return "not their home (lives there: '%s')" % (home.occupant_of(target.apartment()) if home != null else "?")
	var reach: float = player.interact_ray.global_position.distance_to(target.aim_point())
	if reach > target.use_range:
		return "out of reach (%.2f m > %.2f m)" % [reach, target.use_range]
	if not _can_see(target):
		return "out of sight (%s)" % _los_ray.get_collider()
	if _is_intrusion(target) and not _confirmed(INTRUSION_ASKED):
		return "asked to confirm the intrusion"
	return ""


## Whether using [param target] is an intrusion: in somebody else's home, but for shutting what stands open.
func _is_intrusion(target: FurnitureTarget) -> bool:
	return target.refusal(player) != "" and not (target is ToggledPart and (target as ToggledPart).is_on)


## What the laws call [param target]. Pure.
static func intrusion_object(target: Node) -> String:
	if target is BedSpot:
		return "bed"
	if target is MovingPart:
		return "drawer" if (target as MovingPart).open_angle_deg == 0.0 else "door"
	return "other"


## May this player sit in [param seat] now: within the seat's reach of the eye, and in sight of it.
## The keys of an `update_property` message its sender may write on their own player, the rest dropped.
## Everything else a player replicates is the server's to say: what was relayed as sent let a client name
## itself, speak past the chat's checks (`conversation`), claim a seat, or have `mining_tool` stored on
## its player and read back as owned at its next login. Pure, for the tests.
static func client_writable(data: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key: String in CLIENT_WRITABLE:
		if data.has(key):
			out[key] = data[key]
	return out


## A {x, y, z} sent by a client as a Vector3; anything else (absent, null, not numbers) is zero. Pure.
static func vector_of(sent: Variant) -> Vector3:
	if not (sent is Dictionary):
		return Vector3.ZERO
	var out := Vector3.ZERO
	for i in 3:
		var value: Variant = (sent as Dictionary).get(["x", "y", "z"][i])
		if value is float or value is int:
			out[i] = float(value)
	return out


## Whether [param point] (world) is within [param reach_m] of the player's eye: the server's bound on what
## a client says it acts on. Wider than the client's own reach, which it does not replace.
func _in_reach(point: Vector3, reach_m: float = REACH_GUARD_M) -> bool:
	return player.interact_ray.global_position.distance_to(point) <= reach_m


## Where [param target] is aimed at: the point it names (a rock piece: its middle), else its origin.
func _aim_point_of(target: Node) -> Vector3:
	return target.aim_point() if target.has_method("aim_point") else (target as Node3D).global_position


func _can_board(seat: VehicleSeat) -> bool:
	return seat.within_reach(player.interact_ray.global_position) and _can_see(seat)


## Server-authoritative "can I actually SEE it?" gate, shared by every look-at interaction (carry, door
## handles, seats, furniture): nothing solid may stand between the eye and the target (SightLine). The
## client runs the same check for its prompts; this one decides.
func _can_see(target: Node) -> bool:
	if _los_ray == null:
		_los_ray = SightLine.make_ray(self)
	return SightLine.can_see(_los_ray, player.interact_ray.global_position, target, player)

## True if a solid wall stands between the eye and the carriable `prop`. Thin wrapper over `_can_see`
## for the carry call sites. A rock piece is gated like the rest: the sight ray goes to the middle of
## the piece (SightLine.first_hit_is, its aim_point) -- sent to its origin, the uncut rock's, it missed
## the piece and a carriable one lost its prompt (playtest 2026-11-10).
func _is_blocked_by_geometry(prop: Node) -> bool:
	return _behind_shut_hatch(prop) or not _can_see(prop)

## A part bolted in a bay is behind that bay's hatch: shut, nobody sees it. The hatch is a mesh that
## swings, not a solid, and the hull it closes counts as the part's own body (SightLine.first_hit_is):
## no ray can tell -- its prompts showed through the shut hatch (playtest 2026-10-21).
func _behind_shut_hatch(prop: Node) -> bool:
	if not prop.has_meta("component_slot_ref"):
		return false
	var slot = prop.get_meta("component_slot_ref")
	return is_instance_valid(slot) and slot.vehicle() != null and not slot.vehicle().bays.hatch_open(slot)

## Put the carried prop DOWN on the placement disc the player is aiming at (see CarryPlacement): into
## a truck bed / a shelf slot when the disc landed on one, else resting on the aimed surface — or, if
## the aim ray hit nothing, in mid-air at the end of the ray, from where it just falls. Placement
## always resolves, so E always releases. Guarded so a repeated/deferred call is a no-op.
func _server_drop_carried_item() -> void:
	if player.hands_item == null:
		return
	var item: RigidBody3D = player.hands_item as RigidBody3D
	WarehouseDelivery.note_dropped_by(item, player)  # who deposits it, whoever shelves it later
	CharpyBlame.note(item, player.client_uuid)  # what it breaks as it lands is theirs (ARES Infra's fines)
	# Use the placement the PHYSICS TICK resolved (at most one frame old), never a fresh query: E
	# arrives on the network dispatch, OUTSIDE the physics step, where the space state gives nothing —
	# the ray would silently miss and drop the crate at the end of the ray instead of on its disc.
	# (Same reason the spawn wheel and the stance check queue their raycasts for the step.)
	var place: Dictionary = _place if _place.has("position") else _resolve_placement()
	_place = {}  # consumed: never let it leak into the next pickup
	# Generic: let the object know it is no longer carried (issue #124).
	if player.hands_item.has_method("set_carried"):
		player.hands_item.set_carried(false)
	player.hands_item.remove_collision_exception_with(player)  # clear any stale exception (belt and braces)
	# Restore what the pickup suppressed: the crate is solid again and owns its own physics.
	if player.hands_item.has_meta("pre_carry_layer"):
		player.hands_item.collision_layer = player.hands_item.get_meta("pre_carry_layer")
		player.hands_item.remove_meta("pre_carry_layer")
	if player.hands_item.has_meta("pre_carry_mask"):
		player.hands_item.collision_mask = player.hands_item.get_meta("pre_carry_mask")
		player.hands_item.remove_meta("pre_carry_mask")
	# Seat it on the disc BEFORE handing it to a bed / shelf: both of them read the body's world
	# position to pick their slot, and the mount (on the chest) is not where the player is aiming.
	player.hands_item.global_transform = CarryPlacement.seat(player.hands_item, place, player.global_basis * _carry_basis)
	# Drop INTO a bed -> load it onto that truck. We load it if we stand in the bed, OR if we
	# drop it from outside but it lands inside a nearby truck's cargo bay.
	if item != null:
		var refit := _wheel_refit_for_drop(place["position"], item)
		if not refit.is_empty():
			VehicleRepair.refit(refit.vehicle, refit.wheel)
			print("[Repair] %s refitted %s on %s" % [player.client_uuid, refit.wheel.name, refit.vehicle.name])
			# Out of the hands first: a client ignores the delete of an object under a player still carrying
			# (a carried crate must not vanish over distance, client.gd delete_object), so the wheel stayed
			# drawn in the hands. Hands empty and the wheel resting on its hub, sent, and only then gone:
			# deleted in the same tick, the delete erased the reparent before it left (Server.props_update).
			var wheel_parent = player.get_parent()
			item.server_parent_change(wheel_parent)
			_park_refitted_wheel(item)
			item.send_properties_to_client(str(wheel_parent.uuid) if "uuid" in wheel_parent else "")
			player.hands_item = null
			player.server_send_properties_to_client({"carrying": false})
			_delete_prop_later(item, VehicleDebris.LOOSE_WHEEL_TYPE, REFIT_DELETE_DELAY_S)
			return
		var bay_hit: Dictionary = _component_bay_for_drop(place["position"], item)
		if not bay_hit.is_empty():
			bay_hit["vehicle"].bays.install(bay_hit["slot"], item)
			item.set_meta("component_slot_ref", bay_hit["slot"])  # so picking it up frees the bay
			player.hands_item = null
			player.server_send_properties_to_client({"carrying": false})
			return
		# Only give up the item if the bed ACTUALLY took it. A bed that refuses (a part that belongs
		# in a bay, say) must fall through to the ordinary drop below, or the crate is left mounted
		# on the carrier with nobody holding it — invisible to physics and impossible to put down.
		var bed = _cargo_bed_for_drop(place["position"])
		if bed != null and bed.lock_dropped_cargo(item):
			WarehouseDelivery.on_loaded(item, bed, player)
			player.hands_item = null
			player.server_send_properties_to_client({"carrying": false})
			return
		# Drop ONTO a shelf slot -> the shelf takes the crate under it, onto the nearest free slot, and
		# freezes it once it has settled on its tier (see Shelf). No free slot left: an ordinary drop.
		var shelf = place["shelf"] if place["shelf"] != null else _shelf_for_drop(place["position"])
		# A warehouse that buys no more of it takes it on no shelf (a drop forced by a jump or a crouch
		# comes here): an ordinary drop, at the foot of the shelf.
		if shelf != null and not _warehouse_refuses(shelf) and shelf.store_at_nearest_slot(item):
			WarehouseDelivery.on_stored(item, shelf, player)  # into the depot's stock, once
			player.hands_item = null
			player.server_send_properties_to_client({"carrying": false})
			return
	var drop_parent = player.get_parent()
	var laid: String = ""
	if bool(place["on_surface"]):
		laid = _begin_crate_gesture(CRATE_GESTURE.PLACE, player.hands_item)
	player.hands_item.server_parent_change(drop_parent)  # reparent() keeps the world pose we just seated
	player.hands_item.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	player.hands_item.freeze = false
	player.hands_item.can_sleep = true
	# Robust to the scene layout: a parent without a uuid (grouping/test-zone node) = "".
	player.hands_item.send_properties_to_client(str(drop_parent.uuid) if "uuid" in drop_parent else "")
	player.hands_item = null
	# Stop carrying on all clients (perforator comes back) (issue #124).
	player.server_send_properties_to_client({"carrying": false} if laid == "" else {"carrying": false, "action": laid})

## Spin the mounted crate by `rot` (BODY-local). The crate is pinned to its mount every tick, so the
## rotation accumulates in _carry_basis instead of the body's transform — and carries over to the
## placed crate's spin about the surface normal when it is put down.
func _rotate_held(rot: Basis) -> void:
	if not is_instance_valid(player.hands_item):
		return
	_carry_basis = (rot * _carry_basis).orthonormalized()

## True when the load would be put down in an apartment the player does not live in (a neighbour's
## wardrobe, a free container): a home is its occupant's. Only the action key asks; a forced drop (a
## jump, a crouch) still lets go wherever the player stands.
func _aims_into_foreign_home() -> bool:
	var place: Dictionary = _place if _place.has("position") else _resolve_placement()
	return SpawnBuilding.is_foreign_home(place.get("collider") as Node, player.client_uuid)

## Where the crate would be put down right now, from the player's replicated aim. Shared by the tick
## (for the E prompt) and the drop itself; the owner's client runs the very same resolution to draw
## the placement disc, so what it shows is what lands here.
func _resolve_placement() -> Dictionary:
	var excl: Array[RID] = [player.get_rid()]
	if player.hands_item is CollisionObject3D:
		excl.append(player.hands_item.get_rid())
	return CarryPlacement.resolve(player.get_world_3d().direct_space_state,
			player.camera_pivot.global_transform, player.up_direction, excl, get_tree(),
			player.hands_item)

## Server: hold the carried crate RIGIDLY on its body mount and keep the placement disc up to date.
## Re-asserting the local pose every tick costs nothing and makes the hold immune to anything that
## nudges the body (a physics wake-up, a replicated pose landing late).
func _server_update_carried_item(_delta: float) -> void:
	if player.hands_item == null:
		return
	player.hands_item.transform = _carry_mount_transform()
	_place = _resolve_placement()

## Take the carried body's collision box (BODY-local), once per pickup: its centre is what the mount
## pins, its half size what keeps its top under the eye.
func _measure_carried(item: Node) -> void:
	var box: AABB = Globals.collision_aabb(item, Transform3D.IDENTITY)
	_carry_center = box.get_center()
	_carry_half = box.size * 0.5


## Local pose of the carried body under the player (see carry_mount), from the eye the owner's client
## replicated (camera_pivot, moved by _apply_eye): a character made shorter in the creator looks from
## lower down, and a load held at a fixed height had the camera inside it (playtest 2026-11-29).
func _carry_mount_transform() -> Transform3D:
	return carry_mount(player.carry_mount_offset, _crate_eye_y if _crate_eye_s > 0.0 else player.camera_pivot.position.y,
			player.camera_pivot_rest.y, _carry_basis, _carry_center, _carry_half)


## Local pose of a carried body under its player: rotated by [param basis] about its collision centre
## [param center], that centre on [param offset] -- whose height follows the eye: [param eye_y] against
## the rest eye [param rest_eye_y] of the base body (taken within the creator's stature range, so a VR
## head ducking does not drag the load down) -- and lowered further when the rotated box (half size
## [param half]) would rise closer than CARRY_EYE_CLEARANCE_M to the eye. Never into the ground.
static func carry_mount(offset: Vector3, eye_y: float, rest_eye_y: float, basis: Basis, center: Vector3,
		half: Vector3) -> Transform3D:
	var eye: float = clampf(eye_y, rest_eye_y * HumanMacros.MIN_STATURE, rest_eye_y * HumanMacros.MAX_STATURE)
	var at: Vector3 = offset
	if rest_eye_y > 0.0:
		at.y = offset.y * eye / rest_eye_y
	# Half height of the box once rotated: its three axes' vertical reach.
	var half_up: float = absf(basis.x.y) * half.x + absf(basis.y.y) * half.y + absf(basis.z.y) * half.z
	at.y = maxf(minf(at.y, eye - CARRY_EYE_CLEARANCE_M - half_up), half_up)
	return Transform3D(basis, at - basis * center)

## Drain the dialog queue: release the OLDEST pending line every _DIALOG_LINE_INTERVAL seconds, then
## clear the bubble with a single null once nothing is left to say.
##
## The timer is only spent while there is something to do, so a silent NPC costs one is_empty() check
## per tick and, more importantly, an idle queue leaves the timer at/below zero — the FIRST line of a
## new conversation therefore goes out on the very next tick instead of making the player wait 2 s for
## a greeting. Subsequent lines are properly spaced because sending a line rearms the timer.
func _server_update_dialog(delta: float) -> void:
	if _dialog_queue.is_empty() and not _dialog_active:
		return  # nothing to say, and the clearing null has already gone out
	_dialog_timer -= delta
	if _dialog_timer > 0.0:
		var next_player_line: bool = not player.is_npc and not _dialog_queue.is_empty() \
				and _dialog_timer <= _DIALOG_LINE_INTERVAL - _DIALOG_PLAYER_INTERVAL
		if not next_player_line:
			return  # the current line has not had its time on screen yet
	if _dialog_queue.is_empty():
		# Said everything: wipe the bubble. _dialog_active going false means this branch is not
		# reachable again until a new line is queued, so the null is sent ONCE, not every 2 s.
		player.server_send_properties_to_client({_dialog_property: null})
		_dialog_active = false
		return
	var said: Dictionary = _dialog_queue.pop_front()
	if _dialog_active and not said.has(_dialog_property):
		said[_dialog_property] = null  # said, then shouted: the first is over
	_dialog_property = "shout" if said.get("shout") != null else "conversation"
	player.server_send_properties_to_client(said)
	player.lines_said += 1
	_dialog_active = true
	_dialog_timer = _DIALOG_LINE_INTERVAL

## Seconds since the last line this player said, for the anti-spam gap (SayMessage.MIN_INTERVAL).
var _say_since_last: float = 1000.0

## Server: a line said by this body, a player's (SAY channel) or an NPC's (AI). It goes into the dialog
## queue, so it is paced, replicated (`conversation`) and shown the same way for both. SayMessage.check
## decides; a rejected line is not queued and its speaker is told why ([method _server_say_rejected]).
## [param to]: the player or NPC spoken to, kept only when it is one of this server's. [param shout]: heard from farther, by
## everyone.
func _server_say(raw: String, lang: String = "", to: String = "", shout: bool = false) -> void:
	var error := SayMessage.check(raw, _say_since_last, _dialog_queue.size(), player.is_npc)
	if error != "":
		_server_say_rejected(error)
		return
	_say_since_last = 0.0
	var listener: String = to if _is_here(to) else ""
	for line: String in SayMessage.split(SayMessage.sanitize(raw)):
		_dialog_queue.append({"shout": line, "shout_lang": lang} if shout
				else {"conversation": line, "conversation_lang": lang, "conversation_to": listener})


## Whether [param uuid] is another player or NPC of this server.
func _is_here(uuid: String) -> bool:
	var agent: Node = NetworkOrchestrator.network_agent
	return uuid != "" and uuid != player.client_uuid and agent != null and "players_list" in agent \
			and is_instance_valid(agent.players_list.get(uuid))

## Tell the speaker its line was rejected so it can try again: the reason travels as the `say_rejected`
## property of the speaker's GORC object, for a player and for an NPC alike (whoever controls the body
## reads it there). An NPC's is also logged on the server, since nobody may be reading the property yet.
func _server_say_rejected(error: String) -> void:
	if player.is_npc:
		push_warning("NPC %s: line rejected (%s)" % [player.name, error])
	# Numbered: the same reason twice in a row must still be a NEW value on the replicated field.
	_say_reject_count += 1
	player.server_send_properties_to_client({"say_rejected": "%s:%d" % [error, _say_reject_count]})

## Rejections sent so far, see _server_say_rejected.
var _say_reject_count: int = 0

## Farthest (m) the replicated eye may sit from the camera pivot's rest: a crouch or a lean is well
## inside, a client asking for an eye beside the crate it wants is not.
const EYE_MAX_OFFSET_M := 1.2

## Server: put the camera pivot where the owner's eye is (the "eye" property: its body-local offset,
## moved by the head camera), so the look ray deciding the carry prompt and the grab starts from the same
## place as the one the owner aims with. Kept within EYE_MAX_OFFSET_M of the rest.
## The client asks for a new look: decoded and made canonical here (anything that is not a valid,
## adult look is refused), then replicated as the player's `appearance` -- to everyone near, and to
## persistence, which gives it back on the next spawn. At most one every APPEARANCE_INTERVAL_MS.
func _set_appearance(text: String) -> void:
	var look: CharacterAppearance = CharacterAppearance.decode(text)
	if look == null:
		push_warning("[Look] %s sent an appearance that is not a valid look: refused" % player.client_uuid)
		return
	var wait_ms: int = _appearance_sent_ms + APPEARANCE_INTERVAL_MS - Time.get_ticks_msec()
	if wait_ms > 0:
		var first: bool = _appearance_waiting == ""
		_appearance_waiting = look.encode()
		if first:
			get_tree().create_timer(wait_ms / 1000.0).timeout.connect(_send_waiting_appearance)
		return
	_send_appearance(look.encode())


func _send_waiting_appearance() -> void:
	if _appearance_waiting != "" and is_instance_valid(player):
		var text: String = _appearance_waiting
		_appearance_waiting = ""
		_send_appearance(text)


func _send_appearance(canonical: String) -> void:
	_appearance_sent_ms = Time.get_ticks_msec()
	player.server_send_properties_to_client({"appearance": canonical})


func _apply_eye(eye: Variant) -> void:
	if not (eye is Dictionary):
		return
	var e := Vector3(float(eye.get("x", 0.0)), float(eye.get("y", 0.0)), float(eye.get("z", 0.0)))
	var rest: Vector3 = player.camera_pivot_rest
	player.camera_pivot.position = rest + (e - rest).limit_length(EYE_MAX_OFFSET_M)

## Server-authoritative carry prompt: the server (which owns the collisions) decides what E
## will do from the player's replicated aim, and replicates "carry"/"drop"/"" to the owner —
## the client just displays it. Throttled so it's cheap (one ray per player, not per object).
func _server_update_carry_prompt(delta: float) -> void:
	_carry_prompt_timer -= delta
	if _carry_prompt_timer > 0.0:
		return
	_carry_prompt_timer = 0.1
	var state := _compute_carry_prompt()
	if state != player._carry_prompt:
		player._carry_prompt = state
		player.server_send_properties_to_client({"carry_prompt": state})

## The shelf a drop would snap onto, by the placement of the last physics tick; null when none.
func _shelf_of_drop() -> Variant:
	if not _place.has("position"):
		return null
	return _place["shelf"] if _place.get("shelf") != null else _shelf_for_drop(_place["position"])


## Whether [param shelf] is a warehouse's that refuses what the player holds (WarehouseDelivery.refuses).
## Never a storekeeper: what they carry was let through at the counter, and a crate they could put on no
## shelf stayed in their arms (playtest 2026-11-19).
func _warehouse_refuses(shelf: Variant) -> bool:
	if not (shelf is Node) or player.hands_item == null or player.is_npc:
		return false
	return WarehouseDelivery.refuses(WarehouseDelivery.depot_uuid_of(shelf), player.hands_item.get("content"))


## What E would do right now (server side): if we hold something, "cargo" when the drop would load
## it onto a truck (it sticks), else "drop"; if our hands are empty, "carry" when we aim at a
## grabbable prop that is reachable (not carried by another, clear line of sight).
func _compute_carry_prompt() -> String:
	if player.hands_item != null:
		# The PLACEMENT point decides, not where the crate rides: it sits on our chest now, while E
		# puts it down on the disc under the crosshair (which may be metres away, in a bed or a slot).
		var point: Vector3 = _place["position"] if _place.has("position") else player.global_position
		if not _component_bay_for_drop(point, player.hands_item).is_empty() \
				or not _wheel_refit_for_drop(point, player.hands_item).is_empty():
			return "install"  # dropping here bolts it into a vehicle bay, or a loose wheel back on its hub
		if _cargo_bed_for_drop(point) != null:
			return "cargo"  # dropping here loads it into the bed (sticks)
		if _place.get("shelf") != null:
			if _warehouse_refuses(_place.get("shelf")):
				return "shelf_full"  # a warehouse that buys no more of it: the HUD says why E does nothing
			return "cargo"  # dropping here snaps it into a shelf slot (sticks)
		return "drop"
	if _is_asked(INTRUSION_ASKED):
		return "intrude"
	player.interact_ray.force_raycast_update()
	var prop = player._aimed_carriable()
	if prop != null and WarehouseDelivery.theft_of(prop, player) != "" and _may_reach(prop):
		return "steal_sure" if _is_asked(str(prop.uuid)) else "steal"
	if prop != null and _component_locked(prop) and not _is_blocked_by_geometry(prop):
		return "locked"  # a part of a running vehicle: the HUD says why it stays in
	var grabbable: bool = prop != null and prop.has_method("interact") and prop.interact(player) \
			and not _is_blocked_by_geometry(prop)
	var owns: bool = player.owns_tool(prop.kind) if prop is ToolProp else false
	var tool: String = tool_prompt(prop is ToolProp, grabbable, _stance == 0, owns)
	if tool != "":
		return tool
	return grab_prompt(grabbable, _stance == 0, prop is VehicleComponent)


## The prompt for a tool aimed at ([param is_tool]), "" when it has nothing to say: "take" it (in reach,
## standing), "tool_owned" when the player already has one of its kind. A tool is put down with its own key
## (drop_tool, in the controls help), with no prompt.
static func tool_prompt(is_tool: bool, grabbable: bool, standing: bool, owns: bool) -> String:
	if not is_tool or not grabbable or not standing:
		return ""
	return "tool_owned" if owns else "take"


## SERVER: take the aimed tool into the player's kit: the prop is gone, the tool is out in their hands.
## False (refused) when they already own one.
func _server_take_tool(tool: Node) -> bool:
	var kind: String = str(tool.get("kind"))
	if player.owns_tool(kind):
		return false
	_server_delete_prop(tool, ToolProp.TYPE, str(tool.uuid))
	if kind == ToolProp.REPAIR:
		player.server_set_owns_repair_tool(true)
	else:
		player.server_set_owns_mining_tool(true)
	print("[Tool] %s took a %s tool" % [player.client_uuid, kind])
	return true


## SERVER: put the tool down in front of the player — a ToolProp anyone may take — when it is out in
## their hands. False when there is no tool out.
func _server_drop_tool() -> bool:
	if not player.owns_mining_tool or player.mining_tool == null or not player.mining_tool.is_equipped():
		return false
	var at := Marker3D.new()
	player.add_child(at)
	at.position = TOOL_DROP_AT
	MarkerSpawn.spawn(load(ToolProp.SCENE_PATH), ToolProp.TYPE, at)
	at.free()
	player.server_set_owns_mining_tool(false)
	print("[Tool] %s put a mining tool down" % player.client_uuid)
	return true


## SERVER: put the repair wrench down in front of the player when it is out (_wrench_out). False otherwise.
func _server_drop_wrench() -> bool:
	if not player.owns_repair_tool or not _wrench_out:
		return false
	var at := Marker3D.new()
	player.add_child(at)
	at.position = TOOL_DROP_AT
	MarkerSpawn.spawn(load(ToolProp.scene_of(ToolProp.REPAIR)), ToolProp.TYPE, at)
	at.free()
	_wrench_out = false
	player.server_set_owns_repair_tool(false)
	print("[Tool] %s put a repair wrench down" % player.client_uuid)
	return true


## Where a loose wheel ([param item], VehicleRepair.is_loose_wheel) put down at [param world_point] goes back
## on: {vehicle, wheel} for the torn-off wheel whose hub is near and whose mount holds, else {}.
func _wheel_refit_for_drop(world_point: Vector3, item: Node) -> Dictionary:
	if not VehicleRepair.is_loose_wheel(item):
		return {}
	for node in get_tree().get_nodes_in_group(&"vehicle"):
		if not (node is Vehicle) or (node as Vehicle).get_world_3d() != player.get_world_3d() \
				or (node as Vehicle).global_position.distance_to(world_point) > 10.0:
			continue
		var wheel: VehicleWheel3D = VehicleRepair.wheel_to_refit(node, world_point)
		if wheel != null:
			return {"vehicle": node, "wheel": wheel}
	return {}


## The prompt for a prop in reach with empty hands: "carry" when it can be taken; "" when it cannot,
## or while crouched or prone (a box is lifted standing) — except a vehicle part ("stand"): one is
## fitted or taken out standing, and with no prompt at all a player crouched at a bay saw E do
## nothing and never knew why.
static func grab_prompt(grabbable: bool, standing: bool, is_part: bool) -> String:
	if not grabbable:
		return ""
	if standing:
		return "carry"
	return "stand" if is_part else ""

## Which truck bed should swallow a crate dropped at this world point: any truck whose designer
## loading zone contains it. Same rule whether we stand in the bed or reach over from outside — the
## zone (not the player's position) decides whether loading is allowed.
func _cargo_bed_for_drop(world_point: Vector3) -> Vehicle:
	for v in get_tree().get_nodes_in_group("vehicle"):
		if v is Vehicle and v.is_point_in_loading_zone(world_point):
			return v
	return null

## Which vehicle bay should take a PART put down at this world point, as {vehicle, slot}, or {}.
## Only a VehicleComponent is ever considered — a crate dropped next to an open hatch is still
## freight. The bay itself refuses a shut hatch, an occupied slot, or one engine too many.
func _component_bay_for_drop(world_point: Vector3, item: Node) -> Dictionary:
	if item == null or not (item is VehicleComponent):
		return {}
	var spec: VehicleComponentSpec = (item as VehicleComponent).spec
	for v in get_tree().get_nodes_in_group("vehicle"):
		if not (v is Vehicle):
			continue
		var slot = v.bays.slot_for_point(world_point, spec)
		if slot != null:
			return {"vehicle": v, "slot": slot}
	return {}

## Which shelf should swallow a crate dropped at this world point: any shelf with a free slot within
## snap range of it (see shelf.gd). Returns the shelf node (StaticBody3D) so the caller can store into
## it, or null when no shelf slot is in reach.
func _shelf_for_drop(world_point: Vector3) -> Node:
	var nearest: Node = null
	var nearest_dist_sq := INF
	for s in get_tree().get_nodes_in_group("shelf"):
		if not (s is Node3D) or not s.has_method("can_store"):
			continue
		if s.global_position.distance_squared_to(player.global_position) > _SHELF_DROP_RANGE * _SHELF_DROP_RANGE:
			continue
		var dist_sq: float = s.global_position.distance_squared_to(world_point)
		if dist_sq < nearest_dist_sq:
			nearest_dist_sq = dist_sq
			nearest = s
	if nearest != null and nearest.can_store(world_point):
		return nearest
	return null

## Safety net for CharacterBody tunnelling through the thin trimesh terrain on
## a fast fall.  Only acts when the player is CLEARLY below the crack-aware
## surface (a real fall-through) — normal standing rests on the polygon
## collision within the margin, so this never fires then and doesn't affect
## is_on_floor / jumping.  [param area] is the planet gravity Area3D.
func _catch_if_below_surface(area: Area3D) -> void:
	var planet := area.get_parent().get_parent()
	if planet == null or not is_instance_valid(planet):
		return
	if not planet.has_method("get") or planet.get("planet_data") == null:
		return
	var pdata = planet.planet_data
	if pdata == null:
		return
	var local_world: Vector3 = player.global_position - planet.global_position
	var planet_basis: Basis = planet.global_transform.basis
	var local_body: Vector3 = planet_basis.inverse() * local_world
	# The feet are the body's origin. Above the ground, in a cave, down a mine, in a cutting, or on the collision
	# under a sharp crest: nothing fell through (SurfaceCatch.rescue_dist).
	var surface_dist: float = SurfaceCatch.rescue_dist(player.get_world_3d().direct_space_state, planet, pdata,
			local_body, local_body.length(), player.global_position, player._SURFACE_CATCH_MARGIN, [player.get_rid()])
	if surface_dist < 0.0:
		return
	var dir: Vector3 = local_body.normalized()
	# Fell through a village mine's rock (a block of a fallen layer pushed them through its floor): back on the
	# mine's floor, not on the ground hundreds of metres above it.
	var mine := MineSite.mine_near(player.global_position, _MINE_RESCUE_MARGIN_M)
	if mine != null:
		var floor_at := mine.floor_near_global(player.global_position, _MINE_RESCUE_LIFT_M)
		print("[MineSite] %s: %s fell through the rock at %s, put back on the floor at %s"
				% [mine.name, player.client_uuid, mine.to_local(player.global_position), mine.to_local(floor_at)])
		player.global_position = floor_at
		player.velocity = Vector3.ZERO
		return
	player.global_position = planet.global_position + planet_basis * (dir * surface_dist)
	var up_world: Vector3 = (planet_basis * dir).normalized()
	var radial: float = player.velocity.dot(up_world)
	if radial < 0.0:
		player.velocity -= up_world * radial

## Teleport onto a body: reparent under `destination`, place the player at `local_pos` expressed in
## that node's frame, then emit the move AFTER the reparent so the server receives the position
## relative to the new parent.
##
## ⚠️ MUST be called DEFERRED. Reparenting a CharacterBody3D inside a physics or Area3D callback is
## illegal ("Removing a CollisionObject during a physics callback is not allowed") and corrupts the
## body. Every caller goes through call_deferred.
func teleport_to(destination: Node, local_pos: Vector3) -> void:
	if destination == null or not is_instance_valid(destination):
		return
	if not player.is_inside_tree() or not destination.is_inside_tree():
		return
	# Never moved with a seat still held: the body left the cab while the server kept riding its seat
	# and the owner's client kept its walk locked on a seat that was gone -- no walking, no looking
	# around, until they relogged (playtest 2026-11-17). A caller that wants the seat back at the
	# arrival takes the player out itself first (Teleporter); whoever else gets here arrives standing.
	unseat_in_place()
	if player.get_parent() != destination:
		player.npc_goal_keep_world(destination)
		player.reparent(destination)
	# Test without parent, to have the planet gorc enter on client side.
	# The offset goes through the destination's BASIS, so it really is expressed in that node's frame:
	# on a spinning planet a world-axes offset would keep the landing spot fixed in space while the
	# ground turned underneath, and the pad would drift a full circle of longitude every day.
	player.global_position = destination.global_position + destination.global_basis * local_pos
	# You do not keep the speed you had before the jump: arriving with the run you were carrying sends
	# you sliding off whatever you land on, and on a new body it does it before the ground exists.
	player.velocity = Vector3.ZERO
	cancel_scripted_motion()
	rearm_ground_hold()
	# BUG FIXED IN PASSING: this emitted on `self` (PlayerServer, a plain Node that does NOT declare
	# hs_server_move) instead of on the body, so the teleport reparent was never replicated at all.
	# Going through the body's single emitter removes the whole class of mistake.
	player.emit_move()


## Out of the seat it rides, WHERE IT IS: the seat, the pilot and the weight are released, the body is
## solid again and everyone is told ("unseat"). No exit move and no door asked, unlike
## Vehicle.server_exit: what follows moves the body (a teleport).
##
## Returns what [method reseat] needs to give the seat back ({"vehicle", "seat"}), empty when the
## player was not seated. [param ends_ride] false when it will be given back within a few frames:
## service-mission then hears nothing (a passenger transport is not over because its truck went through
## a teleporter), and the body stays as the seat had it, without collision -- its vehicle lands on the
## very spot it waits at, and a solid body there would be shoved out of it, or shove it.
func unseat_in_place(ends_ride: bool = true) -> Dictionary:
	var seat: Node = player._seat_node
	if not is_instance_valid(seat) or not seat.has_method("vehicle"):
		return {}
	var vehicle: Node = seat.vehicle()
	if vehicle == null or not vehicle.has_method("server_release_seat"):
		return {}
	var kept := {"vehicle": vehicle, "seat": VehicleNetKey.of(seat)}
	vehicle.server_release_seat(player)
	if ends_ride:
		player.set_seated(false)  # server_release_seat leaves the body as the seat had it
		MissionHeartbeat.on_player_dismounted(player.client_uuid)
	_seat_count += 1
	player.server_send_properties_to_client({"action": "unseat:%d" % _seat_count, "seat": ""})
	return kept


## Back in the seat [method unseat_in_place] took the player out of ([param kept], its answer), whatever
## its door: they never left the cab of their own will. False when the seat cannot be had again (the
## vehicle gone, the seat taken meanwhile, hands full): the ride is then over, and said so.
func reseat(kept: Dictionary) -> bool:
	var vehicle: Variant = kept.get("vehicle")  # untyped: it may have been freed since
	var seated: bool = false
	if is_instance_valid(vehicle) and vehicle.is_inside_tree() and not is_instance_valid(player._seat_node):
		var seat: Node = vehicle.find_seat(str(kept.get("seat", "")))
		if seat != null and seat.is_free():
			vehicle.server_enter(player, str(kept["seat"]), true)
			seated = is_instance_valid(player._seat_node)
	if not seated:
		player.set_seated(false)  # solid again: unseat_in_place left that to us
		MissionHeartbeat.on_player_dismounted(player.client_uuid)
		return false
	_seat_count += 1
	var role := "driver" if player._seat_node.is_driver_seat() else "passenger"
	# The state and the event in ONE message, as boarding does ("enter_vehicle").
	player.server_send_properties_to_client({"action": "seat:%s:%d" % [role, _seat_count], "seat": role})
	return true


## Walk the player back [param distance] m along the world direction [param dir] (flattened on the ground), at
## RETREAT_SPEED, facing the way they look: MineSite sends the one who broke a layer down the gallery, away from its
## falling blocks. Not seated, weightless, in bed nor in god mode. Shown on the owner's own body ("retreat:" event).
func retreat(dir: Vector3, distance: float) -> void:
	if not _may_be_led():
		return
	var walk := LED_WALK.new()
	if not walk.toward(player, player.up_direction, dir, distance, RETREAT_SPEED, RETREAT_MAX_S):
		return
	_end_led_walk()
	_led = walk
	_led_for = Led.RETREAT
	_retreat_count += 1
	player.server_send_properties_to_client({"action": "retreat:on:%d" % _retreat_count})


## Play the emote [param key] on this body, for everyone; nothing for a key the catalogue does not know. One that walks takes the
## body with it, and is refused to who could not walk it: seated, in bed, weightless, a load in the arms, or walked back already.
func _server_play_emote(key: String) -> void:
	if EmoteCatalog.get_emote(key).is_empty():
		return
	var pace: float = EmoteCatalog.walks_at(key)
	if pace > 0.0 and (not _may_be_led() or player.hands_item != null or (_led != null and _led_for == Led.RETREAT)):
		return
	_stop_gesture()
	if pace > 0.0:
		_stance_request = 0  # it stands up for it, if there is room
		_led = LED_WALK.new()
		_led.ahead(player, pace)
		_led.stall_s = EMOTE_WALK_STALL_S
		_led.stall_m = EMOTE_WALK_STALL_M
		_led_for = Led.EMOTE
		_led_air_s = 0.0
	_emote_count += 1
	player.server_send_properties_to_client({"action": "emote:%s:%d" % [key, _emote_count]})


## Another gesture takes over from an emote that walks, or from a crate lifted or laid: the body stops, and nobody has to be told, the
## other gesture says it.
func _stop_gesture() -> void:
	_crate_left_s = 0.0
	_crate_eye_s = minf(_crate_eye_s, CRATE_EYE_BACK_S)
	if _led != null and _led_for != Led.RETREAT:
		_end_led_walk(false)


## May the server walk this body: on its feet, under gravity, not swimming, and not flown by a developer?
func _may_be_led() -> bool:
	return player.get_parent() is Node3D and not player.piloting and not player.floating and not _swimmer.swims \
			and not player.god_mode and not is_instance_valid(player.lying_on)


## One tick of a walk the server leads: it holds the walk key until the walk is over (LED_WALK), or, for an emote, until the player does
## anything else.
func _server_update_led_walk(delta: float) -> void:
	var key: Vector2 = Vector2.ZERO
	if _led_for != Led.EMOTE or not _emote_walk_broken(delta):
		key = _led.key(player, delta)
	if key == Vector2.ZERO:
		_end_led_walk()
	else:
		player.input_direction = key


## Does something end the walk of an emote now: what ends any move of the server's, or a load taken?
func _emote_walk_broken(delta: float) -> bool:
	return _does_something_else(delta) or player.hands_item != null


## Does the player do something else than what the server has the body do: a step of their own, a jump, a crouch, or no more ground?
func _does_something_else(delta: float) -> bool:
	_led_air_s = _led_air_s + delta if _was_airborne else 0.0
	return _held_key() != Vector2.ZERO or player.is_jumping or _stance != 0 or _stance_request != 0 \
			or _led_air_s > EMOTE_WALK_AIR_S


## The walk key the owner holds: the last one it sent, it only sends a change.
func _held_key() -> Vector2:
	var sent: Variant = player.input_from_server.get("input_direction")
	return sent if sent is Vector2 and not player.piloting else Vector2.ZERO


## The walk the server led is over: the owner's keys again. [param tell]: say so to the clients, unless they see it otherwise.
func _end_led_walk(tell: bool = true) -> void:
	if _led == null:
		return
	_led = null
	player.input_direction = _held_key()
	if not tell:
		return
	if _led_for == Led.RETREAT:
		player.server_send_properties_to_client({"action": "retreat:off:%d" % _retreat_count})
	elif _led_for == Led.EMOTE:
		_emote_count += 1
		player.server_send_properties_to_client({"action": "emote::%d" % _emote_count})  # no emote any more


## [param crate], under the body but still where it lies, or already where it is laid, has just been taken or put down ([param kind]):
## the body does it whole when it stands still with the crate at its feet, after the step or two that are missing to it, and this
## returns the word that has everyone see it (crate_gesture.gd). "": it is in the arms, or down, at once.
func _begin_crate_gesture(kind: StringName, crate: Node3D) -> String:
	if _crate_left_s > 0.0:  # asked again before the last one was over: at once, and that one is over
		_stop_gesture()
		_crate_count += 1
		return CRATE_GESTURE.word(&"", 0.0, _crate_count)
	# Taken, it is in nobody's way; laid, it is solid at once, and may lie askew, lined up with another.
	var way: Vector3 = CRATE_GESTURE.way_to(CRATE_GESTURE.box_of(crate, crate.transform) if kind == CRATE_GESTURE.LIFT
			else Globals.collision_aabb(crate, crate.transform))
	if way == Vector3.INF or player.is_npc or _in_vr or _led != null or not _may_be_led() or _was_airborne \
			or _does_something_else(0.0) or player.datapad_raised \
			or player.velocity.slide(player.up_direction).length() > CRATE_STILL_MPS:
		return ""
	var wait: float = 0.0
	if way.length() > CRATE_NEAR_ENOUGH_M:
		var walk := LED_WALK.new()
		if walk.along(player, player.basis * way, way.length() - CRATE_STOPS_M, CRATE_WALK_SPEED, CRATE_WALK_MAX_S):
			_led = walk
			_led_for = Led.CRATE
			wait = way.length() / CRATE_WALK_SPEED
	_crate_left_s = wait + float(CRATE_GESTURE.LASTS[kind])
	if _crate_eye_s <= 0.0:  # (else it is still on its way up from the last one)
		_crate_eye_y = player.camera_pivot.position.y
	_crate_eye_s = _crate_left_s + CRATE_EYE_BACK_S
	_crate_count += 1
	return CRATE_GESTURE.word(kind, wait, _crate_count)


## One tick of that gesture: the player does something else, and it is over for everyone. (A look too far away ends it too: each client
## sees that by itself.)
func _server_watch_crate_gesture(delta: float) -> void:
	_crate_eye_s -= delta
	if _crate_left_s <= 0.0:
		return
	_crate_left_s -= delta
	if _crate_left_s > 0.0 and not _does_something_else(delta) and _may_be_led():
		return
	var cut: bool = _crate_left_s > 0.0
	_stop_gesture()
	if cut:
		_crate_count += 1
		player.server_send_properties_to_client({"action": CRATE_GESTURE.word(&"", 0.0, _crate_count)})


## A step or vault stores an endpoint in the old frame. It must not resume
## after a teleport or a switch to free flight and pull the player back there.
func cancel_scripted_motion() -> void:
	_end_led_walk()
	_stop_gesture()  # (a crate's: everyone sees the body go elsewhere)
	_stepping = false
	_vaulting = false
	_vault_cooldown = 0.0
	player.is_jumping = false


## Counter of the "ld:<reason>:<n>" events (ld_refuse): each one a value the client has never seen.
var _ld_event_count: int = 0
## This player's undo history in the level designers' sandbox (LdUndo), made on first use.
var _ld_history: LdUndo = null


## This player's undo history (LdActions): their own requests only, in memory.
func ld_history() -> LdUndo:
	if _ld_history == null:
		_ld_history = LdUndo.new()
	return _ld_history


## A level-design action that passed the gates (server_action_received).
func _ld_action(action: String, data: Dictionary) -> void:
	match action:
		"ld_teleport":
			LdTravel.request(self, player)
		"ld_goto", "ld_switch":
			# Anyone visiting jumps around the block with the map, or presses a switch; the builders'
			# actions come below.
			var sandbox: LdSandbox = LdSandbox.of(player)
			if sandbox == null:
				ld_refuse("not_allowed")
			else:
				var why: String = LdActions._goto(player, sandbox, data) if action == "ld_goto" \
						else LdActions.switch(player, sandbox, data)
				if why != "":
					ld_refuse(why)
		_:
			LdActions.run(self, player, action, data)


## Tell the owner why a level-design request was refused ([param reason]: "seated", "unreachable",
## "no_return", "not_allowed"), as an "ld:<reason>:<n>" event: PlayerClient shows it as a notice.
func ld_refuse(reason: String) -> void:
	_ld_event_count += 1
	player.server_send_properties_to_client({"action": "ld:%s:%d" % [reason, _ld_event_count]})


## God mode's landing (the middle mouse button by default): ends the flight on the ground right under
## the player, on GodMode.landing_body. The ground's height is the body's own relief (crack_aware_surface_dist, as
## _catch_if_below_surface reads it), and teleport_to re-arms the spawn's wait-for-the-ground net: the
## server has usually built no collision that far from where the player took off. Open space: nothing.
func _god_mode_land() -> void:
	var sandbox: LdSandbox = LdSandbox.of(player)
	if player.god_mode and sandbox != null:
		# In the level designers' sandbox: down onto the block's floor, straight under the body.
		player.god_mode = false
		player.server_send_properties_to_client({"god_mode": false})
		teleport_to.call_deferred(sandbox, LdSandbox.landing_spot(sandbox.to_local(player.global_position)))
		return
	var body: Planet = GOD_MODE.landing_body(player)
	if not player.god_mode or body == null:
		return
	var local: Vector3 = body.global_basis.inverse() * (player.global_position - body.global_position)
	if local.length_squared() < 1.0:
		return
	var up: Vector3 = local.normalized()
	var ground: float = body.planet_data.crack_aware_surface_dist(up)
	player.god_mode = false
	player.server_send_properties_to_client({"god_mode": false})
	teleport_to.call_deferred(body, up * (ground + GOD_MODE.LAND_CLEARANCE))


## Re-arm the ground hold when the body has just been moved straight under its planet from another frame
## (a building, a vehicle): it stands on the open ground from now on, which the server may not have built
## yet. A player stepped out of their home at a cold-booted village, the hold had let go 20 s after the
## spawn (inside the home, on its floor), and the chunk under the home -- the heaviest of the village,
## rebuilt for each of its 116 pads -- came a moment after they stepped onto it: they fell through the
## planet (2026-11-29 local server log). With the ground there, the hold lets go on the same tick.
func _watch_ground_on_reparent() -> void:
	var parent: Node = player.get_parent()
	var parent_id: int = parent.get_instance_id() if parent != null else 0
	if parent_id == _last_parent_id:
		return
	var moved_in := _last_parent_id != 0 and parent is Planet
	_last_parent_id = parent_id
	if moved_in:
		rearm_ground_hold()


## Put the "wait for the ground to exist" net back on watch (see [method _hold_until_ground]).
##
## That net is a ONE-SHOT: `_ground_seen` latches true the first time terrain is found and is never
## cleared, because a body walking off the edge of loaded terrain is a different problem. A teleport
## breaks that assumption — it drops the player somewhere the server has built nothing, which is the
## spawn situation all over again — so the net has to be re-armed rather than a second one written.
func rearm_ground_hold() -> void:
	_ground_seen = false
	_ground_wait = 0.0
