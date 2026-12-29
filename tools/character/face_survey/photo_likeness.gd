extends Control

## Is the character made from a photo that person? Per photo, the character the creator's "From photos" makes of it -- as the
## player gets it: from nothing but the photo (FaceFromPhoto.make) -- drawn from the photo's own angle, framed as the photo is, so
## that one can be laid over the other; and what the game's own reader sees on both, for photo_likeness.py to compare. A dev
## tool: photos and what is made of them stay beside the photos (~/datasets), never in the project.
##
## Needs a GPU (not --headless):
##   godot --path . res://tools/character/face_survey/photo_likeness.tscn -- --list=<photos.tsv> --out=<dir>
##       [--skip=0] [--count=1000] [--size=512] [--shrink=640] [--rounds=2] [--looks=<made.json>] [--told] [--front] [--set=<fields.json>]
##       [--limits=1] [--held]
##
## --limits: how strongly the creator's limits hold the faces (CreatorLimits.strength; 0: not at all).
## --held: also <name>_held.png, the face as it is met, its mouth held and its temper on it (FaceLife): the others show it let go, as the
## heads it is made from were captured, for its landmarks to be laid over the photo's.
##
## photos.tsv: per line a path, then what is known of the person ("<female 0|1>\t<years>"), which --told says to the reader in
## place of what it reads. Writes <out>/<name>_photo.png and <name>_made.png (the same square of both), <name>_front.png with
## --front, <out>/made_<skip>.json (name -> the look, encoded, and how the head stands on the photo) and <out>/seen_<skip>.json
## (per picture its landmarks, the segmenter's classes on a grid, its colours). --looks draws the looks of an earlier run instead of
## reading the photos again (a change of shader, of light, compared on the same faces). --shrink: the photos' longest side brought
## down to this first (as large as a webcam's, twice as fast to read as FFHQ's 1024). --set: per name (or "*"), fields to
## overwrite before drawing.

## The grid the classes are written on, a side.
const GRID: int = 64

var _preview: CreatorPreview


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var out: String = String(args.get("out", "user://photo_likeness"))
	var size: int = int(args.get("size", "512"))
	var skip: int = int(args.get("skip", "0"))
	DirAccess.make_dir_recursive_absolute(out)
	_preview = (load("res://ui/character_creator/creator_preview.gd") as GDScript).new()
	_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_preview)
	await get_tree().process_frame
	if not FaceFromPhoto.available():
		push_error("needs the C# detector and solver")
		get_tree().quit(1)
		return
	CreatorLimits.strength = float(args.get("limits", "1"))
	var kept: Dictionary = {}
	if args.has("looks"):
		kept = JSON.parse_string(FileAccess.get_file_as_string(args["looks"]))
	var fields: Dictionary = {}
	if args.has("set"):
		fields = JSON.parse_string(FileAccess.get_file_as_string(args["set"]))
	var made: Dictionary = {}
	var seen: Dictionary = {}
	var lines: PackedStringArray = FileAccess.get_file_as_string(String(args.get("list", ""))).split("\n", false)
	for line: String in lines.slice(skip, skip + int(args.get("count", "1000"))):
		var cols: PackedStringArray = line.split("\t")
		var name: String = cols[0].get_file().get_basename()
		var photo: Image = PhotoFile.read(cols[0])
		if photo == null or (args.has("looks") and not kept.has(name)):
			continue
		photo.convert(Image.FORMAT_RGB8)
		var longest: int = maxi(photo.get_width(), photo.get_height())
		if longest > int(args.get("shrink", "100000")):
			var less: float = float(args["shrink"]) / longest
			photo.resize(roundi(photo.get_width() * less), roundi(photo.get_height() * less), Image.INTERPOLATE_LANCZOS)
		var t0: int = Time.get_ticks_msec()
		var one: Dictionary = kept[name] if args.has("looks") else await _made(photo, cols if args.has("told") else PackedStringArray(),
				int(args.get("rounds", "-1")))
		if one.is_empty():
			push_warning("no face in %s" % cols[0])
			continue
		var t1: int = Time.get_ticks_msec()
		made[name] = one
		var look: CharacterAppearance = CharacterAppearance.decode(String(one["look"]))
		for whose: String in ["*", name]:
			for field: String in fields.get(whose, {}):
				look.set(field, fields[whose][field])
		var crop: Image = _crop(photo, one, size)
		crop.save_png(out.path_join(name + "_photo.png"))
		_wear(look)
		var from: Dictionary = {"half": float(one["half"]), "aim": _vector(one["aim"]), "up": _vector(one["up"]),
				"towards": _vector(one["towards"]), "distance": float(one["distance"])}
		var drawn: Image = await _preview.seen(from, size)
		drawn.convert(Image.FORMAT_RGB8)
		drawn.save_png(out.path_join(name + "_made.png"))
		if args.has("held"):
			_hold(look)
			(await _preview.seen(from, size)).save_png(out.path_join(name + "_held.png"))
			_wear(look)
		if args.has("front"):
			from.merge({"up": Vector3.UP, "towards": Vector3.BACK, "distance": CreatorPreview.FACE_DISTANCE}, true)
			(await _preview.seen(from, size)).save_png(out.path_join(name + "_front.png"))
		seen[name] = {"photo": _seen(crop), "made": _seen(drawn), "female": look.is_female(), "years": look.years(), "ms": t1 - t0,
				"set": _settings(look), "traits": one.get("traits", {})}
		print("photo likeness: %s (%d ms)" % [name, t1 - t0])
	_write(out.path_join("made_%03d.json" % skip), made)
	_write(out.path_join("seen_%03d.json" % skip), seen)
	get_tree().quit()


