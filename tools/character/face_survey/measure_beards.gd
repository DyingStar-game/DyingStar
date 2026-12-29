extends Node

## What a beard does to the skin, on a list of photos or of our renders: what stubble_measure.py lays side by side. The segmenter takes
## a beard for the face's skin, so in five zones of the face (moustache, chin, the cheeks beside the mouth, the sideburns, the neck under
## the chin) is measured how much darker and less coloured the pixels are than the upper cheeks', how much finer texture they hold, and
## how many the segmenter calls hair. (The game read a photo's beard from these until 2026-12-26: PhotoLook does, better.) One JSON line
## per photo, written as it goes. Run headless:
##   godot --headless --path . res://tools/character/face_survey/measure_beards.tscn -- --list=<paths.txt> --out=<lines.jsonl>
##
## measure() works on the photo scaled so half the face's height (forehead's top to chin) is UNIT_PX pixels, so the texture means the
## same on a webcam's and on a large photo.

const DETECTOR: String = "res://scenes/_universe/characters/human/native/FaceDetectNative.cs"
const UNIT_PX: float = 150.0
const CLASS_HAIR: int = 1
const CLASS_BODY_SKIN: int = 2
const CLASS_FACE_SKIN: int = 3
const CLASS_OTHERS: int = 5
const ZONES: Array[String] = ["moustache", "chin", "cheeks", "sideburns", "neck"]
## Per zone: the share of its pixels on the face (not background nor clothes), the share the segmenter calls hair,
## the median and 20th percentile lightness (L*) less the upper cheeks', the median a* and b* less theirs, and the
## log of its fine texture (|Laplacian| of L*) over theirs.
const ZONE_FEATURES: Array[String] = ["valid", "hair", "dl50", "dl20", "da", "db", "tex"]
## The face's: the upper cheeks' lightness, chroma and texture, the head hair's lightness (the cheeks' when none
## shows), whether hair shows, the face's size in the photo (log of half its height in pixels).
const FACE_FEATURES: Array[String] = ["ref_l", "ref_chroma", "ref_tex", "hair_l", "hair_seen", "size"]


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var script: Script = NativeScript.load_usable(DETECTOR, ["Detect"])
	if script == null or not args.has("list") or not args.has("out"):
		push_error("needs the C# detector, --list=<paths.txt> and --out=<lines.jsonl>")
		get_tree().quit(1)
		return
	var detector: Object = script.new()
	detector.call("Load", "res://assets/_universe/characters/human/face_models")
	var f := FileAccess.open(args["out"], FileAccess.WRITE)
	f.store_line(JSON.stringify({"names": feature_names()}))
	var count := 0
	for path in FileAccess.get_file_as_string(args["list"]).split("\n", false):
		var image: Image = Image.load_from_file(path.strip_edges())
		if image == null:
			continue
		var detection: Dictionary = detector.call("Detect", image, true)
		var features: PackedFloat32Array = measure(image, detection)
		var turn: float = FaceFit.turn(detection["points"]) if detection.get("found", false) else 0.0
		f.store_line(JSON.stringify({"path": path.strip_edges(), "f": Array(features), "turn": turn}))
		f.flush()
		count += 1
	f.close()
	print("MEASURED %d photos -> %s" % [count, args["out"]])
	get_tree().quit()


## The names of measure()'s numbers, in order.
static func feature_names() -> PackedStringArray:
	var out := PackedStringArray()
	for zone in ZONES:
		for f in ZONE_FEATURES:
			out.append("%s_%s" % [zone, f])
	for f in FACE_FEATURES:
		out.append(f)
	return out


