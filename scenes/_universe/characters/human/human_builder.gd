class_name HumanBuilder
extends RefCounted

## Bakes one body: from an appearance's target weights to two skinned ArrayMeshes -- the body (one surface
## per material zone, plus the hair and the clothes) and the head (face, eyes, plus what grows on the
## face) -- their Skin, and the skeleton's new rest positions.
##
## The head is apart so that a face seen close up can come alive: a second bake of the head alone (a
## "live" order) gives it the blend shapes of LIFE_SHAPES -- blinks, gaze, mouth, brows -- which FaceLife
## drives. The two meet at the neck on vertices no shape moves, with normals taken over the whole body.
##
## A head costs by its surfaces, not by its triangles (each is a draw, and one more per shadow cascade:
## ~15 us per surface, avatar and frame, measured over 30 avatars). So a head only has the surfaces that can
## be seen: the inside of the mouth is the live head's alone (the others' lips are shut, and closed by
## _mouth_cap), and a head seen from afar wears the far head (far_head_mesh), without its eyeballs.
##
## Runs on a worker thread (HumanMeshCache): plain data in, Resources out, no node touched. Everything a
## build reads -- the bank, the morph, the per-bank topology below -- is made beforehand (prepare / warm)
## and only read afterwards.
##
## Poses: the base body (Vitruvian) rests in an A pose, arms down at 45 degrees. The game skeleton and its
## animation library rest in a T pose, with every bone's rest ROTATION the template skeleton's. So the mesh
## stays as modelled, and each bone's bind carries the turn from its A direction to the template's (as
## Godot's glTF importer does when it fixes a rest pose): a vertex v skinned to a bone at rest shows at
## T + Q (v - J), with J the joint on the mesh, Q that turn, and T the joint once every parent has turned.
## The rest rotations are untouched, so the library, the IKs and the bone attachments keep working.
##
## The trunk (TRUNK_BONES) does not turn: the template's spine is a straight vertical line, the body's an S,
## and its joints wander with the shape (a belly or buttocks pull the affine joints forward or back by up to
## 20 degrees). Turning each segment upright rotated it as a block about its joint: a back broken at the
## lumbar and under the neck. The trunk keeps the curve it was modelled (and morphed) with.

## One baked body, shared by every avatar with the same shape (HumanMeshCache).
class Baked:
	extends RefCounted
	## CharacterAppearance.shape_hash this body was baked for.
	var shape_hash: int = 0
	## The body below the neck, the hair and the clothes. Null in a live bake (the head alone).
	var mesh: ArrayMesh
	var skin: Skin
	## Per mesh surface: the worn asset it shows (HumanAssetData), or the body zone's name (StringName).
	var surface_assets: Array = []
	## The head: face, eyes, and the assets that grow on the face. In a live bake, with the inside of the
	## mouth, LIFE_SHAPES as blend shapes and no level of detail.
	var head_mesh: ArrayMesh
	## Per head mesh surface: as surface_assets.
	var head_surface_assets: Array = []
	## The head as seen from afar: FAR_HEAD_ZONES and FAR_HEAD_KINDS only (the skin, the brows, the lashes,
	## the beard), on the same Skin. Null in a live bake and in one without levels of detail (a creator preview).
	var far_head_mesh: ArrayMesh
	## Per far head mesh surface: as surface_assets.
	var far_head_surface_assets: Array = []
	## Whether this is a live bake: the head alone, with its blend shapes.
	var live: bool = false
	## The hair, as hairs (HairStrands): one mesh per style, shared by everyone who wears it, unskinned --
	## it hangs on the Head bone. Null: no hair, or a style without strands (a buzz cut is all shell).
	var hair_mesh: ArrayMesh
	## Where the hair mesh sits under the Head bone: the fit of the style to this head, then the head's bind (set for
	## a buzz cut too: its HairPortrait's hairs sit there).
	var hair_transform := Transform3D.IDENTITY
	## The asset hair_mesh was made from (its material).
	var hair_asset: HumanAssetData
	## This head's own scalp (HairHead.scalp_vertex) in the hair mesh's frame, where its transform only comes close to it:
	## what a HairPortrait's hairs are rooted on.
	var hair_scalp := PackedVector3Array()
	## This head's skin where a beard grows (HairHead.beard_vertex) at rest, in the body's frame (m); empty without a beard:
	## what a beard's HairPortrait is rooted on.
	var beard_skin := PackedVector3Array()
	## A live bake's: per LIFE_SHAPES entry, how far that skin goes at its full weight (empty: it stays).
	var beard_moves: Array = []
	## A live bake's: how high the skin that hangs under the brows stands over the middle of the eyes at rest (m), and per
	## LIFE_SHAPES entry how far it comes down at its full weight. It is all a frown may take (FaceLife).
	var brow_room: float = 0.0
	var brow_drops := PackedFloat32Array()
	## What carries the body's frame at rest to the Head bone's.
	var head_bind := Transform3D.IDENTITY
	## The capsules the hair keeps out of (HairMotion): [bone name, a, b (bone space), radius (m)] per bone.
	var hair_colliders: Array = []
	## Global rest of each bank bone (HumanBank.bone_names order), skeleton space, soles at y = 0.
	var rests: Array[Transform3D] = []
	## Height of the hips joint at rest (m): the skeleton's motion_scale.
	var hips_height: float = 1.0
	## Where this body's eyes are -- the midpoint of its two pupils -- in its Head bone's rest frame (m): the
	## first-person camera's eye (CharacterAnimator.eye_point). A face's sliders move the eyes in the head, and
	## the head sits on a neck whose length the body sets: taken from the bake, not from one character.
	var eye_in_head := Vector3.ZERO
	## The line the shoes rest on, over the ground the bare soles stand on (y = 0): its height under the ankles (x) and
	## under the toes' joints (y), and how far past those joints the shoes go (z), all in m. Zero: barefoot.
	var soles := Vector3.ZERO
	## The lap of the body once seated: how far (m, y) the front of a thigh, its clothes included, is from the line that runs from
	## the hip to the knee, at some shares (x) of the way.
	var lap := PackedVector2Array()
	## Scale the morphed body was given to stand at its order's height_m (Order.stature).
	var stature: float = 1.0
	## Time the bake took on its worker (ms).
	var build_ms: float = 0.0
	## Whether the meshes have their levels of detail (a creator preview bakes without, for speed).
	var lods: bool = true


## What a build needs from an appearance, resolved on the main thread (catalogue and bank lookups).
class Order:
	extends RefCounted
	var shape_hash: int = 0
	var targets := PackedInt32Array()
	var weights := PackedFloat32Array()
	var assets: Array[HumanAssetData] = []
	## The head of hair, grown at bake time (HairGroom, on the worker) and worn at position [member hair_at]
	## among the assets; null: none.
	var hair_cut: HairCut = null
	var hair_at: int = 0
	## The beard, grown likewise (BeardGroom) and worn at [member beard_at]; null: none.
	var beard_cut: BeardCut = null
	var beard_at: int = 0
	## A garment hides the face (a closed helmet): nothing grows on it -- brows, lashes, beard.
	var hide_face: bool = false
	## Height the body stands (m, soles to crown; HumanMacros.height_m).
	var height_m: float = HumanMacros.BASE_HEIGHT_M
	## Scale of the whole body that brings it, once morphed, to height_m: set by stature_of() (build() calls it).
	var stature: float = 1.0
	## How unevenly the face moves (CharacterAppearance.lopsided).
	var lopsided := Vector2.ZERO
	## How much of what age (x) and sex (y) change in a smile is theirs: LIFE_SHAPES' keys in "_Aged" and "_Male".
	var smile_of := Vector2.ZERO
	## Make levels of detail (~100 ms more): every avatar in the world; not the creator's preview.
	var lods: bool = true
	## Bake the head alone, with LIFE_SHAPES as blend shapes (a face seen close up).
	var live: bool = false


