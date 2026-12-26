class_name FaceLife
extends Node

## What makes a face alive when seen close up: it blinks, its eyes dart and settle, glance at whoever
## looks at it, its lips say what its voice says -- or the line written over its head -- its pupils follow the light,
## and its brows and lips never quite stay still.
##
## Drives the blend shapes of the puppet's live head (HumanAppearance.face_life,
## HumanBuilder.LIFE_SHAPES). Does nothing -- and costs nothing -- while the head is not live: an avatar
## far away, or a dedicated server.
##
## Everything here is presentation, local to this machine and seeded per avatar: two players do not see
## the same blink, and need not.

## Shortest time between two blinks (s).
@export var blink_min_s: float = 1.8
## Longest time between two blinks (s). People blink every 3 to 4 s on average, less when they stare.
@export var blink_max_s: float = 6.5
## How far the eyes wander when they look at nothing in particular (deg, standard deviation): higher =
## shiftier eyes, 0 = a fixed stare.
@export var gaze_wander_deg: float = 6.0
## Up to this distance (m) the face may glance at the camera looking at it.
@export var glance_range_m: float = 5.0
## Strength of the idle expressions (brows, squint, the hint of a smile), 0..2: 0 = a still face, 1 = as
## tuned, higher = more animated.
@export_range(0.0, 2.0) var expression_strength: float = 1.0
## How wide the mouth opens for a voice or a line, 0..2: 1 = as people do, lower for a mumble.
@export_range(0.0, 2.0) var speech_gain: float = 1.0
## This face is our own player's: its mouth follows our microphone (VoiceMeter.own_level) instead of a
## speaker. Set by PlayerClient.
@export var own_voice: bool = false
## Time a held expression (a creator button) takes to come or go (s): lower = snappier.
@export var expression_ease_s: float = 0.25

