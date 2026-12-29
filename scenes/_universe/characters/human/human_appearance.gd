class_name HumanAppearance
extends Node

## Gives the puppet it sits in the body of a CharacterAppearance: the baked mesh (HumanMeshCache) on the
## puppet's own skeleton, whose rest positions and motion_scale are refitted to that body, with the
## materials and colours of the look. Until the bake is ready the puppet keeps the body it has (the
## imported character): it never shows nothing, nor a T-pose.
##
## Same skeleton, same bone names, same rest rotations: the animation library, the IKs and every bone
## attachment keep working; what measured the old rest (CharacterAnimator.on_rest_changed) is told
## through appearance_applied. A colour-only change swaps materials and instance uniforms, no bake.
##
## The body and the head are two meshes. A face seen close up (face_life) gets a second head, baked with
## blend shapes (HumanBuilder.LIFE_SHAPES), which FaceLife drives; the plain head comes back when it
## moves away, and further still the far head (set_far_head: the skin, the brows and the lashes, without
## the eyeballs). All three on the same node: what was set on it -- layers, shadows -- stays.
##
## Nothing happens on a dedicated server: there, an avatar is never drawn.

## Emitted once the new body is on the skeleton (rests moved, meshes swapped).
signal appearance_applied

## Seed a random look from this text at start (a mannequin's name, say); empty = keep the imported body
## until set_appearance is called.
@export var random_seed_text: String = ""
## Named look applied at start instead (CharacterAppearance.preset: "default_male", "default_female");
## empty = none. random_seed_text wins when both are set.
@export var preset_name: String = ""
## Bake bodies with their levels of detail. Off for the character creator's preview: a slider drag
## then shows its body in ~40 ms instead of ~150.
@export var use_lods: bool = true
## Give the face its blend shapes (blinks, gaze, mouth, brows: HumanBuilder.LIFE_SHAPES), driven by
## FaceLife. One more bake of the head (~100 ms on a worker) and ~10 MB of video memory while on: for
## faces seen close up -- PlayerClient turns it on by distance (set_life), the creator keeps it on.
@export var face_life: bool = false
## Draw the hair and the beard hair by hair (HairPortrait: finer hairs, several times as many, rooted one by one along
## the hairline and the parting) instead of their style's shared mesh. ~0.5 s of a worker and 3 MB of video memory a
## head, and up to 2 ms of GPU when it fills the screen: for the creator, a mirror and the few nearest heads
## (set_hair_portrait).
@export var hair_portrait: bool = false
## With all its hairs, however near the eye comes (the creator), or half of them, more than are ever drawn from farther
## than an arm's length (HairPortrait.WORLD_SHARE).
@export var hair_portrait_whole: bool = false

const BODY_NODE_NAME := &"HumanBody"
## The BoneAttachment3D on the Head bone that carries the hair (HairStrands), and the hair under it.
const HAIR_ATTACHMENT_NAME := &"HumanHair"
const HAIR_NODE_NAME := &"Hair"
## Its hair drawn hair by hair, beside it (HairPortrait), and its beard.
const PORTRAIT_NODE_NAME := &"HairPortrait"
const BEARD_NODE_NAME := &"BeardPortrait"
## How a beard colours the skin under it (the skin shader's beard_look, y z w): the share of the skin its hairs hide where
## it is thickest, how much of its shadow the skin is in, the grain. A stubble's at 1.5 mm and at BeardCut.STUBBLE_BELOW,
## a longer beard's -- its mesh's hairs do the rest -- and one's whose every hair is drawn (HairPortrait).
const BEARD_ON_SKIN_SHORTEST := Vector3(0.3, 0.1, 0.7)
const BEARD_ON_SKIN_STUBBLE := Vector3(0.5, 0.3, 0.6)
const BEARD_ON_SKIN_LONG := Vector3(0.55, 1.0, 0.3)
const BEARD_ON_SKIN_PORTRAIT := Vector3(0.08, 1.0, 0.0)
## Under a portrait's stubble, this share of what a stubble alone does: its roots, seen through the skin.
const BEARD_ON_SKIN_ROOTS: float = 0.5
## How long (s) the hairs drawn hair by hair and the shared mesh's take to take each other's place, each way
## (_take_turns): at once, the hair of someone one walks up to changed under one's eyes.
const TURN_S: float = 0.5
## All of a portrait's hairs come in over the shared mesh's by this share of the turn; the shared mesh's go after that.
const TURN_OVER: float = 0.6
## How many ways freckles, moles and spots are laid out, by the skin_seed: as many as there were when it was drawn from the look, or
## everybody's would have moved since (fewer than ComplexionMaps.SEEDS, which a photo's lines are looked for among).
const MARK_LAYOUTS: int = 997
## How many thicknesses of shaven beard men have, by their skin_seed.
const BEARD_THICKNESSES: int = 613
const HEAD_NODE_NAME := &"HumanHead"