## Normals closer than this (deg) are merged when the LODs simplify the mesh (the glTF importer's default).
const LOD_NORMAL_MERGE_DEG: float = 25.0
## Deprecated by Godot, still passed: the importer's default.
const LOD_NORMAL_SPLIT_DEG: float = 60.0
## Kinds of worn assets, in the order their surfaces are added (garments inside out: GarmentLibrary.worn).
const WORN_KINDS: Array[String] = ["eyebrows", "eyelashes", "hair", "beard", "garment"]
## Worn assets that hang on the face's skin and move with it: in the head mesh, with its blend shapes.
const FACE_KINDS: Array[String] = ["eyebrows", "eyelashes", "beard"]
## The capsules a head of hair's strands keep out of (HairMotion), where long hair lies: [the bone that carries it (and
## whose skin and cloth measure its radius), the joints it runs between, optionally the band (m, up and down) of the
## skin measured]. The neck; the top of the chest across, from one shoulder joint to the other, measured at their
## height (a torso is wide and thin: round about its spine, it pushed the hair 20 cm off the back; measured all down
## the chest, 24 cm); the collarbones; the upper arms.
const HAIR_COLLIDERS: Array = [["Neck", "Neck", "Head"], ["UpperChest", "LeftUpperArm", "RightUpperArm", 0.05],
		["LeftShoulder", "LeftShoulder", "LeftUpperArm"], ["RightShoulder", "RightShoulder", "RightUpperArm"],
		["LeftUpperArm", "LeftUpperArm", "LeftLowerArm"], ["RightUpperArm", "RightUpperArm", "RightLowerArm"]]
## Material zones of the body mesh; every other zone (face, eyes, mouth...) is the head's.
const BODY_ZONES: Array[String] = ["Torso", "Arms", "Legs"]
## The zone of the face's skin: its lips open on the mouth's zone.
const FACE_ZONE: String = "Face"
## The zone of the inside of the mouth (teeth, tongue, gums: more triangles than the face). Only a live head
## has it: lips that no shape parts hide it.
const MOUTH_ZONE: String = "Mouth"
## Zones of the far head: the skin alone (its eye sockets are closed behind the eyes). On a 1080-line screen
## no picture taken at 20 and 30 m told a head with its eyeballs, irises and pupils from one without.
const FAR_HEAD_ZONES: Array[String] = ["Face"]
## Worn assets the far head keeps. The lashes are what an eye is from afar, a dark stroke: without them a lit
## face changed on two pixels an eye at 20 m, with them and no eyeball it did not. Brows show likewise.
const FAR_HEAD_KINDS: Array[String] = ["eyebrows", "eyelashes", "beard"]
## The bank zone whose centre is the eye the first-person camera looks from (Baked.eye_in_head): both pupils.
const EYE_ZONE: String = "Pupil"
## The zone of the eyeballs themselves: the lashes turn about their centres (_eyeballs).
const BALL_ZONE: String = "Sclera_Cornea"
## The skin that hangs over each eye, on the base body: how far from the eyeball's middle to either side, and between which
## heights over it (m) (Baked.brow_room).
const VISOR_HALF_WIDTH: float = 0.007
const VISOR_FROM: float = 0.0074
const VISOR_TO: float = 0.0134
## Bones that keep the body's own direction (no turn to the template's): the spine and the head.
const TRUNK_BONES: Array[StringName] = [&"Hips", &"Spine", &"Chest", &"UpperChest", &"Neck", &"Head"]
## Highest (m) a garment's lowest point is over the bare soles' ground for it to be under the foot: a shoe, not a hem.
const SOLE_MOST_M: float = 0.035
## Where along a thigh its lap is measured (Baked.lap), 0 at the hip .. 1 at the knee (nearer to it the thigh thins no more once
## the knee is bent); from what is no farther than this along it from there (same) and to either side of its front (m).
const LAP_AT: Array[float] = [0.4, 0.55, 0.7]
const LAP_ALONG: float = 0.08
const LAP_ASIDE_M: float = 0.02
## Vertices this close (m) under the base body's top are the crown's, where a body's height is measured
## (body_height): no slider moves the top of the head by more than a few centimetres among them.
const CROWN_BAND_M: float = 0.1
## The blend shapes of a live head, in order: [name, {bank target: weight}]. Sides are the CHARACTER's
## (its left is +X). Each is a sum of the base model's face units, so that one shape does one job: a
## glance to the left moves both eyes. Kept few -- a shape costs ~0.6 MB of video memory per live head. A key that moves
## one half of the face is a little stronger on one side, by person (CharacterAppearance.lopsided). The last six serve
## the expressions a face is asked to hold (FaceLife.EXPRESSIONS) and what it says (MouthSpeech).
const LIFE_SHAPES: Array = [
	[&"blink_left", {"FACS_Eyes_Closed_Right": 1.0}],
	[&"blink_right", {"FACS_Eyes_Closed_Left": 1.0}],
	[&"look_left", {"FACS_Look_In_Left": 1.0, "FACS_Look_Out_Right": 1.0}],
	[&"look_right", {"FACS_Look_Out_Left": 1.0, "FACS_Look_In_Right": 1.0}],
	[&"look_up", {"FACS_Look_Up_Left": 1.0, "FACS_Look_Up_Right": 1.0}],
	[&"look_down", {"FACS_Look_Dwn": 1.0}],
	# (with the lower lip held up: the model's own bares the lower teeth to the gum)
	[&"jaw_open", {"FACS_aa_02": 1.0, "FACS_Lips_Dn_Raised": 0.8}],
	# (a kiss: of the model's own "oh" and "oo", one bares both rows of teeth and the other rounds nothing)
	[&"mouth_round", {"FACS_Kiss": 1.0}],
	[&"mouth_wide", {"FACS_y_iy_ih_ix_06": 1.0, "FACS_Lips_Dn_Raised": 0.6}],
	[&"mouth_closed", {"FACS_p_b_m_21": 1.0}],
	# (a smile is what people's do to their heads, the lips shut and on the teeth, by their age and their sex:
	# tools/character/real_heads/smile_keys.py)
	[&"smile", {"Smile_Real_Shut_Left": 1.0, "Smile_Real_Shut_Right": 1.0, "Smile_Real_Shut_Aged": 1.0, "Smile_Real_Shut_Male": 1.0}],
	[&"brows_up", {"FACS_Eyebrows_Raised_Left": 1.0, "FACS_Eyebrows_Raised_Right": 1.0}],
	# (the model's frown draws the brows 7 mm together and leaves them as high: a real one lowers them, 2 mm closer)
	[&"brows_frown", {"FACS_Eyebrows_Frown_Left": 0.4, "FACS_Eyebrows_Frown_Right": 0.4,
			"FACS_Eyebrows_Lower_Left": 1.0, "FACS_Eyebrows_Lower_Right": 1.0}],
	[&"squint", {"FACS_Eyes_Squint": 1.0}],
	[&"happy", {"Smile_Real_Teeth_Left": 1.0, "Smile_Real_Teeth_Right": 1.0, "Smile_Real_Teeth_Aged": 1.0, "Smile_Real_Teeth_Male": 1.0}],
	[&"sad", {"FACS_Sad": 1.0}],
	[&"angry", {"FACS_Angry": 1.0}],
	[&"eyes_wide", {"FACS_Eyes_Opened_Max_Left": 1.0, "FACS_Eyes_Opened_Max_Right": 1.0}],
	[&"disgusted", {"FACS_Disgusted": 1.0}],
	# Lips parted on closed teeth (s, t, d, n), and the lower lip under the upper teeth (f, v).
	[&"teeth_shown", {"FACS_d_t_n_19": 1.0}],
	[&"lip_bitten", {"FACS_Lips_Dn_Bite": 1.0, "FACS_Lips_Up_Raised_M": 0.35}],
	# The tendons of the neck, on the side they pull (tools/character/human_bank/neck_keys.py).
	[&"neck_left", {"Neck_Tendon_Left": 1.0}],
	[&"neck_right", {"Neck_Tendon_Right": 1.0}],
	[&"mouth_corners_down", {"FACS_Frown_Left": 1.0, "FACS_Frown_Right": 1.0}],
]