static func _write(path: String, what: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(what))
	file.close()


## The character of [param photo], put right [param rounds] times (-1: as many as in the creator), and how the photo looks at its head
## (PhotoMirror.stand's, as arrays): { "look" (encoded), "traits", "middle", "unit", "half", "aim", "up", "towards", "distance" }; {}
## without a face. [param told]: photos.tsv's columns, the sex and the age taken from them.
func _made(photo: Image, told: PackedStringArray, rounds: int) -> Dictionary:
	var said: Dictionary = {}
	if told.size() > 2:
		said = {"female": told[1] == "1", "years": float(told[2])}
	var times: Array = [Time.get_ticks_msec()]
	var made: Dictionary = FaceFromPhoto.make([photo] as Array[Image], null, said)
	times.append(Time.get_ticks_msec())
	if made["look"] == null:
		return {}
	var mirror := PhotoMirror.new(made)
	if rounds < 0:
		rounds = mirror.rounds
	var combed := PackedStringArray()
	for i in rounds + 1 if rounds > 0 else 0:
		var cut: HairCut = mirror.look().hair_cut()
		combed.append("bald" if cut == null else HairCut.Part.keys()[cut.part])
		var from: Dictionary = mirror.view()
		var picture: Image = await _preview.tried(mirror.look(), from, PhotoMirror.SIZE)
		times.append(Time.get_ticks_msec())
		if i < rounds:
			mirror.put_right(picture, from)
		else:
			mirror.settle(picture, from)
		times.append(Time.get_ticks_msec())
	var told_gaps := func(gaps: PackedFloat32Array, digits: String) -> String:
		return " ".join(Array(gaps).map(func(g: float) -> String: return digits % g))
	print("photo likeness: gaps %s, of the hair %s (%s), of the brows %s" % [told_gaps.call(mirror.gaps, "%.2f"),
			told_gaps.call(mirror.hair_gaps, "%.3f"), " ".join(combed), told_gaps.call(mirror.brow_gaps, "%.1f")])
	var steps: Array = range(1, times.size()).map(func(i: int) -> String: return str(times[i] - times[i - 1]))
	print("photo likeness: ms, reading then per round drawing and putting right: %s" % " ".join(steps))
	var at: Dictionary = mirror.view()
	return {"look": mirror.look().encode(), "traits": made["traits"], "middle": [at["middle"].x, at["middle"].y], "unit": at["unit"],
			"half": at["half"], "aim": _three(at["aim"]), "up": _three(at["up"]), "towards": _three(at["towards"]),
			"distance": at["distance"]}