## Gaze angle (deg) each look shape gives at full weight, measured on the base model's eyes.
const LOOK_LEFT_DEG: float = 18.0
const LOOK_RIGHT_DEG: float = 26.0
const LOOK_UP_DEG: float = 14.0
const LOOK_DOWN_DEG: float = 11.0
## A glance never turns the eyes further than this (deg): beyond, people turn their head.
const GLANCE_MAX_YAW_DEG: float = 38.0
const GLANCE_MAX_PITCH_DEG: float = 22.0
## Speed of a saccade (deg/s): the eyes jump, they do not pan.
const SACCADE_DEG_S: float = 420.0
## A blink: lids down, shut, up again (s).
const BLINK_CLOSE_S: float = 0.07
const BLINK_SHUT_S: float = 0.04
const BLINK_OPEN_S: float = 0.15
## From the head's joint to between the eyes, in the head's rest frame (m).
const EYES_FROM_HEAD := Vector3(0.0, 0.09, 0.08)
## How often the speaker carrying this avatar's voice is looked for (s).
const SPEAKER_SEARCH_S: float = 1.0
## Name prefix of the voice chat's speakers (livekit.gd).
const SPEAKER_PREFIX: String = "LKAudio_"
## The expressions a face can be asked to hold (the creator's buttons): life shape -> weight. Blinks, glances and the voice
## go on over them; the idle temper steps aside. Weighed so that the brows, the lids and the lips move as those of 24 actors
## do between their neutral face and the emotion played strong (RAVDESS, tools/character/face_survey/README.md): a joy
## lifts the brows a little and does not shut the eyes, an anger lowers the brows and opens the lids.
const EXPRESSIONS: Dictionary = {
	&"neutral": {},
	&"smile": {&"smile": 0.45, &"happy": 0.4, &"cheeks_raised": 0.7, &"squint": 0.15, &"brows_up": 0.1, &"lips_apart": 0.08},
	&"laugh": {&"happy": 0.75, &"smile": 0.4, &"lips_apart": 0.4, &"jaw_open": 0.15, &"cheeks_raised": 1.0, &"squint": 0.25,
			&"brows_up": 0.25, &"neck_left": 0.25, &"neck_right": 0.25},
	&"wink": {&"smile": 0.7, &"happy": 0.15, &"blink_left": 1.0, &"cheeks_raised": 0.4, &"squint": 0.15},
	&"surprise": {&"brows_up": 0.7, &"eyes_wide": 0.75, &"jaw_open": 0.65, &"mouth_round": 0.12},
	&"sad": {&"sad": 1.2, &"mouth_corners_down": 0.6, &"brows_up": 0.12, &"squint": 0.12},
	&"angry": {&"angry": 0.9, &"brows_frown": 0.6, &"eyes_wide": 0.9, &"disgusted": 0.12, &"mouth_closed": 0.5,
			&"neck_left": 0.5, &"neck_right": 0.5},
	&"disgust": {&"disgusted": 0.45, &"angry": 0.3, &"brows_frown": 0.5, &"squint": 0.35, &"mouth_corners_down": 0.3,
			&"neck_left": 0.4, &"neck_right": 0.4},
	&"fear": {&"eyes_wide": 0.9, &"brows_up": 0.45, &"sad": 0.6, &"brows_frown": 0.2, &"jaw_open": 0.22, &"mouth_wide": 0.15,
			&"neck_left": 0.7, &"neck_right": 0.7},
}
## A laugh shakes: the jaw drops and closes a little, in "ha"s (per second), by up to this weight.
const LAUGH_HA_PER_S: float = 4.5
const LAUGH_HA_WEIGHT: float = 0.18
## A brow that frowns brings its skin down before the eye: no lower than this over the eye's middle (m), however angry the
## face. Low brows, or old ones, have little way to go: unchecked they shut the eyes like a visor.
const BROW_OVER_EYE: float = 0.0012
## A shape that moves that skin by less than this at full weight (m) is not counted.
const BROW_MOVES: float = 0.0009
## A head turned aside by this much (deg) from the chest stands on the full tendon of the neck's other side, which starts
## to show at the first of the two.
const NECK_TURN_DEG := Vector2(8.0, 50.0)
## How far a held expression bulges the cheeks over their fold (face_motion, 0..1), whose crease is a line of its own
## (SHAPE_LINES): fully, the bulge caught the key light in a white streak on a dark cheek.
const EXPRESSION_FOLDS: float = 0.5
## How much each life shape deepens the lines of the forehead (x), of the frown (y), round the eyes (z) and beside the mouth
## (w), per unit of its weight (HumanAppearance.set_face_lines).
const SHAPE_LINES: Dictionary = {
	&"brows_up": Vector4(1.0, 0.0, 0.0, 0.0),
	&"brows_frown": Vector4(0.0, 1.0, 0.1, 0.0),
	&"squint": Vector4(0.0, 0.1, 0.8, 0.0),
	&"cheeks_raised": Vector4(0.0, 0.0, 0.35, 0.2),
	&"eyes_wide": Vector4(0.3, 0.0, 0.0, 0.0),
	&"smile": Vector4(0.0, 0.0, 0.35, 0.4),
	&"happy": Vector4(0.0, 0.0, 0.4, 0.45),
	&"sad": Vector4(0.25, 0.2, 0.0, 0.1),
	&"angry": Vector4(0.0, 0.35, 0.1, 0.15),
	&"disgusted": Vector4(0.0, 0.4, 0.4, 0.6),
	&"mouth_corners_down": Vector4(0.0, 0.0, 0.0, 0.4),
	&"mouth_wide": Vector4(0.0, 0.0, 0.0, 0.3),
	&"blink_left": Vector4(0.0, 0.0, 0.1, 0.0),
	&"blink_right": Vector4(0.0, 0.0, 0.1, 0.0),
}
## How deep an expression's lines are on a face with none at rest, 0..1 of those of a face lined all over (the same four
## places): a cheek pushed up folds beside the mouth at any age.
const LINES_OF_THE_YOUNG := Vector4(0.4, 0.4, 0.4, 0.85)
## The deepest an expression makes them.
const LINES_DEEPEST: float = 1.2
## How a face is held, whatever else it does: a face let go, as people are scanned and as ours are modelled, has the corners of its
## mouth a millimetre lower than its lips' line (400 corners of 134 women, at any age); held before somebody or a camera, without a
## smile, a young one has them no lower. Let go, a face of twenty looked sad, and past forty.
const HELD: Dictionary = {&"smile": 0.25}
## A face at rest, silent (x) and speaking (y), measured on 24 actors (RAVDESS, tools/character/face_survey/README.md): how
## far its brows go up or down with the mood of the moment (weight, standard deviation), over about how long (s); then how
## much they twitch over that, which takes DRIFT_TWITCH_S; and the same mood for the corners of the lips.
const DRIFT_BROWS := Vector2(0.06, 0.13)
const DRIFT_BROWS_S := Vector2(4.0, 2.2)
const DRIFT_TWITCH := Vector2(0.012, 0.07)
const DRIFT_TWITCH_S: float = 0.35
const DRIFT_CORNERS := Vector2(0.05, 0.08)
## The brows' way down is shorter than their way up, and its shape stronger: what a weight down is worth up.
const FROWN_PER_RAISE: float = 1.6
## Speaking, one blinks 26 times a minute rather than 15: how much shorter the wait between two blinks is.
const SPEAKING_BLINKS: float = 0.6
## The small things a face does for no reason, now and then: what each moves, how long it lasts (s), and how likely it is
## silent and speaking.
const ACTS: Array = [
	[{&"mouth_closed": 0.55}, 0.9, 1.0, 0.0],  # lips pressed
	[{&"mouth_corners_down": 0.3, &"mouth_closed": 0.25}, 1.1, 0.5, 0.0],
	[{&"smile": 0.22, &"cheeks_raised": 0.15}, 1.4, 0.7, 0.2],
	[{&"brows_up": 0.22}, 0.55, 0.6, 1.6],  # what is said matters
	[{&"brows_up": 0.3, &"eyes_wide": 0.12}, 0.8, 0.2, 0.7],
	[{&"brows_frown": 0.3, &"squint": 0.12}, 1.0, 0.5, 0.6],
	[{&"squint": 0.25}, 0.7, 0.5, 0.2],
	[{&"mouth_round": 0.12, &"mouth_closed": 0.3}, 0.8, 0.4, 0.0],
]
## Between two of them, on average (s), silent and speaking.
const ACT_EVERY_S := Vector2(7.0, 3.5)
## The lips take a sound's shape in this long, and leave it in that long (s, time constants).
const LIPS_IN_S: float = 0.036
const LIPS_OUT_S: float = 0.077
## The life shapes that part the lips.
const PART_THE_LIPS: Array[StringName] = [&"happy", &"lips_apart", &"jaw_open", &"teeth_shown", &"mouth_wide"]
## How much each person's way of speaking opens the mouth, from one to the next (standard deviation, as a share).
const ARTICULATION: float = 0.2
## The voice's loudest is forgotten this fast (dB/s): what is loud is told against it (MouthSpeech.of_bands).
const LOUDEST_FADES_DB_S: float = 3.0
## The pupils (-1 pinpoint .. 1 wide open) in the full light of day, in a lit room, in the dark; how fast they close and
## open (per second), and how much they breathe.
const PUPIL_IN_SUN: float = -0.8
const PUPIL_IN_DARK: float = 0.85
const PUPIL_CLOSES: float = 2.5
const PUPIL_OPENS: float = 0.5
const PUPIL_BREATH: float = 0.09
## What an expression held does to them.
const PUPIL_FELT: Dictionary = {&"fear": 0.4, &"surprise": 0.3, &"laugh": 0.15, &"smile": 0.1, &"angry": -0.15, &"disgust": -0.3}
## Highest weight a life shape is given (an expression's may pass 1, see EXPRESSIONS).
const MAX_SHAPE_WEIGHT: float = 2.0