## The age (years) LIFE_SHAPES' smiles are told at, how many more "_Aged" adds to them, and the youngest and the oldest of those who
## told (smile_keys.py's YEARS and YEARS_TOLD).
const SMILE_AT: float = 30.0
const SMILE_AGED: float = 30.0
const SMILE_YEARS := Vector2(18.0, 60.0)

## Make levels of detail when an order asks for them (tests turn it off: it is most of a bake's time).
static var generate_lods: bool = true
static var _prepared: bool = false
static var _warm_task: int = -1  # -1 = never started, -2 = finished, else the WorkerThreadPool task
static var _target_slot: Dictionary = {}  # target key -> bank index
static var _body_index := PackedInt32Array()  # clockwise, over ALL render vertices (for the normals)
static var _zone_index: Array[PackedInt32Array] = []  # per zone: clockwise, over the zone's own vertices
static var _zone_map: Array[PackedInt32Array] = []  # per zone: its render vertices' compact vertices
static var _body_bones := PackedInt32Array()  # 4 per render vertex
static var _body_weights := PackedFloat32Array()
static var _asset_topology: Dictionary = {}  # HumanAssetData instance id -> [index cw, bones int32]
static var _hips: int = -1
static var _foot: int = -1  # the left ones
static var _toes: int = -1
static var _thigh: int = -1
static var _shin: int = -1
static var _thigh_skin := PackedInt32Array()  # the compact vertices that go with the left thigh more than with any other bone
static var _head: int = -1
static var _pupil_points := PackedInt32Array()  # the morphed points of EYE_ZONE, each once (eye_in_head)
static var _ball_points: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]  # BALL_ZONE's: the left eye's, the right's
static var _visor_points := PackedInt32Array()  # the skin that hangs over both eyes (VISOR_*)
static var _crown_vertex := PackedInt32Array()  # compact vertices of the top of the head (CROWN_BAND_M)
static var _trunk := PackedByteArray()  # per bank bone: 1 for a TRUNK_BONES bone (never turned)
static var _is_head := PackedByteArray()  # per zone: 1 when it is the head's
static var _head_first := PackedInt32Array()  # per zone: its first vertex among the head's (-1: a body zone)
static var _head_map := PackedInt32Array()  # the head's render vertices' compact vertices, zone after zone
static var _head_index := PackedInt32Array()  # the head's triangles (clockwise) over those
static var _head_tangent := PackedFloat32Array()
static var _head_border := PackedInt32Array()  # head vertices the body shares (the neck): no shape moves them
static var _head_border_rest := PackedInt32Array()  # the same vertices among ALL the render vertices
## Per LIFE_SHAPES entry: [bank targets, weights, the half of the face each moves (_side_of), what of a person each is told by (_whose)].
static var _life_targets: Array = []
static var _mouth_cap := PackedInt32Array()  # triangles (clockwise, FACE_ZONE's own vertices) across its lips


## Get the shared read-only data ready WITHOUT blocking: the first call starts loading it on a worker,
## later calls tell whether it is done. Main thread. A puppet keeps the imported body meanwhile.
static func warm() -> bool:
	if _prepared:
		return true
	if _warm_task == -1:
		# The C# twins are made here, on the main thread; the workers only fill them.
		var native: Object = HumanMorph.native_instance()
		_adopt_twins()
		_warm_task = PerfTasks.add_claimable_task("human:warm", _prepare_now.bind(native), "HumanBuilder.warm")
		return false
	if _warm_task >= 0 and WorkerThreadPool.is_task_completed(_warm_task):
		PerfTasks.wait(_warm_task, "human_builder")
		_warm_task = -2
	return _prepared


## The shared read-only data, made now if needed (waiting for warm()'s worker when it runs). Main thread.
static func prepare() -> HumanMorph:
	if not _prepared:
		if _warm_task >= 0:
			PerfTasks.wait(_warm_task, "human_builder")
			_warm_task = -2
		else:
			_adopt_twins()
			_prepare_now(HumanMorph.native_instance())
	return HumanMorph.shared()


## The hair's and the skin's C# twins, made on the main thread for the workers.
static func _adopt_twins() -> void:
	HairGroom.adopt_native(HairGroom.native_instance())
	HairMotionBinding.adopt_native(HairMotionBinding.native_instance())
	HairPortrait.adopt_native(HairPortrait.native_instance(), HairPortrait.native_instance(HairPortrait.BEARD_NATIVE_PATH))
	BeardFollower.adopt_native(BeardFollower.native_instance())
	ComplexionMaps.adopt_native()


static func _prepare_now(native: Object) -> void:
	var bank := load(HumanBank.PATH) as HumanBank
	var morph := HumanMorph.new(bank, native)
	for i in bank.target_names.size():
		_target_slot[bank.target_names[i]] = i
	var zones: int = bank.zone_names.size()
	var local: PackedInt32Array = _clockwise(bank.body_index)
	_body_index = local.duplicate()
	for z in zones:
		var first: int = bank.zone_vertex_ptr[z]
		var a: int = bank.zone_index_ptr[z]
		var b: int = bank.zone_index_ptr[z + 1]
		for k in range(a, b):
			_body_index[k] += first
		_zone_index.append(local.slice(a, b))
		_zone_map.append(bank.body_vertex.slice(first, bank.zone_vertex_ptr[z + 1]))
	var n: int = bank.body_vertex.size()
	_body_bones.resize(n * 4)
	_body_weights.resize(n * 4)
	for i in n:
		var v: int = bank.body_vertex[i]
		for k in 4:
			_body_bones[i * 4 + k] = bank.skin_bones[v * 4 + k]
			_body_weights[i * 4 + k] = bank.skin_weights[v * 4 + k]
	for asset: HumanAssetData in bank.assets:
		_asset_topology[asset.get_instance_id()] = _topology_of(asset)
	_hips = bank.bone_names.find("Hips")
	_foot = bank.bone_names.find("LeftFoot")
	_toes = bank.bone_names.find("LeftToes")
	_thigh = bank.bone_names.find("LeftUpperLeg")
	_shin = bank.bone_names.find("LeftLowerLeg")
	_thigh_skin = GarmentLibrary.most_on(bank.skin_bones, bank.skin_weights, PackedInt32Array([_thigh]))
	_head = bank.bone_names.find("Head")
	var eye_zone: int = bank.zone_names.find(EYE_ZONE)
	if eye_zone != -1:
		var seen: Dictionary = {}
		for i in range(bank.zone_vertex_ptr[eye_zone], bank.zone_vertex_ptr[eye_zone + 1]):
			seen[bank.body_vertex[i]] = true  # a point cut by a UV seam is drawn twice, counted once
		_pupil_points = PackedInt32Array(seen.keys())
	var ball_zone: int = bank.zone_names.find(BALL_ZONE)
	if ball_zone != -1:
		for i in range(bank.zone_vertex_ptr[ball_zone], bank.zone_vertex_ptr[ball_zone + 1]):
			var v: int = bank.body_vertex[i]
			_ball_points[0 if bank.base[v].x > 0.0 else 1].append(v)
	_find_visor(bank)
	_trunk.resize(bank.bone_names.size())
	for b in bank.bone_names.size():
		_trunk[b] = 1 if TRUNK_BONES.has(StringName(bank.bone_names[b])) else 0
	_split_head(bank)
	var top: float = -INF
	for p in bank.base:
		top = maxf(top, p.y)
	for i in bank.base.size():
		if bank.base[i].y > top - CROWN_BAND_M:
			_crown_vertex.append(i)
	CharacterMaterials.warm_textures()
	ComplexionMaps.prepare()
	HumanMorph.set_shared(morph)
	_prepared = true


