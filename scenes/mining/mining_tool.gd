class_name MiningTool extends Node3D

# Mining gameplay encapsulated as a player component: it holds the perforator on
# a generic EquipmentMount, detects nearby/aimed mining rocks, runs the aim mode
# and the perforation animation. Networking stays in the player (which owns the
# connection): this node emits `sync_requested` when the local owner changes a
# replicated state, and the player calls `apply_remote()` / `server_set_tool()`.
#
# Setup: add this as a child node of the player in the scene (so its @export
# values show in the inspector), then call setup(camera_pivot, camera) from the
# player's _ready.

## Owner-only: a replicated state changed; the player relays it to the server.
signal sync_requested(data: Dictionary)
## The aim crosshair should be shown/hidden (the player forwards it to the UI).
signal aiming_changed(aiming: bool)

const PERFORATOR_SCENE := preload("res://scenes/_universe/props/tools/hammerdrill.tscn")
const PERFORATION_DURATION := 5.0
## What the tool can perforate: a mining rock, or a mine gallery's face (MineFace, its own duration).
const TARGET_GROUPS := ["miningrock", "mineface"]
## How far past aim_rock_distance the aim ray reaches (m).
const AIM_RAY_EXTRA_M := 2.0
## A point the ray gives farther than its own length plus this (m) is a stray one: ignored.
const AIM_STRAY_MARGIN_M := 0.5
## Brief "rejected" jab when perforating off a fault: the bit lunges and snaps back.
const REJECT_DURATION := 0.3
## A remote drilling stopped this close (s) to its end counts as completed: the onlooker's clock started a little
## after the driller's.
const REMOTE_END_SLACK_S := 1.0
## The rear grip of the tool, a node of its scene: another player's tool turns about it to point its bit at the rock.
const REAR_GRIP := ^"GripRight"
## Seconds another player takes to bring the tool from its rest to the rock, and back.
const OTHERS_AIM_S := 0.3

@export_group("Aim")
## Mouse-sensitivity factor while aiming (1.0 = normal).
@export_range(0.1, 1.0) var aim_sensitivity_factor: float = 0.4
## Move-speed factor while aiming (1.0 = normal).
@export_range(0.1, 1.0) var aim_speed_factor: float = 0.4
## Max distance (m) to a mining rock to be allowed to enter aim mode.
@export var aim_rock_distance: float = 2.0
## Roll correction (deg) to keep the tool upright while aiming (model-dependent).
@export var aim_roll_deg: float = 0.0
## Orient the tool toward the aimed rock (look_at) while it works. Off: it stays on the camera pitch,
## straight ahead, its tip brought onto the rock by the reach alone -- what players have always seen:
## the look_at never ran at a planet's coordinates (see EquipmentMount), and when it did, on a stray
## point, the tool turned round (playtest 2026-11-10).
@export var orient_tool_at_rock: bool = false

@export_group("Perforation")
## Jackhammer rate while perforating: back-and-forth jabs per second (higher = faster hammering).
@export var perforation_hammer_freq: float = 10.0
## Animate only the chisel/bit node (reciprocating) instead of the whole tool.
@export var animate_bit_only: bool = true
## Name of the chisel/bit node inside the perforator model, animated when animate_bit_only is on.
## If it is not found, the whole tool jabs instead.
@export var bit_node_name: String = "hammerdrill_chiselflat"
## Local axis the bit slides along.
@export var bit_axis: Vector3 = Vector3(0, 0, 1)
## Travel (m) of the bit along bit_axis on each jab (also used by the off-fault reject jab).
@export var bit_amplitude: float = 0.06
## Whole-tool jab depth (m) along the aim, used when the bit is not animated alone
## (animate_bit_only off, or bit node not found).
@export var perforation_hammer_amplitude: float = 0.18
## Random tremble (m) of the whole tool while perforating, in both animation modes.
@export var perforation_shake_amplitude: float = 0.025

@export_group("Equipment placement")
## Mount position on the body. This is the PIVOT the held item rotates around when aiming.
@export var equipment_hand_offset: Vector3 = Vector3(0.4, 1.0, -0.4)
## The same on the OTHER players, as we see them: nearer to the middle of the body, where both its hands reach the tool's grips
## (BodyRigs). Our own stays at equipment_hand_offset, out of the first-person view's way.
@export var equipment_hand_offset_others: Vector3 = Vector3(0.12, 1.0, -0.34)
## How far (m) the tool goes back (x) and forward (y) in the hands of the OTHER players for its bit to be on the rock they drill:
## past that it enters the rock, or stops short of it. More than the hands can follow and they let go of the tool.
@export var equipment_reach_others: Vector2 = Vector2(0.12, 0.2)
## Held item offset inside the mount. Shift it so the item's grip sits on the pivot above.
@export var equipment_item_offset: Vector3 = Vector3.ZERO
## Held item base rotation, to make the model point forward (-Z).
@export var equipment_item_rotation_deg: Vector3 = Vector3(0, -90, 0)
## Held item uniform scale.
@export var equipment_item_scale: float = 2.0