var appearance: CharacterAppearance = null
var _skeleton: Skeleton3D = null
var _mesh: MeshInstance3D = null
var _head: MeshInstance3D = null
var _hair: MeshInstance3D = null
var _portrait: MeshInstance3D = null  # the hair drawn hair by hair, while shown
var _portrait_key: int = 0  # whose it is (HairPortrait.key_of)
var _portrait_cut: String = ""  # its cut's key: the same cut on another face keeps it until its own is built
var _portrait_for_double: bool = false  # only the mirrors' double shows it (set_hair_portrait)
var _whole_edges: bool = false  # drawn without soft edges of their own (_smooth_edges)
var _portrait_in: float = 0.0  # how far it has taken the shared mesh's place, 0..1 (_take_turns)
var _beard: MeshInstance3D = null  # the beard drawn hair by hair, while shown; its key and its cut's likewise
var _beard_key: int = 0
var _beard_cut: String = ""
var _beard_in: float = 0.0
var _beard_portrait: HairPortrait = null
var _beard_follower: BeardFollower = null
var _beard_follows: Array = []  # what the follower was last set up with
var _hair_under: bool = false  # the portrait has the shared mesh's place (_show_hair)
var _complexion: int = 0  # the layer of its face's own colours (ComplexionMaps), 0 = the painted face's
var _live: HumanBuilder.Baked = null  # the live head shown, or null (the plain one, or the far one)
var _far: bool = false  # the far head is asked for (set_far_head): shown while the face is not alive
var _shape_index: Dictionary = {}  # life shape name -> blend shape index of the live head
var _smiles: Dictionary = {}  # smile / happy shape -> weight held by set_face_shape
var _smiling: float = 0.0  # what the skin's folds and the pupils were last told (face_motion)
var _pupils: float = 0.0
var _eye_paint: float = 0.0  # the make-up of its eyes (CharacterAppearance.eye_paint)
var _lines := Vector4.ZERO  # how much deeper what it expresses makes its lines (face_lines)
var _near: bool = true
var _baked: HumanBuilder.Baked = null
var _shown_shape: int = -1
var _wanted_shape: int = -1
var _layers: int = 1
var _cast_shadow: GeometryInstance3D.ShadowCastingSetting = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _ready() -> void:
	set_process(false)
	if OS.has_feature("dedicated_server"):
		return
	_skeleton = _find_skeleton()
	if _skeleton != null and not _skeleton.has_meta(&"human_refit"):
		HumanMeshCache.set_template(_skeleton)
	HumanBuilder.warm()  # start loading the bank on a worker as soon as a puppet exists
	if random_seed_text != "":
		set_appearance(CharacterAppearance.from_uuid(random_seed_text))
	elif preset_name != "":
		set_appearance(CharacterAppearance.preset(preset_name))


## The dye of the garments whose tint is GarmentTint.WORN_BY_EACH; set it before the look.
var dye := GarmentTint.PLAIN
## Something covers their head: the hair is not shown.
var hatted := false:
	set(value):
		hatted = value
		_cover_hair()


## Wear [param look] (null is ignored), within the creator's limits (CreatorLimits.limit: a face pushed past what
## looks human is shown less pushed; [param look] itself is left as it is). The body follows when baked, the colours
## at once if the shape is already shown.
func set_appearance(look: CharacterAppearance) -> void:
	if look == null or OS.has_feature("dedicated_server"):
		return
	appearance = CreatorLimits.limit(look)
	if _skeleton == null:
		_skeleton = _find_skeleton()
	if _skeleton == null:
		return
	var previous: int = _wanted_shape
	_wanted_shape = appearance.shape_hash()
	if previous != -1 and previous != _wanted_shape and previous != _shown_shape:
		HumanMeshCache.cancel(previous)
		HumanMeshCache.cancel(previous, true)  # asked for, never shown, not wanted any more
	if _wanted_shape == _shown_shape:
		_apply_look()
		return
	if HumanBuilder.warm():
		_take_complexion()  # asked for along with the body: both ready together
		if _take_bakes():
			return
	set_process(true)  # the bank is loading or the body baking: _process takes it from there


## Wear [param look] now, baking on this thread if needed (previews, tests); within the limits, as set_appearance.
func set_appearance_now(look: CharacterAppearance) -> void:
	if look == null or OS.has_feature("dedicated_server"):
		return
	appearance = CreatorLimits.limit(look)
	if _skeleton == null:
		_skeleton = _find_skeleton()
	if _skeleton == null:
		return
	if not HumanMeshCache.has_template() and not _skeleton.has_meta(&"human_refit"):
		HumanMeshCache.set_template(_skeleton)
	HumanBuilder.prepare()
	_wanted_shape = appearance.shape_hash()
	_complexion = ComplexionMaps.build_now(appearance, get_instance_id(), _near)
	_apply(HumanMeshCache.build_now(appearance, use_lods))
	if face_life:
		_show_live(HumanMeshCache.build_now(appearance, false, true))
	if hair_portrait:
		HairPortrait.build_now(appearance.hair_cut(), _baked, hair_portrait_whole)
		HairPortrait.build_now(appearance.beard_grown(), _baked, hair_portrait_whole)
		_take_portrait()
		_take_turns(TURN_S)


## Close-up materials (the skin's own lighting, micro relief, wet eyes) or the light ones: an avatar seen
## from afar does not need the first, and they cost per light and pixel. PlayerClient switches a remote
## avatar by its distance (a few times a second); our own body, the creator's figure and anything else stay close-up.
func set_detail(near: bool) -> void:
	if near == _near:
		if near and ComplexionMaps.refused(get_instance_id()):
			set_process(true)  # someone may have left it a layer
		return
	_near = near
	_apply_look()


## True once the body of the look asked for is shown (not the imported one, nor the previous look's).
func shows_wanted() -> bool:
	return _shown_shape != -1 and _shown_shape == _wanted_shape