## What a lit room is worth, against the star's full light.
const LIT_ROOM: float = 0.02

## Voice level 0..1 fed from outside (a test, a scripted line); the larger of this and the metered voice
## moves the mouth.
var voice_level: float = 0.0
## Where to look instead of the camera, in world space (a scripted scene); used while has_gaze_point.
var gaze_point := Vector3.ZERO
var has_gaze_point: bool = false
## The expression held (an EXPRESSIONS key): the face eases into it and keeps it until told otherwise.
var expression: StringName = &"neutral"
## How bright it is where the face is: the share of the star's full light it gets, 0 at night (PlayerClient); a lit room
## unless told.
var daylight: float = LIT_ROOM

## The rig that turns the head to who is looked at, if this body has one (BodyGaze sets it).
var body_gaze: BodyGaze = null
## Let go, for a picture: no blink, no drift, no temper, the lips not held (HELD), the eyes straight ahead.
var still: bool = false

var _looks: HumanAppearance
var _rng := RandomNumberGenerator.new()
var _values: Dictionary = {}  # life shape -> weight of this frame
var _shown_head: int = 0  # instance id of the live mesh the indices below are for
var _indices: Dictionary = {}  # life shape -> blend shape index
var _head_bone: int = -1
var _chest_bone: int = -1
var _time: float = 0.0
var _blink_in: float = 2.0
var _blink_t: float = -1.0
var _gaze_in: float = 0.0
var _glancing: bool = false
var _wander := Vector2.ZERO
var _jitter := Vector2.ZERO
var _jitter_in: float = 0.0
var _eyes := Vector2.ZERO  # yaw (to the character's left), pitch (up), deg
var _voice: float = 0.0
var _loudest: float = -90.0  # dB, lately (MouthSpeech.of_bands)
var _lips := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])  # MouthSpeech.SHAPES, eased
var _line: String = ""  # the sounds of the line being said (MouthSpeech.sounds_of)
var _line_t: float = 0.0
var _articulation: float = 1.0
var _brows := Drift.new()
var _twitch := Drift.new()
var _corners := Drift.new()
var _lids := Drift.new()
var _act: Array = []  # the ACTS entry being done
var _act_t: float = 0.0
var _act_in: float = 3.0
var _pupil: float = 0.0
var _breath := Drift.new()
var _speaker: Node = null
var _speaker_in: float = 0.0
var _mood := Vector3.ZERO  # happy, sad, angry: the face's resting temper
var _lid_room: float = 1.0  # what a blink has left to close (CharacterAppearance.lid_room)
var _brow_way: float = INF  # how far this person's brows may come down (m)
var _brow_drops: Dictionary = {}  # life shape -> how far it brings them down (m, less than 0: up)
var _held: Dictionary = {}  # life shape -> weight of the held expression, eased
var _holding: float = 0.0  # 0..1: how far into a held expression (not neutral) the face is