## The beard's measures of a front photo ([param image], FaceDetectNative.Detect's [param detection] with its
## mask), in feature_names() order; empty without a face.
static func measure(image: Image, detection: Dictionary) -> PackedFloat32Array:
	if not detection.get("found", false) or detection.get("mask", null) == null:
		return PackedFloat32Array()
	var points: PackedVector3Array = detection["points"]
	var p := func(i: int) -> Vector2: return Vector2(points[i].x, points[i].y)
	var unit: float = 0.5 * (p.call(10) as Vector2).distance_to(p.call(152))
	if unit < 20.0:
		return PackedFloat32Array()
	var across: Vector2 = 0.5 * ((p.call(291) as Vector2) - (p.call(61) as Vector2))
	var down: Vector2 = ((p.call(152) as Vector2) - (p.call(1) as Vector2)).normalized()
	var m0: Vector2 = (p.call(2) as Vector2).lerp(p.call(0), 0.5)
	var c0: Vector2 = (p.call(17) as Vector2).lerp(p.call(152), 0.5)
	var n0: Vector2 = (p.call(152) as Vector2) + down * 0.3 * unit
	var nose: Vector2 = p.call(1)
	# Each zone: its discs' centres (photo pixels), their radius (units), the mask's classes it counts.
	var skin: Array[int] = [CLASS_HAIR, CLASS_FACE_SKIN, CLASS_OTHERS]
	var zones: Array = [
		[[m0, m0 + across * 0.55, m0 - across * 0.55], 0.07, skin],
		[[c0, c0 + across * 0.5, c0 - across * 0.5], 0.09, skin],
		[[(p.call(61) as Vector2).lerp(p.call(172), 0.5), (p.call(291) as Vector2).lerp(p.call(397), 0.5),
				(p.call(61) as Vector2).lerp(p.call(150), 0.5), (p.call(291) as Vector2).lerp(p.call(379), 0.5)], 0.09, skin],
		[[(p.call(93) as Vector2).lerp(nose, 0.12), (p.call(323) as Vector2).lerp(nose, 0.12),
				(p.call(132) as Vector2).lerp(nose, 0.12), (p.call(361) as Vector2).lerp(nose, 0.12)], 0.08, skin],
		[[n0, n0 + across * 0.6, n0 - across * 0.6], 0.1, [CLASS_HAIR, CLASS_BODY_SKIN, CLASS_FACE_SKIN, CLASS_OTHERS]],
	]
	var reference: Array = [[(p.call(468) as Vector2).lerp(p.call(61), 0.4), (p.call(473) as Vector2).lerp(p.call(291), 0.4)], 0.08,
			[CLASS_FACE_SKIN]]
	# The face's crop, scaled to UNIT_PX.
	var bounds := Rect2(p.call(10), Vector2.ZERO)
	for pt in points:
		bounds = bounds.expand(Vector2(pt.x, pt.y))
	bounds = bounds.expand(n0 + down * 0.15 * unit).grow(0.1 * unit)
	var crop: Rect2i = Rect2i(bounds).intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	if crop.size.x < 16 or crop.size.y < 16:
		return PackedFloat32Array()
	var scale: float = UNIT_PX / unit
	var size := Vector2i(maxi(int(crop.size.x * scale), 8), maxi(int(crop.size.y * scale), 8))
	var img: Image = image.get_region(crop)
	img.convert(Image.FORMAT_RGB8)
	img.resize(size.x, size.y, Image.INTERPOLATE_CUBIC)
	var mask: Image = (detection["mask"] as Image).get_region(crop)
	mask.resize(size.x, size.y, Image.INTERPOLATE_NEAREST)
	var origin := Vector2(crop.position)
	var rgb: PackedByteArray = img.get_data()
	var classes: PackedByteArray = mask.get_data()
	var w: int = size.x
	var h: int = size.y
	var lut := PackedFloat32Array()
	lut.resize(256)
	for i in 256:
		var s: float = i / 255.0
		lut[i] = s / 12.92 if s <= 0.04045 else pow((s + 0.055) / 1.055, 2.4)
	var lightness := PackedFloat32Array()
	lightness.resize(w * h)
	for i in w * h:
		var y: float = 0.2126 * lut[rgb[i * 3]] + 0.7152 * lut[rgb[i * 3 + 1]] + 0.0722 * lut[rgb[i * 3 + 2]]
		lightness[i] = 116.0 * pow(y, 1.0 / 3.0) - 16.0 if y > 0.008856 else 903.3 * y
	var stats := func(zone: Array) -> Dictionary:
		return _zone(zone, origin, scale, unit, w, h, rgb, classes, lightness, lut)
	var ref: Dictionary = stats.call(reference)
	if int(ref["count"]) < 20:
		return PackedFloat32Array()
	var out := PackedFloat32Array()
	for zone: Array in zones:
		var z: Dictionary = stats.call(zone)
		if int(z["count"]) < 10:
			for f in ZONE_FEATURES:
				out.append(0.0)
			continue
		out.append(z["valid"])
		out.append(z["hair"])
		out.append(float(z["l50"]) - float(ref["l50"]))
		out.append(float(z["l20"]) - float(ref["l50"]))
		out.append(float(z["a"]) - float(ref["a"]))
		out.append(float(z["b"]) - float(ref["b"]))
		out.append(log(maxf(float(z["tex"]), 1e-3) / maxf(float(ref["tex"]), 1e-3)))
	var hair := PackedFloat32Array()
	for i in range(0, w * h, 3):
		if classes[i] == CLASS_HAIR:
			hair.append(lightness[i])
	hair.sort()
	var seen: bool = hair.size() >= 50
	out.append(ref["l50"])
	out.append(Vector2(float(ref["a"]), float(ref["b"])).length())
	out.append(log(maxf(float(ref["tex"]), 1e-3)))
	out.append(hair[hair.size() / 2] if seen else float(ref["l50"]))
	out.append(1.0 if seen else 0.0)
	out.append(log(unit))
	return out