@export_group("Bit tip & reach")
## Chisel tip position in the PERFORATOR's local space. Calibrate it with the gizmo
## below: enable show_tip_gizmo, run, and adjust until the sphere sits on the tip.
@export var bit_tip_offset: Vector3 = Vector3.ZERO
## Show a small sphere at bit_tip_offset to calibrate it.
@export var show_tip_gizmo: bool = false
## Slide the perforator so the bit tip touches the rock at the aim point.
@export var reach_enabled: bool = true
## How fast the reach follows (higher = snappier).
@export var reach_smooth: float = 12.0
## Max forward extension (m), so the tool never flies off the hand.
@export var reach_max: float = 1.2

@export_group("Stow")
## Where the stowed tool sits, RELATIVE TO THE BELT BONE (player.belt_mount, a bone attachment on the
## animated puppet's hips): this is what places it on the mesh's belt, and it follows the body (walk/
## crouch/jump). Per-tool (each tool holsters differently). Only the stowed pose — the reach uses its own.
@export var stow_offset: Vector3 = Vector3(0.0, -0.5, 0.3)
## How fast the perforator eases back out of the stow when re-equipped (higher = snappier).
@export var stow_smooth: float = 10.0
## Rotation (deg) of the stowed tool relative to the belt bone.
@export var stow_rotation_deg: Vector3 = Vector3(5.0, -90.0, 95.1)

@export_group("Audio SFX")
@export_subgroup("Perforate (loop)")
## Held LOOP while perforating a rock (starts on the drill, stops on release / completion). Played on
## every body (the perforating state is replicated), so nearby players hear it too.
@export var sfx_perforate: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_perforate_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_perforate_falloff: float = 4.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_perforate_distance: float = 30.0
## How the sound fades with distance.
@export var sfx_perforate_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC
@export_subgroup("Perforate end")
## One-shot when a perforation COMPLETES (the drill finishes and the rock fractures). Owner-local.
@export var sfx_perforate_end: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_perforate_end_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_perforate_end_falloff: float = 4.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_perforate_end_distance: float = 30.0
## How the sound fades with distance.
@export var sfx_perforate_end_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC
@export_subgroup("Perforate fail")
## One-shot when a perforation is attempted OFF a fault (the bit bounces, no cut). Owner-local feedback.
@export var sfx_perforate_fail: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_perforate_fail_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_perforate_fail_falloff: float = 3.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_perforate_fail_distance: float = 25.0
## How the sound fades with distance.
@export var sfx_perforate_fail_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT
@export_subgroup("Equip")
## One-shot when the perforator is equipped (tool select, key 1). Played on every body (tool state replicated).
@export var sfx_equip: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_equip_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_equip_falloff: float = 3.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_equip_distance: float = 20.0
## How the sound fades with distance.
@export var sfx_equip_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT
@export_subgroup("Unequip")
## One-shot when the perforator is put away (unequipped). Played on every body (tool state replicated).
@export var sfx_unequip: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_unequip_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_unequip_falloff: float = 3.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_unequip_distance: float = 20.0
## How the sound fades with distance.
@export var sfx_unequip_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_group("")

## True while aiming (read by the player to slow the mouse/movement).
var is_aiming: bool = false
## True during perforation (read by the player to freeze the mouse/movement).
var is_perforating: bool = false

