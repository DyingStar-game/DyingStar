class_name PhotoBrows
extends RefCounted

## The eyebrows of a front photo (the photo-to-character, no Python): how heavy the band of hairs is at its head (by
## the nose), its body and its tail, measured as the face survey measured FFHQ's (tools/character/face_survey/
## brow_measure.py), and how dark it is against the skin, then matched to the catalogue's eyebrow style and to the
## shade whose own renders measure the nearest (STYLE_MASS, STYLE_DEPTH, SHADE_*: look_for). Left at the base's,
## every face read from a photo wore the first style, the heaviest at the head: heavier there than nine women in ten
## (FFHQ, 84 women: 0.109 at their 90th percentile, the style as much).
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
## The share of a line's rows, the darkest, whose mean is the band's depth: one row alone is a single hair's shadow.
const DEPTH_ROWS: float = 0.12
## A face smaller than this between the pupils (px) has no brow to read. It was 40: a portrait whose face is 90 px
## high (30 px between the pupils) kept the base's style, the heaviest. On 183 FFHQ photos shrunk to 29 and to 21 px
## between the pupils, the masses still follow the full-size photo's (r = 0.97 and 0.96 at the head, 0.95 at the
## body) and 119 and 120 take the same style, where 144 do at 43 px.
const MIN_PUPILS_PX: float = 18.0
## The catalogue's eyebrow styles as this measure reads them on our own renders (x the head's mass, y the body's,
## z the tail's), on a woman's face and on a man's (a woman's brows are drawn thinner and her brow bone shades them
## less), and how deep each reads (STYLE_DEPTH: a sparse style shows the skin between its hairs): each style drawn on
## plain faces of 25 and of 62 years, fair skin, dark hair (eumelanin 0.9), under the creator's light, measure()'s
## means. To make them again after a change of the brows' assets or shading (2026-12-14: the skin's and the creator's
## light had changed; a woman's first style read 0.109 at the head before, 0.090 now):
##   godot --path . res://tools/character/face_survey/photo_pairs.tscn -- "--plain=f25:1:25:2;m25:0:25:2;f62:1:62:2;m62:0:62:2"
##       --set=<dark hair per name> --sweep=eyebrows:0,1,...,11 --bare --size=1024 --view=0.40 --lift=-0.03 --out=<dir>
##   godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --only=brows --list=<fronts.txt> --out=<m.json>
## test_face_photo.gd checks there is one per style.
const STYLE_MASS_FEMALE: Array[Vector3] = [
	Vector3(0.090, 0.075, 0.069), Vector3(0.053, 0.045, 0.050), Vector3(0.077, 0.073, 0.077),
	Vector3(0.080, 0.093, 0.062), Vector3(0.050, 0.096, 0.063), Vector3(0.034, 0.046, 0.035),
	Vector3(0.011, 0.020, 0.046), Vector3(0.065, 0.094, 0.063), Vector3(0.067, 0.019, 0.026),
	Vector3(0.023, 0.050, 0.021), Vector3(0.033, 0.047, 0.036), Vector3(0.057, 0.077, 0.022),
]
const STYLE_MASS_MALE: Array[Vector3] = [
	Vector3(0.106, 0.085, 0.077), Vector3(0.069, 0.055, 0.063), Vector3(0.089, 0.084, 0.084),
	Vector3(0.090, 0.102, 0.072), Vector3(0.066, 0.105, 0.076), Vector3(0.038, 0.058, 0.046),
	Vector3(0.017, 0.027, 0.058), Vector3(0.090, 0.100, 0.072), Vector3(0.073, 0.030, 0.031),
	Vector3(0.032, 0.059, 0.034), Vector3(0.041, 0.061, 0.045), Vector3(0.071, 0.092, 0.031),
]
const STYLE_DEPTH_FEMALE: Array[float] = [0.84, 0.63, 0.80, 0.86, 0.77, 0.62, 0.29, 0.77, 0.52, 0.48, 0.56, 0.79]
const STYLE_DEPTH_MALE: Array[float] = [0.89, 0.72, 0.85, 0.87, 0.82, 0.69, 0.37, 0.85, 0.62, 0.57, 0.65, 0.83]
## What a brow of each shade keeps of a dark one's depth and of its mass (CharacterAppearance.brow_shade 1 ..
## BROW_SHADES; 1 = the tables' dark hair): the styles 0 and 3 drawn in every shade on the faces of 25 years, over
## the same at the tables' hair (the same commands, --sweep=brow_shade:1,...,15). Under FIRST_SHADE a brow is as
## light as the skin and reads as nothing, or as its own shadow: those shades are not read.
const SHADE_DEPTH: Array[float] = [0.33, 0.15, 0.14, 0.27, 0.42, 0.54, 0.65, 0.74, 0.82, 0.88, 0.93, 0.96, 0.99, 1.01, 1.01]
const SHADE_MASS: Array[float] = [0.26, 0.06, 0.08, 0.21, 0.36, 0.49, 0.61, 0.72, 0.80, 0.88, 0.92, 0.96, 0.98, 1.01, 1.01]
const FIRST_SHADE: int = 3
## What a mass and a depth are read to (their weight in look_for(), one over each squared): the spread of the same
## style from one face to the next.
const MASS_SPREAD: float = 0.015
const DEPTH_SPREAD: float = 0.08
## The brows keep the hair's colour unless a shade of their own reads this much nearer the photo (in those spreads,
## squared, a measure): of 166 FFHQ faces of light skin, 2 in 5 then take their own, nearly all darker than the hair,
## by 4 shades at the median -- a blonde's brown brows, which drawn in her hair's colour were white.
const OWN_SHADE_GAIN: float = 1.5


