class_name ComplexionMaps
extends RefCounted

## The faces' complexions: one small map a person (the painted face is everyone's; this is what makes its colours theirs:
## ComplexionNative), all in one texture every skin material reads, each head knowing its layer (human_skin_detail's
## `complexion`). ~20 ms of a worker and 350 KiB of video memory each; the texture takes 22 MiB, whoever is there.
##
## A face seen from near has its own; one farther off shares that of the people like it (request's [param own]), a face a
## dozen pixels high. Layer 0 is the painted face as it is: who has no look, or a game without its C#.
##
## Main thread only; the workers only run ComplexionNative.Bake on numbers made beforehand.

const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/ComplexionNative.cs"
## Texels of a map each way: about 1 mm of skin each.
const SIDE: int = 256
## Maps at once, the painted face's included.
const LAYERS: int = 64
## Bakes running at once.
const MAX_RUNNING: int = 2
## A redness of 0, and of 1, in standard deviations from people of the same age, sex and tone; the middle one's is REDNESS_MEAN.
const REDNESS := Vector2(-2.0, 3.5)
const REDNESS_MEAN: float = 0.3
## How much of it shows through the darkest skin.
const REDNESS_ON_DARK: float = 0.35
## A tenth more of the shadows under the eyes than at that age (CharacterAppearance.eye_bags_at), in standard deviations.
const EYE_BAGS_TENTH: float = 0.65
## How mottled a skin of unevenness 0, UNEVEN_MEAN and 1 is, over what an even light shows of people like it. An ordinary forehead's red
## then varies as on the studio photos of 42 people, 0.004 to 0.008 (ln) at each size from 1.3 to 10 mm (skin_patches.py). Twice as much
## was drawn when the measure was everyday photos, whose noise looks like spots.
const UNEVEN := Vector3(0.25, 0.85, 2.2)
const UNEVEN_MEAN: float = 0.3
## How much of a skin's colours a whole foundation (CharacterAppearance.foundation 1) hides.
const FOUNDATION_HIDES: float = 0.9
## Position of East Asian among the catalogue's origins.
const EAST_ASIAN: int = CharacterAppearance.ORIGIN_EAST_ASIAN
## The deepest lines a map can tell of (human_skin_detail's LINES_FULL), 1 = as deep as they are drawn.
const LINES_FULL: float = 2.5
## How deep a face's lines are at rest, zone by zone (forehead, frown, crow's feet, under the eyes, the fold from the nose to the mouth's
## corner, cheeks, lips and chin, neck, the line from the mouth's corner to the jaw), on a man and on a woman: without any
## (CharacterAppearance.wrinkles 0, at 22) and with all of them (1, at 70), and how late they come: the power of wrinkles they go by. 1 = as
## deep as they are drawn. Told by the lines of 16 000 adults of FFHQ, traced by a network that learnt on 601 faces traced by hand
## (lines_train.py), through our own drawn at known depths (lines_law.py), and brought back to what they are on the 926 whose face is
## quite at rest: a hint of a smile or of a squint makes the eyes' corners twice as lined and the folds beside the mouth half as much
## again (2026-12-28; the neck's, which no face tells, by eye).
const LINES_YOUNG_MAN: Array[float] = [0.085, 0.006, 0.01, 0.46, 0.17, 0.005, 0.09, 0.07, 0.015]
const LINES_MAN: Array[float] = [0.8, 0.7, 0.65, 0.64, 1.7, 0.42, 0.55, 0.9, 1.3]
const LINES_LATE_MAN: Array[float] = [1.35, 3.3, 1.9, 0.5, 1.75, 2.3, 2.2, 1.0, 3.0]
const LINES_YOUNG_WOMAN: Array[float] = [0.035, 0.006, 0.01, 0.25, 0.2, 0.005, 0.12, 0.07, 0.02]
const LINES_WOMAN: Array[float] = [0.37, 1.2, 1.0, 0.66, 2.1, 0.3, 0.55, 0.9, 2.0]
const LINES_LATE_WOMAN: Array[float] = [1.4, 3.5, 1.7, 0.56, 1.4, 2.2, 1.9, 1.0, 2.1]
## How far those of a zone differ from one person to the next (the standard deviation of their log), up to twice that: between what the
## faces at rest show, the reading's own errors out, and what 256 people under one light do (Ava-256).
const LINES_SPREAD: Array[float] = [0.9, 1.5, 1.0, 0.65, 0.6, 1.4, 1.0, 0.5, 1.3]
## How much deeper (their log) each zone's are on people of African, East Asian and South Asian origin of the same age and sex: later nearly
## everywhere, but under the eyes, whose skin is darker. (730, 1 261 and 341 of those faces, to 0.1 or 0.2; LINES_ALIKE of what they show.)
const LINES_OF_KIN: Array[Vector3] = [Vector3(0.0, -0.75, -0.62), Vector3(-0.17, -0.8, -1.2), Vector3(-1.2, -0.78, -0.45),
		Vector3(0.45, -0.17, 0.4), Vector3(-0.18, -0.17, 0.13), Vector3(0.0, -0.03, -1.0), Vector3(0.27, -1.03, -0.32), Vector3.ZERO,
		Vector3(-1.5, 0.0, -1.5)]