var _camera: Camera3D = null
var _camera_pivot: Node3D = null
var _equipment_mount: EquipmentMount = null
var _perforator: Node3D = null
var _bit: Node3D = null
var _perforation_t: float = 0.0
var _perforator_rest_pos: Vector3 = Vector3.ZERO
var _bit_rest: Vector3 = Vector3.ZERO
var _rock_ray: RayCast3D = null
var _belt: Node3D = null  # cached shared belt mount (bone attachment on the puppet) — see _belt_mount
## Half-rate cadence of this tool's per-frame update, enabled by PlayerClient on a FAR remote avatar.
var half_rate := HalfRateTicker.new()
var _crosshair_shown: bool = false
var _target_rock_uuid: String = ""     # rock aimed when the perforation started
var _target_hit_local: Vector3 = Vector3.ZERO  # aim point, in that rock's local space
var _target_aim_dir: Vector3 = Vector3.ZERO    # perforation direction, in that rock's local space
var _target_on_fault: bool = false     # whether that aim point is on a fault (cuttable)
var _target_duration: float = PERFORATION_DURATION  # how long that target must be perforated
var _target_request: Dictionary = {}   # a mine face's own action, sent instead of perforate_rock
var _fracture_face: Node = null        # the mine face whose layer cracks while it is drilled (every instance)
## Where the bit stands on that face's rock (the face's frame).
var _bit_on_face := Vector3.ZERO
var _reject_t: float = -1.0            # >=0 while playing the off-fault "rejected" jab
var _perforator_base: Vector3 = Vector3.ZERO  # rest pos or reach target (the animation jabs on top of this)
var _tip_gizmo: MeshInstance3D = null  # debug sphere on the bit tip (calibration)
var _equipped: bool = false  # logical "tool equipped" state (visibility also depends on stow)
var _stowed: bool = false    # true while the perforator is stowed (player carrying an ore)
## Drawn on the belt though it is equipped, while an emote has the hands (CharacterAnimator); at work it is in them all the same.
var put_away: bool = false
var _others_aim: float = 0.0  # 0 at rest .. 1 on the rock, another player's tool (see _aim_in_hands)
var _others_hit: Vector3 = Vector3.ZERO  # and the point it is on, in the body's frame
var _perforate_player: AudioStreamPlayer3D = null  # held looping perforation sound (reused, not freed)
var _perforate_sfx_on: bool = false  # last perforating state the loop was set to (edge detection)
var _equip_prev: bool = false        # last _equipped seen, to detect the equip edge for the click
var _sfx_ready: bool = false         # skip the spawn snapshot (a body spawning equipped must not click)

## Inject the player's camera rig and build the equipment mount + perforator.
func setup(camera_pivot: Node3D, camera: Camera3D) -> void:
	_camera_pivot = camera_pivot
	_camera = camera
	# Aim raycast from the camera center (the crosshair direction). Created here so it exists on EVERY
	# instance (remote players reconstruct the aim too). Hits rocks (bodies on `prop`; the caller
	# filters to the "miningrock" group).
	_rock_ray = Globals.make_camera_ray(_camera, aim_rock_distance + AIM_RAY_EXTRA_M, 1 << (Globals.LAYER_PROP - 1))
	_equipment_mount = EquipmentMount.new()
	_equipment_mount.name = "EquipmentMount"
	add_child(_equipment_mount)
	# The pivot the held item rotates around.
	_equipment_mount.position = equipment_hand_offset if _is_owner() else equipment_hand_offset_others
	_equipment_mount.pitch_source = camera_pivot       # aim follows the camera pitch
	# First item: the mining perforator (hidden until equipped with 1/&).
	_perforator = PERFORATOR_SCENE.instantiate()
	_perforator.position = equipment_item_offset       # shift the model so its grip sits on the pivot
	_perforator.rotation_degrees = equipment_item_rotation_deg
	_perforator.scale = Vector3.ONE * equipment_item_scale
	_perforator.visible = shows_tool(_owned(), false, _is_owner())   # stowed at spawn (#124), if owned
	_equipment_mount.hold(_perforator)
	_perforator_rest_pos = _perforator.position
	_perforator_base = _perforator_rest_pos   # sane init; the belt holster owns the stowed world pose
	_bit = _perforator.get_node_or_null(bit_node_name)
	if _bit:
		_bit_rest = _bit.position
	# Calibration gizmo: a small sphere at the bit tip, child of the perforator so it
	# follows the model. Move bit_tip_offset until it sits exactly on the chisel point.
	if show_tip_gizmo:
		_tip_gizmo = MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.03
		sphere.height = 0.06
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.2, 1.0, 0.3)
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sphere.material = mat
		_tip_gizmo.mesh = sphere
		_tip_gizmo.position = bit_tip_offset
		_perforator.add_child(_tip_gizmo)

