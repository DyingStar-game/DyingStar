extends Node

## What the game makes of people told by their sex, age, origins and shape keys, for the tools of this folder: their looks,
## which photo_pairs.tscn draws, and the shape keys their heads are made of.
##
##   godot --headless --path . res://tools/character/real_heads/looks.tscn -- --spec=<people.json> --out=<name>
##   godot --headless --path . res://tools/character/real_heads/looks.tscn -- --random=<first seed>:<count> --out=<name>
##   godot --headless --path . res://tools/character/real_heads/looks.tscn -- --made=<made_0.json> --out=<name>
##
## people.json: {"<name>": {"male": 0..1, "years": 35, "origins": [12 weights], "sliders": {"<key>": weight}}}: a body no slider
## moves but those, weights in their shape keys' units. With "groups", PhotoTraits' seven odds, in the origins' place: the plain body a
## photo of such a person begins with (PhotoTraits.blank). --random: CharacterAppearance.random's people instead. --made: those that
## ../face_survey/photo_likeness.tscn made of photos, to lay their heads beside the people's own.
## Writes <name>_looks.json ({"<name>": "<encoded look>"}), <name>_shapes.json: "people", per name its sex, years, main
## origin, stature, sliders and "weights", every shape key its body is built with; and "sliders", the catalogue's: key, tab, range;
## and <name>_marks.f32, per name in that order: MediaPipe's 478 landmarks on its head (x y z, m, as tall as it stands), their normals.

func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var people: Dictionary = {}
	if args.has("random"):
		var span: PackedStringArray = String(args["random"]).split(":")
		for k in int(span[1]):
			people["r%d" % (int(span[0]) + k)] = CharacterAppearance.random(int(span[0]) + k)
	elif args.has("made"):
		var made: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args["made"]))
		for person: String in made:
			people[person] = CharacterAppearance.decode(made[person]["look"])
	else:
		var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args["spec"]))
		for person: String in spec:
			people[person] = _made(spec[person])
	var sliders: Array = CharacterAppearance.catalogue()["modifiers"]
	var keys: Array = Array(HumanBuilder.prepare().bank.target_names)
	var data: FaceFitData = FaceFitData.load_shared()
	var marks := FileAccess.open(String(args["out"]) + "_marks.f32", FileAccess.WRITE)
	var looks: Dictionary = {}
	var shapes: Dictionary = {}
	for person: String in people:
		var look: CharacterAppearance = people[person]
		looks[person] = look.encode()
		look = CharacterAppearance.decode(looks[person])
		var moved: Dictionary = {}
		for id: int in look.modifiers:
			var key: String = sliders[id]["key"]
			moved[key] = snappedf(look.modifiers[id] * CharacterAppearance.slider_range(key), 1e-4)
		var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
		var weights: Dictionary = {}
		for i in order.targets.size():
			var key: String = String(keys[order.targets[i]])
			weights[key] = float(weights.get(key, 0.0)) + order.weights[i]
		var body: PackedVector3Array = HumanBuilder.prepare().morph(order.targets, order.weights)
		var stature: float = HumanBuilder.stature_of(order, body)
		shapes[person] = {"female": look.is_female(), "years": look.years(), "origin": look.main_origin(),
				"stature": stature, "sliders": moved, "weights": weights}
		for p in data.landmarks(body):
			_store(marks, p * stature)
		for p in data.normals(body):
			_store(marks, p)
	marks.close()
	_write(String(args["out"]) + "_looks.json", looks)
	_write(String(args["out"]) + "_shapes.json", {"people": shapes, "sliders": sliders.map(func(m: Dictionary) -> Dictionary:
			return {"key": m["key"], "tab": m["tab"], "range": CharacterAppearance.slider_range(String(m["key"]))})})
	print("%d people -> %s" % [people.size(), args["out"]])
	get_tree().quit()


func _made(told: Dictionary) -> CharacterAppearance:
	if told.has("groups"):
		return PhotoTraits.blank({"male": told["male"], "years": told["years"], "groups": PackedFloat32Array(told["groups"])})
	var out := CharacterAppearance.new()
	out.macros["gender"] = float(told["male"])
	out.macros["age"] = HumanMacros.age_of(float(told["years"]))
	for i in CharacterAppearance.ORIGINS:
		out.origins[i] = float(told["origins"][i])
	out.skin_tone = out.origin_tone()
	out.wrinkles = CharacterAppearance.wrinkles_at(out.years())
	for key: String in told.get("sliders", {}):
		var stored: float = float(told["sliders"][key]) / CharacterAppearance.slider_range(key)
		out.modifiers[CharacterAppearance.modifier_id(key)] = clampf(stored, -1.0, 1.0)
	out.canonicalise()
	return out


func _store(file: FileAccess, p: Vector3) -> void:
	file.store_float(p.x)
	file.store_float(p.y)
	file.store_float(p.z)


func _write(path: String, what: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(what))
	file.close()