## True once a baked body is shown (not the imported one).
func is_applied() -> bool:
	return _shown_shape != -1


## True once all of the look asked for is worn: its body, and what comes in after it -- its live head, its own skin, its hair.
func is_settled() -> bool:
	return is_applied() and _shown_shape == _wanted_shape and not is_processing()


## The MeshInstance3D of the baked body, or null while the imported one is shown.
func body_mesh() -> MeshInstance3D:
	return _mesh


## The MeshInstance3D of the hair (unskinned, under a BoneAttachment3D on the Head bone), or null.
func hair_mesh() -> MeshInstance3D:
	return _hair


## The MeshInstance3D of the hair drawn hair by hair (set_hair_portrait), or null.
func portrait_mesh() -> MeshInstance3D:
	return _portrait


## The MeshInstance3D of the beard drawn hair by hair (set_hair_portrait), or null.
func beard_mesh() -> MeshInstance3D:
	return _beard


## Draw the hair hair by hair, or no longer (see hair_portrait); once built, its hairs take the shared mesh's place one
## after the other, and give it back likewise. [param for_double]: for the double of ourselves the mirrors show
## (MirrorDouble) alone; our own eyes see none of it.
func set_hair_portrait(on: bool, for_double: bool = false) -> void:
	if on == hair_portrait and for_double == _portrait_for_double:
		return
	hair_portrait = on
	if not on and _portrait_for_double:
		_take_turns(TURN_S)
	_portrait_for_double = for_double
	set_process(appearance != null)


## The eye is at [param eye] (global): its hair is drawn hair by hair while this head is one of the few nearest
## (HairPortrait.seat). For whoever knows where the eye is, a few times a second.
func near_eye(eye: Vector3) -> void:
	# (Feet farther than that: no need to know where the head is.)
	if _skeleton == null or not HairPortrait.wanted() or _skeleton.global_position.distance_to(eye) > HairPortrait.SEAT_EXIT + 2.0:
		set_hair_portrait(false)
		return
	var head: Vector3 = _skeleton.global_transform * _skeleton.get_bone_global_pose(_skeleton.find_bone("Head")).origin
	set_hair_portrait(HairPortrait.seat(get_instance_id(), head.distance_to(eye)))
	_smooth_edges()


## The MeshInstance3D of the baked head (face, eyes, mouth), or null while the imported body is shown.
func head_mesh() -> MeshInstance3D:
	return _head


## Wear the far head (HumanBuilder.Baked.far_head_mesh: no eyeballs) or the plain one: an avatar far enough
## for its eyes to be a dark stroke -- its lashes -- costs half of the head's draws. PlayerClient switches a
## remote avatar by its distance and the screen's height. A face alive stays alive (face_life wins), and
## a body baked without a far head (a creator preview) keeps the plain one.
func set_far_head(far: bool) -> void:
	if far == _far:
		return
	_far = far
	if _head != null and _baked != null and _live == null and _head.mesh != _still_head(_baked):
		_head.mesh = _still_head(_baked)
		_apply_look()


## True while the head shown is the far one.
func is_far_head() -> bool:
	return _head != null and _baked != null and _live == null and _far and _baked.far_head_mesh != null


## The head of [param baked] a face not alive shows: the far one when asked for and baked, else the plain one.
func _still_head(baked: HumanBuilder.Baked) -> ArrayMesh:
	return baked.far_head_mesh if _far and baked.far_head_mesh != null else baked.head_mesh


## The skeleton the body hangs on, or null.
func skeleton() -> Skeleton3D:
	return _skeleton


## The grown head of hair's asset shown (its style), or null.
func hair_asset() -> HumanAssetData:
	return _baked.hair_asset if _baked != null else null


## The capsules the hair keeps out of (HumanBuilder.Baked.hair_colliders): [bone name, a, b, radius].
func hair_colliders() -> Array:
	return _baked.hair_colliders if _baked != null else []


## The beard's length as the strands shader measures along its hairs (m: BeardGroom's colour), 0 without hairs.
func beard_length() -> float:
	var cut: BeardCut = appearance.beard_grown() if appearance != null else null
	return 0.0 if cut == null or cut.is_stubble() else cut.reach()


## Turn the face's blend shapes on or off (see face_life). The live head shows once baked.
func set_life(on: bool) -> void:
	if on == face_life:
		return
	face_life = on
	if on:
		set_process(appearance != null)
		return
	if _wanted_shape != -1:
		HumanMeshCache.cancel(_wanted_shape, true)
	if _live != null:
		_live = null
		_shape_index.clear()
		_smiling = 0.0
		_lines = Vector4.ZERO
		_head.mesh = _still_head(_baked)
		_apply_look()


## True while the head shown has its blend shapes (set_face_shape does something).
func is_live() -> bool:
	return _live != null


## The bake of the live head shown, or null.
func live_bake() -> HumanBuilder.Baked:
	return _live


## Blend shape index of a life shape (HumanBuilder.LIFE_SHAPES name) on head_mesh(), -1 when not live.
func face_shape_index(shape: StringName) -> int:
	return _shape_index.get(shape, -1)


## Set a life shape ("jaw_open", "blink_left"...), 0..1. Nothing while the head is not live.
func set_face_shape(shape: StringName, weight: float) -> void:
	var index: int = _shape_index.get(shape, -1)
	if index != -1:
		_head.set_blend_shape_value(index, weight)
	if shape == &"smile" or shape == &"happy":
		_smiles[shape] = weight
		set_smile(folds_of(_smiles))