func _process(delta: float) -> void:
	# The aim ray casts on every physics step while enabled, on every avatar this client draws; only a
	# perforator in the hand reads it (_is_looking_at_rock, _aim_point, _capture_target). Enabled one
	# step ahead of the first read at most, so the first frame in the hand may aim straight ahead.
	if _rock_ray != null and _rock_ray.enabled != _perforator_active():
		_rock_ray.enabled = _perforator_active()
	# A far remote avatar's tool ticks every other frame (PlayerClient's remote LOD flips this); the
	# ticker hands back the time both frames covered, so the easings below integrate the same.
	var dt: float = half_rate.due(delta)
	if dt < 0.0:
		return
	# Aim the held tool at the point under the crosshair on EVERY instance: the
	# owner uses its real camera; remote players use the camera driven by the
	# synced body rotation + "head" pitch -> the tool points where they aim, with
	# no extra networking.
	if _equipment_mount != null:
		# Orient the tool toward the rock while perforating (both clicks) OR during the
		# off-fault "rejected" jab, so the failed attempt looks the same (orient + plunge
		# + snap back). During plain aiming it stays on the camera pitch.
		if not in_hand():
			# Stowed (carrying, not equipped, or put away): fixed lowered pose, no camera influence.
			_equipment_mount.aim_target = null
			_equipment_mount.follow_pitch = false
		elif orient_tool_at_rock and (is_perforating or _reject_t >= 0.0) and _camera != null:
			_equipment_mount.aim_target = _aim_point()
			_equipment_mount.aim_up = global_transform.basis.y
			_equipment_mount.aim_roll_deg = aim_roll_deg
			_equipment_mount.follow_pitch = true
		else:
			_equipment_mount.aim_target = null   # follow the camera pitch only
			_equipment_mount.follow_pitch = true
	# Calibration: keep the gizmo on bit_tip_offset (tunable live via the remote inspector).
	if _tip_gizmo != null:
		_tip_gizmo.position = bit_tip_offset
	# Stow/unstow + reach drive where the perforator sits and its visibility. Runs on
	# EVERY instance, so the stow lerp is seen by all players (issue #124).
	_update_stow_and_reach(dt)
	if _perforator != null:
		_perforator.position = _perforator_base   # default; the visuals jab on top of it
		# Stowed: holster the tool on the shared belt mount (a bone attachment on the animated puppet) with
		# THIS tool's own offset, so it follows the body (walk/crouch/jump). (The owner doesn't see his own
		# stowed tool; this is for remotes.) Falls back to the fixed mount pose if the puppet has no belt.
		var belt: Node3D = _belt_mount()
		if belt != null and not in_hand():
			_perforator.global_transform = belt.global_transform * _holster_transform()
	# Perforation visual runs on EVERY instance, driven by is_perforating.
	_update_perforation_visual(dt)
	if not _is_owner():
		_aim_in_hands(dt)
	# Off-fault "rejected" jab (owner-local feedback): the bit lunges out then snaps back.
	_update_reject_visual(dt)
	# Audio from the replicated state (loop + equip click), on every instance so all players hear it.
	_update_sfx()

## The shared belt attachment point on the animated puppet (a BoneAttachment3D on the hip bone, created
## once by CharacterAnimator). ANY tool holsters onto it with its OWN offset — the mount is generic, the
## offset is per-tool. Cached; null (fall back to the fixed pose) until the puppet + mount exist.
func _belt_mount() -> Node3D:
	if _belt != null:
		return _belt
	var body: Node = get_parent()
	if body != null and "belt_mount" in body:
		_belt = body.belt_mount
	return _belt

## This tool's stowed pose relative to the belt mount — places it on the mesh's belt (per-tool). Keeps the
## tool's own scale (setting global_transform would otherwise inherit the bone's).
func _holster_transform() -> Transform3D:
	var basis := Basis.from_euler(stow_rotation_deg * (PI / 180.0)).scaled(Vector3.ONE * equipment_item_scale)
	return Transform3D(basis, stow_offset)

## Decide the perforator's rest target: stowed pose (carrying an ore) vs reach. The tool
## STAYS visible at the stow pose (just lowered), it is not hidden — for everyone (#124).
func _update_stow_and_reach(delta: float) -> void:
	var active := in_hand()
	if active:
		_update_reach(delta)
	else:
		# Stowed: the belt holster sets the real world pose (see _process, on the animated hips). Keep the
		# base easing to rest so re-equipping slides out cleanly, and as the no-puppet fallback.
		_perforator_base = _perforator_base.lerp(_perforator_rest_pos, clampf(stow_smooth * delta, 0.0, 1.0))
	if _perforator != null:
		_perforator.visible = shows_tool(_owned(), active, _is_owner())
		# Orientation: item base rotation when out, fixed stow rotation when stowed.
		_perforator.rotation_degrees = equipment_item_rotation_deg if active else stow_rotation_deg

## Lerp the perforator so the bit TIP lands exactly on the rock at the aim point — full
## 3D (including the tip's lateral offset, not just depth). Only while actively aiming
## (right-click) or perforating; otherwise it returns to its rest position.
func _update_reach(delta: float) -> void:
	var target := _perforator_rest_pos
	# Reach ONLY while perforating (left-click), not during mere aiming — otherwise the
	# tip slides on the surface as the crosshair moves. The player is frozen while
	# perforating, so the tip stays put once engaged.
	if reach_enabled and _equipment_mount != null and _perforator_active() and _is_owner() \
			and (is_perforating or _reject_t >= 0.0):
		var hit: Vector3 = _aim_point()
		if _fracture_face != null and is_instance_valid(_fracture_face):
			hit = (_fracture_face as Node3D).to_global(_bit_on_face)
		# Solve the perforator position so the tip (basis * bit_tip_offset) == hit.
		target = _equipment_mount.to_local(hit) - (_perforator.basis * bit_tip_offset)
		var off: Vector3 = target - _perforator_rest_pos
		if off.length() > reach_max:
			target = _perforator_rest_pos + off.normalized() * reach_max   # don't fly off the hand
	_perforator_base = _perforator_base.lerp(target, clampf(reach_smooth * delta, 0.0, 1.0))