## What [param look] is set to that is not its shape: what a bad likeness is told from.
static func _settings(look: CharacterAppearance) -> Dictionary:
	var out: Dictionary = {"hair": look.hair, "beard": look.beard, "eyebrows": look.eyebrows, "origins": Array(look.origins)}
	for field: String in ["skin_tone", "skin_warmth", "skin_rose", "redness", "eye_colour", "hair_eumelanin", "hair_pheomelanin", "hair_grey",
			"beard_grey", "brow_grey", "brow_shade", "brow_density", "brow_thickness", "lip_colour", "eye_shadow", "shadow_colour", "eye_liner",
			"eye_under", "eyelashes", "foundation", "blush"]:
		out[field] = look.get(field)
	for field: String in ["length", "sides", "volume", "fringe", "curl", "low_line", "recession", "crown_bald", "density", "part", "tie"]:
		out["cut_" + field] = look.cut.get(field)
	for field: String in ["moustache", "chin", "cheeks", "neck", "length", "density", "connect"]:
		out["beard_" + field] = look.beard_cut.get(field)
	return out


static func _three(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func _vector(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


## The square of [param photo] that [param one] (_made's) says, [param size] px a side, black past the photo's edge.
static func _crop(photo: Image, one: Dictionary, size: int) -> Image:
	var side: int = roundi(2.0 * PhotoMirror.HALF_SIDE * float(one["unit"]))
	var corner := Vector2i(roundi(float(one["middle"][0]) - 0.5 * side), roundi(float(one["middle"][1]) - 0.5 * side))
	var out := Image.create_empty(side, side, false, Image.FORMAT_RGB8)
	var inside: Rect2i = Rect2i(corner, Vector2i(side, side)).intersection(Rect2i(Vector2i.ZERO, photo.get_size()))
	out.blit_rect(photo, inside, inside.position - corner)
	out.resize(size, size, Image.INTERPOLATE_LANCZOS if side > size else Image.INTERPOLATE_CUBIC)
	return out


func _wear(look: CharacterAppearance) -> void:
	_preview._looks.set_appearance_now(look)
	for player: Node in _preview.find_children("*", "AnimationPlayer", true, false):
		(player as AnimationPlayer).stop()
	for face: Node in _preview.find_children("*", "FaceLife", true, false):
		face.set_process(false)
	var motion: HairMotion = HairMotion.of(_preview)
	if motion != null:
		motion.set_process(false)
	_preview.focus(&"face")


## Holds the figure's face as FaceLife does at rest, less what moves on it.
func _hold(look: CharacterAppearance) -> void:
	var mood: Vector3 = FaceLife.temper_of(look.skin_seed)
	var head: MeshInstance3D = _preview._looks.head_mesh()
	var weights: Dictionary = {&"smile": float(FaceLife.HELD[&"smile"]) + mood.x, &"sad": mood.y, &"angry": mood.z}
	for shape: StringName in weights:
		var index: int = _preview._looks.face_shape_index(shape)
		if index != -1:
			head.set_blend_shape_value(index, weights[shape])


## What the game's reader sees on [param picture]: { "points": its landmarks (px), "classes": per cell of a GRID x GRID grid the class
## most of it is, "colours": PhotoAppearance.measure's (linear) }, {} without a face.
static func _seen(picture: Image) -> Dictionary:
	var detection: Dictionary = FaceFromPhoto.detector().call("Detect", picture, true)
	if not detection.get("found", false):
		return {}
	var points: Array = []
	for p: Vector3 in detection["points"]:
		points.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01)])
	var mask: Image = (detection["mask"] as Image).duplicate()
	mask.resize(GRID, GRID, Image.INTERPOLATE_NEAREST)
	var colours: Dictionary = {}
	var measured: Dictionary = PhotoAppearance.measure(picture, detection)
	for key: String in measured:
		colours[key] = _three(measured[key]) if measured[key] is Vector3 else measured[key]
	return {"points": points, "classes": Array(mask.get_data()), "colours": colours}