## How deep a smile folds the cheeks, 0..1, by the weights of a face's life shapes: with the lips shut, three quarters as deep as on the
## teeth (on photos of the same groups of people, tools/character/face_survey/fold_measure.py).
static func folds_of(weights: Dictionary) -> float:
	return clampf(0.75 * float(weights.get(&"smile", 0.0)) + float(weights.get(&"happy", 0.0)), 0.0, 1.0)


## How deep a smile folds the cheeks now, 0..1 (folds_of): the shade of the folds beside the mouth, and the dimples.
func set_smile(amount: float) -> void:
	_smiling = amount
	_send_motion()


## How wide the pupils are, -1 (a pinpoint) .. 1.
func set_pupils(amount: float) -> void:
	_pupils = amount
	_send_motion()


func _send_motion() -> void:
	if _head != null:
		_head.set_instance_shader_parameter(&"face_motion", Vector4(_smiling, stubble_of(appearance), _pupils, _eye_paint))


## The lines of the face deepened by what it expresses (FaceLife): the forehead's, the frown's, those round the eyes and
## those beside the mouth, 1 = as deep as a lined face's at rest.
func set_face_lines(depths: Vector4) -> void:
	_lines = depths
	if _head != null:
		_head.set_instance_shader_parameter(&"face_lines", depths)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		ComplexionMaps.release(get_instance_id())


func _process(delta: float) -> void:
	if appearance == null:
		set_process(false)
		return
	_take_turns(delta)
	if not HumanBuilder.warm():
		return
	HumanMeshCache.poll()
	var complexion_in: bool = _take_complexion()
	if _shown_shape != _wanted_shape:
		_take_bakes()
		return
	if face_life and _live == null:
		var live: HumanBuilder.Baked = HumanMeshCache.request(appearance, false, true)
		if live == null:
			return
		_show_live(live)
	if hair_portrait and not _take_portrait():
		return
	if complexion_in and not _turning():
		set_process(false)


## Show the face's own colours if they are baked (queued, else): false while they are awaited, the last ones staying.
func _take_complexion() -> bool:
	var layer: int = ComplexionMaps.request(appearance, get_instance_id(), _near)
	if layer == -1:
		return false
	if layer != _complexion:
		_complexion = layer
		if _head != null:
			_head.set_instance_shader_parameter(&"complexion", float(layer))
			_refresh_double()
	return true


## Show this head's hair and beard hair by hair if they are built (queued, else): false while one is awaited.
func _take_portrait() -> bool:
	var hair_in: bool = _take_hair()
	return _take_beard() and hair_in


func _take_beard() -> bool:
	var cut: BeardCut = appearance.beard_grown()
	if not HairPortrait.possible(cut, _baked):
		return true
	var key: int = HairPortrait.key_of(cut, _baked, hair_portrait_whole)
	if _beard != null and _beard_key == key:
		return true
	var portrait: HairPortrait = HairPortrait.request(cut, _baked, hair_portrait_whole)
	if portrait == null:
		return HairPortrait.failed(key)
	var turned: float = 1.0 if _portrait_for_double else _beard_in
	_drop_beard()
	_beard_in = turned
	_beard_key = key
	_beard_cut = cut.key()
	_beard_portrait = portrait
	_beard = portrait.instance(CharacterMaterials.beard_portrait_material(portrait), true)
	_beard.name = BEARD_NODE_NAME
	_beard.layers = _layers
	_beard.transform = _baked.head_bind
	_beard_follower = BeardFollower.new()
	_beard.add_child(_beard_follower)
	_hair_carrier().add_child(_beard)
	_smooth_edges(true)
	_show_hair()
	return true


func _take_hair() -> bool:
	var cut: HairCut = appearance.hair_cut()
	if not HairPortrait.possible(cut, _baked):
		return true  # nothing to show
	var key: int = HairPortrait.key_of(cut, _baked, hair_portrait_whole)
	if _portrait != null and _portrait_key == key:
		return true
	var portrait: HairPortrait = HairPortrait.request(cut, _baked, hair_portrait_whole)
	if portrait == null:
		return HairPortrait.failed(key)
	var turned: float = 1.0 if _portrait_for_double else _portrait_in
	_drop_portrait()
	_portrait_in = turned
	_portrait_key = key
	_portrait_cut = cut.key()
	_portrait = portrait.instance(CharacterMaterials.portrait_material(_baked.hair_asset, portrait),
			_baked.hair_asset != null and HairStrands.motion_of(_baked.hair_asset) != null)
	_portrait.name = PORTRAIT_NODE_NAME
	_portrait.layers = _layers
	_portrait.transform = _baked.hair_transform
	if _hair != null:  # it moves with the shared mesh from its first frame
		_portrait.set_instance_shader_parameter(&"hair_motion", _hair.get_instance_shader_parameter(&"hair_motion"))
	_hair_carrier().add_child(_portrait)
	_smooth_edges(true)
	_show_hair()
	return true