## ANOTHER player's tool, as we see it: it stays in both its hands (BodyRigs) while it drills, turned to the rock, where ours slides
## alone to the crosshair.
func _aim_in_hands(delta: float) -> void:
	var body := get_parent() as Node3D
	var drills: bool = is_perforating and _perforator_active() and body != null
	_others_aim = move_toward(_others_aim, 1.0 if drills else 0.0, delta / OTHERS_AIM_S)
	if _others_aim <= 0.0 or not _perforator_active():
		return
	if drills:
		_others_hit = body.to_local(_aim_point())
	var grip := _perforator.get_node_or_null(REAR_GRIP) as Node3D
	var trembles: Vector3 = _perforator.position - _perforator_base
	var rest: Transform3D = _equipment_mount.transform * Transform3D(_perforator.basis, _perforator_rest_pos)
	var on_rock: Transform3D = held_at_work(rest, _others_hit, grip.position if grip != null else Vector3.ZERO, bit_tip_offset,
			equipment_reach_others)
	_perforator.transform = _equipment_mount.transform.affine_inverse() \
			* rest.interpolate_with(on_rock, smoothstep(0.0, 1.0, _others_aim))
	_perforator.position += trembles


## Where a tool at [param rest] goes for its bit, [param tip] on the tool, to be on [param hit]: turned about its rear
## [param grip], then moved along, no further than [param reach] (m: x back, y forward). All in the body's frame but the two
## points of the tool. Pure.
static func held_at_work(rest: Transform3D, hit: Vector3, grip: Vector3, tip: Vector3, reach: Vector2) -> Transform3D:
	var hand: Vector3 = rest * grip
	var bit: Vector3 = rest * tip - hand
	var to_hit: Vector3 = hit - hand
	if bit.length() < 0.05 or to_hit.length() < 0.05 or bit.normalized().dot(to_hit.normalized()) < 0.0:
		return rest  # behind the hand: nothing to point at
	var turn := Basis(Quaternion(bit.normalized(), to_hit.normalized()))
	var along: float = clampf(to_hit.length() - bit.length(), -reach.x, reach.y)
	return Transform3D(turn * rest.basis, hand + turn * (rest.origin - hand) + to_hit.normalized() * along)


## Owner only (called by the player's _process): aim mode, perforation control,
## camera-pitch ("head") replication.
func update_local(_delta: float) -> void:
	# Aim mode: only if the tool is equipped AND near a rock.
	var can_aim := _perforator_active() and _is_near_mining_rock()
	is_aiming = Input.is_action_pressed("aim") and can_aim
	# The aim crosshair shows only while aiming AND looking at the rock.
	var looking := is_aiming and _is_looking_at_rock()
	if looking != _crosshair_shown:
		_crosshair_shown = looking
		aiming_changed.emit(looking)

	# Perforation control: start on left-click while aiming, stop on release or
	# after PERFORATION_DURATION. The visual is handled by _update_perforation_visual.
	if is_perforating:
		if not is_aiming or not Input.is_action_pressed("perforate"):
			_set_perforating(false)  # released -> cancelled, no effect
		elif _perforation_t >= _target_duration:
			_emit_perforate()  # animation complete -> fracture the targeted rock
			_set_perforating(false)
			_play_sfx(sfx_perforate_end, sfx_perforate_end_db, sfx_perforate_end_falloff,
					sfx_perforate_end_distance, sfx_perforate_end_attenuation)
	elif looking and Input.is_action_just_pressed("perforate"):
		_capture_target()
		if _target_rock_uuid != "" and _target_on_fault:
			_set_perforating(true)            # on a fault -> real perforation
		else:
			_reject_t = 0.0                   # off a fault -> brief rejected jab, no cut
			_play_sfx(sfx_perforate_fail, sfx_perforate_fail_db, sfx_perforate_fail_falloff,
					sfx_perforate_fail_distance, sfx_perforate_fail_attenuation)

	# Camera pitch ("head") is now a generic player property sent by NormalPlayer
	# (tech-debt A), not here — MiningTool only consumes it via apply_remote().

## Owner: drop any in-progress aim / perforation (e.g. a menu opened). Replicates the perforation stop
## so remotes end the loop too, hides the crosshair, and clears the off-fault jab. Idempotent.
func cancel() -> void:
	if is_perforating:
		_set_perforating(false)  # replicated -> remotes stop the perforation (and its loop sound) too
	is_aiming = false
	_reject_t = -1.0
	if _crosshair_shown:
		_crosshair_shown = false
		aiming_changed.emit(false)

## Owner only: toggle the equipped tool and replicate the state.
func toggle_equip() -> void:
	set_equipped(not _equipped)

