class_name FaceAxes
extends RefCounted

## The creator's "overall shape" sliders: each moves several sliders at once, along a direction a face is
## described by (wide or narrow, long or short, a square jaw, strong features, open eyes...).
##
## Each axis is a direction of FLAME's space of real faces (face_axes.json, tools/character/flame/make_axes.py): the
## one that changes its named measure the most for the least improbable face, so that what goes together in real
## faces goes together on the axis.
##
## A face drawn whole (FacePopulation) has none of those sliders: for it, the same measure's direction among real heads, in
## its own; 0 is then the mean face of the people it is of.
##
## An axis is only a way of editing: nothing of it is stored. What a look holds is the sliders; an axis' position
## is read back from them (value_of), and moving it adds its direction to them (move).

const AXES_PATH: String = "res://assets/_universe/characters/human/face_axes.json"

static var _axes: Array = []


## The axes: [id, label (translation key), {slider id: share}, the same over FacePopulation's sliders, how far along the
## axis a weight of 1 of each of FacePopulation.keys() is], shares being stored slider values at full travel.
static func axes() -> Array:
	if _axes.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(AXES_PATH))
		for axis: Dictionary in (parsed["axes"] if parsed is Dictionary else []):
			var among: Dictionary = axis["among_people"]
			var reads := PackedFloat32Array()
			for key: String in FacePopulation.keys():
				reads.append(float(among[key][1]) if among.has(key) else 0.0)
			_axes.append([StringName(axis["id"]), String(axis["label"]), _by_id(axis["shares"]),
					_by_id(among, func(both: Array) -> float: return float(both[0])), reads])
	return _axes


static func _by_id(of: Dictionary, share := func(alone: float) -> float: return alone) -> Dictionary:
	var shares: Dictionary = {}
	for key: String in of:
		var id: int = CharacterAppearance.modifier_id(key)
		if id != -1:
			shares[id] = share.call(of[key])
	return shares


## Where [param look] lies along [param axis] (one of axes()), -1..1: among the people it is of, or, for a face that is not
## one of FacePopulation's, the least-squares projection of its sliders.
static func value_of(look: CharacterAppearance, axis: Array) -> float:
	var apart: PackedFloat32Array = FacePopulation.own(look)
	var along: float = 0.0
	if not apart.is_empty():
		for k in apart.size():
			along += apart[k] * axis[4][k]
		return clampf(along, -1.0, 1.0)
	var shares: Dictionary = axis[2]
	var norm: float = 0.0
	for id: int in shares:
		along += float(look.modifiers.get(id, 0.0)) * shares[id]
		norm += shares[id] * shares[id]
	return clampf(along / norm, -1.0, 1.0) if norm > 0.0 else 0.0


## Move [param look] by [param delta] along [param axis] (one of axes()): each of its sliders by its share, kept in
## its range (a one-sided slider never goes below 0), zeros dropped.
static func move(look: CharacterAppearance, axis: Array, delta: float) -> void:
	var shares: Dictionary = axis[2] if FacePopulation.own(look).is_empty() else axis[3]
	var sliders: Array = CharacterAppearance.catalogue()["modifiers"]
	for id: int in shares:
		var lowest: float = 0.0 if sliders[id]["unipolar"] else -1.0
		var v: float = clampf(float(look.modifiers.get(id, 0.0)) + delta * shares[id], lowest, 1.0)
		if absf(v) < 0.5 / 127.0:
			look.modifiers.erase(id)
		else:
			look.modifiers[id] = v