## Leave the hairs drawn hair by hair their own soft edges, or none where the view that shows them smooths them
## (HairPortrait.smooths): a mirror's does not. [param anew]: one was just made.
func _smooth_edges(anew: bool = false) -> void:
	var whole: bool = not _portrait_for_double and HairPortrait.smooths(get_viewport())
	if whole == _whole_edges and not anew:
		return
	_whole_edges = whole
	for node: MeshInstance3D in [_portrait, _beard]:
		if node != null:
			(node.material_override as ShaderMaterial).set_shader_parameter(&"whole_edges", 1.0 if whole else 0.0)


## Whether the hairs drawn hair by hair, or the shared mesh's, are on their way in or out.
func _turning() -> bool:
	var to: float = 1.0 if hair_portrait else 0.0
	return (_portrait != null and _portrait_in != to) or (_beard != null and _beard_in != to)


## The hairs drawn hair by hair [param delta] (s) further into the shared mesh's place, or out of it (hair_portrait).
func _take_turns(delta: float) -> void:
	if not _turning() and (hair_portrait or (_portrait == null and _beard == null)):
		return
	var to: float = 1.0 if hair_portrait else 0.0
	var before := Vector2(_portrait_in, _beard_in)
	_portrait_in = move_toward(_portrait_in, to, delta / TURN_S)
	_beard_in = move_toward(_beard_in, to, delta / TURN_S)
	if not hair_portrait and _portrait_in <= 0.0:
		_drop_portrait()
	if not hair_portrait and _beard_in <= 0.0:
		_drop_beard()
	var stage := func(at: float) -> int: return int(at >= TURN_OVER) + int(at >= 1.0) + int(at > 0.0)
	if stage.call(before.x) != stage.call(_portrait_in) or stage.call(before.y) != stage.call(_beard_in):
		_show_hair()
	else:
		_show_shares()


## The share of its hairs each mesh shows, as far as the portraits are in (the hair shaders' hair_colour.a).
func _show_shares() -> void:
	var seen: bool = not _portrait_for_double
	for pair: Array in [[_portrait, _hair, _portrait_in], [_beard, _head, _beard_in]]:
		var shown: float = float(pair[2]) if pair[0] != null else 0.0
		if pair[0] != null:
			_show_share(pair[0], minf(shown / TURN_OVER, 1.0))
		if pair[1] != null:
			_show_share(pair[1], minf((1.0 - shown) / (1.0 - TURN_OVER), 1.0) if seen else 1.0)
	_head.set_instance_shader_parameter(&"beard_look", _beard_on_skin(_beard_in if _beard != null and seen else 0.0))


func _show_share(of: MeshInstance3D, share: float) -> void:
	var colour: Vector4 = of.get_instance_shader_parameter(&"hair_colour")
	if colour.w != share:
		colour.w = share
		of.set_instance_shader_parameter(&"hair_colour", colour)


## The portrait and the shared mesh, each as much as it is in: once the portrait has its place, the shared mesh only casts
## the hair's shadow, and under the portrait the scalp's shell is its shade alone. The mirrors' double alike.
func _show_hair() -> void:
	var seen: bool = not _portrait_for_double
	var under: bool = _portrait != null and seen and _portrait_in >= 1.0
	if _portrait != null:
		_paint(_portrait)
	if _hair != null and under != _hair_under:
		_hair.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if under else _head.cast_shadow
	if under != _hair_under or _portrait != null:
		_hair_under = under
		_cover_hair()
	for s: int in hair_shells():
		_mesh.set_surface_override_material(s, hair_shell(s, _portrait != null and seen and _portrait_in >= TURN_OVER))
	if _beard != null:
		_beard.visible = seen
		_paint(_beard, true)
		_follow_skin(_skeleton)
	_dress_beard(_head, _beard_in if _beard != null and seen else 0.0)
	_show_shares()
	_refresh_double()
	var motion: HairMotion = HairMotion.of(self)  # (none on a server)
	if motion != null:
		motion.steer_at_once()  # what moves may be other meshes now


## Show the hair, drawn hair by hair or as the shared mesh, unless something covers the head ([member hatted]).
func _cover_hair() -> void:
	if _portrait != null:
		_portrait.visible = not hatted and not _portrait_for_double
	if _hair != null:
		_hair.visible = not hatted and (not _hair_under or _head.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)


## The local player's mirror double copies meshes, materials and colours: copy them again.
func _refresh_double() -> void:
	var double := _skeleton.get_parent().get_node_or_null(NodePath(MirrorDouble.NODE_NAME)) as MirrorDouble
	if double != null:
		double.refresh()


## The body's surfaces that are the scalp's: its hair's shell, or its shade.
func hair_shells() -> Array[int]:
	var shells: Array[int] = []
	for s in _baked.surface_assets.size() if _baked != null else 0:
		if _baked.surface_assets[s] is HumanAssetData and _baked.surface_assets[s].kind == &"hair":
			shells.append(s)
	return shells


## What the body's surface [param s] of hair_shells is drawn with, [param under] a portrait's hairs or not.
func hair_shell(s: int, under: bool) -> Material:
	var asset: HumanAssetData = _baked.surface_assets[s]
	return CharacterMaterials.portrait_scalp(asset) if under else CharacterMaterials.human_material(asset, appearance, _near)