## The points of the skin that hangs over the eyes (VISOR_*): those in front of the eyeballs, not the socket behind.
static func _find_visor(bank: HumanBank) -> void:
	var balls: PackedVector3Array = _eyeballs(bank.base)
	var face: int = bank.zone_names.find(FACE_ZONE)
	if balls.is_empty() or face == -1:
		return
	var seen: Dictionary = {}
	for i in range(bank.zone_vertex_ptr[face], bank.zone_vertex_ptr[face + 1]):
		var v: int = bank.body_vertex[i]
		for ball in balls:
			var at: Vector3 = bank.base[v] - ball
			if absf(at.x) < VISOR_HALF_WIDTH and at.y > VISOR_FROM and at.y < VISOR_TO and at.z > 0.0126:
				seen[v] = true
	_visor_points = PackedInt32Array(seen.keys())


## How high the skin that hangs over the eyes stands over their middle (m), for a moved body.
static func _visor_height(points: PackedVector3Array) -> float:
	if _visor_points.is_empty():
		return 0.0
	var sum: float = 0.0
	for v in _visor_points:
		sum += points[v].y
	var balls: PackedVector3Array = _eyeballs(points)
	return sum / _visor_points.size() - (balls[0].y + balls[1].y) * 0.5


## The head's own topology: its zones' vertices and triangles in one run (a shape's normals are taken over
## the head alone), the vertices it shares with the body, and the bank targets of each life shape.
static func _split_head(bank: HumanBank) -> void:
	var in_body := PackedByteArray()
	in_body.resize(bank.base.size())
	for z in bank.zone_names.size():
		var head: bool = not BODY_ZONES.has(bank.zone_names[z])
		_is_head.append(1 if head else 0)
		_head_first.append(_head_map.size() if head else -1)
		var a: int = bank.zone_vertex_ptr[z]
		var b: int = bank.zone_vertex_ptr[z + 1]
		if not head:
			for i in range(a, b):
				in_body[bank.body_vertex[i]] = 1
			continue
		for k in _zone_index[z]:
			_head_index.append(k + _head_first[z])
		_head_map.append_array(bank.body_vertex.slice(a, b))
		_head_tangent.append_array(bank.body_tangent.slice(a * 4, b * 4))
	for z in bank.zone_names.size():
		if _is_head[z] == 0:
			continue
		for i in range(bank.zone_vertex_ptr[z], bank.zone_vertex_ptr[z + 1]):
			if in_body[bank.body_vertex[i]]:
				_head_border.append(_head_first[z] + i - bank.zone_vertex_ptr[z])
				_head_border_rest.append(i)
	for shape: Array in LIFE_SHAPES:
		var targets := PackedInt32Array()
		var weights := PackedFloat32Array()
		var sides := PackedVector2Array()
		var whose := PackedVector2Array()
		for key: String in shape[1]:
			var slot: int = _target_slot.get(key, -1)
			if slot != -1:
				targets.append(slot)
				weights.append(shape[1][key])
				sides.append(_side_of(key))
				whose.append(_whose(key))
		_life_targets.append([targets, weights, sides, whose])
	_mouth_cap = _cap_mouth(bank)


## Which half of the face a key of LIFE_SHAPES moves, for CharacterAppearance.lopsided: x of the mouth, y of the brows and the
## cheeks, 1 for one half and -1 for the other; 0 for a key of both, or of the lids and the eyeballs, which go together, or of
## the neck.
static func _side_of(key: String) -> Vector2:
	if key.contains("Eyes_Closed") or key.contains("_Look_") or key.begins_with("Neck_"):
		return Vector2.ZERO
	var side: float = 1.0 if key.ends_with("_Left") else (-1.0 if key.ends_with("_Right") else 0.0)
	var mouth: bool = key.contains("Lips") or key.contains("Opened_GLOBAL") or key.begins_with("FACS_Frown_") or key.begins_with("Smile_")
	return Vector2(side, 0.0) if mouth else Vector2(0.0, side)


## The body's [param points] (as tall as it stands) with one of LIFE_SHAPES at full weight, as [param order]'s person moves.
static func _with_life(order: Order, points: PackedVector3Array, shape: int) -> PackedVector3Array:
	var morph: HumanMorph = prepare()
	var pair: Array = _life_targets[shape]
	var moved: PackedVector3Array = points
	for k in (pair[0] as PackedInt32Array).size():
		var weight: float = pair[1][k] * order.stature * (1.0 + order.lopsided.dot(pair[2][k]))
		if pair[3][k] != Vector2.ZERO:
			weight *= order.smile_of.dot(pair[3][k])
		moved = morph.with_target(moved, pair[0][k], weight)
	return moved


## What of a person a key of LIFE_SHAPES weighs by (Order.smile_of): x their age, y their sex; ZERO, it is everybody's.
static func _whose(key: String) -> Vector2:
	return Vector2(1.0 if key.ends_with("_Aged") else 0.0, 1.0 if key.ends_with("_Male") else 0.0)


## The triangles that close the face skin between its lips (clockwise, over FACE_ZONE's own vertices), for
## the heads baked without the inside of the mouth. The skin is open there, on a loop of edges it shares with
## the mouth's zone, a centimetre behind the lips: between lips that touch one sees nothing, but a quarter of
## the faces pushed far by their sliders leave a slit a third of a millimetre high, through which a head
## without its mouth shows what is behind it. The triangles run from one lip to the other on the loop's own
## vertices -- no new vertex, no crack -- and wear the skin's inner edge. Empty when the bank's skin has no
## such loop: the mouth is then baked as before.
static func _cap_mouth(bank: HumanBank) -> PackedInt32Array:
	var none := PackedInt32Array()
	var face: int = bank.zone_names.find(FACE_ZONE)
	var mouth: int = bank.zone_names.find(MOUTH_ZONE)
	if face == -1 or mouth == -1:
		return none
	var in_mouth: Dictionary = {}  # points the mouth's zone draws
	for r in range(bank.zone_vertex_ptr[mouth], bank.zone_vertex_ptr[mouth + 1]):
		in_mouth[bank.body_vertex[r]] = true
	var index: PackedInt32Array = _zone_index[face]
	var map: PackedInt32Array = _zone_map[face]
	# Edges of the skin between two of the mouth's points: one drawn once is an open edge, behind the lips.
	var drawn: Dictionary = {}  # Vector2i(point, point), as drawn -> [times drawn either way, the skin's vertex at the first]
	for t in range(0, index.size() - 2, 3):
		for k in 3:
			var p: int = map[index[t + k]]
			var q: int = map[index[t + (k + 1) % 3]]
			if not (in_mouth.has(p) and in_mouth.has(q)):
				continue
			var back: Array = drawn.get(Vector2i(q, p), [])
			if back.is_empty():
				drawn[Vector2i(p, q)] = [1, index[t + k]]
			else:
				back[0] += 1
	var next: Dictionary = {}  # point -> the next one along the loop, the way the skin draws that edge
	var vertex: Dictionary = {}  # point -> one of the skin's vertices there
	for edge: Vector2i in drawn:
		if drawn[edge][0] != 1:
			continue
		if next.has(edge.x):
			return none  # two loops meeting: not the lips this was written for
		next[edge.x] = edge.y
		vertex[edge.x] = drawn[edge][1]
	if next.size() < 6:
		return none
	var loop := PackedInt32Array()
	var at: int = next.keys()[0]
	while loop.size() < next.size() and next.has(at):
		loop.append(at)
		at = next[at]
	if loop.size() != next.size() or at != loop[0]:
		return none  # more than one loop, or an open one
	# The two lips: the loop cut at the corners of the mouth, each run from the left corner to the right one.
	var left: int = 0
	var right: int = 0
	for at_loop in loop.size():
		if bank.base[loop[at_loop]].x < bank.base[loop[left]].x:
			left = at_loop
		if bank.base[loop[at_loop]].x > bank.base[loop[right]].x:
			right = at_loop
	var lips: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
	for side in 2:
		var walk: int = left
		while walk != right:
			lips[side].append(loop[walk])
			walk = posmod(walk + (1 if side == 0 else -1), loop.size())
		lips[side].append(loop[right])
	if lips[0].size() < 3 or lips[1].size() < 3:
		return none
	# Sewn from one corner to the other, a step on the lip whose next point comes first.
	var cap := PackedInt32Array()
	var as_skin: bool = false  # a triangle runs along the loop the way the skin's does: the cap shows its back
	var u: int = 0
	var w: int = 0
	while u < lips[0].size() - 1 or w < lips[1].size() - 1:
		var on_first: bool = w == lips[1].size() - 1 or (u < lips[0].size() - 1
				and bank.base[lips[0][u + 1]].x <= bank.base[lips[1][w + 1]].x)
		var corners: Array[int] = [lips[0][u], lips[0][u + 1] if on_first else lips[1][w + 1], lips[1][w]]
		if on_first:
			u += 1
		else:
			w += 1
		if corners[0] == corners[1] or corners[1] == corners[2] or corners[0] == corners[2]:
			continue  # at a corner of the mouth, where the lips meet
		for k in 3:
			cap.append(vertex[corners[k]])
			as_skin = as_skin or next[corners[k]] == corners[(k + 1) % 3]
	# One surface with the skin: an edge they share is drawn one way by the skin, the other way by the cap.
	# Its front is then the side of the air, towards the lips.
	if as_skin:
		for t in range(0, cap.size() - 2, 3):
			var swap: int = cap[t + 1]
			cap[t + 1] = cap[t + 2]
			cap[t + 2] = swap
	return cap


