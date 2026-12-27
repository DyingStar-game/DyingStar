class_name FacePopulation
extends RefCounted

## Whole faces, drawn as real heads vary (face_population.json, written by tools/character/real_heads/population.py from
## 256 heads filmed in 3D: the means of each origin and sex, and how people differ from them).
##
## A nose, a mouth and a jaw drawn each on its own go badly together: people do not come so. Here a face is one draw:
## the mean of its origins, sex and age, then the directions real heads differ along (the sliders Head_Real_*: both
## sides alike; Head_Uneven_*: what makes the sides differ), as much and as much together as they do in people. Nobody's
## head can be drawn again: only means and spreads are kept.
##
## Never named by an autoload (it loads CharacterAppearance's catalogue): loaded where a random look is drawn.

const PATH: String = "res://assets/_universe/characters/human/face_population.json"
## Every key of the population starts by the first; those that make the sides differ, by the second.
const PREFIX: String = "Head_"
const UNEVEN: String = "Head_Uneven_"
## A slider's full travel, in standard deviations of real heads (its shape key is one). A mean may be 3 away from the
## base's face, and a person 3 away from their mean the other way.
const RANGE: float = 4.0
## The means of face_population.json by catalogue origin (the seven South Asian origins share one: the last).
const GROUPS: Array[String] = ["African", "East Asian", "European", "Hispanic", "Middle Eastern", "South Asian"]
## A face rarer than one in a hundred is drawn again: the sum of the squares of its draws past what 99 % of people stay
## within (chi-squared), for the directions both sides share and for the uneven ones.
const RARE_SHARE: float = 0.99
## Tries before a rare face is kept all the same.
const TRIES: int = 8

static var _data: Dictionary = {}
static var _keys := PackedStringArray()
## How many of _keys move both sides alike (the first ones).
static var _even: int = 0
## Group -> [a woman's mean, a man's] (PackedFloat32Array each), what 15 years add, and the rows of the spread.
static var _means: Dictionary = {}
static var _aged: Array[PackedFloat32Array] = []
static var _spread: Array[PackedFloat32Array] = []
static var _rare_even: float = INF
static var _rare_uneven: float = INF


static func _ensure() -> void:
	if not _data.is_empty():
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH)) if FileAccess.file_exists(PATH) else null
	_data = parsed if parsed is Dictionary and parsed.has("spread") else {"none": true}
	if _data.has("none"):
		return
	_keys = PackedStringArray(_data["keys"])
	_even = int(_data["both_sides"])
	for group: String in _data["means"]:
		var of: Dictionary = _data["means"][group]
		_means[group] = [PackedFloat32Array(of["female"]), PackedFloat32Array(of["male"])]
	_aged = [PackedFloat32Array(_data["per_15_years"]["female"]), PackedFloat32Array(_data["per_15_years"]["male"])]
	for row: Array in _data["spread"]:
		_spread.append(PackedFloat32Array(row))
	_rare_even = _chi_squared(_even - 1)
	_rare_uneven = _chi_squared(_keys.size() - _even)


## The sliders a face is made of.
static func keys() -> PackedStringArray:
	_ensure()
	return _keys


## The mean face of people of [param origins] (weights, CharacterAppearance.origins), [param gender] (0 a woman .. 1 a
## man) and [param years]: the weight of each of keys(). What the origins leave of 1 goes to all of them alike.
static func mean(origins: PackedFloat32Array, gender: float, years: float) -> PackedFloat32Array:
	_ensure()
	var out := PackedFloat32Array()
	out.resize(_keys.size())
	if _keys.is_empty():
		return out
	var shares := PackedFloat32Array()
	shares.resize(GROUPS.size())
	var total: float = 0.0
	for i in origins.size():
		shares[mini(i, GROUPS.size() - 1)] += origins[i]
		total += origins[i]
	var rest: float = maxf(1.0 - total, 0.0) / GROUPS.size()
	var man: float = clampf(gender, 0.0, 1.0)
	var past: float = (clampf(years, HumanMacros.MIN_YEARS, 80.0) - float(_data["mean_age"])) / 15.0
	for g in GROUPS.size():
		var share: float = (shares[g] + rest) / maxf(total, 1.0)
		var woman_mean: PackedFloat32Array = _means[GROUPS[g]][0]
		var man_mean: PackedFloat32Array = _means[GROUPS[g]][1]
		for k in out.size():
			out[k] += share * lerpf(woman_mean[k], man_mean[k], man)
	for k in out.size():
		out[k] += past * lerpf(_aged[0][k], _aged[1][k], man)
	return out