func _ready() -> void:
	if OS.has_feature("dedicated_server"):
		set_process(false)
		return
	_looks = get_parent().get_node_or_null(^"HumanAppearance") as HumanAppearance
	_rng.seed = hash(get_path())
	_time = _rng.randf() * 100.0
	if _looks == null:
		set_process(false)
		return
	_looks.appearance_applied.connect(_on_appearance_applied)
	_on_appearance_applied()


func _exit_tree() -> void:
	_stop_listening()


## A temper per person, the same for everyone who meets them: most faces rest neutral, some a little
## cheerful, a few stern.
func _on_appearance_applied() -> void:
	if _looks.appearance == null:
		return
	_lid_room = _looks.appearance.lid_room()
	_articulation = clampf(1.0 + ARTICULATION * _own_way(), 0.6, 1.5)
	_mood = temper_of(_looks.appearance.skin_seed)


## The temper (happy, sad, angry: 0..1) the face of somebody of [param skin_seed] rests in.
static func temper_of(skin_seed: int) -> Vector3:
	var temper := RandomNumberGenerator.new()
	temper.seed = skin_seed
	var kind: float = temper.randf()
	if kind < 0.35:
		return Vector3(temper.randf_range(0.05, 0.22), 0.0, 0.0)
	if kind < 0.5:
		return Vector3(0.0, temper.randf_range(0.05, 0.18), 0.0)
	if kind < 0.62:
		return Vector3(0.0, 0.0, temper.randf_range(0.05, 0.15))
	return Vector3.ZERO


## How much more than others this person moves its lips to speak, in standard deviations.
func _own_way() -> float:
	var own := RandomNumberGenerator.new()
	own.seed = hash([_looks.appearance.skin_seed, "speech"])
	return own.randfn()


## Say [param line] now: a line written over the head, that no voice says. The lips spell it out, and stop.
func say(line: String) -> void:
	_line = MouthSpeech.sounds_of(line)
	_line_t = 0.0


## Whether the face speaks now, aloud or not.
func is_speaking() -> bool:
	return _voice > 0.05 or not _line.is_empty()


## A blend shape weight (0..1) is sent to the head again once it has moved by more than this.
const SEND_STEP := 0.002
## Blend shape index -> the weight last sent to the head, and the smile last sent to the look.
var _sent_weights: Dictionary = {}
var _sent_smile: float = -1.0
var _sent_pupil: float = 0.0
## The pupils are sent again once they have moved by more than this.
const PUPIL_STEP: float = 0.01
## The lines last sent to the look (LINES_STEP), and what a line must deepen by to be sent again.
var _sent_lines := Vector4(-1.0, 0.0, 0.0, 0.0)
const LINES_STEP: float = 0.01