## A zone's numbers: { "count" (pixels counted), "valid", "hair", "l50", "l20", "a", "b", "tex" }.
static func _zone(zone: Array, origin: Vector2, scale: float, unit: float, w: int, h: int, rgb: PackedByteArray,
		classes: PackedByteArray, lightness: PackedFloat32Array, lut: PackedFloat32Array) -> Dictionary:
	var allowed: Array = zone[2]
	var radius: float = float(zone[1]) * unit * scale
	var seen := {}
	var total := 0
	var hair := 0
	var ls := PackedFloat32Array()
	var a_values := PackedFloat32Array()
	var b_values := PackedFloat32Array()
	var tex := 0.0
	for centre_photo: Vector2 in zone[0]:
		var centre: Vector2 = (centre_photo - origin) * scale
		var x0: int = maxi(int(centre.x - radius), 1)
		var x1: int = mini(int(centre.x + radius) + 1, w - 1)
		var y0: int = maxi(int(centre.y - radius), 1)
		var y1: int = mini(int(centre.y + radius) + 1, h - 1)
		for y in range(y0, y1):
			for x in range(x0, x1):
				var i: int = y * w + x
				if seen.has(i) or Vector2(x, y).distance_squared_to(centre) > radius * radius:
					continue
				seen[i] = true
				total += 1
				var cls: int = classes[i]
				if not allowed.has(cls):
					continue
				if cls == CLASS_HAIR or cls == CLASS_OTHERS:
					hair += 1
				ls.append(lightness[i])
				var lab: Vector3 = PhotoAppearance.lab_of(Vector3(lut[rgb[i * 3]], lut[rgb[i * 3 + 1]], lut[rgb[i * 3 + 2]]))
				a_values.append(lab.y)
				b_values.append(lab.z)
				tex += absf(4.0 * lightness[i] - lightness[i - 1] - lightness[i + 1] - lightness[i - w] - lightness[i + w])
	var n: int = ls.size()
	if n == 0:
		return {"count": 0}
	ls.sort()
	a_values.sort()
	b_values.sort()
	return {
		"count": n, "valid": float(n) / maxi(total, 1), "hair": float(hair) / n, "l50": ls[n / 2], "l20": ls[n / 5],
		"a": a_values[n / 2], "b": b_values[n / 2], "tex": tex / n,
	}