## A face of such people drawn with [param normal] (a standard normal): stored slider values by key.
static func face(origins: PackedFloat32Array, gender: float, years: float, normal: Callable) -> Dictionary:
	var weights: PackedFloat32Array = mean(origins, gender, years)
	var drawn := PackedFloat32Array()
	drawn.resize(_spread.size())
	for _try in TRIES:
		var even: float = 0.0
		var uneven: float = 0.0
		for k in drawn.size():
			drawn[k] = normal.call()
			if k + 1 < _even:
				even += drawn[k] * drawn[k]
			else:
				uneven += drawn[k] * drawn[k]
		if even <= _rare_even and uneven <= _rare_uneven:
			break
	return _stored(away(weights, drawn))


## The weights [param mean_weights] of a face (mean()'s) taken [param drawn] away from it: a standard deviation of real heads each, in the
## directions the law is told by. (None for the first key: it is what every face takes, whoever it is.)
static func away(mean_weights: PackedFloat32Array, drawn: PackedFloat32Array) -> PackedFloat32Array:
	var out: PackedFloat32Array = mean_weights.duplicate()
	for k in mini(drawn.size(), _spread.size()):
		var row: PackedFloat32Array = _spread[k]
		for j in row.size():
			out[k + 1] += row[j] * drawn[j]
	return out


## What each of away()'s directions adds to each of keys() but the first: a square table, the rows the keys'.
static func root() -> PackedFloat32Array:
	_ensure()
	var out := PackedFloat32Array()
	out.resize(_spread.size() * _spread.size())
	for k in _spread.size():
		for j in _spread[k].size():
			out[k * _spread.size() + j] = _spread[k][j]
	return out


## The mean face as stored slider values by key: where a face made by hand starts from.
static func mean_face(origins: PackedFloat32Array, gender: float, years: float) -> Dictionary:
	return _stored(mean(origins, gender, years))


## What sets [param look]'s face apart from the mean of its origins, sex and years: a weight for each of keys(). Empty when
## its face is not one of these (made before them, or read from a photo): the first key, which every one of them wears
## whole, tells.
static func own(look: CharacterAppearance) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if keys().is_empty() or absf(_worn(look, 0) - 1.0) > 0.5:
		return out
	var of_all: PackedFloat32Array = mean(look.origins, float(look.macros["gender"]), look.years())
	for k in _keys.size():
		out.append(_worn(look, k) - of_all[k])
	return out


## [param look] given the face [param apart] ([method own]) has among people of the look's origins, sex and years: the same
## person had they been a woman, older, or from elsewhere.
static func wear(look: CharacterAppearance, apart: PackedFloat32Array) -> void:
	if apart.size() != keys().size() or apart.is_empty():
		return
	var weights: PackedFloat32Array = mean(look.origins, float(look.macros["gender"]), look.years())
	for k in weights.size():
		look.modifiers[CharacterAppearance.modifier_id(_keys[k])] = clampf((weights[k] + apart[k]) / RANGE, -1.0, 1.0)


static func _worn(look: CharacterAppearance, k: int) -> float:
	return float(look.modifiers.get(CharacterAppearance.modifier_id(_keys[k]), 0.0)) * RANGE


static func _stored(weights: PackedFloat32Array) -> Dictionary:
	var out: Dictionary = {}
	for k in weights.size():
		out[_keys[k]] = clampf(weights[k] / RANGE, -1.0, 1.0)
	return out


## What the sum of the squares of [param count] standard normals stays under RARE_SHARE of the time (Wilson and
## Hilferty's approximation: within 0.3 % from 5 on).
static func _chi_squared(count: int) -> float:
	const NORMAL_AT_SHARE: float = 2.3263479
	var c: float = 2.0 / (9.0 * maxf(count, 1.0))
	var root: float = 1.0 - c + NORMAL_AT_SHARE * sqrt(c)
	return count * root * root * root
