extends Node

## How far from a face its photo's outline is read, from one photo to the next, and how much further as it smiles: PhotoOutline's RAY_NOISE
## and CHEEKS_SMILING, on photos of people whose heads are known (Ava-256's: ../real_heads). Each head is stood before its photo as the
## game stands one.
##   godot --headless --path . res://tools/character/face_survey/outline_over.tscn -- --looks=<../real_heads' people_looks.json>
##       --photos=<list of front photos, each in a folder named after whom it shows, at rest or, in a folder of "smiles", smiling>
##                                                                                          (0.6 s a photo)
## Prints, per ray of PhotoOutline.RAYS, how much further the photo's edge is than the head's (mm, in the middle of people, and the
## spread between them) at rest, and what a smile adds to it.

## An ear, a hand or a strand was read further off than this (m).
const NOT_THE_FACE: float = 0.02


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if not args.has("looks") or not args.has("photos") or not FaceFromPhoto.available():
		push_error("needs --looks=<people_looks.json> --photos=<list> and the C# detector and solver")
		get_tree().quit(1)
		return
	var looks: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args["looks"]))
	var rest: Dictionary = {}  # per person and ray, the photos' edges over their head's (m)
	var smiling: Dictionary = {}  # per person, the same, and how much they smile ("smile")
	for path in FileAccess.get_file_as_string(args["photos"]).split("\n", false):
		var who: String = path.get_base_dir().get_file()
		var image: Image = Image.load_from_file(path)
		if image == null or not looks.has(who):
			continue
		var read: Dictionary = _read(image, CharacterAppearance.decode(looks[who]))
		if read.is_empty():
			continue
		var into: Dictionary = smiling if path.get_base_dir().get_base_dir().get_file() == "smiles" else rest
		if not into.has(who):
			into[who] = []
		into[who].append(read)
	print("%d people at rest, %d smiling" % [rest.size(), smiling.size()])
	for i in PhotoOutline.RAYS.size():
		var over := PackedFloat32Array()
		var added := PackedFloat32Array()
		for who: String in rest:
			var still: float = _middle(rest[who].map(func(r: Dictionary) -> float: return r["over"][i]))
			if is_nan(still):
				continue
			over.append(still * 1000.0)
			for r: Dictionary in smiling.get(who, []):
				var more: float = r["smile"] - _middle(rest[who].map(func(one: Dictionary) -> float: return one["smile"]))
				if more > 0.4 and not is_nan(r["over"][i]):
					added.append((r["over"][i] - still) / more * 1000.0)
		print("%4d degrees: %+.2f (%.2f from one to the next, %d people); a smile adds %+.2f (%d photos)" % [int(PhotoOutline.RAYS[i]),
				_middle(Array(over)), _spread(over), over.size(), _middle(Array(added)), added.size()])
	get_tree().quit()


## Per ray, both sides' mean, how much further the outline of [param image] is than the head's of [param look] (m; NaN where something hides
## it), and how much it smiles; {} for no face.
func _read(image: Image, look: CharacterAppearance) -> Dictionary:
	var seen: Dictionary = FaceFromPhoto.see([image] as Array[Image])
	if not seen.has("front") or (seen["outline"] as Dictionary).is_empty():
		return {}
	var face: Dictionary = FaceFromPhoto.shape_of(seen["base"], seen["front"], [], seen["shape"])
	var stood: Dictionary = FaceFit.pose_on(look, seen["front"], face["weights"], face["near"], face["read"])
	var body: PackedVector3Array = stood["body"]
	var marks: PackedVector3Array = FaceFitData.load_shared().landmarks(body)
	var ours: PackedFloat32Array = PhotoOutline.reach(body, stood["marks"][PhotoOutline.MOUTH],
			PhotoOutline.triangles(HumanBuilder.prepare().bank, body, marks), stood, seen["outline"]["along"])
	var outline: Dictionary = seen["outline"]
	var count: int = PhotoOutline.RAYS.size()
	var over := PackedFloat32Array()
	for i in count:
		var both := PackedFloat32Array()
		for w: int in [i, i + count]:
			var edge: float = outline["edges"][w]
			var beside: int = outline["beside"][w]
			var hidden: bool = beside != PhotoOutline.CLASS_BACKGROUND and beside != PhotoOutline.CLASS_HAIR
			var gap: float = edge / float(stood["scale"]) - ours[w]
			if edge >= 0.0 and ours[w] > 0.0 and not hidden and not outline["covered"][w] and not outline.get("bearded", false) \
					and absf(gap) < NOT_THE_FACE:
				both.append(gap)
		over.append((both[0] + both[1]) * 0.5 if both.size() == 2 else NAN)
	return {"over": over, "smile": float(face["expression"][FaceFit.SMILE])}


static func _middle(of: Array) -> float:
	var known: Array = of.filter(func(x: float) -> bool: return not is_nan(x))
	known.sort()
	return NAN if known.is_empty() else (known[known.size() / 2] + known[(known.size() - 1) / 2]) * 0.5


## One deviation, as the middle half of [param of] has it.
static func _spread(of: PackedFloat32Array) -> float:
	var sorted: PackedFloat32Array = of.duplicate()
	sorted.sort()
	return 0.0 if sorted.is_empty() else (sorted[sorted.size() * 3 / 4] - sorted[sorted.size() / 4]) / 1.349