## The build order of an appearance (main thread): its weighted targets and the meshes it wears.
## [param live]: the head alone, with its blend shapes (LIFE_SHAPES).
static func order_for(appearance: CharacterAppearance, lods: bool = true, live: bool = false) -> Order:
	var bank: HumanBank = prepare().bank
	var order := Order.new()
	order.shape_hash = appearance.shape_hash()
	order.lods = lods and not live
	order.live = live
	order.height_m = HumanMacros.height_m(appearance.macros["height"])
	order.lopsided = appearance.lopsided()
	order.smile_of = Vector2((clampf(appearance.years(), SMILE_YEARS.x, SMILE_YEARS.y) - SMILE_AT) / SMILE_AGED,
			lerpf(-1.0, 1.0, appearance.macros["gender"]))
	var stack: Array = HumanMacros.target_stack(bank.macro_config, appearance.macros, appearance.origins)
	stack.append_array(appearance.modifier_stack())
	stack.append_array(HumanMacros.neck_stack(appearance.macros, appearance.slider("BodyType_Fat"),
			maxf(appearance.slider("BodyType_Lean"), appearance.slider("BodyType_Emaciated"))))
	for pair: Array in stack:
		var slot: int = _target_slot.get(pair[0], -1)
		if slot == -1:
			continue  # a slider newer than the bank
		order.targets.append(slot)
		order.weights.append(pair[1])
	var picks: Dictionary = {"eyebrows": appearance.eyebrows, "eyelashes": appearance.eyelashes, "hair": appearance.hair,
			"beard": appearance.beard}
	order.hide_face = appearance.garments_hide("face")
	for kind in WORN_KINDS:
		if kind == "hair":  # grown from its settings, unless a helmet or a hat hides it
			order.hair_cut = null if order.hide_face or appearance.garments_hide("hair") else appearance.hair_cut()
			order.hair_at = order.assets.size()
			continue
		if kind == "beard":
			order.beard_cut = null if order.hide_face or appearance.garments_hide("beard") else appearance.beard_grown()
			order.beard_at = order.assets.size()
			continue
		if kind == "garment":
			order.assets.append_array(GarmentLibrary.worn(appearance))
			continue
		if order.hide_face and FACE_KINDS.has(kind):
			continue
		order.assets.append_array(bank.assets_of(kind, picks[kind]))
	return order


## Height (m) a morphed body (compact vertices, not yet scaled) stands, soles to crown (after prepare()).
## Every slider counts: proportions, neck, skull... -- which is why the height slider is applied after them.
static func body_height(points: PackedVector3Array) -> float:
	var bank: HumanBank = HumanMorph.shared().bank
	var top: float = -INF
	for v in _crown_vertex:
		top = maxf(top, points[v].y)
	var sole: float = INF
	for v in bank.sole_vertex:
		sole = minf(sole, points[v].y)
	return top - sole


## The scale that brings [param order]'s body to its height_m, kept in order.stature and returned (any thread,
## after prepare()). [param points]: the body already morphed with the order's targets; empty, it is morphed here.
static func stature_of(order: Order, points := PackedVector3Array()) -> float:
	if points.is_empty():
		points = HumanMorph.shared().morph(order.targets, order.weights)
	order.stature = order.height_m / maxf(body_height(points), 0.5)
	return order.stature


