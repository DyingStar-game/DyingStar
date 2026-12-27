extends Node3D

## CLIENT: what is heard of a village's crowd: a murmur that comes from where the people are, as loud as they are many and close,
## and the steps of the few who walk right by. A handful of players whatever the size of the crowd. Used by path (no class_name).

const MURMUR := preload("res://assets/_universe/audio/ambience/crowd_murmur_001.ogg")
## Frightened (CrowdPlan.Activity from ALARMED on, and those who run): a clamour, many feet, a gasp at first, and cries here and there.
const PANIC := preload("res://assets/_universe/audio/ambience/crowd_panic_001.ogg")
const RUSH := preload("res://assets/_universe/audio/ambience/crowd_run_001.ogg")
const GASP := preload("res://assets/_universe/audio/sfx/characters/crowd/crowd_gasp_001.ogg")
const CRIES_HERS: Array[AudioStream] = [
	preload("res://assets/_universe/audio/sfx/characters/crowd/crowd_shout_002.ogg"),
	preload("res://assets/_universe/audio/sfx/characters/crowd/crowd_shout_004.ogg"),
	preload("res://assets/_universe/audio/sfx/characters/crowd/crowd_shout_006.ogg"),
	preload("res://assets/_universe/audio/sfx/characters/crowd/crowd_shout_008.ogg"),
]
const CRIES_HIS: Array[AudioStream] = [
	preload("res://assets/_universe/audio/sfx/characters/crowd/crowd_shout_001.ogg"),
	preload("res://assets/_universe/audio/sfx/characters/crowd/crowd_shout_003.ogg"),
]
## The clamour is this much louder (dB) than the murmur of as many.
const PANIC_DB := 5.0
const RUSH_DB := -3.0
const GASP_DB := -12.0
const CRY_DB := -9.0
## Seconds between two cries around, at the least and at the most; none within TOO_CLOSE_M of the ear.
const CRY_S := [1.6, 4.5]
const TOO_CLOSE_M := 5.0
const STEPS: Array[AudioStream] = [
	preload("res://assets/_universe/audio/sfx/characters/step_stone_1.mp3"),
	preload("res://assets/_universe/audio/sfx/characters/step_stone_2.mp3"),
]
## People farther than this (m) are not heard; one this close counts for a whole person, half of one at twice that and so on.
const REACH_M := 45.0
const CLOSE_M := 6.0
## The murmur of a single person right there (dB), and the loudest of all.
const ONE_DB := -29.0
const MOST_DB := -10.0
const SILENT_DB := -60.0
## Fewer people than this around are not a murmur.
const FEW := 1.5
## Steps: of the closest walkers (at most) within this (m).
const WALKERS := 6
const STEPS_M := 11.0
const STEP_DB := -16.0
## Seconds between two steps, walking and running (half a turn of their clips).
const WALK_STEP_S := 1.333 / 2.0 / CrowdFar.WALK_RATE
const RUN_STEP_S := 0.933 / 2.0

var _murmurs: Array[AudioStreamPlayer3D] = []
var _steps: Array[AudioStreamPlayer3D] = []
var _next_step := 0
var _level := PackedFloat32Array([SILENT_DB, SILENT_DB, SILENT_DB, SILENT_DB])
var _heard: Dictionary = {}
var _panic: AudioStreamPlayer3D = null
var _rush: AudioStreamPlayer3D = null
var _cry: AudioStreamPlayer3D = null
var _gasp: AudioStreamPlayer3D = null
var _panic_db := SILENT_DB
var _rush_db := SILENT_DB
var _cry_in := 1.0
var _calm_s := 0.0  # for how long nobody has been afraid: a gasp only opens a panic
## func(citizen: int) -> bool: whether they have a woman's voice.
var is_hers := Callable()
## citizen -> seconds before their next step.
var _due: Dictionary = {}


func _ready() -> void:
	if Sfx3D.muted():
		return
	for i in 4:
		var voice := AudioStreamPlayer3D.new()
		Sfx3D.configure(voice, Sfx3D.as_looping(MURMUR), SILENT_DB, 10.0, 0.0, Sfx3D.Attenuation.FLAT)
		add_child(voice)
		_murmurs.append(voice)
	_panic = _voice(Sfx3D.as_looping(PANIC), SILENT_DB, 10.0, 0.0, Sfx3D.Attenuation.FLAT)
	_rush = _voice(Sfx3D.as_looping(RUSH), SILENT_DB, 10.0, 0.0, Sfx3D.Attenuation.FLAT)
	_gasp = _voice(GASP, GASP_DB, 10.0, 0.0, Sfx3D.Attenuation.FLAT)
	_cry = _voice(CRIES_HIS[0], CRY_DB, 8.0, REACH_M * 2.0, Sfx3D.Attenuation.REALISTIC)
	for i in WALKERS * 2:
		var step := AudioStreamPlayer3D.new()
		Sfx3D.configure(step, STEPS[i % STEPS.size()], STEP_DB, 2.0, STEPS_M * 1.5, Sfx3D.Attenuation.REALISTIC)
		add_child(step)
		_steps.append(step)


func _voice(stream: AudioStream, db: float, size: float, far: float, attenuation: Sfx3D.Attenuation) -> AudioStreamPlayer3D:
	var voice := AudioStreamPlayer3D.new()
	Sfx3D.configure(voice, stream, db, size, far, attenuation)
	add_child(voice)
	return voice