## Explicitly equip/unequip (used for tool exclusivity: selecting another tool stows this one).
func set_equipped(on: bool) -> void:
	if _perforator == null or _equipped == on:
		return
	_equipped = on  # visibility is derived in _process (also depends on stow)
	# Send the equipped tool as a STATE (not a one-shot event) so other clients
	# always converge to the right state via the replicated "tools" property.
	sync_requested.emit({"action": "update_property", "tools": ("perforator" if _equipped else "")})

func is_equipped() -> bool:
	return _equipped

## Server (authoritative): apply the equipped-tool state. The player rebroadcasts it.
func server_set_tool(tool_id: String) -> void:
	_equipped = tool_id != ""  # visibility is derived in _process (server doesn't render)


## Adopt a state the SERVER decided, without echoing it back. set_equipped() would emit
## sync_requested and bounce the decision straight back at its author; the owner obeys here, silently,
## exactly as it does for any other server-authoritative state.
func apply_authoritative_tool(tool_id: String) -> void:
	_equipped = tool_id != ""

## Apply replicated state on remote players (tool visibility, camera aim, perforation).
func apply_remote(data: Dictionary) -> void:
	if data.has("tools"):
		_equipped = str(data["tools"]) != ""
	# NOTE: the look pitch ("head") is applied to the camera pivot by PlayerClient (a general player
	# property); MiningTool only READS the pivot to aim the tool (see update()). Tech-debt A resolved.
	if data.has("perforating"):
		_apply_perforating(bool(data["perforating"]))
	if data.has("carrying"):
		set_stowed(bool(data["carrying"]))

## Stow/unstow the perforator (player carrying an ore). The visual lerp runs in _process
## on every instance, so it is visible to all players. Owner predicts it on the carry key;
## remotes get it via the replicated "carrying" player property.
func set_stowed(value: bool) -> void:
	_stowed = value

## The perforator can aim / reach only when equipped and not stowed.
func _perforator_active() -> bool:
	return _perforator != null and _equipped and not _stowed

## Is the perforator out in the hand (equipped, neither stowed for a load nor put away for an emote)? VR
## holds it in the hand then (VrTool).
func in_hand() -> bool:
	return _perforator_active() and (not put_away or is_perforating or _reject_t >= 0.0)


## The ray the tool aims rocks with: from the camera, or from the aiming hand in VR (VrPointer).
func rock_ray() -> RayCast3D:
	return _rock_ray


## The mount the held perforator hangs on: VR puts it in the aiming hand (VrTool).
func equipment_mount() -> Node3D:
	return _equipment_mount

## Is the perforator drawn: never on a player who does not own one (no one starts with it, it is taken
## at the ARES Mining dispenser), else always -- out in hand, or stowed on the belt, the owner's own
## included: looking down, a player sees the tool they carry (playtest 2026-11-08).
static func shows_tool(owned: bool, _active: bool = false, _is_owner: bool = false) -> bool:
	return owned

## The player carrying this tool owns one (Player.owns_mining_tool, the server's say, owner and
## remotes). A parent that is not a player (a bench, a test) owns none.
func _owned() -> bool:
	var p = get_parent()
	return p != null and "owns_mining_tool" in p and p.owns_mining_tool

## True if this tool belongs to the LOCAL player (not a replicated remote player). Used
## so the owner doesn't see his own stowed perforator while others still do.
func _is_owner() -> bool:
	var p = get_parent()
	return not (p != null and "remote_player" in p and p.remote_player)

# ── Internals ────────────────────────────────────────────────────────────────

## True if a mining rock (group "miningrock") is within aim range. Distance is measured to
## the rock's SURFACE (center distance minus its radius), so big variants — whose center is
## metres deep — are reachable like the small one (which has a ~0 radius -> unchanged).
func _is_near_mining_rock() -> bool:
	for group: String in TARGET_GROUPS:
		for r in get_tree().get_nodes_in_group(group):
			if r is Node3D:
				var radius: float = r.aim_radius() if r.has_method("aim_radius") else 0.0
				if global_position.distance_to((r as Node3D).global_position) - radius <= aim_rock_distance:
					return true
	return false

## Is [param node] something the tool perforates (TARGET_GROUPS)?
static func is_target(node: Object) -> bool:
	if not node is Node:
		return false
	for group: String in TARGET_GROUPS:
		if (node as Node).is_in_group(group):
			return true
	return false

## True if the camera is currently looking at a mining rock (camera raycast).
func _is_looking_at_rock() -> bool:
	if _camera == null:
		return false
	if _rock_ray == null:
		return false
	# The RayCast3D is enabled while the perforator is in the hand (_process), so it auto-updates
	# every physics frame then — and this is only asked with the tool in the hand. Do NOT call
	# force_raycast_update() here: this runs in _process (idle frame) where the Jolt
	# physics space is inaccessible, which throws "Space state is inaccessible" every frame.
	return is_target(_rock_ray.get_collider())

