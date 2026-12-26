extends Node

## The photo-to-character's face shape against the NoW benchmark's 3D scans (now.is.tue.mpg.de: real people,
## photographed with a phone from several sides, each with a neutral scan). Two modes, run headless:
##
##   godot --headless --path . res://tools/character/face_survey/eval_now.tscn -- --model --out=<dir>
## writes, per base body (a man's and a woman's, the default ones), our head's face as eval_now.py needs it to make
## any face from its sliders: model_<base>.json (the face's vertices and triangles, the shape keys, the 7 NoW
## landmarks as MediaPipe's on our head, "mediapipe": all 478 of them) and model_<base>.f32 (the vertices' rest
## positions, then per key their moves at weight 1; m, x y z float32).
##
##   godot ... -- --heads --root=<iphone_pictures> --list=<imagepathsvalidation.txt> --out=<dir> [--part=0/1]
## makes each person's character from their neutral photos as the creator does (FaceFromPhoto.make: their sex, age and
## origins read, nothing else told): <person>_front.f32 from the least turned one alone, <person>_sides.f32 with the most
## turned each way too, <person>_mean.f32 the mean face of people like them, before any landmark. Each is the vertices of
## model_<base>'s face, in its order (mm). heads_<part>.json: per person, the photos and the sex read. eval_now.py tells how
## far they are from the scans. With --mirror, on a screen (not --headless), each character is then looked at and put right
## (PhotoMirror): the faces written are the ones players get, not what the photos' landmarks alone gave.

const BASES: Array[String] = ["default_male", "default_female"]
## NoW's 7 landmarks (its annotations.png: an eye's outer and inner corners, the other's inner and outer, the
## nose's bottom, the mouth's corners) as MediaPipe's; which side comes first eval_now.py tells by the fit.
const NOW_LANDMARKS: Array[int] = [33, 133, 362, 263, 2, 61, 291]
## The turn (FaceFit.turn) of a side photo as the creator asks for one, about 45 degrees.
const SIDE_TURN: float = 0.57

## Where the characters are drawn to be put right (--mirror); null: they are left as they are first made.
var _preview: CreatorPreview = null


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if not args.has("out"):
		push_error("needs --out=<dir> and --model or --heads")
		get_tree().quit(1)
		return
	DirAccess.make_dir_recursive_absolute(args["out"])
	if args.has("model"):
		var extra: PackedStringArray = String(args.get("extra-keys", "")).split(",", false)  # sliders to try beyond FaceFit's
		for base in BASES:
			_export_model(CharacterAppearance.preset(base), String(args["out"]).path_join("model_" + base), extra)
	if args.has("mirror"):
		_preview = (load("res://ui/character_creator/creator_preview.gd") as GDScript).new()
		_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(_preview)
		await get_tree().process_frame
	if args.has("heads"):
		await _heads(args)
	get_tree().quit()


func _export_model(look: CharacterAppearance, stem: String, extra: PackedStringArray = PackedStringArray()) -> void:
	var morph: HumanMorph = HumanBuilder.prepare()
	var bank: HumanBank = morph.bank
	var data: FaceFitData = FaceFitData.load_shared()
	var plain: CharacterAppearance = look.duplicate_appearance()
	plain.modifiers = {}
	var order: HumanBuilder.Order = HumanBuilder.order_for(plain, false)
	var points: PackedVector3Array = morph.morph(order.targets, order.weights)
	var stature: float = HumanBuilder.stature_of(HumanBuilder.order_for(look, false))
	var local: Dictionary = {}
	var vertices: Array[int] = []
	var triangles: Array[int] = _face(bank, local, vertices)
	var landmarks: Array = []
	for i: int in NOW_LANDMARKS:
		var corner: Array = []
		for j in 3:
			var compact: int = data.vertices[i * 3 + j]
			if not local.has(compact):
				local[compact] = vertices.size()
				vertices.append(compact)
			corner.append([local[compact], data.bary[i * 3 + j]])
		landmarks.append(corner)
	var mediapipe: Array = []  # all 478 landmarks, as the 7 above
	for i in FaceFitData.LANDMARKS:
		var corner: Array = []
		for j in 3:
			var compact: int = data.vertices[i * 3 + j]
			if not local.has(compact):
				local[compact] = vertices.size()
				vertices.append(compact)
			corner.append([local[compact], data.bary[i * 3 + j]])
		mediapipe.append(corner)
	var keys: Array[String] = []
	var blob := PackedFloat32Array()
	for v in vertices:
		var p: Vector3 = points[v] * stature
		blob.append_array([p.x, p.y, p.z])
	var all_keys: Array[String] = FaceFit.keys()
	for key in extra:
		if not all_keys.has(key):
			all_keys.append(key)
	for key in all_keys:
		var slot: int = bank.target_index(key)
		if slot == -1 or FaceFit.is_expression(key):
			continue
		var moved: PackedVector3Array = morph.with_target(points, slot, 1.0)
		for v in vertices:
			var d: Vector3 = (moved[v] - points[v]) * stature
			blob.append_array([d.x, d.y, d.z])
		keys.append(key)
	var f := FileAccess.open(stem + ".f32", FileAccess.WRITE)
	f.store_buffer(blob.to_byte_array())
	f.close()
	var info := {"vertices": vertices.size(), "triangles": triangles, "keys": keys, "landmarks": landmarks, "mediapipe": mediapipe,
			"stature": stature,
			"ranges": keys.map(func(k: String) -> float: return CharacterAppearance.slider_range(k))}
	f = FileAccess.open(stem + ".json", FileAccess.WRITE)
	f.store_string(JSON.stringify(info))
	f.close()
	print("MODEL %s: %d vertices, %d triangles, %d keys" % [stem, vertices.size(), triangles.size() / 3, keys.size()])


