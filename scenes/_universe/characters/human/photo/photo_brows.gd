class_name PhotoBrows
extends RefCounted

## The eyebrows of a front photo (the photo-to-character, no Python): how heavy the band of hairs is at its head (by
## the nose), its body and its tail, measured as the face survey measured FFHQ's (tools/character/face_survey/
## brow_measure.py), then matched to the catalogue's eyebrow style whose own renders measure the nearest
## (STYLE_MASS). Left at the base's, every face read from a photo wore the first style, the heaviest at the head:
## heavier there than nine women in ten (FFHQ, 84 women: 0.109 at their 90th percentile, the style as much).
##
## MediaPipe's brow landmarks only say where a brow is: the band is found again on the pixels. At each station the
## light is read down a line across the brow, from the forehead to the lid; the skin's light under the hairs is
## taken as the line between the forehead's and the lid's, and the brow is how far the light falls under it, summed
## down the line, over the distance between the pupils: what the eye reads as how heavy a brow is, whether a dark
## line or a pale band.

## Upper and lower edge of each brow, from its tail to its head (MediaPipe face mesh).
const BROWS: Array = [
	[[70, 63, 105, 66, 107], [46, 53, 52, 65, 55]],
	[[300, 293, 334, 296, 336], [276, 283, 282, 295, 285]],
]
## Where a brow is read, along it from its head (0) to its tail (1).
const STATIONS: Array[float] = [0.2, 0.5, 0.8]
## Half the length of the line read across the brow, and half the width of the strip averaged along it, in
## distances between the pupils.
const REACH: float = 0.15
const HALF_WIDTH: float = 0.02
## A face smaller than this between the pupils (px) has no brow to read. It was 40: a portrait whose face is 90 px
## high (30 px between the pupils) kept the base's style, the heaviest. On 183 FFHQ photos shrunk to 29 and to 21 px
## between the pupils, the masses still follow the full-size photo's (r = 0.97 and 0.96 at the head, 0.95 at the
## body) and 119 and 120 take the same style, where 144 do at 43 px.
const MIN_PUPILS_PX: float = 18.0
## The catalogue's eyebrow styles as this measure reads them on our own renders (x the head's mass, y the body's,
## z the tail's), on a woman's face and on a man's (a woman's brows are drawn thinner and her brow bone shades them
## less: the same style reads 0.01 to 0.02 lighter): each style drawn on plain faces of 25 and of 62 years, fair skin,
## dark hair, under the creator's light, measure()'s means. To make them again after a change of the brows' assets or
## shading:
##   godot --path . res://tools/character/face_survey/photo_pairs.tscn -- "--plain=f25:1:25:2;m25:0:25:2;f62:1:62:2;m62:0:62:2"
##       --set=<dark hair per name> --sweep=eyebrows:0,1,...,11 --bare --out=<dir>
##   godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --only=brows --list=<fronts.txt> --out=<m.json>
## test_face_photo.gd checks there is one per style.
const STYLE_MASS_FEMALE: Array[Vector3] = [
	Vector3(0.109, 0.077, 0.077), Vector3(0.077, 0.052, 0.055), Vector3(0.097, 0.079, 0.085),
	Vector3(0.096, 0.094, 0.069), Vector3(0.072, 0.102, 0.070), Vector3(0.051, 0.051, 0.040),
	Vector3(0.031, 0.028, 0.056), Vector3(0.085, 0.098, 0.070), Vector3(0.085, 0.023, 0.039),
	Vector3(0.046, 0.055, 0.025), Vector3(0.056, 0.051, 0.046), Vector3(0.075, 0.080, 0.029),
]
const STYLE_MASS_MALE: Array[Vector3] = [
	Vector3(0.127, 0.088, 0.088), Vector3(0.098, 0.063, 0.069), Vector3(0.116, 0.090, 0.097),
	Vector3(0.117, 0.104, 0.083), Vector3(0.088, 0.111, 0.081), Vector3(0.069, 0.063, 0.050),
	Vector3(0.051, 0.041, 0.069), Vector3(0.099, 0.106, 0.079), Vector3(0.101, 0.041, 0.048),
	Vector3(0.065, 0.071, 0.039), Vector3(0.076, 0.071, 0.058), Vector3(0.092, 0.096, 0.040),
]


