extends Node

## What the landmarks of thousands of photos say of their faces' shapes: the fit the game makes of them (FaceFit), and how surely. For
## shape_train.py (--marks) to learn from photos nobody knows the shape of, and for smile_seen.py to tell what a smile leaves in a shape.
##   godot --headless --path . res://tools/character/face_survey/shape_marks.tscn -- --in=<shape_crops.py's marks.f32> --out=<dir>
##       [--part=<i>/<n>] [--told=<smile_seen.py's told_*.f32>]    (0.2 s a photo: eight at once, 13 min for 16 000)
## With --told, the network's word beside the landmarks', as the game has it (PhotoShape).
##
## marks.f32: per photo its number, 1 for a man, the years, the odds of PhotoTraits' seven groups, the landmarks (px; MediaPipe's
## depth), those of people alike one after the other: a body is made for each kind.
## told_*.f32: how surely it is told (62 x 62), then, by the photos' numbers, what the network reads on each and on its mirror image.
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
		var word: Dictionary = {}
		if not told.is_empty():
			word = _word(told, int(rows[at - 1]), usual)
		var solved: Dictionary = FaceFit.solve(FaceFit.model(base), [points] as Array[PackedVector3Array], PackedFloat32Array(), word)
		var weights: PackedFloat32Array = solved["weights"]
		var out := PackedFloat32Array([rows[at - 1]])
		out.append_array(usual)
		out.append_array(weights.slice(0, usual.size()))
		out.append_array(solved["sure"])
		out.append_array(weights.slice(usual.size(), usual.size() + smiles))
		file.store_buffer(out.to_byte_array())
	file.close()
	get_tree().quit()


static func _floats(path: String) -> PackedFloat32Array:
	return FileAccess.get_file_as_bytes(path).to_float32_array()


## What the network reads on the photo [param number], of told_*.f32's [param told], as FaceFit.solve() takes it over the [param usual]
## face of people like that one.
static func _word(told: PackedFloat32Array, number: int, usual: PackedFloat32Array) -> Dictionary:
	var each: int = usual.size() + FaceFitData.SMILES.size()
	var from: int = each * each + number * each * 2
	var shown: Dictionary = PhotoShape.of_outputs({"ways": told.slice(from, from + each * 2), "sure": told.slice(0, each * each)})
	return FaceFit.native().call("Retold", shown["ways"], shown["sure"], usual, FacePopulation.root())


## Writes the landmarks of the model [param m] (FaceFit.model()'s) and how its [param count] first keys move them.
static func _store(path: String, m: Dictionary, count: int) -> void:
	var out := PackedFloat32Array()
	for p: Vector3 in m["base"]:
		out.append_array([p.x, p.y, p.z])
	out.append_array((m["deltas"] as PackedFloat32Array).slice(0, count * MARKS * 3))
	FileAccess.open(path, FileAccess.WRITE).store_buffer(out.to_byte_array())
