extends Node

## Measures photos as the game's photo-to-character does (FaceDetectNative, PhotoAppearance.measure,
## FacePhotoCheck.measure) and writes the numbers, what its network reads ("traits": PhotoTraits.read) and the colours
## they give ("estimate": PhotoLook.colours_of, PhotoAppearance.estimate), to check it on real photos. Run headless:
##   godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --list=<paths.txt> --out=<measures.json>
##       [--only=brows|hair|cuts]
## --only=brows writes the eyebrows' measures alone (PhotoBrows.measure, where their hairs run, "line": PhotoBrows.line, null where they are
## not read, and the ones they give a dark-haired woman and man, "female" and "male": PhotoBrows.look_for): fast, the face is not segmented.
## What PhotoBrows' tables are made with, on our renders (STYLE_MASS_* and brow_lines.py's), and what hair_stats.py learns the brows people
## have from.
## --only=hair writes the hair's shape alone (PhotoHair.measure, as "hair_shape"), without the colours, which take most of
## the time: what pack_hair_library.py makes the hair library with, on our renders of its cuts.
## --only=cuts reads no photo: --list is a file --only=hair wrote, and each of its heads gets the cut of the library that
## measures nearest it ("cut" a woman's and "cut_man" a man's, whose hidden hair is taken short: HairCut bytes in hex,
## PhotoHair.match_cut then curl_for; "shaven": less hair than BALD_AMOUNT, no cut). What hair_stats.py learns the cuts
## people wear from; the game itself reads a photo's cut otherwise (PhotoLook, PhotoHairFit).

const DETECTOR: String = "res://scenes/_universe/characters/human/native/FaceDetectNative.cs"
## --only=brows: how dark the hair is taken to be (CharacterAppearance.hair_eumelanin).
const DARK_HAIR: float = 0.9
## Less hair than this (PhotoHair.measure's "amount", in units of the eyes' spacing squared) is a shaven head.
const BALD_AMOUNT: float = 0.3


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if args.get("only", "") == "cuts" and args.has("list") and args.has("out"):
		_write_cuts(args["list"], args["out"])
		get_tree().quit()
		return
	var script: Script = NativeScript.load_usable(DETECTOR, ["Detect"])
	if script == null or not args.has("list") or not args.has("out"):
		push_error("needs the C# detector, --list=<paths.txt> and --out=<measures.json>")
		get_tree().quit(1)
		return
	var detector: Object = script.new()
	detector.call("Load", "res://assets/_universe/characters/human/face_models")
	var out: Array = []
	var paths: PackedStringArray = FileAccess.get_file_as_string(args["list"]).split("\n", false)
	for path in paths:
		var image: Image = Image.load_from_file(path.strip_edges())
		if image == null:
			continue
		if args.get("only", "") == "brows":
			var found: Dictionary = detector.call("Detect", image, false)
			var brows: Dictionary = PhotoBrows.measure(image, found)
			var line: Array = Array(PhotoBrows.line(image, found)).map(func(v: float) -> Variant: return null if is_nan(v) else v)
			out.append({"path": path.strip_edges(), "brows": brows, "line": line, "female": PhotoBrows.look_for(brows, true, DARK_HAIR),
					"male": PhotoBrows.look_for(brows, false, DARK_HAIR)})
			continue
		var detection: Dictionary = detector.call("Detect", image, true)
		if args.get("only", "") == "hair":
			out.append({"path": path.strip_edges(), "hair_shape": PhotoHair.measure(image, detection, detector)})
			continue
		var colours: Dictionary = PhotoAppearance.measure(image, detection)
		var traits: Dictionary = PhotoTraits.read(image, detection, detector)
		var told: bool = traits.has("look")
		var estimate: Dictionary = PhotoLook.colours_of(traits["look"], traits["hair"][&"grey"]) if told else {}
		var groups: PackedFloat32Array = traits["groups"] if told else PackedFloat32Array()
		estimate.merge(PhotoAppearance.estimate(colours, float(estimate.get(&"skin_tone", 0.0)), groups))
		var entry: Dictionary = {"path": path.strip_edges(), "check": FacePhotoCheck.measure(image, detection), "traits": traits,
				"estimate": estimate}
		for key: String in colours:
			var v: Variant = colours[key]
			entry[key] = [v.x, v.y, v.z] if v is Vector3 else v
		entry["hair_shape"] = PhotoHair.measure(image, detection, detector)
		out.append(entry)
	var f := FileAccess.open(args["out"], FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	print("MEASURED %d photos -> %s" % [out.size(), args["out"]])
	get_tree().quit()


## The cut the game gives each head of [param measures] (a file --only=hair wrote) from its one photo, written to
## [param out].
func _write_cuts(measures: String, out: String) -> void:
	var heads: Variant = JSON.parse_string(FileAccess.get_file_as_string(measures))
	var written: Array = []
	for head: Dictionary in (heads as Array if heads is Array else []):
		var shape: Dictionary = head.get("hair_shape", {})
		if shape.is_empty():
			continue
		var entry: Dictionary = {"path": head["path"], "hair_shape": shape}
		entry["shaven"] = float(shape.get("amount", 1.0)) < BALD_AMOUNT
		var views: Array[Dictionary] = [shape]
		# The reader's two answers, a woman's ("cut") and a man's ("cut_man": what the photo hides is short).
		for key: String in [] if entry["shaven"] else ["cut", "cut_man"]:
			var cut: HairCut = PhotoHair.match_cut(views, key == "cut_man")
			if cut != null:
				cut.curl = PhotoHair.curl_for(cut.curl, views)
				entry[key] = cut.to_bytes().hex_encode()
		written.append(entry)
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string(JSON.stringify(written))
	f.close()
	print("CUTS of %d heads -> %s" % [written.size(), out])