## What is heard from [param ear]: `{ many: per quarter around it, how many people it amounts to; from: per quarter, where from;
## walkers: [[squared distance, citizen, place, 1 walking or 2 running], ...] the closest first; afraid, rush: how many frightened and
## running people it amounts to; afraid_from: where from; crier:
## [citizen, place] of a frightened one, or [] }`. Pure, any thread.
static func hear(ear: Vector3, pos: PackedVector3Array, hidden: PackedByteArray, walks: PackedByteArray,
		activity := PackedInt32Array()) -> Dictionary:
	var afraid := 0.0
	var rush := 0.0
	var afraid_from := Vector3.ZERO
	var criers: Array = []
	var many := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var from := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO])
	var walkers: Array = []
	var reach2 := REACH_M * REACH_M
	for c in pos.size():
		if hidden[c] != 0:
			continue
		var to := pos[c] - ear
		var d2 := to.length_squared()
		if d2 > reach2:
			continue
		var counts := (1.0 - d2 / reach2) / (1.0 + d2 / (CLOSE_M * CLOSE_M))
		if activity.size() == pos.size() and (activity[c] >= CrowdPlan.Activity.ALARMED or walks[c] == 2):
			afraid += counts
			afraid_from += to * counts
			if walks[c] == 2:
				rush += counts
			if d2 > TOO_CLOSE_M * TOO_CLOSE_M:
				criers.append([c, pos[c]])
			if activity[c] >= CrowdPlan.Activity.ALARMED:
				counts *= 0.3  # they no longer chat
		var quarter := (1 if to.x >= 0.0 else 0) + (2 if to.z >= 0.0 else 0)
		many[quarter] += counts
		from[quarter] += to * counts
		if walks[c] != 0 and d2 < STEPS_M * STEPS_M:
			walkers.append([d2, c, pos[c], walks[c]])
	for q in 4:
		if many[q] > 0.0:
			from[q] = ear + from[q] / many[q]
	walkers.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	return { "many": many, "from": from, "walkers": walkers.slice(0, WALKERS), "afraid": afraid, "rush": rush,
			"afraid_from": ear + afraid_from / maxf(afraid, 0.001), "crier": criers.pick_random() if not criers.is_empty() else [] }


## How loud (dB) the murmur of [param many] people is.
static func loudness(many: float) -> float:
	if many <= 0.01:
		return SILENT_DB
	return clampf(ONE_DB + 10.0 * log(many) / log(10.0) + 20.0 * log(clampf(many / FEW, 0.001, 1.0)) / log(10.0), SILENT_DB, MOST_DB)


func listen(heard: Dictionary) -> void:
	_heard = heard


func _process(delta: float) -> void:
	if _murmurs.is_empty() or _heard.is_empty():
		return
	for q in 4:
		var voice := _murmurs[q]
		var wanted := loudness(_heard["many"][q])
		_level[q] = move_toward(_level[q], wanted, 18.0 * delta)
		voice.volume_db = _level[q]
		voice.max_db = _level[q]
		if _level[q] <= SILENT_DB + 0.5:
			voice.stop()
			continue
		if not voice.playing:
			voice.position = _heard["from"][q]
			voice.play(voice.stream.get_length() * 0.25 * q)  # four different moments: not one voice four times
		else:
			voice.position = voice.position.lerp(_heard["from"][q], 1.0 - exp(-2.0 * delta))
	_fear(delta)
	var walking: Dictionary = {}
	for w: Array in _heard["walkers"]:
		var pace := RUN_STEP_S if w[3] == 2 else WALK_STEP_S
		var left: float = float(_due.get(w[1], randf() * pace)) - delta
		if left <= 0.0:
			left += pace
			var step := _steps[_next_step]
			_next_step = (_next_step + 1) % _steps.size()
			step.position = w[2]
			step.pitch_scale = 0.92 + 0.16 * CrowdPlan.unit(7, w[1], 62) + randf() * 0.05
			step.play()
		walking[w[1]] = left
	_due = walking


## The clamour of the frightened, their running feet, and a cry now and then.
func _fear(delta: float) -> void:
	var afraid: float = _heard["afraid"]
	if afraid > FEW and _calm_s > 5.0:
		_gasp.position = _heard["afraid_from"]
		_gasp.play()
	_calm_s = 0.0 if afraid > 0.1 else _calm_s + delta
	var clamour := loudness(afraid)
	_panic_db = move_toward(_panic_db, clamour + PANIC_DB if clamour > SILENT_DB else SILENT_DB, 14.0 * delta)
	_bed(_panic, _panic_db, delta)
	var feet := loudness(_heard["rush"])
	_rush_db = move_toward(_rush_db, feet + RUSH_DB if feet > SILENT_DB else SILENT_DB, 14.0 * delta)
	_bed(_rush, _rush_db, delta)
	_cry_in -= delta
	var crier: Array = _heard["crier"]
	if _cry_in > 0.0 or crier.is_empty() or afraid < FEW:
		return
	_cry_in = randf_range(CRY_S[0], CRY_S[1])
	var hers: bool = is_hers.call(crier[0]) if is_hers.is_valid() else crier[0] % 2 == 0
	_cry.stream = (CRIES_HERS if hers else CRIES_HIS).pick_random()
	_cry.position = crier[1] + Vector3.UP * 1.6
	_cry.pitch_scale = randf_range(0.92, 1.08)
	_cry.play()


func _bed(voice: AudioStreamPlayer3D, db: float, delta: float) -> void:
	if db <= SILENT_DB + 0.5:
		voice.stop()
		return
	voice.volume_db = db
	voice.max_db = db
	var from: Vector3 = _heard["afraid_from"]
	voice.position = voice.position.lerp(from, 1.0 - exp(-2.0 * delta)) if voice.playing else from
	if not voice.playing:
		voice.play(randf() * voice.stream.get_length())