const LINES_ALIKE: float = 0.85
## How many different skins the seeds of people give (skin_seed, modulo this): a prime. (Of 997, none had a photo's own lines.)
const SEEDS: int = 99991
## How many of them are looked among without the C# (nearest_skin).
const WITHOUT_NATIVE: int = 3000
## How deep the fold of the upper lids is, the last zone, 1 = as drawn: no wrinkle, one is born with it or without, whatever
## the age. Photos show it on 70 to 90 % of faces and on 40 to 60 % of East Asian ones: LID_FOLD_NONE of these have none.
const LID_FOLD: float = 0.95
const LID_FOLD_NONE: float = 0.45
## How far it differs from one person to the next (the standard deviation of its log).
const LID_FOLD_SPREAD: float = 0.35
## What luck() tells it by, after the lines' zones.
const LID_KEY: int = 9
## The slider that deepens it (1 = twice as deep) or takes it away (-1).
const LID_FOLD_SLIDER: String = "Eyes_EyelidsCrease"
## People seen from afar are told apart by sex, age (steps of FAR_YEARS) and tone (FAR_TONES steps): 21 kinds among 47 of them,
## 34 among 250 (2026-12-25), which leaves the nearest ones layers of their own. Nobody's foundation nor blusher shows there: past 12 m a
## head is 13 px high.
const FAR_YEARS: float = 20.0
const FAR_TONES: float = 4.0

static var _native: Object = null
static var _ready_to_bake: bool = false
static var _lock := Mutex.new()
static var _maps: Texture2DArray = null
static var _layers: Dictionary = {}  # key -> layer, least recently used first
static var _free: Array[int] = []  # layers nobody has had
static var _holds: Dictionary = {}  # instance id of who shows one -> key
static var _refused: Dictionary = {}  # instance id of who asked for its own when there was no layer left -> true
static var _running: Dictionary = {}  # key -> [task id, holder Array of the baked Image]
static var _queue: Dictionary = {}  # key -> figures, first asked first


## The texture of every map, for the skin's materials.
static func texture() -> Texture2DArray:
	if _maps == null:
		var plain := Image.create_empty(SIDE, SIDE, true, Image.FORMAT_RGBA8)
		plain.fill(Color8(128, 128, 128, 0))  # as painted, no lines
		var layers: Array[Image] = []
		for i in LAYERS:
			layers.append(plain)
			if i > 0:
				_free.append(i)
		_maps = Texture2DArray.new()
		_maps.create_from_images(layers)
	return _maps


## The C# that bakes, made on the main thread (HumanBuilder.warm); prepare() then readies it on any.
static func adopt_native() -> void:
	if _native == null:
		var script: Script = NativeScript.load_usable(NATIVE_PATH, ["Configure", "Bake", "Nearest"])
		_native = script.new() if script != null else null


## Read the model (once). Any thread, after adopt_native.
static func prepare() -> void:
	_lock.lock()
	if _native != null and not _ready_to_bake:
		var model: ComplexionModel = ComplexionModel.load_shared()
		_ready_to_bake = model != null and bool(_native.call("Configure", model.mean, model.own_light, model.axes, model.parts,
				model.places, model.mottle, model.painted, model.cover, model.line_zones))
	_lock.unlock()


## The layer of [param look]'s complexion, held for [param holder] (an instance id) until it asks for another or lets go;
## -1 while it is being made (ask again each frame): what it held stays its. 0 when there can be none. [param own]: their
## own, else that of people like them.
static func request(look: CharacterAppearance, holder: int, own: bool) -> int:
	texture()
	if not _ready_to_bake:
		return 0
	poll()
	var who: Array = figures(look, own)
	var key: int = hash(who)
	if own:
		_refused.erase(holder)
	if _layers.has(key):
		return _held(key, holder)
	if not _running.has(key) and not _queue.has(key):
		if not _room():  # more faces close by than layers
			if not own:
				return 0
			_refused[holder] = true
			return request(look, holder, false)
		_queue[key] = who
		_start()
	return -1


## The same baked on this thread, now (previews, tests).
static func build_now(look: CharacterAppearance, holder: int, own: bool = true) -> int:
	texture()
	adopt_native()
	prepare()
	if not _ready_to_bake:
		return 0
	poll()
	var who: Array = figures(look, own)
	var key: int = hash(who)
	_queue.erase(key)
	if _running.has(key):
		PerfTasks.wait(_running[key][0], "complexion")
		poll()
	if not _layers.has(key):
		_store(key, _bake(who))
	return _held(key, holder) if _layers.has(key) else 0