## The skin's shade under the beard on [param head] (the head's mesh, or the mirrors' double's), and the beard's hairs
## of that mesh: only their shadow once those of a portrait have their place ([param under]: how far they are in, 0..1).
func _dress_beard(head: MeshInstance3D, under: float) -> void:
	if head == null or _baked == null:
		return
	var cut: BeardCut = appearance.beard_grown()
	var assets: Array = _live.head_surface_assets if _live != null \
			else (_baked.far_head_surface_assets if is_far_head() else _baked.head_surface_assets)
	for s in mini(assets.size(), head.mesh.get_surface_count()):
		if assets[s] is HumanAssetData and assets[s].kind == &"beard":
			head.set_surface_override_material(s, CharacterMaterials.beard_shadow(assets[s]) if under >= 1.0
					else CharacterMaterials.human_material(assets[s], appearance, _near))
	var worn: bool = cut != null and not _baked.beard_skin.is_empty()
	head.set_instance_shader_parameter(&"beard_zones", BeardGroom.zone_amounts(cut) if worn else Vector4.ZERO)
	head.set_instance_shader_parameter(&"beard_look", _beard_on_skin(under))


## The skin shader's beard_look: how the beard colours the skin under it, [param under] (0..1) as far as a portrait's
## hairs are in.
func _beard_on_skin(under: float) -> Vector4:
	var cut: BeardCut = appearance.beard_grown()
	if cut == null or _baked.beard_skin.is_empty():
		return Vector4.ZERO
	var alone: Vector3 = BEARD_ON_SKIN_LONG
	var below: Vector3 = BEARD_ON_SKIN_PORTRAIT * Vector3(1.0, smoothstep(0.0, 0.012, cut.hair_length()), 1.0)
	if cut.is_stubble():
		alone = BEARD_ON_SKIN_SHORTEST.lerp(BEARD_ON_SKIN_STUBBLE, inverse_lerp(0.0015, BeardCut.STUBBLE_BELOW, cut.hair_length()))
		below = Vector3(alone.x * BEARD_ON_SKIN_ROOTS, alone.y, alone.z)
	var shown: Vector3 = alone.lerp(below, under)
	return Vector4(cut.connect, shown.x * lerpf(0.5, 1.3, cut.density), shown.y, shown.z)


## Carry the beard's hairs with the face shown, posed by [param on] (the body's skeleton, or its double's).
func _follow_skin(on: Skeleton3D) -> void:
	var follows: Array = [_beard, _baked, _live, _head, on]
	if _beard_follower == null or follows == _beard_follows:
		return
	_beard_follows = follows
	_beard_follower.setup(_beard_portrait, _beard.material_override as ShaderMaterial, _baked, _live, _head, on)


## Make the mirrors' double of one of this look's meshes ([param of], copied as [param copy]) show the hair and the beard
## drawn hair by hair, which our own eyes do not see on us (set_hair_portrait). [param on]: the double.
func dress_double(copy: MeshInstance3D, of: MeshInstance3D, on: Skeleton3D) -> void:
	if of == _mesh and _portrait != null:
		for s: int in hair_shells():  # only its roots' shade on the scalp
			copy.set_surface_override_material(s, hair_shell(s, true))
	elif of == _head and _beard != null:
		_dress_beard(copy, 1.0)
		if _portrait_for_double:
			_follow_skin(on)


func _drop_beard() -> void:
	if _beard == null:
		return
	_beard.get_parent().remove_child(_beard)
	_beard.queue_free()
	_beard = null
	_beard_follower = null
	_beard_portrait = null
	_beard_follows = []
	_beard_key = 0
	_beard_in = 0.0


## Back to the style's shared mesh (its look is not applied here).
func _drop_portrait() -> void:
	if _portrait == null:
		return
	_portrait.get_parent().remove_child(_portrait)
	_portrait.queue_free()
	_portrait = null
	_portrait_key = 0
	_portrait_in = 0.0


## The BoneAttachment3D on the Head bone the hair hangs from.
func _hair_carrier() -> BoneAttachment3D:
	var carrier := _skeleton.get_node_or_null(NodePath(HAIR_ATTACHMENT_NAME)) as BoneAttachment3D
	if carrier == null:
		carrier = BoneAttachment3D.new()
		carrier.name = HAIR_ATTACHMENT_NAME
		_skeleton.add_child(carrier)
		carrier.bone_name = "Head"
	return carrier


## Show the wanted shape if its bakes are ready (queued once, else); true when shown. A face alive now stays
## alive: its new body waits for the new live head, baked alongside, and both show together with the
## weights the face had -- else every slider drag dropped an expression (and a blink, a glance) for the
## ~100 ms between the two bakes.
func _take_bakes() -> bool:
	var baked: HumanBuilder.Baked = HumanMeshCache.request(appearance, use_lods)
	var live: HumanBuilder.Baked = null
	if face_life and _live != null:
		live = HumanMeshCache.request(appearance, false, true)
		if live == null:
			return false
	if baked == null:
		return false
	var weights: Dictionary = _face_weights()
	_apply(baked)
	if live != null:
		_show_live(live, weights)
		_send_motion()
	return true


## The live head's blend shape weights by name ({} when the head is plain).
func _face_weights() -> Dictionary:
	var weights: Dictionary = {}
	if _live != null and _head != null:
		for shape: StringName in _shape_index:
			weights[shape] = _head.get_blend_shape_value(_shape_index[shape])
	return weights