func _process(delta: float) -> void:
	if not _line.is_empty():  # said even if nobody is near enough to see it
		_line_t += delta
	if not _looks.is_live():
		_voice = 0.0
		if not _line.is_empty() and _line_t > MouthSpeech.duration(_line):
			_line = ""
		if _shown_head != 0:
			_shown_head = 0
			_stop_listening()
		return
	# `face:*` on the [CPerf+] line: 21-24 ms frames of this script in the 2026-11-29 preprod log.
	var tok: int = ClientPerf.scope_begin()
	var head: MeshInstance3D = _looks.head_mesh()
	if head.mesh.get_instance_id() != _shown_head:
		_shown_head = head.mesh.get_instance_id()
		_indices.clear()
		_sent_weights.clear()
		_sent_smile = -1.0
		_sent_pupil = INF
		_sent_lines.x = -1.0
		for shape: Array in HumanBuilder.LIFE_SHAPES:
			_indices[shape[0]] = _looks.face_shape_index(shape[0])
		_read_brows(_looks.live_bake())
		var skeleton := head.get_parent() as Skeleton3D
		_head_bone = skeleton.find_bone("Head") if skeleton != null else -1
		_chest_bone = skeleton.find_bone("UpperChest") if skeleton != null else -1
		ClientPerf.scope_end("face:new_head", tok)
		tok = ClientPerf.scope_begin()
	_time += delta
	_values.clear()
	if not still:
		_blink(delta)
		_gaze(delta, head)
		_turn_neck(head)
		_speak(delta)
		_express(delta)
		_widen_pupils(delta)
	var folds: float = maxf(_values.get(&"smile", 0.0), _values.get(&"happy", 0.0))
	if not still:
		_hold_expression(delta)
	keep_brows_off(_values, _brow_drops, _brow_way)
	var shut: float = _lips[MouthSpeech.CLOSED]
	if shut > 0.05:  # a "b" shuts the lips of a smile too
		for shape: StringName in PART_THE_LIPS:
			if _values.has(shape):
				_values[shape] *= 1.0 - 0.85 * shut
	folds = 0.0 if still else maxf(folds, EXPRESSION_FOLDS * maxf(_held.get(&"smile", 0.0), _held.get(&"happy", 0.0)))
	ClientPerf.scope_end("face:life", tok)
	tok = ClientPerf.scope_begin()
	var held: float = 0.0 if still else 1.0 - _holding
	for shape: StringName in _indices:
		var index: int = _indices[shape]
		if index != -1:
			var weight: float = clampf(_values.get(shape, 0.0) + held * float(HELD.get(shape, 0.0)), 0.0, MAX_SHAPE_WEIGHT)
			if shape == &"blink_left" or shape == &"blink_right":
				weight *= _lid_room
			# A weight that did not move is not sent again: each send marks the head's blend shapes dirty, and
			# most of the 30-odd shapes hold still between two blinks (28 -> 3 ms/s a face, 2026-12-20).
			if absf(float(_sent_weights.get(index, -1.0)) - weight) > SEND_STEP:
				_sent_weights[index] = weight
				head.set_blend_shape_value(index, weight)
	var smile: float = clampf(folds, 0.0, 1.0)
	if absf(_sent_smile - smile) > SEND_STEP:
		_sent_smile = smile
		_looks.set_smile(smile)
	if absf(_sent_pupil - _pupil) > PUPIL_STEP:
		_sent_pupil = _pupil
		_looks.set_pupils(_pupil)
	var lines: Vector4 = lines_of(_values) * LINES_OF_THE_YOUNG.lerp(Vector4.ONE, _looks.appearance.wrinkles)
	var moved: Vector4 = (lines - _sent_lines).abs()
	if maxf(maxf(moved.x, moved.y), maxf(moved.z, moved.w)) > LINES_STEP:
		_sent_lines = lines
		_looks.set_face_lines(lines)
	ClientPerf.scope_end("face:shapes", tok)


func _read_brows(live: HumanBuilder.Baked) -> void:
	_brow_drops.clear()
	_brow_way = maxf(live.brow_room - BROW_OVER_EYE, 0.0)
	for k in live.brow_drops.size():
		if absf(live.brow_drops[k]) > BROW_MOVES:
			_brow_drops[HumanBuilder.LIFE_SHAPES[k][0]] = live.brow_drops[k]


## Lessen the shapes of [param weights] that bring the brows down until these come no lower than [param way] (m), each
## shape bringing them down by [param drops] (m) at its full weight.
static func keep_brows_off(weights: Dictionary, drops: Dictionary, way: float) -> void:
	var down: float = 0.0
	var up: float = 0.0
	for shape: StringName in drops:
		var by: float = float(weights.get(shape, 0.0)) * float(drops[shape])
		down += maxf(by, 0.0)
		up += maxf(-by, 0.0)
	if down - up <= way:
		return
	var share: float = (way + up) / down
	for shape: StringName in drops:
		if drops[shape] > 0.0 and weights.has(shape):
			weights[shape] *= share


## The weights this frame gave each shape (tests, the creator's debug view).
func shape_values() -> Dictionary:
	return _values


## How deep the shapes' [param weights] fold the forehead, the frown, the skin round the eyes and beside the mouth
## (SHAPE_LINES), 0..LINES_DEEPEST.
static func lines_of(weights: Dictionary) -> Vector4:
	var out := Vector4.ZERO
	for shape: StringName in weights:
		if SHAPE_LINES.has(shape):
			out += SHAPE_LINES[shape] * float(weights[shape])
	return out.clampf(0.0, LINES_DEEPEST)


## Blink now (a scripted reaction; a large glance also asks for one).
func blink() -> void:
	if _blink_t < 0.0:
		_blink_t = 0.0


func _blink(delta: float) -> void:
	_blink_in -= delta
	if _blink_in <= 0.0 and _blink_t < 0.0:
		_blink_t = 0.0
	if _blink_t < 0.0:
		return
	_blink_t += delta
	var w: float = blink_weight(_blink_t)
	if _blink_t >= BLINK_CLOSE_S + BLINK_SHUT_S + BLINK_OPEN_S:
		_blink_t = -1.0
		# One blink in eight is followed by another at once.
		_blink_in = 0.22 if _rng.randf() < 0.125 else _rng.randf_range(blink_min_s, maxf(blink_min_s, blink_max_s)) \
				* (SPEAKING_BLINKS if is_speaking() else 1.0)
	_values[&"blink_left"] = w
	_values[&"blink_right"] = w