## The face zone's triangles, over compact vertices numbered in the order they come in: [param vertices], and [param local] the
## place of each.
static func _face(bank: HumanBank, local: Dictionary, vertices: Array[int]) -> Array[int]:
	var triangles: Array[int] = []
	var z: int = bank.zone_names.find("Face")
	for t in range(bank.zone_index_ptr[z], bank.zone_index_ptr[z + 1]):
		var compact: int = bank.body_vertex[bank.zone_vertex_ptr[z] + bank.body_index[t]]
		if not local.has(compact):
			local[compact] = vertices.size()
			vertices.append(compact)
		triangles.append(local[compact])
	return triangles


func _heads(args: Dictionary) -> void:
	if not FaceFromPhoto.available():
		push_error("needs the C# detector and solver")
		return
	var people: Dictionary = {}
	for line in FileAccess.get_file_as_string(args["list"]).split("\n", false):
		if line.contains("multiview_neutral"):
			var person: String = line.strip_edges().split("/")[0]
			if not people.has(person):
				people[person] = []
			people[person].append(line.strip_edges())
	var vertices: Array[int] = []
	_face(HumanBuilder.prepare().bank, {}, vertices)
	var part: PackedStringArray = String(args.get("part", "0/1")).split("/")
	var report: Dictionary = {}
	var names: Array = people.keys()
	for k in names.size():
		if k % int(part[1]) != int(part[0]):
			continue
		var stem: String = String(args["out"]).path_join(names[k])
		var used: Dictionary = _chosen(String(args["root"]), people[names[k]])
		if used.is_empty():
			continue
		var front: Dictionary = FaceFromPhoto.make([used["front"][1]] as Array[Image])
		_write_face(await _put_right(front), vertices, stem + "_front.f32")
		_write_face(FaceFit.faceless(front["seen"]["base"]), vertices, stem + "_mean.f32")
		if used.has("left") and used.has("right"):
			var sides: Dictionary = FaceFromPhoto.make([used["front"][1], used["left"][1], used["right"][1]] as Array[Image])
			_write_face(await _put_right(sides), vertices, stem + "_sides.f32")
		report[names[k]] = {"female": (front["look"] as CharacterAppearance).is_female(), "years": front["traits"]["years"]}
		for side: String in used:
			report[names[k]][side] = used[side][0]
		print("HEAD %s %s" % [names[k], report[names[k]]])
	var f := FileAccess.open(String(args["out"]).path_join("heads_%s.json" % part[0]), FileAccess.WRITE)
	f.store_string(JSON.stringify(report))
	f.close()


## The character [param made] (FaceFromPhoto.make()'s) once the creator has put it right; as it was made without --mirror.
func _put_right(made: Dictionary) -> CharacterAppearance:
	if _preview == null:
		return made["look"]
	var mirror := PhotoMirror.new(made)
	for i in mirror.rounds + 1:
		var from: Dictionary = mirror.view()
		var picture: Image = await _preview.tried(mirror.look(), from, PhotoMirror.SIZE)
		if i < mirror.rounds:
			mirror.put_right(picture, from)
		else:
			mirror.settle(picture, from)
	return mirror.look()


## The photos of one person the creator would be given, of [param paths] under [param root]: { "front": [path, Image] the least turned,
## "left", "right": the nearest SIDE_TURN each way, those there are }; {} without a face.
static func _chosen(root: String, paths: Array) -> Dictionary:
	var out: Dictionary = {}
	var off: Dictionary = {}
	for path: String in paths:
		var image: Image = Image.load_from_file(root.path_join(path))
		if image == null:
			continue
		var longest: int = maxi(image.get_width(), image.get_height())
		if longest > 1280:  # as the creator's dialog shrinks them
			var scale: float = 1280.0 / longest
			image.resize(int(image.get_width() * scale), int(image.get_height() * scale), Image.INTERPOLATE_LANCZOS)
		var detection: Dictionary = FaceFromPhoto.detector().call("Detect", image, false)
		if not detection.get("found", false):
			continue
		var turn: float = FaceFit.turn(detection["points"])
		if not off.has("front") or absf(turn) < off["front"]:
			out["front"] = [path, image]
			off["front"] = absf(turn)
		var side: String = "left" if turn < 0.0 else "right"
		var usable: bool = absf(turn) >= FacePhotoCheck.MIN_SIDE_TURN and absf(turn) <= PhotoHair.MAX_TURN * 1.6
		if usable and (not off.has(side) or absf(absf(turn) - SIDE_TURN) < off[side]):
			out[side] = [path, image]
			off[side] = absf(absf(turn) - SIDE_TURN)
	return out


## The face of [param look] at rest ([param vertices] of its body, mm) to [param path].
static func _write_face(look: CharacterAppearance, vertices: Array[int], path: String) -> void:
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var points: PackedVector3Array = HumanBuilder.prepare().morph(order.targets, order.weights)
	var mm: float = HumanBuilder.stature_of(order) * 1000.0
	var blob := PackedFloat32Array()
	for v in vertices:
		blob.append_array([points[v].x * mm, points[v].y * mm, points[v].z * mm])
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(blob.to_byte_array())
	f.close()