## Swap the plain head for its live twin: same vertices at rest, plus the blend shapes, set to [param weights]
## (by name) until FaceLife drives them.
func _show_live(live: HumanBuilder.Baked, weights: Dictionary = {}) -> void:
	if live == null or live.shape_hash != _shown_shape or _head == null:
		return
	_live = live
	_head.mesh = live.head_mesh
	_shape_index.clear()
	for k in live.head_mesh.get_blend_shape_count():
		_shape_index[live.head_mesh.get_blend_shape_name(k)] = k
		_head.set_blend_shape_value(k, weights.get(live.head_mesh.get_blend_shape_name(k), 0.0))
	_apply_look()


func _apply(baked: HumanBuilder.Baked) -> void:
	if baked.shape_hash != _wanted_shape:
		return  # a newer look was asked for meanwhile
	_refit_skeleton(baked)
	_swap_meshes(baked)
	_baked = baked
	_live = null
	_shape_index.clear()
	_shown_shape = baked.shape_hash
	_apply_look()
	appearance_applied.emit()
	if face_life or hair_portrait:
		set_process(true)  # the live head of this new body follows, and its hair


## Move the skeleton's rests to the baked joints, keeping each bone's rest rotation.
func _refit_skeleton(baked: HumanBuilder.Baked) -> void:
	var bank: HumanBank = HumanMorph.shared().bank
	var globals: Array[Transform3D] = []
	globals.resize(_skeleton.get_bone_count())
	for i in _skeleton.get_bone_count():
		var b: int = bank.bone_names.find(_skeleton.get_bone_name(i))
		var parent: int = _skeleton.get_bone_parent(i)
		if b != -1:
			globals[i] = baked.rests[b]
		else:  # a bone the bank does not know: carried by its parent as it was
			var parent_global: Transform3D = globals[parent] if parent != -1 else Transform3D.IDENTITY
			globals[i] = parent_global * _skeleton.get_bone_rest(i)
	for i in _skeleton.get_bone_count():
		var parent: int = _skeleton.get_bone_parent(i)
		var local: Transform3D = globals[parent].affine_inverse() * globals[i] if parent != -1 else globals[i]
		_skeleton.set_bone_rest(i, local)
		_skeleton.set_bone_pose_position(i, local.origin)  # only the hips' position is animated
	_skeleton.motion_scale = baked.hips_height
	_skeleton.set_meta(&"human_refit", true)
	_skeleton.set_meta(&"eye_in_head", baked.eye_in_head)  # the first-person eye (CharacterAnimator.eye_point)
	_skeleton.set_meta(&"soles", baked.soles)  # what the feet stand on (BodyIK)
	_skeleton.set_meta(&"lap", baked.lap)  # what the hands lie on, seated (BodyHands)


## Replace the skinned meshes on the skeleton (the imported ones, or a previous bake) by the baked body.
func _swap_meshes(baked: HumanBuilder.Baked) -> void:
	var first: bool = true
	for child in _skeleton.get_children():
		var old := child as MeshInstance3D
		if old == null or old.skin == null:
			continue
		if first:  # the render layer and shadow mode the player gave its body (own body, distance LOD)
			_layers = old.layers
			_cast_shadow = old.cast_shadow
			first = false
		_skeleton.remove_child(old)
		old.queue_free()
	_mesh = _skinned(BODY_NODE_NAME, baked.mesh, baked.skin)
	_head = _skinned(HEAD_NODE_NAME, _still_head(baked), baked.skin)
	# The same cut on a face a slider moved a little: its hairs stay, carried there, until this head's own are built.
	var kept: Array[MeshInstance3D] = []
	if _portrait != null and appearance != null and appearance.hair_cut() != null and appearance.hair_cut().key() == _portrait_cut:
		_portrait.transform = baked.hair_transform
		kept.append(_portrait)
	else:
		_drop_portrait()
	var beard: BeardCut = appearance.beard_grown() if appearance != null else null
	if _beard != null and beard != null and beard.key() == _beard_cut and not baked.beard_skin.is_empty():
		_beard.transform = baked.head_bind
		kept.append(_beard)
	else:
		_drop_beard()
	for hairs in kept:
		hairs.get_parent().remove_child(hairs)
	var carrier := _skeleton.get_node_or_null(NodePath(HAIR_ATTACHMENT_NAME))
	if carrier != null:
		_skeleton.remove_child(carrier)
		carrier.queue_free()
	for hairs in kept:
		_hair_carrier().add_child(hairs)
	_hair = null
	_hair_under = false
	if baked.hair_mesh != null:
		var attachment: BoneAttachment3D = _hair_carrier()
		_hair = MeshInstance3D.new()
		_hair.name = HAIR_NODE_NAME
		_hair.mesh = baked.hair_mesh
		_hair.transform = baked.hair_transform
		_hair.layers = _layers
		_hair.cast_shadow = _cast_shadow
		_cover_hair()
		attachment.add_child(_hair)


func _skinned(node_name: StringName, mesh: Mesh, skin: Skin) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	instance.skin = skin
	instance.layers = _layers
	instance.cast_shadow = _cast_shadow
	_skeleton.add_child(instance)
	instance.skeleton = instance.get_path_to(_skeleton)
	return instance