## The brows of a photo ([param image], FaceDetectNative.Detect's [param detection]): { "head", "body", "tail": the
## band's mass at each station, the two brows' mean (-1 where neither could be read: a fringe over it, no light) },
## {} without a face large enough.
static func measure(image: Image, detection: Dictionary) -> Dictionary:
	if not detection.get("found", false):
		return {}
	var points: PackedVector3Array = detection["points"]
	var pupils: float = Vector2(points[468].x, points[468].y).distance_to(Vector2(points[473].x, points[473].y))
	if pupils < MIN_PUPILS_PX:
		return {}
	var img: Image = image
	if img.is_compressed() or img.get_format() != Image.FORMAT_RGB8:
		img = image.duplicate()
		img.convert(Image.FORMAT_RGB8)
	var sums: Array[float] = [0.0, 0.0, 0.0]
	var counts: Array[int] = [0, 0, 0]
	for brow: Array in BROWS:
		var middle: Array[Vector2] = []  # head to tail: the landmark lists run from the tail
		for k in range((brow[0] as Array).size() - 1, -1, -1):
			var up: Vector3 = points[int(brow[0][k])]
			var low: Vector3 = points[int(brow[1][k])]
			middle.append(Vector2(0.5 * (up.x + low.x), 0.5 * (up.y + low.y)))
		for s in STATIONS.size():
			var mass: float = _mass(img, _along(middle, STATIONS[s]), pupils)
			if mass >= 0.0:
				sums[s] += mass
				counts[s] += 1
	var out: Dictionary = {}
	var names: Array[String] = ["head", "body", "tail"]
	for s in names.size():
		out[names[s]] = sums[s] / counts[s] if counts[s] > 0 else -1.0
	return out


## The catalogue's eyebrow style nearest [param measures] (measure()'s) on a [param female] or male face, by its head
## and its body, those that could be read; -1 when neither could: the brows are then left as they were. The tail is
## left out: real brows thin out towards it (FFHQ: 0.03 to 0.04 at the median) where our tidy styles stay heavy (0.05
## to 0.09), so that with it nearly half the faces took one of the four tufted styles, whose tail is short.
static func style_for(measures: Dictionary, female: bool) -> int:
	var want := Vector2(float(measures.get("head", -1.0)), float(measures.get("body", -1.0)))
	var styles: Array[Vector3] = STYLE_MASS_FEMALE if female else STYLE_MASS_MALE
	var best := -1
	var best_d: float = INF
	for k in mini(styles.size(), CharacterAppearance.choice_count("eyebrows")):
		var d := 0.0
		var read := 0
		for axis in 2:
			if want[axis] >= 0.0:
				d += pow(want[axis] - styles[k][axis], 2.0)
				read += 1
		if read > 0 and d / read < best_d:
			best_d = d / read
			best = k
	return best


## The mass of the band of hairs across [param centre] (px), over [param pupils] (the distance between them, px); -1
## when the line leaves the photo, a fringe hangs over the brow or there is no light.
static func _mass(img: Image, centre: Vector2, pupils: float) -> float:
	var n: int = maxi(int(REACH * pupils * 2.0), 8)
	var half: int = maxi(int(HALF_WIDTH * pupils), 1)
	var x0: int = roundi(centre.x) - half
	var x1: int = roundi(centre.x) + half
	var first: int = roundi(centre.y - REACH * pupils)
	var last: int = roundi(centre.y + REACH * pupils)
	if first < 0 or last >= img.get_height() or x0 < 0 or x1 >= img.get_width():
		return -1.0
	var raw := PackedFloat32Array()
	raw.resize(n)
	for i in n:
		var y: int = roundi(centre.y + lerpf(-REACH, REACH, i / float(n - 1)) * pupils)
		var sum := 0.0
		for x in range(x0, x1 + 1):
			var c: Color = img.get_pixel(x, y).srgb_to_linear()
			sum += 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
		raw[i] = sum / float(x1 - x0 + 1)
	var profile := PackedFloat32Array()
	profile.resize(n)
	for i in n:
		profile[i] = (raw[maxi(i - 1, 0)] + raw[i] + raw[mini(i + 1, n - 1)]) / 3.0
	var k: int = maxi(int(n / 7.0), 1)
	var top: float = _median(profile.slice(0, k))
	var bottom: float = _median(profile.slice(n - k))
	if top < 0.5 * bottom or minf(top, bottom) < 1e-3:
		return -1.0
	var total := 0.0
	for i in range(k, n - k):
		total += clampf(1.0 - profile[i] / lerpf(top, bottom, i / float(n - 1)), 0.0, 1.0)
	return total * 2.0 * REACH / float(n - 1)


## The point at [param share] of a polyline's length.
static func _along(line: Array[Vector2], share: float) -> Vector2:
	var length := 0.0
	for i in line.size() - 1:
		length += line[i].distance_to(line[i + 1])
	var at: float = share * length
	for i in line.size() - 1:
		var segment: float = line[i].distance_to(line[i + 1])
		if at <= segment or i == line.size() - 2:
			return line[i].lerp(line[i + 1], minf(at / maxf(segment, 1e-9), 1.0))
		at -= segment
	return line[line.size() - 1]


static func _median(values: PackedFloat32Array) -> float:
	var sorted: PackedFloat32Array = values.duplicate()
	sorted.sort()
	var n: int = sorted.size()
	var mid: int = n >> 1
	return sorted[mid] if n % 2 == 1 else 0.5 * (sorted[mid - 1] + sorted[mid])