## Whether [param holder] was given its kind's, for want of a layer for its own: to be asked for again now and then.
static func refused(holder: int) -> bool:
	return _refused.has(holder)


## [param holder] shows no complexion any more.
static func release(holder: int) -> void:
	_holds.erase(holder)
	_refused.erase(holder)


## Collect the finished maps and start the next ones.
static func poll() -> void:
	for key: int in _running.keys():
		if WorkerThreadPool.is_task_completed(_running[key][0]):
			PerfTasks.wait(_running[key][0], "complexion")
			var made: Array = _running[key][1]
			_running.erase(key)
			if not made.is_empty():
				_store(key, made[0])
	_start()


## What a complexion is baked from: [the figures ComplexionNative.Bake takes, the person's seed].
static func figures(look: CharacterAppearance, own: bool = true) -> Array:
	var sex: float = 1.0 - 2.0 * float(look.macros["gender"])
	var total: float = 0.0
	for weight in look.origins:
		total += weight
	var east_asian: float = look.origins[EAST_ASIAN] / maxf(total, 1.0)
	if not own:
		var years: float = snappedf(look.years(), FAR_YEARS)
		var tone: float = roundf(look.skin_tone * FAR_TONES) / FAR_TONES
		return [PackedFloat32Array([signf(sex), years, tone, roundf(east_asian), 0.0, 0.0, 1.0, 0.0, 0.0])
				+ line_depths(CharacterAppearance.wrinkles_at(years), signf(sex), -1)
				+ PackedFloat32Array([LID_FOLD * (1.0 - LID_FOLD_NONE * roundf(east_asian)) / LINES_FULL]), 0]
	var redness: float = remap(look.redness, 0.0, REDNESS_MEAN, REDNESS.x, 0.0) if look.redness < REDNESS_MEAN \
			else remap(look.redness, REDNESS_MEAN, 1.0, 0.0, REDNESS.y)
	var shadows: float = (look.eye_bags - CharacterAppearance.eye_bags_at(look.years())) * 10.0 * EYE_BAGS_TENTH
	var uneven: float = lerpf(UNEVEN.x, UNEVEN.y, look.unevenness / UNEVEN_MEAN) if look.unevenness < UNEVEN_MEAN \
			else lerpf(UNEVEN.y, UNEVEN.z, inverse_lerp(UNEVEN_MEAN, 1.0, look.unevenness))
	var seed_value: int = look.skin_seed % SEEDS
	return [PackedFloat32Array([sex, look.years(), look.skin_tone, east_asian, redness * lerpf(1.0, REDNESS_ON_DARK, look.skin_tone),
			shadows, uneven, FOUNDATION_HIDES * look.foundation, look.blush])
			+ line_depths(look.wrinkles, sex, seed_value, look.kin())
			+ PackedFloat32Array([lid_fold(east_asian, look.slider(LID_FOLD_SLIDER), seed_value)]), seed_value]


## How deep the lines of each zone of a face are (LINES_MAN's zones), 0..1 of LINES_FULL, on a face with [param lines] of them
## (CharacterAppearance.wrinkles); [param sex] -1 a man .. 1 a woman; [param seed_value] whose they are (0 to SEEDS - 1), -1 = most
## people's; [param of] their origins (CharacterAppearance.kin).
static func line_depths(lines: float, sex: float, seed_value: int, of := Vector3.ZERO) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for zone in LINES_MAN.size():
		out.append(clampf(usual_lines(zone, lines, sex, of) * own_lines(zone, seed_value) / LINES_FULL, 0.0, 1.0))
	return out


## How deep most people's lines of [param zone] are, 1 = as drawn (line_depths' [param lines], [param sex] and [param of]).
static func usual_lines(zone: int, lines: float, sex: float, of := Vector3.ZERO) -> float:
	var man: float = lerpf(LINES_YOUNG_MAN[zone], LINES_MAN[zone], pow(lines, LINES_LATE_MAN[zone]))
	var woman: float = lerpf(LINES_YOUNG_WOMAN[zone], LINES_WOMAN[zone], pow(lines, LINES_LATE_WOMAN[zone]))
	return lerpf(man, woman, sex * 0.5 + 0.5) * exp(LINES_ALIKE * LINES_OF_KIN[zone].dot(of))


## How many times as deep as most people's the lines of [param zone] are, of who has the skin [param seed_value].
static func own_lines(zone: int, seed_value: int) -> float:
	return exp(clampf(luck(seed_value, zone), -2.0, 2.0) * LINES_SPREAD[zone]) if seed_value >= 0 else 1.0