## World point under the crosshair: camera-center raycast hit, else far forward.
func _aim_point() -> Vector3:
	if _camera == null:
		return global_position
	var origin: Vector3 = _camera.global_position
	var fwd: Vector3 = -_camera.global_transform.basis.z
	# Read the auto-updated ray (see _is_looking_at_rock): no force_raycast_update() in _process.
	if _rock_ray != null and _rock_ray.is_colliding():
		var hit: Vector3 = _rock_ray.get_collision_point()
		# Only a point the ray can reach: one frame gave a point hundreds of km away, and the tool
		# turned to it (playtest 2026-11-10).
		if origin.distance_to(hit) <= aim_rock_distance + AIM_RAY_EXTRA_M + AIM_STRAY_MARGIN_M:
			return hit
	return origin + fwd * (aim_rock_distance + AIM_RAY_EXTRA_M)

## Capture the rock under the crosshair + the aim point (in the rock's local space)
## when a perforation starts, so we can fracture exactly there at the end.
func _capture_target() -> void:
	_target_rock_uuid = ""
	_target_on_fault = false
	_target_duration = PERFORATION_DURATION
	_target_request = {}
	# Uses the auto-updated ray (no force_raycast_update() in _process — see _is_looking_at_rock).
	if _rock_ray == null or not _rock_ray.is_colliding():
		return
	var rock = _rock_ray.get_collider()
	if rock != null and rock.is_in_group("mineface"):
		# A mine gallery's face: its own fault, its own (longer) duration, its own action.
		var face_hit: Vector3 = _rock_ray.get_collision_point()
		_target_on_fault = rock.is_on_fault_world(face_hit)
		_target_duration = rock.perforation_duration()
		_target_request = rock.perforate_request(face_hit)
		_target_rock_uuid = str(_target_request.get("uuid", ""))
		return
	if rock != null and rock.is_in_group("miningrock") and "uuid" in rock:
		_target_rock_uuid = str(rock.uuid)
		var hit_world: Vector3 = _rock_ray.get_collision_point()
		_target_hit_local = (rock as Node3D).to_local(hit_world)
		# Perforation direction (camera forward) in the rock's local space, so the server
		# can recoil the pieces away from the bit.
		var dir_world: Vector3 = -_camera.global_transform.basis.z if _camera != null else Vector3.FORWARD
		_target_aim_dir = ((rock as Node3D).to_local(hit_world + dir_world) - _target_hit_local).normalized()
		# Only a hit on a fault is cuttable; elsewhere the perforation just bounces off.
		if rock.has_method("is_on_fault"):
			_target_on_fault = rock.is_on_fault(_target_hit_local)

## Owner: ask the server to fracture the targeted rock at the captured point.
func _emit_perforate() -> void:
	if _target_rock_uuid == "":
		return
	if not _target_request.is_empty():
		sync_requested.emit(_target_request)
		return
	sync_requested.emit({
		"action": "perforate_rock",
		"uuid": _target_rock_uuid,
		"hit": {"x": _target_hit_local.x, "y": _target_hit_local.y, "z": _target_hit_local.z},
		"dir": {"x": _target_aim_dir.x, "y": _target_aim_dir.y, "z": _target_aim_dir.z},
	})

## Apply the perforating state locally (owner from input, remote from "perforating").
func _apply_perforating(active: bool) -> void:
	if active == is_perforating:
		return
	if not active:
		_end_fracture()
	is_perforating = active
	_perforation_t = 0.0
	if active:
		_begin_fracture()
	if not active and _perforator:
		_perforator.position = _perforator_rest_pos
		if _bit:
			_bit.position = _bit_rest

## Owner: set the perforating state AND replicate it so others see the animation.
func _set_perforating(active: bool) -> void:
	if active == is_perforating:
		return
	_apply_perforating(active)
	sync_requested.emit({"action": "update_property", "perforating": active})

## A mine face drilled: its layer starts cracking. The owner aimed it when the drilling began (_capture_target); an
## onlooker finds it on its own copy of the driller's aim ray (head pitch and yaw are replicated).
func _begin_fracture() -> void:
	_fracture_face = null
	if _rock_ray == null or not _rock_ray.is_colliding():
		return
	var face = _rock_ray.get_collider()
	if face == null or not face.is_in_group("mineface"):
		return
	if not _is_owner():
		_target_duration = face.perforation_duration()
	_fracture_face = face
	_bit_on_face = (face as Node3D).to_local(face.fracture_begin(_rock_ray.get_collision_point()))


## The drilling stopped: held to the end, the layer is about to fall; let go, its cracks close.
func _end_fracture() -> void:
	if _fracture_face != null and is_instance_valid(_fracture_face):
		var slack := 0.0 if _is_owner() else REMOTE_END_SLACK_S
		_fracture_face.fracture_end(_perforation_t >= _target_duration - slack)
	_fracture_face = null