## Materials and per-avatar colours of the look on the shown body.
func _apply_look() -> void:
	if _mesh == null or appearance == null:
		return
	if not _take_complexion():
		set_process(true)
	_dress(_mesh, _baked.surface_assets)
	_mesh.set_instance_shader_parameter(&"garment_dye", dye)
	if _live != null:
		_dress(_head, _live.head_surface_assets, true)
	else:
		_dress(_head, _baked.far_head_surface_assets if is_far_head() else _baked.head_surface_assets, true)
	if _hair != null:
		_dress(_hair, [_baked.hair_asset])
	# Its hair moves past its fixed length (client side: none on a server).
	var motion: HairMotion = HairMotion.of(self)
	if motion != null:
		motion.track(self)
	_show_hair()


## The look's materials and per-avatar colours on one of the baked meshes, which holds the beard or not ([param beard]).
func _dress(instance: MeshInstance3D, assets: Array, beard: bool = false) -> void:
	for s in instance.mesh.get_surface_count():
		var worn: Material = CharacterMaterials.human_material(assets[s], appearance, _near)
		if instance.get_surface_override_material(s) != worn:
			instance.set_surface_override_material(s, worn)
	_paint(instance, beard)


## The look's per-avatar colours on one of its meshes; [param beard]: one that holds the beard, or the skin under it.
func _paint(instance: MeshInstance3D, beard: bool = false) -> void:
	var wrinkles: float = clampf(inverse_lerp(HumanMacros.OLD_FROM_YEARS, HumanMacros.OLD_AT_YEARS, appearance.years()), 0.0, 1.0)
	var male: float = clampf(2.0 * float(appearance.macros["gender"]) - 1.0, 0.0, 1.0)
	instance.set_instance_shader_parameter(&"skin_look", Vector4(appearance.skin_tone,
			float(appearance.skin_seed % MARK_LAYOUTS) / MARK_LAYOUTS, wrinkles, male))
	instance.set_instance_shader_parameter(&"skin_hue", appearance.skin_hue())
	var hair: Color = (appearance.beard_colour() if beard else appearance.hair_colour()).srgb_to_linear()
	instance.set_instance_shader_parameter(&"hair_colour", Vector4(hair.r, hair.g, hair.b, 1.0))
	instance.set_instance_shader_parameter(&"brow_colour", brow_paint(appearance))
	var lips: Color = appearance.lip_tint()
	var lips_linear: Color = lips.srgb_to_linear()
	instance.set_instance_shader_parameter(&"lip_paint", Vector4(lips_linear.r, lips_linear.g, lips_linear.b, lips.a))
	instance.set_instance_shader_parameter(&"hair_look", Vector4(appearance.brow_grey,
			appearance.beard_grey if beard else appearance.hair_grey, appearance.hair_grey, male))
	var a: CharacterAppearance = appearance
	# (Their lines and the shadows under their eyes are in their complexion.)
	instance.set_instance_shader_parameter(&"skin_detail", Vector4(a.freckles, a.moles, a.chin_cleft(), a.redness))
	# (z: the seed that places this person's lines and flaws, and shapes their chin's dimple.)
	instance.set_instance_shader_parameter(&"skin_marks", Vector4(a.foundation, a.unevenness,
			float(a.skin_seed % ComplexionMaps.SEEDS) / ComplexionMaps.SEEDS, a.dimples))
	# (Freckles, which the body has too, show through a foundation.)
	var bare: float = 1.0 - ComplexionMaps.FOUNDATION_HIDES * a.foundation
	instance.set_instance_shader_parameter(&"skin_flaws", Vector4(a.blemishes * bare, a.vessels * bare, a.scars, a.pores))
	instance.set_instance_shader_parameter(&"complexion", float(_complexion))
	instance.set_instance_shader_parameter(&"face_lines", _lines)
	var eye: Color = appearance.eye_tint().srgb_to_linear()
	instance.set_instance_shader_parameter(&"eye_colour", Vector3(eye.r, eye.g, eye.b))
	_eye_paint = a.eye_paint()
	instance.set_instance_shader_parameter(&"face_motion", Vector4(_smiling, stubble_of(a), _pupils, _eye_paint))


## What the eyebrows of [param look] are drawn with (human_hair_strands brow_colour): their pigment, how many of their hairs are there and
## how thick they are.
static func brow_paint(look: CharacterAppearance) -> Vector4:
	var pigment: Color = look.brow_colour(0.0).srgb_to_linear()
	return Vector4(pigment.r, pigment.g, pigment.b, 1.0 + roundf(look.brow_density * 255.0) + 0.99 * look.brow_thickness)


## How dark a person's shaven beard shows under the skin, 0..1 (human_skin_detail face_motion.y): none on a woman,
## the most where dark hair lies under a light skin, none left once the hair is white; and by a third from one
## man to the next, as beards are more or less thick.
static func stubble_of(look: CharacterAppearance) -> float:
	if look == null:
		return 0.0
	var male: float = clampf(2.0 * float(look.macros["gender"]) - 1.0, 0.0, 1.0)
	var dark: float = smoothstep(0.45, 0.9, 1.0 - look.beard_colour().get_luminance())
	var own: float = lerpf(0.65, 1.0, float(look.skin_seed % BEARD_THICKNESSES) / BEARD_THICKNESSES)
	return male * dark * own * lerpf(1.0, 0.4, look.skin_tone)


## The skeleton the puppet's skinned body hangs on (never a mirror's double).
func _find_skeleton() -> Skeleton3D:
	var puppet: Node = get_parent()
	if puppet == null:
		return null
	for node in puppet.find_children("*", "Skeleton3D", true, false):
		if not (node is MirrorDouble):
			return node as Skeleton3D
	return null