## Lid closure 0..1 at [param t] seconds into a blink: down fast, shut, up slower.
static func blink_weight(t: float) -> float:
	if t < 0.0:
		return 0.0
	if t < BLINK_CLOSE_S:
		return smoothstep(0.0, 1.0, t / BLINK_CLOSE_S)
	if t < BLINK_CLOSE_S + BLINK_SHUT_S:
		return 1.0
	return 1.0 - smoothstep(0.0, 1.0, clampf((t - BLINK_CLOSE_S - BLINK_SHUT_S) / BLINK_OPEN_S, 0.0, 1.0))


func _gaze(delta: float, head: MeshInstance3D) -> void:
	var seen: Vector2 = _angles_to_viewer(head)
	var can_glance: bool = seen.x != INF
	_gaze_in -= delta
	if _gaze_in <= 0.0 or (_glancing and not can_glance):
		var before: Vector2 = _wander
		# Someone talking, or standing right there, is looked at more often than a passer-by.
		var chance: float = 0.8 if (_voice > 0.1 or has_gaze_point) else 0.45
		_glancing = can_glance and _rng.randf() < chance
		if _glancing:
			_gaze_in = _rng.randf_range(1.2, 3.5)
		else:
			_wander = Vector2(_rng.randfn(0.0, gaze_wander_deg), _rng.randfn(0.0, gaze_wander_deg * 0.5))
			_gaze_in = _rng.randf_range(0.6, 2.6)
			if before.distance_to(_wander) > gaze_wander_deg * 1.5 and _rng.randf() < 0.5:
				blink()  # the eyes often blink as they jump
	# Eyes that look at a face do not rest on a point: they hop between its eyes and its mouth.
	_jitter_in -= delta
	if _jitter_in <= 0.0:
		_jitter_in = _rng.randf_range(0.25, 0.9)
		_jitter = Vector2(_rng.randfn(0.0, 1.2), _rng.randfn(0.0, 0.9))
	var wanted: Vector2 = (seen if _glancing and can_glance else _wander) + _jitter
	_eyes = _eyes.move_toward(wanted, SACCADE_DEG_S * delta)
	var weights: Dictionary = gaze_weights(_eyes)
	for shape: StringName in weights:
		_values[shape] = weights[shape]


## Look shape weights for a gaze of [param angles] (deg): x to the character's left, y up.
static func gaze_weights(angles: Vector2) -> Dictionary:
	return {
		&"look_left": clampf(angles.x / LOOK_LEFT_DEG, 0.0, 1.0),
		&"look_right": clampf(-angles.x / LOOK_RIGHT_DEG, 0.0, 1.0),
		&"look_up": clampf(angles.y / LOOK_UP_DEG, 0.0, 1.0),
		&"look_down": clampf(-angles.y / LOOK_DOWN_DEG, 0.0, 1.0),
	}


## Yaw and pitch (deg) from this face to what it may glance at -- gaze_point, else the camera -- in the
## head's own frame; Vector2(INF, INF) when it is out of range or out of the eyes' reach.
func _angles_to_viewer(head: MeshInstance3D) -> Vector2:
	var nothing := Vector2(INF, INF)
	var skeleton := head.get_parent() as Skeleton3D
	if skeleton == null or _head_bone == -1:
		return nothing
	var target: Vector3 = gaze_point
	if not has_gaze_point:
		var camera: Camera3D = get_viewport().get_camera_3d()
		if camera == null:
			return nothing
		target = camera.global_position
	# The head's turn from its rest, in the skeleton's frame, and its eyes: there the face looks along +Z, +X is its left.
	var head_now := Transform3D()
	if body_gaze != null and body_gaze.active:
		head_now = body_gaze.head_shown()
	else:
		var pose: Transform3D = skeleton.get_bone_global_pose(_head_bone)
		if absf(pose.basis.determinant()) < 1e-4:
			return nothing  # our own head, collapsed in first person
		head_now.basis = _turn_of(skeleton, _head_bone)
		head_now.origin = pose.origin + head_now.basis * EYES_FROM_HEAD
	var to: Vector3 = head_now.basis.inverse() * (skeleton.global_transform.affine_inverse() * target - head_now.origin)
	var distance: float = to.length()
	if distance < 0.3 or (distance > glance_range_m and not has_gaze_point):
		return nothing
	var angles := Vector2(rad_to_deg(atan2(to.x, to.z)), rad_to_deg(asin(clampf(to.y / distance, -1.0, 1.0))))
	if absf(angles.x) > GLANCE_MAX_YAW_DEG or absf(angles.y) > GLANCE_MAX_PITCH_DEG:
		return nothing
	return angles


## The neck of a head turned aside: the tendon that turned it stands out, on the other side.
func _turn_neck(head: MeshInstance3D) -> void:
	var skeleton := head.get_parent() as Skeleton3D
	if skeleton == null or _head_bone == -1 or _chest_bone == -1:
		return
	var aside: float = rad_to_deg(body_gaze.neck_turned() if body_gaze != null and body_gaze.active \
			else head_yaw(_turn_of(skeleton, _chest_bone), _turn_of(skeleton, _head_bone)))
	_values[&"neck_right"] = smoothstep(NECK_TURN_DEG.x, NECK_TURN_DEG.y, aside)
	_values[&"neck_left"] = smoothstep(NECK_TURN_DEG.x, NECK_TURN_DEG.y, -aside)