## The skin (a seed, 0 to SEEDS - 1) whose lines are the nearest to those told: [param lines], how much deeper than most people's each
## zone's are (the logarithm), none = as deep. Its lids' fold is most people's. [param cleft]: what is asked of its chin's dimple
## (ComplexionNative.Nearest), or empty.
static func nearest_skin(lines: PackedFloat32Array, cleft: PackedFloat32Array) -> int:
	var wanted := PackedFloat32Array()
	var weights := PackedFloat32Array()
	for zone in LINES_SPREAD.size():
		wanted.append(clampf(lines[zone] / LINES_SPREAD[zone], -2.0, 2.0) if zone < lines.size() else 0.0)
		weights.append(LINES_SPREAD[zone] * LINES_SPREAD[zone])
	wanted.append(0.0)
	weights.append(LID_FOLD_SPREAD * LID_FOLD_SPREAD)
	adopt_native()
	if _native != null:
		return _native.call("Nearest", wanted, weights, cleft, SEEDS)
	var best: int = 0
	var least: float = INF
	for seed_value in WITHOUT_NATIVE:
		var off: float = 0.0
		for key in wanted.size():
			off += weights[key] * pow(clampf(luck(seed_value, key), -2.0, 2.0) - wanted[key], 2.0)
		if off < least:
			least = off
			best = seed_value
	return best


## How far from most people's one thing about somebody's skin is, in standard deviations: what [param seed_value] gives [param key] (a zone
## of the lines; LID_KEY). ComplexionNative.Luck is its twin.
static func luck(seed_value: int, key: int) -> float:
	var h: int = _mixed(seed_value, key)
	return ((h & 255) + ((h >> 8) & 255) + ((h >> 16) & 255) + (h >> 24)) * (1.7320508 / 255.0) - 3.4641016


## A number of 32 bits only [param seed_value] and [param key] tell (ComplexionNative.Mixed is its twin).
static func _mixed(seed_value: int, key: int) -> int:
	var h: int = (seed_value * 0x9E3779B1 + key * 0x85EBCA6B + 1) & 0xFFFFFFFF
	h = ((h ^ (h >> 15)) * 0x2C1B3C6D) & 0xFFFFFFFF
	h = ((h ^ (h >> 12)) * 0x297A2D39) & 0xFFFFFFFF
	return h ^ (h >> 15)


## How deep the fold of someone's upper lids is, 0..1 of LINES_FULL: [param east_asian] 0..1 of their origins, [param slider]
## what LID_FOLD_SLIDER is set to.
static func lid_fold(east_asian: float, slider: float, seed_value: int) -> float:
	var own: float = exp(clampf(luck(seed_value, LID_KEY), -2.0, 2.0) * LID_FOLD_SPREAD)
	var folded: float = smoothstep(LID_FOLD_NONE - 0.15, LID_FOLD_NONE + 0.15, _mixed(seed_value, LID_KEY + 1) / 4294967296.0)
	return clampf(LID_FOLD * own * lerpf(1.0, folded, east_asian) * maxf(1.0 + slider, 0.0) / LINES_FULL, 0.0, 1.0)


## Let everything go (tests).
static func clear() -> void:
	for key: int in _running.keys():
		PerfTasks.wait(_running[key][0], "complexion")
	_running.clear()
	_queue.clear()
	_holds.clear()
	_refused.clear()
	_layers.clear()
	_free.clear()
	_maps = null


static func _start() -> void:
	while _running.size() < MAX_RUNNING and not _queue.is_empty():
		var key: int = _queue.keys()[0]
		var who: Array = _queue[key]
		_queue.erase(key)
		var holder: Array = []
		_running[key] = [PerfTasks.add_task("human:complexion", func() -> void: holder.append(_bake(who)), false, "Complexion"), holder]


static func _bake(who: Array) -> Image:
	var map := Image.create_from_data(SIDE, SIDE, false, Image.FORMAT_RGBA8, _native.call("Bake", who[0], who[1]))
	map.generate_mipmaps()
	return map


## Whether some layer is nobody's.
static func _room() -> bool:
	return not _free.is_empty() or _unheld() != 0


## The key asked for the longest ago of those nobody shows; 0 without one.
static func _unheld() -> int:
	var shown: Array = _holds.values()
	for key: int in _layers:
		if not shown.has(key):
			return key
	return 0


## [param map] in a layer that is nobody's. Without one, it is lost.
static func _store(key: int, map: Image) -> void:
	if not _room():
		return
	var layer: int = 0
	if not _free.is_empty():
		layer = _free.pop_front()
	else:
		var old: int = _unheld()
		layer = _layers[old]
		_layers.erase(old)
	texture().update_layer(map, layer)
	_layers[key] = layer


static func _held(key: int, holder: int) -> int:
	var layer: int = _layers[key]
	_layers.erase(key)
	_layers[key] = layer
	_holds[holder] = key
	return layer