## The brows of a photo ([param image], FaceDetectNative.Detect's [param detection]): { "head", "body", "tail": the
## band's mass at each station, the two brows' mean (-1 where neither could be read: a fringe over it, no light),
## "depth": how far the light falls at the band's darkest, 0 (the skin's) .. 1 (black), the mean of the head's and the
## body's (-1 when neither was read): the brows' colour against the skin's, where the mass is their colour times their
## height }, {} without a face large enough.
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
	var depth := Vector2.ZERO  # the sum, how many
	for brow: Array in BROWS:
		var middle: Array[Vector2] = []  # head to tail: the landmark lists run from the tail
		for k in range((brow[0] as Array).size() - 1, -1, -1):
			var up: Vector3 = points[int(brow[0][k])]
			var low: Vector3 = points[int(brow[1][k])]
			middle.append(Vector2(0.5 * (up.x + low.x), 0.5 * (up.y + low.y)))
		for s in STATIONS.size():
			var read: Vector2 = _mass(img, _along(middle, STATIONS[s]), pupils)
			if read.x >= 0.0:
				sums[s] += read.x
				counts[s] += 1
				if s < 2:
					depth += Vector2(read.y, 1.0)
	var out: Dictionary = {}
	var names: Array[String] = ["head", "body", "tail"]
	for s in names.size():
		out[names[s]] = sums[s] / counts[s] if counts[s] > 0 else -1.0
	out["depth"] = depth.x / depth.y if depth.y > 0.0 else -1.0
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


## The eyebrows nearest [param measures] (measure()'s) on a [param female] or male face whose hair is of
## [param hair_eumelanin]: { "style": the catalogue's (-1 when the brows were not read), "shade":
## CharacterAppearance.brow_shade (0: the hair's colour) }. Style and shade are told together, a pale band being
## a heavy brow of a light shade or a thin dark one: each style's mass and depth at each shade (the tables above)
## against the photo's. Without a depth, style_for()'s style and the hair's colour.
static func look_for(measures: Dictionary, female: bool, hair_eumelanin: float) -> Dictionary:
	var depth: float = float(measures.get("depth", -1.0))
	var want := Vector2(float(measures.get("head", -1.0)), float(measures.get("body", -1.0)))
	if depth < 0.0 or (want.x < 0.0 and want.y < 0.0):
		return {"style": style_for(measures, female), "shade": 0}
	var masses: Array[Vector3] = STYLE_MASS_FEMALE if female else STYLE_MASS_MALE
	var depths: Array[float] = STYLE_DEPTH_FEMALE if female else STYLE_DEPTH_MALE
	var best := Vector3(INF, -1.0, 0.0)  # the gap, the style, the shade
	var own := Vector3(INF, -1.0, 0.0)
	for k in mini(masses.size(), CharacterAppearance.choice_count("eyebrows")):
		for shade: int in [0] + range(FIRST_SHADE, CharacterAppearance.BROW_SHADES + 1):
			var at: float = 1.0 + (CharacterAppearance.BROW_SHADES - 1) * hair_eumelanin if shade == 0 else float(shade)
			var d: float = pow((depth - depths[k] * _share(SHADE_DEPTH, at)) / DEPTH_SPREAD, 2.0)
			var read := 1
			for axis in 2:
				if want[axis] >= 0.0:
					d += pow((want[axis] - masses[k][axis] * _share(SHADE_MASS, at)) / MASS_SPREAD, 2.0)
					read += 1
			d /= read
			if d < best.x:
				best = Vector3(d, k, shade)
			if shade == 0 and d < own.x:
				own = Vector3(d, k, 0.0)
	var pick: Vector3 = own if own.x <= best.x + OWN_SHADE_GAIN else best
	return {"style": int(pick.y), "shade": int(pick.z)}


## A shade table's value at [param shade] (1 .. BROW_SHADES, between two shades too), none under FIRST_SHADE.
static func _share(table: Array[float], shade: float) -> float:
	var at: float = clampf(shade, float(FIRST_SHADE), float(table.size()))
	var i: int = int(at)
	return lerpf(table[i - 1], table[mini(i, table.size() - 1)], at - i)


## The mass of the band of hairs across [param centre] (px), over [param pupils] (the distance between them, px), and how
## far the light falls at its darkest (y: DEPTH_ROWS of the line's rows, their mean); x = -1 when the line leaves the
## photo, a fringe hangs over the brow or there is no light.
static func _mass(img: Image, centre: Vector2, pupils: float) -> Vector2:
	var n: int = maxi(int(REACH * pupils * 2.0), 8)
	var half: int = maxi(int(HALF_WIDTH * pupils), 1)
	var x0: int = roundi(centre.x) - half
	var x1: int = roundi(centre.x) + half
	var first: int = roundi(centre.y - REACH * pupils)
	var last: int = roundi(centre.y + REACH * pupils)
	if first < 0 or last >= img.get_height() or x0 < 0 or x1 >= img.get_width():
		return Vector2(-1.0, 0.0)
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
		return Vector2(-1.0, 0.0)
	var total := 0.0
	var falls := PackedFloat32Array()
	for i in range(k, n - k):
		var fall: float = clampf(1.0 - profile[i] / lerpf(top, bottom, i / float(n - 1)), 0.0, 1.0)
		total += fall
		falls.append(fall)
	falls.sort()
	var deepest: int = clampi(roundi(falls.size() * DEPTH_ROWS), 1, falls.size())
	var deep := 0.0
	for i in deepest:
		deep += falls[falls.size() - 1 - i]
	return Vector2(total * 2.0 * REACH / float(n - 1), deep / deepest)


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