## The triangles of body zone [param z] that a garment of [param worn] leaves in sight under its edge although it hides one of
## their corners (HumanAssetData.shown), when nothing else hides any: [param hidden], by how many each body vertex is.
static func shown_at_edges(worn: Array[HumanAssetData], hidden: PackedByteArray, z: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var bank: HumanBank = HumanMorph.shared().bank
	var first: int = floori(bank.zone_index_ptr[z] / 3.0)
	var count: int = floori(_zone_index[z].size() / 3.0)
	for asset in worn:
		for t in asset.shown:
			if t < first or t >= first + count:
				continue
			var corners: PackedInt32Array = _zone_index[z].slice(3 * (t - first), 3 * (t - first) + 3)
			var by_it_alone: bool = true
			for corner in corners:
				var v: int = _zone_map[z][corner]
				if hidden[v] != 0:
					var at: int = asset.delete.bsearch(v)
					by_it_alone = by_it_alone and hidden[v] == 1 and at < asset.delete.size() and asset.delete[at] == v
			if by_it_alone:
				out.append_array(corners)
	return out


## Bake a body (any thread, after prepare()). template: the template skeleton's global rest of each bank
## bone (its rotations are kept, its bone directions are the T pose the body is turned to).
static func build(order: Order, template: Array[Transform3D]) -> Baked:
	var started: int = Time.get_ticks_usec()
	var morph: HumanMorph = HumanMorph.shared()
	var bank: HumanBank = morph.bank
	var points: PackedVector3Array = morph.morph(order.targets, order.weights)
	stature_of(order, points)
	if not is_equal_approx(order.stature, 1.0):
		for i in points.size():
			points[i] *= order.stature

	var baked := Baked.new()
	baked.shape_hash = order.shape_hash
	baked.stature = order.stature
	var joints: PackedVector3Array = _pose_skeleton(baked, bank, points, template)
	if not order.live:
		_lay_over(baked, points, _thigh_skin)

	baked.live = order.live
	var worn: Array[HumanAssetData] = order.assets.duplicate()
	# Grown hair goes where its kind is in WORN_KINDS: the beard after the hair, so insert it first.
	if order.beard_cut != null:
		var beard: Array[HumanAssetData] = BeardGroom.assets_for(order.beard_cut)
		for k in beard.size():
			worn.insert(order.beard_at + k, beard[k])
	if order.hair_cut != null and not order.live:
		var hair: Array[HumanAssetData] = HairGroom.assets_for(order.hair_cut)
		for k in hair.size():
			worn.insert(order.hair_at + k, hair[k])
	if not order.live:
		baked.hair_colliders = _hair_colliders(baked, bank, morph, points, joints, worn)
	var hidden := PackedByteArray()  # by how many of what is worn
	hidden.resize(points.size())
	for asset in worn:
		for v in asset.delete:
			hidden[v] += 1
	# A garment under another is not drawn where it hangs on skin the one over it hides (a trouser leg in a boot).
	var under: Dictionary = {}  # garment instance id -> per garment vertex, 1 when hidden by those over it
	var over := PackedByteArray()
	over.resize(points.size())
	var covered: bool = false
	for k in range(worn.size() - 1, -1, -1):
		var garment: HumanAssetData = worn[k]
		if garment.kind != &"garment":
			continue
		if covered:
			under[garment.get_instance_id()] = GarmentLibrary.hidden_under(garment, over)
		for v in garment.delete:
			over[v] = 1
		covered = covered or not garment.delete.is_empty()
	# Normals over ALL the body's triangles (no crease at a zone's edge, nor at the neck), then one
	# surface per zone, drawn where no outfit hides it.
	var body: Array = morph.surface(points, bank.body_vertex, _body_index, bank.body_tangent, Vector3.ZERO)
	# A live head: every life shape as the body with it at full weight (blend shape data is absolute, as
	# Godot's glTF importer gives it).
	var moved_points: Array[PackedVector3Array] = []
	var moved_head: Array = []
	if order.live:
		baked.brow_room = _visor_height(points)
		for shape in LIFE_SHAPES.size():
			var moved: PackedVector3Array = _with_life(order, points, shape)
			moved_points.append(moved)
			baked.brow_drops.append(baked.brow_room - _visor_height(moved))
			moved_head.append(_head_shape(morph, moved, body))

	if order.beard_cut != null:
		_place_beard(baked, points, moved_points)

	var body_importer := ImporterMesh.new()
	var head_importer := ImporterMesh.new()
	# The far head: for every avatar in the world (those baked with levels of detail), not a creator preview.
	var far_importer: ImporterMesh = ImporterMesh.new() if order.lods and not order.live else null
	var late_body: Array = []  # [asset, arrays, blend shapes] of the surfaces that bring their own LODs
	var late_head: Array = []
	var late_far: Array = []
	if order.live:
		for shape: Array in LIFE_SHAPES:
			head_importer.add_blend_shape(shape[0])
	for z in bank.zone_names.size():
		var head: bool = _is_head[z] != 0
		if order.live and not head:
			continue
		var zone: String = bank.zone_names[z]
		var shut: bool = not order.live and not _mouth_cap.is_empty()  # lips no shape parts: no inside to show
		if shut and zone == MOUTH_ZONE:
			continue
		var a: int = bank.zone_vertex_ptr[z]
		var b: int = bank.zone_vertex_ptr[z + 1]
		var visible: PackedInt32Array = morph.visible_triangles(_zone_index[z], _zone_map[z], hidden)
		visible.append_array(shown_at_edges(worn, hidden, z))
		if shut and zone == FACE_ZONE:
			visible.append_array(morph.visible_triangles(_mouth_cap, _zone_map[z], hidden))
		if visible.is_empty():
			continue
		var shapes: Array = []
		for full: Array in moved_head:
			shapes.append(_slice(full, _head_first[z], _head_first[z] + b - a))
		var surface: Array = _slice(body, a, b)
		var uv: PackedVector2Array = bank.body_uv.slice(a, b)
		var bones: PackedInt32Array = _body_bones.slice(a * 4, b * 4)
		var weights: PackedFloat32Array = _body_weights.slice(a * 4, b * 4)
		_add_surface(head_importer if head else body_importer, surface, uv, visible, bones, weights, zone, PackedColorArray(), shapes)
		(baked.head_surface_assets if head else baked.surface_assets).append(StringName(zone))
		if far_importer != null and FAR_HEAD_ZONES.has(zone):
			_add_surface(far_importer, surface, uv, visible, bones, weights, zone)
			baked.far_head_surface_assets.append(StringName(zone))
	for asset in worn:
		var on_face: bool = FACE_KINDS.has(String(asset.kind))
		if order.live and not on_face:
			continue
		var from_afar: bool = far_importer != null and FAR_HEAD_KINDS.has(String(asset.kind))
		if asset.style == &"strands":
			_place_hair(baked, morph, points, asset)
			continue
		var topology: Array = _asset_topology.get(asset.get_instance_id(), [])
		if topology.is_empty() and asset.kind == &"garment":
			topology = GarmentLibrary.topology(asset)
		if topology.is_empty():  # grown at runtime (HairGroom): not in the bank
			topology = _topology_of(asset)
		var drawn: PackedInt32Array = topology[0]
		if drawn.is_empty():  # nothing grown (a beard no zone wears): no surface, which the engine refuses empty
			continue
		if under.has(asset.get_instance_id()):
			drawn = morph.visible_triangles(drawn, asset.vertex, under[asset.get_instance_id()])
			if drawn.is_empty():
				continue
		var arrays: Array = _asset_surface(morph, points, asset, topology[0])
		if asset.kind == &"garment":
			_stand_on(baked, arrays[0], GarmentLibrary.around_the_foot(asset, _foot, _toes))
			_lay_over(baked, arrays[0], GarmentLibrary.on_the_thigh(asset, _thigh))
		var shapes: Array = []
		var eyes: PackedVector3Array = _eyeballs(points) if asset.kind == &"eyelashes" and order.live else PackedVector3Array()
		for moved in moved_points:
			if eyes.size() == 2:
				var turned: Array = morph.fit_turned(points, moved, asset, eyes)
				shapes.append([turned[0], arrays[1], turned[1]])
			else:
				shapes.append(_asset_surface(morph, moved, asset, topology[0]))
		var surface_name: String = "%s:%s:%d" % [asset.kind, asset.id, asset.part]
		if asset.lods.is_empty():
			_add_surface(head_importer if on_face else body_importer, arrays, asset.uv, drawn, topology[1],
					asset.bone_weights, surface_name, asset.color, shapes)
			(baked.head_surface_assets if on_face else baked.surface_assets).append(asset)
			if from_afar:
				_add_surface(far_importer, arrays, asset.uv, drawn, topology[1], asset.bone_weights, surface_name, asset.color)
				baked.far_head_surface_assets.append(asset)
		else:  # its own levels of detail: added once the engine has made the others'
			var late: Array = [asset, _surface_arrays(arrays, asset.uv, topology[0], topology[1], asset.bone_weights, asset.color),
					_blend_arrays(shapes)]
			(late_head if on_face else late_body).append(late)
			if from_afar:
				late_far.append(late)

	if not order.live and baked.hair_scalp.is_empty() and worn.any(func(a: HumanAssetData) -> bool: return a.kind == &"hair"):
		_place_scalp(baked, morph, points, HairStrands.fit(HairHead.shared().scalp_position, _scalp_of(points)))

	# Levels of detail (meshoptimizer, as the glTF importer makes them): a body is ~75 k triangles, an
	# avatar across the street needs a few thousand. On the worker, once per shape. A live head has none:
	# it is only shown close up.
	baked.lods = generate_lods and order.lods
	if baked.lods:
		body_importer.generate_lods(LOD_NORMAL_MERGE_DEG, LOD_NORMAL_SPLIT_DEG, [])
		head_importer.generate_lods(LOD_NORMAL_MERGE_DEG, LOD_NORMAL_SPLIT_DEG, [])
		if far_importer != null:
			far_importer.generate_lods(LOD_NORMAL_MERGE_DEG, LOD_NORMAL_SPLIT_DEG, [])
	if not order.live:
		baked.mesh = body_importer.get_mesh()
		_add_late(baked.mesh, late_body, baked.surface_assets, baked.lods)
	baked.head_mesh = head_importer.get_mesh()
	_add_late(baked.head_mesh, late_head, baked.head_surface_assets, baked.lods)
	if far_importer != null:
		baked.far_head_mesh = far_importer.get_mesh()
		_add_late(baked.far_head_mesh, late_far, baked.far_head_surface_assets, baked.lods)
	baked.build_ms = (Time.get_ticks_usec() - started) / 1000.0
	return baked


## The hair of a style on this head: the style's shared mesh, and the transform that carries its roots to
## where they land on this scalp (HairStrands.fit), under the Head bone.
static func _place_hair(baked: Baked, morph: HumanMorph, points: PackedVector3Array, asset: HumanAssetData) -> void:
	var head: int = morph.bank.bone_names.find("Head")
	if head == -1 or asset.strand_size < 2:
		return
	baked.hair_asset = asset
	baked.hair_mesh = HairStrands.mesh_of(asset)
	_place_scalp(baked, morph, points, HairStrands.fit(HairStrands.neutral_roots(asset), morph.fit(points, asset)))


## Where hair sits under the Head bone, and this head's scalp there. [param on_this_head]: what carries the neutral
## head's hair to this one's.
static func _place_scalp(baked: Baked, morph: HumanMorph, points: PackedVector3Array, on_this_head: Transform3D) -> void:
	var head: int = morph.bank.bone_names.find("Head")
	if head == -1:
		return
	baked.hair_transform = baked.skin.get_bind_pose(head) * on_this_head
	var back: Transform3D = on_this_head.affine_inverse()
	baked.hair_scalp = _scalp_of(points)
	for i in baked.hair_scalp.size():
		baked.hair_scalp[i] = back * baked.hair_scalp[i]


## The skin a beard grows on (Baked.beard_skin), and how each life shape's body ([param moved_points]) moves it.
static func _place_beard(baked: Baked, points: PackedVector3Array, moved_points: Array[PackedVector3Array]) -> void:
	var vertices: PackedInt32Array = HairHead.shared().beard_vertex
	baked.head_bind = baked.skin.get_bind_pose(_head)
	baked.beard_skin = _at_vertices(points, vertices)
	for moved in moved_points:
		var move := PackedVector3Array()
		var most: float = 0.0
		for v in vertices:
			move.append(moved[v] - points[v])
			most = maxf(most, move[-1].length_squared())
		baked.beard_moves.append(move if most > 1e-9 else PackedVector3Array())


## The scalp (HairHead.scalp_vertex) of a morphed body.
static func _scalp_of(points: PackedVector3Array) -> PackedVector3Array:
	return _at_vertices(points, HairHead.shared().scalp_vertex)


static func _at_vertices(points: PackedVector3Array, vertices: PackedInt32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for v in vertices:
		out.append(points[v])
	return out


## [positions, normals, tangents] of a worn asset fitted on a body. An asset that brings its normals (hair)
## keeps them, and its tangents: only its vertices follow the body.
static func _asset_surface(morph: HumanMorph, points: PackedVector3Array, asset: HumanAssetData, index: PackedInt32Array) -> Array:
	var fitted: PackedVector3Array = morph.fit(points, asset)
	if asset.normal_fixed.size() == asset.vertex.size() and fitted.size() == asset.vertex.size():
		return [fitted, asset.normal_fixed, asset.tangent]
	return morph.surface(fitted, asset.vertex, index, asset.tangent, Vector3.ZERO)


## The centres of the two eyeballs, the left's (+X) first; none when the bank has no BALL_ZONE. A ball is whole at the back and
## its cornea stands out in front: its width gives its depth.
static func _eyeballs(points: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for ball: PackedInt32Array in _ball_points:
		if ball.is_empty():
			return PackedVector3Array()
		var box := AABB(points[ball[0]], Vector3.ZERO)
		for v in ball:
			box = box.expand(points[v])
		out.append(Vector3(box.position.x + box.size.x * 0.5, box.position.y + box.size.y * 0.5, box.position.z + box.size.x * 0.5))
	return out


## [positions, normals, tangents] of the head's render vertices for a moved body: normals over the head's
## own triangles, and the neck's vertices exactly as the whole body gave them at rest ([param body]).
static func _head_shape(morph: HumanMorph, moved: PackedVector3Array, body: Array) -> Array:
	var out: Array = morph.surface(moved, _head_map, _head_index, _head_tangent, Vector3.ZERO)
	var pos: PackedVector3Array = out[0]
	var nrm: PackedVector3Array = out[1]
	var tan: PackedFloat32Array = out[2]
	for n in _head_border.size():
		var i: int = _head_border[n]
		var r: int = _head_border_rest[n]
		pos[i] = body[0][r]
		nrm[i] = body[1][r]
		for k in 4:
			tan[i * 4 + k] = body[2][r * 4 + k]
	return [pos, nrm, tan]


## A run of render vertices of a [positions, normals, tangents] surface.
static func _slice(surface: Array, a: int, b: int) -> Array:
	return [(surface[0] as PackedVector3Array).slice(a, b), (surface[1] as PackedVector3Array).slice(a, b),
			(surface[2] as PackedFloat32Array).slice(a * 4, b * 4)]


## The capsules a head of hair's strands keep out of (HairMotion): per bone of HAIR_COLLIDERS, [bone name, the
## segment from its joint to its child's (in the bone's own space: the skeleton's pose carries it), radius (m)] --
## the radius the 90th percentile of how far the body's skin and the garments' cloth on that bone lie from the
## segment: a thick collar makes a thicker neck.
static func _hair_colliders(baked: Baked, bank: HumanBank, morph: HumanMorph, points: PackedVector3Array,
		joints: PackedVector3Array, worn: Array[HumanAssetData]) -> Array:
	var bones: Dictionary = {}  # bone index -> [from joint, to joint, body distances, cloth distances]
	for entry: Array in HAIR_COLLIDERS:
		var b: int = bank.bone_names.find(entry[0])
		var from: int = bank.bone_names.find(entry[1])
		var to: int = bank.bone_names.find(entry[2])
		if b != -1 and from != -1 and to != -1:
			# Arrays: a Packed one in an Array is a copy, appends to it are lost.
			bones[b] = [joints[from], joints[to], [], [], float(entry[3]) if entry.size() > 3 else INF]
	for v in points.size():
		var b: int = bank.skin_bones[v * 4]
		if bones.has(b) and bank.skin_weights[v * 4] >= 0.5:
			_collider_sample(bones[b], 2, points[v])
	for asset in worn:
		if not (asset.kind == &"outfit" or asset.kind == &"garment") or asset.bones.is_empty():
			continue
		var fitted: PackedVector3Array = morph.fit(points, asset)
		for r in asset.vertex.size():
			var b: int = asset.bones[r * 4]
			if bones.has(b) and asset.bone_weights[r * 4] >= 0.5:
				_collider_sample(bones[b], 3, fitted[asset.vertex[r]])
	var out: Array = []
	for b: int in bones:
		var radius: float = maxf(_percentile(bones[b][2], 0.9), _percentile(bones[b][3], 0.9))
		if radius <= 0.0:
			continue
		var bind: Transform3D = baked.skin.get_bind_pose(b)
		out.append([bank.bone_names[b], bind * (bones[b][0] as Vector3), bind * (bones[b][1] as Vector3), radius])
	return out


static func _collider_sample(entry: Array, slot: int, p: Vector3) -> void:
	var a: Vector3 = entry[0]
	var ab: Vector3 = (entry[1] as Vector3) - a
	var t: float = (p - a).dot(ab) / maxf(ab.length_squared(), 1e-12)
	if t >= 0.0 and t <= 1.0 and absf(p.y - (a.y + ab.y * t)) <= float(entry[4]):
		(entry[slot] as Array).append(p.distance_to(a + ab * t))


static func _percentile(values: Array, share: float) -> float:
	if values.is_empty():
		return 0.0
	var sorted := PackedFloat32Array(values)
	sorted.sort()
	return sorted[mini(int(share * sorted.size()), sorted.size() - 1)]


## The skeleton of a body: joints on the mesh (A pose), each bone's turn to the template's direction, the
## T-pose rests with the soles on y = 0, and the binds that carry mesh vertices there.
static func _pose_skeleton(baked: Baked, bank: HumanBank, points: PackedVector3Array,
		template: Array[Transform3D]) -> PackedVector3Array:
	var count: int = bank.bone_names.size()
	var weighted: bool = bank.joint_weight.size() == bank.joint_index.size()
	var joints := PackedVector3Array()
	joints.resize(count)
	for b in count:
		var a: int = bank.joint_ptr[b * 2]
		var e: int = bank.joint_ptr[b * 2 + 1]
		var at := Vector3.ZERO
		for k in range(a, e):
			at += points[bank.joint_index[k]] * (bank.joint_weight[k] if weighted else 1.0 / float(e - a))
		joints[b] = at
	var parent_of := PackedInt32Array()
	parent_of.resize(count)
	for b in count:
		parent_of[b] = bank.bone_names.find(bank.bone_parents[b])
	# Bones are listed parents first. A bone with no child to aim at turns with its parent.
	var turns: Array[Basis] = []
	var rests := PackedVector3Array()
	turns.resize(count)
	rests.resize(count)
	for b in count:
		var p: int = parent_of[b]
		var aim: int = bank.bone_aim[b] if b < bank.bone_aim.size() else -1
		turns[b] = turns[p] if p != -1 else Basis.IDENTITY
		var trunk: bool = b < _trunk.size() and _trunk[b] == 1
		if aim != -1 and not trunk and b < template.size() and aim < template.size():
			var from: Vector3 = joints[aim] - joints[b]
			var to: Vector3 = template[aim].origin - template[b].origin
			if from.length_squared() > 1e-12 and to.length_squared() > 1e-12:
				turns[b] = Basis(Quaternion(from.normalized(), to.normalized()))
		rests[b] = rests[p] + turns[p] * (joints[b] - joints[p]) if p != -1 else joints[b]
	# The soles, once the legs are turned: the lowest stands on y = 0.
	var ground: float = INF
	for v in bank.sole_vertex:
		var b: int = bank.skin_bones[v * 4]
		ground = minf(ground, (rests[b] + turns[b] * (points[v] - joints[b])).y)
	if ground == INF:
		ground = 0.0
	baked.skin = Skin.new()
	for b in count:
		var rest := Transform3D(template[b].basis if b < template.size() else Basis.IDENTITY, rests[b] - Vector3(0.0, ground, 0.0))
		var carry := Transform3D(turns[b], rest.origin - turns[b] * joints[b])  # v -> T + Q (v - J)
		baked.rests.append(rest)
		baked.skin.add_named_bind(bank.bone_names[b], rest.affine_inverse() * carry)
	baked.hips_height = baked.rests[_hips].origin.y if _hips != -1 else 1.0
	if _head != -1 and not _pupil_points.is_empty():
		var centre := Vector3.ZERO
		for v in _pupil_points:
			centre += points[v]
		centre /= float(_pupil_points.size())
		# Carried by the head as its skin is (the bind above): into the skeleton's rest, then the head's frame.
		var eye: Vector3 = baked.rests[_head].origin + turns[_head] * (centre - joints[_head])
		baked.eye_in_head = baked.rests[_head].affine_inverse() * eye
	return joints


## The shoes a body stands in: Baked.soles, from the garment vertices [param around] its left foot ([param fitted]: all of
## the garment's). The line under them goes through the lowest one of the heel and the lowest one of the forefoot.
static func _stand_on(baked: Baked, fitted: PackedVector3Array, around: PackedInt32Array) -> void:
	if around.is_empty() or _foot == -1 or _toes == -1:
		return
	var carry: Transform3D = baked.rests[_foot] * baked.skin.get_bind_pose(_foot)
	var ankle: Vector3 = baked.rests[_foot].origin
	var ahead: Vector3 = (baked.rests[_toes].origin - ankle) * Vector3(1.0, 0.0, 1.0)
	var length: float = ahead.length()
	ahead /= length
	var heel := Vector2(0.0, INF)  # along the foot from the ankle, height
	var fore := Vector2(0.0, INF)
	var tip: float = 0.0
	for v in around:
		var at: Vector3 = carry * fitted[v]
		var along: float = (at - ankle).dot(ahead)
		if along < length * 0.3:
			if at.y < heel.y:
				heel = Vector2(along, at.y)
		elif along > length * 0.6 and at.y < fore.y:
			fore = Vector2(along, at.y)
		tip = maxf(tip, along - length)
	if heel.y > SOLE_MOST_M or fore.y > SOLE_MOST_M:  # a trouser's hem, a sock: nothing under the foot
		return
	var rise: float = (fore.y - heel.y) / (fore.x - heel.x)
	var soles := Vector3(heel.y - rise * heel.x, heel.y + rise * (length - heel.x), tip)
	if baked.soles == Vector3.ZERO or soles.y < baked.soles.y:
		baked.soles = soles


## The lap a body has once seated: Baked.lap, widened by the vertices [param on_it] of its left thigh, skin or garment ([param
## fitted]: all of the body's, or of the garment's).
static func _lay_over(baked: Baked, fitted: PackedVector3Array, on_it: PackedInt32Array) -> void:
	if on_it.is_empty() or _thigh == -1 or _shin == -1:
		return
	var carry: Transform3D = baked.rests[_thigh] * baked.skin.get_bind_pose(_thigh)
	var hip: Vector3 = baked.rests[_thigh].origin
	var along: Vector3 = baked.rests[_shin].origin - hip
	var length: float = along.length()
	along /= length
	var ahead: Vector3 = Vector3.BACK.slide(along).normalized()  # (the rest pose faces +Z)
	var aside: Vector3 = ahead.cross(along)
	var lap: PackedVector2Array = baked.lap
	if lap.is_empty():
		for share in LAP_AT:
			lap.append(Vector2(share, 0.0))
	for v in on_it:
		var at: Vector3 = carry * fitted[v] - hip
		if absf(at.dot(aside)) > LAP_ASIDE_M:
			continue
		var share: float = at.dot(along) / length
		var out: float = at.dot(ahead)
		for k in LAP_AT.size():
			if absf(share - LAP_AT[k]) < LAP_ALONG and out > lap[k].y:
				lap[k] = Vector2(lap[k].x, out)
	baked.lap = lap


static func _add_surface(importer: ImporterMesh, surface: Array, uv: PackedVector2Array, index: PackedInt32Array,
		bones: PackedInt32Array, weights: PackedFloat32Array, surface_name: String,
		colors := PackedColorArray(), shapes: Array = []) -> void:
	importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, _surface_arrays(surface, uv, index, bones, weights, colors),
			_blend_arrays(shapes), {}, null, surface_name)


static func _surface_arrays(surface: Array, uv: PackedVector2Array, index: PackedInt32Array, bones: PackedInt32Array,
		weights: PackedFloat32Array, colors: PackedColorArray) -> Array:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = surface[0]
	arrays[Mesh.ARRAY_NORMAL] = surface[1]
	arrays[Mesh.ARRAY_TANGENT] = surface[2]
	arrays[Mesh.ARRAY_TEX_UV] = uv
	if not colors.is_empty():
		arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	arrays[Mesh.ARRAY_INDEX] = index
	return arrays


static func _blend_arrays(shapes: Array) -> Array:
	var blend: Array = []
	for shape: Array in shapes:
		var data: Array = []
		data.resize(Mesh.ARRAY_MAX)
		data[Mesh.ARRAY_VERTEX] = shape[0]
		data[Mesh.ARRAY_NORMAL] = shape[1]
		data[Mesh.ARRAY_TANGENT] = shape[2]
		blend.append(data)
	return blend


## Add to a finished mesh the surfaces that bring their own levels of detail (HumanAssetData.lods: hair):
## each level draws the first share of the surface's triangles.
static func _add_late(mesh: ArrayMesh, late: Array, surface_assets: Array, with_lods: bool) -> void:
	for entry: Array in late:
		var asset: HumanAssetData = entry[0]
		var index: PackedInt32Array = entry[1][Mesh.ARRAY_INDEX]
		var lods: Dictionary = {}
		if with_lods:
			for k in range(0, asset.lods.size() - 1, 2):
				var kept: int = int(index.size() / 3.0 * asset.lods[k + 1]) * 3
				if kept >= 3:
					lods[asset.lods[k]] = index.slice(0, kept)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, entry[1], entry[2], lods)
		mesh.surface_set_name(mesh.get_surface_count() - 1, "%s:%s:%d" % [asset.kind, asset.id, asset.part])
		surface_assets.append(asset)


## [triangles clockwise, skin bones as int32] of a worn asset (GarmentLibrary keeps its garments').
## The source triangles are counter-clockwise; Godot's front faces are clockwise.
static func topology_of(asset: HumanAssetData) -> Array:
	return _topology_of(asset)


static func _topology_of(asset: HumanAssetData) -> Array:
	var bones := PackedInt32Array()
	bones.resize(asset.bones.size())
	for k in asset.bones.size():
		bones[k] = asset.bones[k]
	return [_clockwise(asset.index), bones]


static func _clockwise(index: PackedInt32Array) -> PackedInt32Array:
	var out := index.duplicate()
	for t in range(0, out.size() - 2, 3):
		out[t + 1] = index[t + 2]
		out[t + 2] = index[t + 1]
	return out