## Advance and apply the jackhammer visual (runs on every instance while perforating).
func _update_perforation_visual(delta: float) -> void:
	if not is_perforating or _perforator == null:
		return
	var struck := _strikes()
	_perforation_t += delta
	if _fracture_face != null and is_instance_valid(_fracture_face):
		_fracture_face.fracture_progress(_perforation_t / maxf(_target_duration, 0.001))
		if _strikes() > struck:
			_fracture_face.drill_strike()
	var phase: float = absf(sin(_perforation_t * perforation_hammer_freq * TAU))
	if animate_bit_only and _bit:
		# The chisel/bit reciprocates along its local axis; the body only trembles.
		_bit.position = _bit_rest + bit_axis * (phase * bit_amplitude)
		_perforator.position = _perforator_base + Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * perforation_shake_amplitude
	else:
		# Whole-tool jab along the aim (-Z) + tremble.
		var shake := Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), 0.0) * perforation_shake_amplitude
		_perforator.position = _perforator_base - Vector3(0.0, 0.0, phase * perforation_hammer_amplitude) + shake

## How many times the bit has struck the rock so far: each time it is fully out (the jab of _update_perforation_visual).
func _strikes() -> int:
	return int(_perforation_t * perforation_hammer_freq * 2.0 + 0.5)

## Owner-local feedback when perforating off a fault: one quick out-and-back jab, then
## the tool snaps back to rest. Nothing is sent to the server (no cut).
func _update_reject_visual(delta: float) -> void:
	if _reject_t < 0.0 or _perforator == null or is_perforating:
		return
	_reject_t += delta
	if _reject_t >= REJECT_DURATION:
		_reject_t = -1.0
		_perforator_base = _perforator_rest_pos   # abrupt snap back to rest (no slow lerp)
		_perforator.position = _perforator_rest_pos
		if _bit:
			_bit.position = _bit_rest
		return
	var jab: float = sin((_reject_t / REJECT_DURATION) * PI)   # 0 -> 1 -> 0
	if _bit:
		_bit.position = _bit_rest + bit_axis * (jab * bit_amplitude)
	else:
		_perforator.position = _perforator_base - Vector3(0.0, 0.0, jab * perforation_hammer_amplitude)

# ── Audio ────────────────────────────────────────────────────────────────────

## Drive the audio from the replicated state (runs on every instance). The FIRST frame only syncs the
## edge-detectors so a spawn snapshot (already equipped / mid-perforation) never plays a one-shot click.
func _update_sfx() -> void:
	if not _sfx_ready:
		_sfx_ready = true
		_equip_prev = _equipped
		_perforate_sfx_on = is_perforating
		if is_perforating:
			_start_or_stop_perforate_sfx(true)  # spawned mid-perforation: hold the loop, no click
		return
	if is_perforating != _perforate_sfx_on:
		_perforate_sfx_on = is_perforating
		_start_or_stop_perforate_sfx(is_perforating)
	if _equipped != _equip_prev:
		_equip_prev = _equipped
		if _equipped:  # tool selected (key 1)
			_play_sfx(sfx_equip, sfx_equip_db, sfx_equip_falloff, sfx_equip_distance, sfx_equip_attenuation)
		else:  # tool put away
			_play_sfx(sfx_unequip, sfx_unequip_db, sfx_unequip_falloff, sfx_unequip_distance, sfx_unequip_attenuation)

## One-shot SFX positioned on the tool (on the body). Silent on the headless server / in the editor.
func _play_sfx(stream: AudioStream, db: float, falloff: float, distance: float,
		attenuation: Sfx3D.Attenuation) -> void:
	if _sfx_muted():
		return
	Sfx3D.play(self, stream, db, falloff, distance, attenuation, true)

## Start/stop the held perforation loop: one reused AudioStreamPlayer3D (same pattern as the vehicle
## engine idle). Configured with a loop-enabled copy of the stream so it keeps going until stopped.
func _start_or_stop_perforate_sfx(on: bool) -> void:
	if not on:
		if _perforate_player != null:
			_perforate_player.stop()
		return
	if sfx_perforate == null or _sfx_muted():
		return
	if _perforate_player == null:
		_perforate_player = AudioStreamPlayer3D.new()
		add_child(_perforate_player)
	Sfx3D.configure(_perforate_player, Sfx3D.as_looping(sfx_perforate), sfx_perforate_db,
			sfx_perforate_falloff, sfx_perforate_distance, sfx_perforate_attenuation)
	_perforate_player.play()
	WorldSounds.follow(_perforate_player)

## Audio is silent on the headless game server and in the editor. The rule itself lives in Sfx3D, with
## the sounds it governs; this stays only because callers read better with a local name.
func _sfx_muted() -> bool:
	return Sfx3D.muted()