## How a bone is turned from its rest, in the skeleton's frame.
static func _turn_of(skeleton: Skeleton3D, bone: int) -> Basis:
	return skeleton.get_bone_global_pose(bone).basis.orthonormalized() * skeleton.get_bone_global_rest(bone).basis.orthonormalized().inverse()


## How far (rad) a head is turned to its left on its chest, from how each is turned from its rest.
static func head_yaw(chest: Basis, head: Basis) -> float:
	var ahead: Vector3 = chest.inverse() * (head * Vector3.BACK)  # (at rest a face looks along +Z)
	return atan2(ahead.x, ahead.z)


func _speak(delta: float) -> void:
	var heard: float = maxf(voice_level, _heard(delta))
	# Up at once, down in ~0.15 s: a mouth lags a voice a little, it does not flutter with it.
	_voice = heard if heard > _voice else lerpf(_voice, heard, 1.0 - exp(-delta * 7.0))
	if _voice < 0.02:
		_voice = 0.0
	var wanted := PackedFloat32Array()
	if _voice > 0.0:
		_line = ""  # (a voice of its own is heard over any line)
		var bands := PackedFloat32Array()
		if own_voice:
			bands = VoiceMeter.own_bands()
		elif is_instance_valid(_speaker):
			bands = VoiceMeter.bands(_speaker)
		if heard <= 0.0:
			pass  # a pause: the lips shut
		elif bands.is_empty() or voice_level >= heard:
			wanted = MouthSpeech.babble(_time)  # a level alone moves the lips anyhow
		else:
			_loudest = maxf(_loudest - LOUDEST_FADES_DB_S * delta, MouthSpeech.loudness(bands))
			wanted = MouthSpeech.of_bands(bands, _loudest)
	elif not _line.is_empty():
		wanted = MouthSpeech.at(_line, _line_t)
		if wanted.is_empty():
			_line = ""
	# A voice raised opens the mouth more; a line written is said in an ordinary one.
	var gain: float = speech_gain * _articulation * (lerpf(0.8, 1.35, _voice) if _voice > 0.0 else 1.0)
	for k in _lips.size():
		var to: float = 0.0
		if not wanted.is_empty():  # (lips shut are shut, however they speak)
			to = wanted[k] * (minf(speech_gain, 1.0) if k == MouthSpeech.CLOSED else gain)
		_lips[k] += (to - _lips[k]) * (1.0 - exp(-delta / (LIPS_IN_S if to > _lips[k] else LIPS_OUT_S)))
		if _lips[k] < 0.001:
			_lips[k] = 0.0
		else:
			_values[MouthSpeech.SHAPES[k]] = minf(_lips[k], 1.0)


## The voice this avatar is heard with right now, 0..1.
func _heard(delta: float) -> float:
	if own_voice:
		return clampf(VoiceMeter.own_level * 4.0, 0.0, 1.0)
	_speaker_in -= delta
	if _speaker_in <= 0.0:
		var found: Node = _find_speaker()
		if found != _speaker or not is_instance_valid(_speaker):
			_stop_listening()
			_speaker = found
		_speaker_in = SPEAKER_SEARCH_S
	return VoiceMeter.level(_speaker) if is_instance_valid(_speaker) else 0.0


## The voice chat hangs a player's speaker on the player's own node: one of ours ancestors.
func _find_speaker() -> Node:
	var node: Node = get_parent()
	for _level in 4:
		if node == null:
			return null
		for child in node.get_children():
			if (child is AudioStreamPlayer3D or child is AudioStreamPlayer) and String(child.name).begins_with(SPEAKER_PREFIX):
				return child
		node = node.get_parent()
	return null


func _stop_listening() -> void:
	if is_instance_valid(_speaker):
		VoiceMeter.release(_speaker)
	else:
		VoiceMeter.sweep()  # freed with the player's voice, perhaps: its bus goes too
	_speaker = null
	_speaker_in = 0.0


