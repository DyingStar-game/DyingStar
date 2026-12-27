extends Node

## What the landmarks of thousands of photos say of their faces' shapes, for shape_train.py (--marks) to learn from photos nobody knows
## the shape of: the fit the game makes of them (FaceFit), and how surely.
##   godot --headless --path . res://tools/character/face_survey/shape_marks.tscn -- --in=<shape_crops.py's marks.f32> --out=<dir>
##       [--part=<i>/<n>]                                        (0.2 s a photo: eight at once, 13 min for 16 000)
##
## marks.f32: per photo its number, 1 for a man, the years, the odds of PhotoTraits' seven groups, the landmarks (px; MediaPipe's
## depth), those of people alike one after the other: a body is made for each kind.
## <dir>/fit_<i>.f32: per photo its number, how much of each of FacePopulation's keys but the first the usual face of people like it has,
## how far theirs is from it along the law's own ways, and how surely those are told, together (FaceFitNative.Fit's "sure", what is
## likely before any photo in it).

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
	var rows: PackedFloat32Array = FileAccess.get_file_as_bytes(args["in"]).to_float32_array()
	var file := FileAccess.open(String(args["out"]).path_join("fit_%s.f32" % part[0]), FileAccess.WRITE)
	var count: int = rows.size() / EACH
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
		var points := PackedVector3Array()
		for i in MARKS:
			points.append(Vector3(rows[at + WHO + i * 3], rows[at + WHO + i * 3 + 1], rows[at + WHO + i * 3 + 2]))
		var solved: Dictionary = FaceFit.solve(FaceFit.model(base), [points] as Array[PackedVector3Array])
		var out := PackedFloat32Array([rows[at - 1]])
		out.append_array(usual)
		out.append_array((solved["weights"] as PackedFloat32Array).slice(0, usual.size()))
		out.append_array(solved["sure"])
		file.store_buffer(out.to_byte_array())
	file.close()
	get_tree().quit()
