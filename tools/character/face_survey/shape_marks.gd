extends Node

## What the landmarks of thousands of photos say of their faces' shapes: the fit the game makes of them (FaceFit), and how surely. For
## shape_train.py (--marks) to learn from photos nobody knows the shape of, and for smile_seen.py to tell what a smile leaves in a shape.
##   godot --headless --path . res://tools/character/face_survey/shape_marks.tscn -- --in=<shape_crops.py's marks.f32> --out=<dir>
##       [--part=<i>/<n>] [--told=<smile_seen.py's told_*.f32>] [--smiles=<smile_seen.py's smiles_*.f32>]
##       (0.2 s a photo: eight at once, 13 min for 16 000)
## With --told, the network's word beside the landmarks', as the game has it (PhotoShape). With --smiles, how much each photo smiles alone:
## that is then no more for its landmarks to tell, and those of a face that does say less of its shape.
##
## marks.f32: per photo its number, 1 for a man, the years, the odds of PhotoTraits' seven groups, the landmarks (px; MediaPipe's
## depth), those of people alike one after the other: a body is made for each kind.
## told_*.f32: per photo its number, how surely it is told (70 x 70), what the network reads on it and on its mirror image.
## smiles_*.f32: how far off each smile is told as a rule, then, by the photos' numbers, how much of each the network reads.
## <dir>/fit_<i>.f32: per photo its number, how much of each of FacePopulation's keys but the first the usual face of people like it has,
## how far theirs is from it along the law's own ways, how surely those are told, together (FaceFitNative.Fit's "sure", what is
## likely before any photo in it), and how much of each smile (FaceFitData.SMILES) it wears.
## <dir>/moves.f32: the landmarks of a head, and by how much each of the law's ways and each smile moves them (m).

const MARKS: int = 478
const WHO: int = 9
const EACH: int = 1 + WHO + MARKS * 3


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if not args.has("in") or not args.has("out") or FaceFit.native() == null:
		push_error("needs --in=<marks.f32> --out=<dir> and the C# solver")
		get_tree().quit(1)
		return
	var part: PackedStringArray = String(args.get("part", "0/1")).split("/")
	var rows: PackedFloat32Array = _floats(args["in"])
	var told: PackedFloat32Array = _floats(args["told"]) if args.has("told") else PackedFloat32Array()
	var smiling: PackedFloat32Array = _floats(args["smiles"]) if args.has("smiles") else PackedFloat32Array()
	var at_of: Dictionary = {}  # (per photo's number, where its numbers are in [told])
	var each: int = FacePopulation.keys().size() - 1 + FaceFitData.SMILES.size()
	for from in range(0, told.size(), 1 + each * (each + 2)):
		at_of[int(told[from])] = from + 1
	var file := FileAccess.open(String(args["out"]).path_join("fit_%s.f32" % part[0]), FileAccess.WRITE)
	var count: int = rows.size() / EACH
	var smiles: int = FaceFitData.SMILES.size()
	var base: CharacterAppearance = null
	var of := PackedFloat32Array()
	var usual := PackedFloat32Array()
	for r in range(int(part[0]) * count / int(part[1]), (int(part[0]) + 1) * count / int(part[1])):
		var at: int = r * EACH + 1
		var who: PackedFloat32Array = rows.slice(at, at + WHO)
		if who != of:
			of = who
			base = PhotoTraits.blank({"male": who[0], "years": who[1], "groups": who.slice(2)})
			usual = FacePopulation.mean(base.origins, float(base.macros["gender"]), base.years()).slice(1)
		if r == 0:
			_store(String(args["out"]).path_join("moves.f32"), FaceFit.model(base), usual.size() + smiles)
		var points := PackedVector3Array()
		for i in MARKS:
			points.append(Vector3(rows[at + WHO + i * 3], rows[at + WHO + i * 3 + 1], rows[at + WHO + i * 3 + 2]))
		var number: int = int(rows[at - 1])
		var word: Dictionary = {}
		var smile: float = 0.0
		if not told.is_empty():
			var shown: Dictionary = _shown(told, at_of[number], each)
			word = FaceFit.native().call("Retold", shown["ways"], shown["sure"], usual, FacePopulation.root())
			smile = PhotoShape.smile(shown)
		elif not smiling.is_empty():
			var read: PackedFloat32Array = smiling.slice((number + 1) * smiles, (number + 2) * smiles)
			word = _smile_alone(read, smiling.slice(0, smiles), each)
			smile = PhotoShape.smile({"ways": read})
		var solved: Dictionary = FaceFit.solve(FaceFit.model(base), [points] as Array[PackedVector3Array], PackedFloat32Array(), word, smile)
		var weights: PackedFloat32Array = solved["weights"]
		var out := PackedFloat32Array([rows[at - 1]])
		out.append_array(usual)
		out.append_array(weights.slice(0, usual.size()))
		out.append_array(solved["sure"])
		out.append_array(weights.slice(usual.size(), usual.size() + smiles))
		file.store_buffer(out.to_byte_array())
	file.close()
	get_tree().quit()


## The word (FaceFitNative.Retold's) of who only says how much a photo has of each smile: [param read], [param off] as a rule, of
## [param each] numbers a photo.
static func _smile_alone(read: PackedFloat32Array, off: PackedFloat32Array, each: int) -> Dictionary:
	var sure := PackedFloat32Array()
	var says := PackedFloat32Array()
	sure.resize(each * each)
	says.resize(each)
	for s in read.size():
		var k: int = each - read.size() + s
		sure[k * each + k] = 1.0 / off[s] ** 2
		says[k] = read[s] / off[s] ** 2
	return {"sure": sure, "says": says}


static func _floats(path: String) -> PackedFloat32Array:
	return FileAccess.get_file_as_bytes(path).to_float32_array()


## What the network reads on the photo whose numbers begin at [param from] of told_*.f32's [param told] ([param each] a picture), as
## PhotoShape.read() has it.
static func _shown(told: PackedFloat32Array, from: int, each: int) -> Dictionary:
	var ways: int = from + each * each
	return PhotoShape.of_outputs({"ways": told.slice(ways, ways + each * 2), "sure": told.slice(from, ways)})


## Writes the landmarks of the model [param m] (FaceFit.model()'s) and how its [param count] first keys move them.
static func _store(path: String, m: Dictionary, count: int) -> void:
	var out := PackedFloat32Array()
	for p: Vector3 in m["base"]:
		out.append_array([p.x, p.y, p.z])
	out.append_array((m["deltas"] as PackedFloat32Array).slice(0, count * MARKS * 3))
	FileAccess.open(path, FileAccess.WRITE).store_buffer(out.to_byte_array())