## The face at rest is never still: brows, lids and lips drift, more when it speaks, and it does small things for no
## reason (ACTS); the temper shows a little under all that.
func _express(delta: float) -> void:
	var k: float = expression_strength * (1.0 - _holding)  # (an expression held quiets all this)
	var speaking: bool = is_speaking()
	var brows: float = _brows.step(delta, DRIFT_BROWS_S.y if speaking else DRIFT_BROWS_S.x, _rng) \
			* (DRIFT_BROWS.y if speaking else DRIFT_BROWS.x)
	brows += _twitch.step(delta, DRIFT_TWITCH_S, _rng) * (DRIFT_TWITCH.y if speaking else DRIFT_TWITCH.x)
	var corners: float = _corners.step(delta, 3.0, _rng) * (DRIFT_CORNERS.y if speaking else DRIFT_CORNERS.x)
	_values[&"brows_up"] = k * maxf(0.0, brows)
	_values[&"brows_frown"] = k * (maxf(0.0, -brows) * FROWN_PER_RAISE + _mood.z * 0.6)
	_values[&"squint"] = k * maxf(0.0, _lids.step(delta, 3.5, _rng)) * 0.08
	_values[&"smile"] = k * (_mood.x * 0.5 + maxf(0.0, corners))
	_values[&"mouth_corners_down"] = k * maxf(0.0, -corners)
	_values[&"happy"] = k * _mood.x
	_values[&"sad"] = k * _mood.y
	_values[&"angry"] = k * _mood.z
	_act_in -= delta
	if _act.is_empty() and _act_in <= 0.0:
		_act = _next_act(speaking)
		_act_t = 0.0
		_act_in = -log(maxf(_rng.randf(), 0.01)) * (ACT_EVERY_S.y if speaking else ACT_EVERY_S.x) + float(_act[1])
	if not _act.is_empty():
		_act_t += delta / float(_act[1])
		var done: float = k * smoothstep(0.0, 0.3, _act_t) * (1.0 - smoothstep(0.55, 1.0, _act_t))
		for shape: StringName in _act[0]:
			_values[shape] = _values.get(shape, 0.0) + done * float(_act[0][shape])
		if _act_t >= 1.0:
			_act = []


## One of ACTS, as likely as it is told.
func _next_act(speaking: bool) -> Array:
	var column: int = 3 if speaking else 2
	var total: float = 0.0
	for act: Array in ACTS:
		total += float(act[column])
	var drawn: float = _rng.randf() * total
	for act: Array in ACTS:
		drawn -= float(act[column])
		if drawn < 0.0:
			return act
	return ACTS[0]


## The pupils: the light's, what is felt, and a breath of their own; quick to close, slow to open.
func _widen_pupils(delta: float) -> void:
	var wanted: float = pupils_in(daylight) + _holding * float(PUPIL_FELT.get(expression, 0.0)) \
			+ PUPIL_BREATH * _breath.step(delta, 0.9, _rng)
	_pupil += (clampf(wanted, -1.0, 1.0) - _pupil) * (1.0 - exp(-delta * (PUPIL_CLOSES if wanted < _pupil else PUPIL_OPENS)))


## How wide the pupils are, -1 .. 1, for a share [param light] of the star's full light: an eye answers to how many times
## brighter it is.
static func pupils_in(light: float) -> float:
	return remap(clampf(log(maxf(light, 1e-5)) / log(10.0), -4.0, -0.3), -4.0, -0.3, PUPIL_IN_DARK, PUPIL_IN_SUN)


## Ease towards the expression held and lay it over this frame's weights: each shape takes the larger of
## the two, so a blink still closes the eyes of a smile, and a wink's eye stays shut through a blink.
func _hold_expression(delta: float) -> void:
	var wanted: Dictionary = EXPRESSIONS.get(expression, {})
	var step: float = delta / maxf(expression_ease_s, 0.001)
	_holding = move_toward(_holding, 0.0 if wanted.is_empty() else 1.0, step)
	for shape: StringName in wanted:
		if not _held.has(shape):
			_held[shape] = 0.0
	for shape: StringName in _held.keys():
		var target: float = wanted.get(shape, 0.0)
		_held[shape] = move_toward(_held[shape], target, step * maxf(1.0, target))
		if _held[shape] == 0.0 and target == 0.0:
			_held.erase(shape)
	for shape: StringName in _held:
		_values[shape] = maxf(_values.get(shape, 0.0), _held[shape])
	if expression == &"laugh":
		var ha: float = LAUGH_HA_WEIGHT * _holding * absf(sin(_time * PI * LAUGH_HA_PER_S))
		_values[&"jaw_open"] = _values.get(&"jaw_open", 0.0) + ha
		_values[&"lips_apart"] = _values.get(&"lips_apart", 0.0) + ha


## A value that wanders about 0 as a muscle does: from one random height (of deviation 1) to the next.
class Drift:
	extends RefCounted
	var _from: float = 0.0
	var _to: float = 0.0
	var _t: float = 1.0

	## The value, [param delta] s later, a height being reached every [param every] s.
	func step(delta: float, every: float, rng: RandomNumberGenerator) -> float:
		_t += delta / every
		if _t >= 1.0:
			_from = _to
			_to = clampf(rng.randfn(), -2.2, 2.2)
			_t = fmod(_t, 1.0)
		return lerpf(_from, _to, smoothstep(0.0, 1.0, _t))
