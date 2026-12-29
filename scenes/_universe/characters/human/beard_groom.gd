class_name BeardGroom
extends RefCounted

## Grows a beard from its settings (BeardCut) on the face (HairHead's beard zones), in the game: strands rooted where it
## is worn and lying the way FFHQ's beards do (WAY), and from them short hairs riding the skin -- they move with the
## face's expressions -- as the HumanAssetData that HumanBuilder takes. A stubble is strands alone: from farther than a
## HairPortrait is drawn, it is the skin's shade, and so is what shows of the skin through a longer beard
## (human_skin_detail.gdshaderinc, by zone_amounts). Deterministic; made once per distinct beard, cached.

## Strands of a beard that covers every zone, of middling density (0.5): the guides of its HairPortrait.
const GUIDES: int = 1500
## Points of a strand.
const POINTS: int = 13
## The hairs of the mesh: around each of its first strands (this share of them) CHILDREN hairs of MESH_POINTS points, laid
## side by side within CHILD_SPREAD (m).
const MESH_SHARE: float = 0.36
const CHILDREN: int = 4
const MESH_POINTS: int = 5
const CHILD_SPREAD: float = 0.0014
const CAPACITY: int = 16
## How thick a beard grows in each zone (BeardCut.ZONES order: moustache, chin, cheeks, neck), times its cut's coverage
## there. FFHQ's full beards are as dark on the lip (0.72 of a clean-shaven man's light taken), the chin (0.68) and the
## low cheeks (0.68).
const ZONE_THICKNESS := Vector4(1.0, 1.0, 0.9, 0.7)
## Levels of detail of the hairs (error in m, share kept).
const LODS: Array = [0.004, 0.5, 0.010, 0.25, 0.025, 0.125]

## Which way a beard's hairs lie, deg from straight down towards the outside of the face, seen from the front: read on the
## fine detail of 935 bearded men of FFHQ laid on the neutral head. Rows every WAY_STEP.y (m) down from WAY_FROM.y,
## columns every WAY_STEP.x outwards from WAY_FROM.x. (On the lips and past the jaw's edge, what is beside.)
const WAY_FROM := Vector2(0.002, 1.585)
const WAY_STEP := Vector2(0.006, 0.005)
const WAY_COLUMNS: int = 11
const WAY: Array[int] = [
	12, 19, 32, 36, 35, 35, 33, 30, 16, 14, 7,
	12, 15, 18, 26, 26, 27, 27, 30, 17, 15, 6,
	10, 10, 8, 17, 23, 24, 27, 28, 16, 13, 8,
	4, 4, 5, 11, 17, 23, 26, 21, 13, 13, 5,
	4, 4, 6, 12, 18, 20, 20, 18, 13, 14, 4,
	5, 10, 16, 24, 30, 23, 19, 19, 17, 9, 3,
	6, 14, 24, 32, 37, 28, 17, 18, 16, 6, 2,
	6, 17, 24, 39, 43, 37, 24, 19, 15, 5, 2,
	7, 24, 33, 40, 44, 43, 30, 20, 14, 4, 2,
	10, 29, 37, 41, 44, 39, 32, 24, 12, 4, 2,
	8, 23, 32, 36, 39, 36, 28, 18, 9, 3, 2,
	4, 12, 16, 22, 25, 21, 16, 10, 6, 3, 2,
	2, 4, 8, 11, 12, 11, 9, 7, 4, 2, 2,
	0, 0, 2, 4, 6, 6, 6, 5, 3, 2, 2]
## A moustache let grow is combed aside: this much more (deg), from this hair length to that (m) -- all of it from
## MOUSTACHE_ASIDE_AT (m) off the middle on: under the septum it falls straight to the lip.
const MOUSTACHE_ASIDE: float = 16.0
const MOUSTACHE_ASIDE_FROM := Vector2(0.008, 0.02)
const MOUSTACHE_ASIDE_AT: float = 0.022
## How much each hair goes its own way, beside the way they all lie.
const OWN_WAY: float = 0.4
## How far a hair leans out of the skin it leaves (deg): a stubble's, a longer beard's; and under the jaw, where it hangs.
const LEAN := Vector2(38.0, 24.0)
const LEAN_UNDER: float = 58.0
## How far off the skin (m) a hair lies at least past its root, and how much farther the outermost one does, as a share of
## its length and at most: a beard of 2 cm stands some 6 mm off the jaw.
const CLEAR: float = 0.0004
const STANDS_OFF: float = 0.3
const STANDS_OFF_MOST: float = 0.014
## Hair length over the chin's, by where it is rooted: up the sideburns, at the cheek line, on the lip and under the jaw
## (and the longest a moustache's is, m), in the tuft under the lip: a beard is trimmed shorter there.
const LENGTH_SIDEBURN: float = 0.35
const LENGTH_TUFT: float = 0.45
const LENGTH_CHEEK: float = 0.6
const LENGTH_LIP: float = 0.75
const LENGTH_LIP_MOST: float = 0.024
const LENGTH_NECK: float = 0.6
## A curl's length along the hair (m) at the least curl and at the most, and how far aside it goes (m).
const CURL_LENGTH := Vector2(0.026, 0.0075)
const CURL_REACH: float = 0.0021

## A moustache is trimmed along the lip: over the mouth (this far each side of the face's middle, m) the hairs rooted above
## the lip end at its edge, LIP_OVERHANG (m) over it at most. Grown their whole length, they lay across the lips like
## straw. The edge, as the skin's texture has it: its height in the middle (m), less this times x2 (beard_zones.py
## UPPER_LIP). A hair cut shorter than HAIR_MIN (m) does not grow.
const MOUTH_HALF: float = 0.027
const LIP_EDGE := Vector2(1.5725, 16.0)
const LIP_OVERHANG: float = 0.001
const HAIR_MIN: float = 0.0012


## What one beard's settings grow into.
class Grown:
	extends RefCounted
	## Its strands on the neutral head, POINTS points each, straight or in curls: a HairPortrait's guides. Any first share
	## of them covers the whole beard.
	var strands := PackedVector3Array()
	## Per strand, as HumanAssetData.color: R = 1, G = a random value, B = its layer (1 = the outermost), A = the beard's
	## density at its root.
	var colours := PackedColorArray()
	## Per strand, the three beard vertices (HairHead.beard_vertex) of the triangle it is rooted in, and their weights.
	var roots := PackedInt32Array()
	var weights := PackedVector3Array()
	## The share of the beard's skin it covers, 0..1, each part as much as it is thick there.
	var covers: float = 0.0
	## The hairs of the head's mesh; null for a stubble, or a beard that covers nothing.
	var hairs: HumanAssetData = null


static var _cache: Dictionary = {}  # beard key -> Grown
static var _order: Array[String] = []
static var _mutex := Mutex.new()

var _head: HairHead
var _rng := RandomNumberGenerator.new()
var _normals := PackedVector3Array()  # per strand, the skin's at its root


## The mesh assets of [param cut]: its hairs, or none (a stubble). Made on first use (any thread).
static func assets_for(cut: BeardCut) -> Array[HumanAssetData]:
	var out: Array[HumanAssetData] = []
	var grown: Grown = grown_for(cut)
	if grown.hairs != null:
		out.append(grown.hairs)
	return out


## What [param cut] grows into, made on first use (any thread).
static func grown_for(cut: BeardCut) -> Grown:
	var key: String = cut.key()
	_mutex.lock()
	var found: Grown = _cache.get(key)
	if found != null:
		_order.erase(key)
		_order.append(key)
		_mutex.unlock()
		return found
	_mutex.unlock()
	var made: Grown = BeardGroom.new(HairHead.shared()).grow(cut)
	_mutex.lock()
	if _cache.has(key):
		made = _cache[key]
	else:
		_cache[key] = made
		_order.append(key)
		while _order.size() > CAPACITY:
			_cache.erase(_order.pop_front())
	_mutex.unlock()
	return made


func _init(head: HairHead) -> void:
	_head = head


## How much of each zone [param cut] wears, and how thick (BeardCut.ZONES order), 0..1: the skin shader's beard_zones.
static func zone_amounts(cut: BeardCut) -> Vector4:
	return Vector4(cut.moustache, cut.chin, cut.cheeks, cut.neck) * ZONE_THICKNESS


## How thick a beard is where its zones are [param zones], 0..1 (the skin shader's beard_at, HairPortraitNative.Thick).
## Beside the mouth, in both the moustache's and the chin's, is what joins them ([param connect]).
static func thickness(zones: Vector4, amounts: Vector4, connect: float) -> float:
	var both: float = minf(zones.x, zones.y)
	return clampf((zones.x - both) * amounts.x + (zones.y - both) * amounts.y + both * connect * maxf(amounts.x, amounts.y)
			+ zones.z * amounts.z + zones.w * amounts.w, 0.0, 1.0)


func grow(cut: BeardCut) -> Grown:
	_rng.seed = hash(cut.key())
	_normals.clear()
	var out := Grown.new()
	_grow_strands(cut, out)
	if not cut.is_stubble() and not _normals.is_empty():
		out.hairs = _mesh_of(cut, out)
	return out


## The zones at [param uv] of the face's square: HairHead.beard_map, between its texels.
func _zones_at(uv: Vector2) -> Vector4:
	var at: Vector2 = uv * HairHead.BEARD_MAP_SIDE - Vector2(0.5, 0.5)
	var x: int = clampi(floori(at.x), 0, HairHead.BEARD_MAP_SIDE - 2)
	var y: int = clampi(floori(at.y), 0, HairHead.BEARD_MAP_SIDE - 2)
	var f := Vector2(clampf(at.x - x, 0.0, 1.0), clampf(at.y - y, 0.0, 1.0))
	var i: int = (y * HairHead.BEARD_MAP_SIDE + x) * 4
	var under: int = i + HairHead.BEARD_MAP_SIDE * 4
	var out := Vector4()
	for z in 4:
		out[z] = lerpf(lerpf(_head.beard_map[i + z], _head.beard_map[i + 4 + z], f.x),
				lerpf(_head.beard_map[under + z], _head.beard_map[under + 4 + z], f.x), f.y) / 255.0
	return out


## The way (unit, along the skin) a hair of the beard lies at [param p] of the neutral face, whose normal there is
## [param normal]. [param aside]: how much more towards the outside a moustache is combed (deg).
static func way_at(p: Vector3, normal: Vector3, aside: float = 0.0) -> Vector3:
	var side: float = 1.0 if p.x >= 0.0 else -1.0
	var x: float = (absf(p.x) - WAY_FROM.x) / WAY_STEP.x
	var y: float = clampf((WAY_FROM.y - p.y) / WAY_STEP.y, 0.0, WAY.size() / WAY_COLUMNS - 1.001)
	var middle: float = clampf(x + 1.0, 0.0, 1.0)  # straight down in the very middle
	x = clampf(x, 0.0, WAY_COLUMNS - 1.001)
	var at: int = int(y) * WAY_COLUMNS + int(x)
	var angle: float = lerpf(lerpf(WAY[at], WAY[at + 1], fmod(x, 1.0)),
			lerpf(WAY[at + WAY_COLUMNS], WAY[at + WAY_COLUMNS + 1], fmod(x, 1.0)), fmod(y, 1.0))
	angle = deg_to_rad((angle + aside * smoothstep(1.566, 1.572, p.y) * smoothstep(0.0, MOUSTACHE_ASIDE_AT, absf(p.x))) * middle)
	# As seen from the front: along the skin, what goes out goes back.
	var seen := Vector3(side * sin(angle), -cos(angle), 0.0)
	seen.z = -(seen.x * normal.x + seen.y * normal.y) / maxf(normal.z, 0.45)
	var along: Vector3 = seen.slide(normal)
	# Under the jaw, down is off the skin: they grow forwards there.
	var under: float = smoothstep(0.45, 0.85, -normal.y)
	if under > 0.0:
		along = along.normalized().lerp(Vector3(side * 0.2, -0.2, 1.0).slide(normal).normalized(), under)
	return along.normalized()


## How long a hair rooted at [param p] is, over the beard's (HairPortrait's cut is 1).
static func _length_at(p: Vector3, normal: Vector3, hair: float, on_lip: bool) -> float:
	if on_lip:
		return minf(LENGTH_LIP, LENGTH_LIP_MOST / hair)
	var up: float = lerpf(1.0, LENGTH_CHEEK, smoothstep(1.535, 1.585, p.y))
	up = lerpf(up, LENGTH_SIDEBURN, smoothstep(1.59, 1.625, p.y))
	up = lerpf(up, LENGTH_TUFT, smoothstep(1.532, 1.541, p.y) * smoothstep(1.56, 1.555, p.y) * smoothstep(0.022, 0.012, absf(p.x)))
	var under: float = smoothstep(0.35, 0.8, -normal.y) * smoothstep(0.05, 0.02, p.z)
	return lerpf(up, LENGTH_NECK, under)


func _grow_strands(cut: BeardCut, out: Grown) -> void:
	var amounts: Vector4 = zone_amounts(cut)
	var index: PackedInt32Array = _head.beard_shell_index
	var tri_count: int = index.size() / 3
	var dense := PackedFloat32Array()  # per vertex, what its triangles are drawn by: never less than their inside's
	dense.resize(_head.beard_vertex.size())
	for v in dense.size():
		dense[v] = thickness(Vector4(_head.beard_zones[v * 4], _head.beard_zones[v * 4 + 1], _head.beard_zones[v * 4 + 2],
				_head.beard_zones[v * 4 + 3]), amounts, cut.connect)
	var cumulative := PackedFloat64Array()
	cumulative.resize(tri_count)
	var total: float = 0.0
	var whole: float = 0.0
	for t in tri_count:
		var v0: int = _head.beard_shell_vertex[index[t * 3]]
		var v1: int = _head.beard_shell_vertex[index[t * 3 + 1]]
		var v2: int = _head.beard_shell_vertex[index[t * 3 + 2]]
		var a: Vector3 = _head.beard_position[v0]
		var area: float = (_head.beard_position[v1] - a).cross(_head.beard_position[v2] - a).length()
		var most: float = maxf(dense[v0], maxf(dense[v1], dense[v2]))
		total += area * most
		whole += area
		cumulative[t] = total
	if total <= 0.0:
		return
	var hair: float = cut.hair_length()
	var lean: float = deg_to_rad(lerpf(LEAN.x, LEAN.y, smoothstep(0.003, 0.012, hair)))
	var stands_off: float = minf(hair * STANDS_OFF, STANDS_OFF_MOST)
	var aside: float = MOUSTACHE_ASIDE * smoothstep(MOUSTACHE_ASIDE_FROM.x, MOUSTACHE_ASIDE_FROM.y, hair)
	var count: int = roundi(GUIDES * total / whole * lerpf(0.7, 1.3, cut.density))
	var strand := PackedVector3Array()
	strand.resize(POINTS)
	var tried: int = 0  # strands drawn where the beard grows
	for s in count:
		# (By the golden ratio: any first share of them is spread over the whole beard.)
		var t: int = mini(cumulative.bsearch(fposmod(s * 0.6180339887498949 + 0.5, 1.0) * total), tri_count - 1)
		var r1: float = sqrt(_rng.randf())
		var r2: float = _rng.randf()
		var bary := Vector3(1.0 - r1, r1 * (1.0 - r2), r1 * r2)
		var layer: float = _rng.randf()
		var chance: float = _rng.randf()
		var varied: float = _rng.randf_range(0.72, 1.08)
		var i0: int = _head.beard_shell_vertex[index[t * 3]]
		var i1: int = _head.beard_shell_vertex[index[t * 3 + 1]]
		var i2: int = _head.beard_shell_vertex[index[t * 3 + 2]]
		var uv: Vector2 = _head.beard_shell_uv[index[t * 3]] * bary.x + _head.beard_shell_uv[index[t * 3 + 1]] * bary.y \
				+ _head.beard_shell_uv[index[t * 3 + 2]] * bary.z
		var zones: Vector4 = _zones_at(uv)
		var density: float = thickness(zones, amounts, cut.connect)
		if chance * maxf(dense[i0], maxf(dense[i1], dense[i2])) >= density:
			continue
		tried += 1
		var root: Vector3 = _head.beard_position[i0] * bary.x + _head.beard_position[i1] * bary.y + _head.beard_position[i2] * bary.z
		var normal: Vector3 = (_head.beard_normal[i0] * bary.x + _head.beard_normal[i1] * bary.y + _head.beard_normal[i2] * bary.z).normalized()
		var on_lip: bool = zones.x > 0.5 and zones.y < 0.5
		# Where a beard thins out, at its edges, its hairs are shorter too.
		var length: float = hair * _length_at(root, normal, hair, on_lip) * varied * lerpf(0.45, 1.0, smoothstep(0.0, 0.7, density))
		if not _grow_strand(strand, root, normal, length, lean, stands_off * layer, aside, cut):
			continue
		if cut.curl > 0.0:
			_curl(strand, cut.curl)
		for p in strand:
			out.strands.append(p)
		out.colours.append(Color(1.0, _rng.randf(), layer, density))
		out.roots.append_array([i0, i1, i2])
		out.weights.append(bary)
		_normals.append(normal)
	out.covers = total / whole * (float(tried) / maxi(count, 1))


## One strand of [param length] (m) from [param root], into [param strand]; false when it does not grow.
func _grow_strand(strand: PackedVector3Array, root: Vector3, normal: Vector3, length: float, lean: float, off: float, aside: float,
		cut: BeardCut) -> bool:
	var step: float = length / (POINTS - 1)
	var way: Vector3 = way_at(root, normal, aside)
	var under: float = smoothstep(0.35, 0.8, -normal.y)
	lean = lerpf(lean, deg_to_rad(LEAN_UNDER), under)
	var direction: Vector3 = way * cos(lean) + normal * sin(lean)
	var point: Vector3 = root
	strand[0] = root
	var above: float = _above_lip(root)
	var trimmed: bool = absf(root.x) < MOUTH_HALF and above > 0.0
	# Each hair a little its own way, bent as it grew.
	var own: Vector3 = Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()) * OWN_WAY
	var grown: int = POINTS
	for k in range(1, POINTS):
		var t: float = float(k) / (POINTS - 1)
		# A long beard hangs; its bottom gathers to a point, or stays square.
		var hang: float = smoothstep(0.03, 0.1, length) * t
		var gather := Vector3.ZERO
		if cut.shape == BeardCut.Shape.POINTED:
			gather = Vector3(-point.x * 12.0, -0.3, 0.0) * hang
		elif cut.shape == BeardCut.Shape.SQUARE:
			gather = Vector3(0.0, -0.6, 0.0) * hang
		direction = (direction * 2.0 + way * 0.5 * (1.0 - under) + own * 0.35 + Vector3.DOWN * maxf(hang, 0.4 * under) + gather).normalized()
		var before: Vector3 = point
		point += direction * step
		var s: Array = _head.surface(point)
		var outward: Vector3 = s[1]
		var clear: float = (CLEAR + off * smoothstep(0.0, 0.7, t)) * minf(k * step / 0.003, 1.0)
		if float(s[0]) < clear:
			point += outward * (clear - float(s[0]))
		direction = (point - before).normalized()
		if k % 3 == 0:
			way = way_at(point, outward, aside)
		strand[k] = point
		if trimmed and grown == POINTS:
			var now: float = _above_lip(point)
			if now <= 0.0:
				strand[k] = before.lerp(point, above / (above - now))
				grown = k + 1
				break
			above = now
	return grown == POINTS or _respaced(strand, grown)


## How far (m) [param p] is above where a moustache's hair ends over the mouth (the lip's edge less LIP_OVERHANG); past
## the mouth's corners a hair goes on down, whatever its height.
static func _above_lip(p: Vector3) -> float:
	return 1.0 if absf(p.x) >= MOUTH_HALF else p.y - (LIP_EDGE.x - LIP_EDGE.y * p.x * p.x - LIP_OVERHANG)


## The first [param points] points of [param strand] spread evenly over all of its; false when it is shorter than HAIR_MIN.
static func _respaced(strand: PackedVector3Array, points: int) -> bool:
	var from: PackedVector3Array = strand.slice(0, points)
	var total: float = 0.0
	for k in range(1, points):
		total += from[k].distance_to(from[k - 1])
	if total < HAIR_MIN:
		return false
	var k: int = 1
	var before: float = 0.0
	for i in strand.size():
		var want: float = total * i / (strand.size() - 1)
		while k < points - 1 and before + from[k].distance_to(from[k - 1]) < want:
			before += from[k].distance_to(from[k - 1])
			k += 1
		strand[i] = from[k - 1].lerp(from[k], clampf((want - before) / maxf(from[k].distance_to(from[k - 1]), 1e-9), 0.0, 1.0))
	return true


## [param strand] in curls, [param curl] 0..1 strong: more and tighter turns, wider ones, the root where it is.
func _curl(strand: PackedVector3Array, curl: float) -> void:
	var length: float = 0.0
	for k in range(1, POINTS):
		length += strand[k].distance_to(strand[k - 1])
	var turns: float = length / lerpf(CURL_LENGTH.x, CURL_LENGTH.y, curl) * _rng.randf_range(0.8, 1.25)
	# (No more turns than its points can draw.)
	turns = minf(turns, (POINTS - 1) / 5.0)
	var phase: float = _rng.randf() * TAU
	var reach: float = minf(CURL_REACH * lerpf(0.35, 1.0, curl), length * 0.14)
	var along: Vector3 = (strand[1] - strand[0]).normalized()
	var aside: Vector3 = along.cross(Vector3.RIGHT if absf(along.x) < 0.9 else Vector3.UP).normalized()
	for k in range(1, POINTS):
		var t: float = float(k) / (POINTS - 1)
		along = (strand[mini(k + 1, POINTS - 1)] - strand[k - 1]).normalized()
		aside = aside.slide(along).normalized()
		var angle: float = phase + t * turns * TAU
		var goes: Vector3 = aside * (cos(angle) - cos(phase) * (1.0 - t)) + along.cross(aside) * (sin(angle) - sin(phase) * (1.0 - t))
		strand[k] += goes * reach * minf(t * 3.0, 1.0)


## The skin's own bones and weights at beard vertices [param at] (positions in HairHead.beard_vertex), blended by
## [param share]: [4 bones, 4 weights]. Under the jaw and down the neck the skin follows the neck's bones too: a
## beard hung on the head alone parted from it there as soon as the head turned -- bare patches with torn edges
## from the ear down.
func _skin_weights(at: PackedInt32Array, share: PackedFloat32Array) -> Array:
	var bank: HumanBank = HumanMorph.shared().bank
	var sum: Dictionary = {}  # bone -> weight
	for i in at.size():
		var compact: int = _head.beard_vertex[at[i]]
		for k in 4:
			var w: float = bank.skin_weights[compact * 4 + k] * share[i]
			if w > 0.0:
				var bone: int = bank.skin_bones[compact * 4 + k]
				sum[bone] = float(sum.get(bone, 0.0)) + w
	var bones: Array = sum.keys()
	bones.sort_custom(func(a: int, b: int) -> bool: return float(sum[a]) > float(sum[b]) or (sum[a] == sum[b] and a < b))
	bones.resize(mini(bones.size(), 4))
	var total: float = 0.0
	for bone: int in bones:
		total += float(sum[bone])
	var out_bones := PackedByteArray([0, 0, 0, 0])
	var out_weights := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	if total <= 0.0:
		return [PackedByteArray([_head.head_bone, 0, 0, 0]), PackedFloat32Array([1.0, 0.0, 0.0, 0.0])]
	for k in bones.size():
		out_bones[k] = bones[k]
		out_weights[k] = float(sum[bones[k]]) / total
	return [out_bones, out_weights]


## The hairs of the head's mesh, as strips riding the skin: CHILDREN around each of the first strands, two vertices per
## point, every vertex tied to its root's triangle. The first of every strand's hairs come first, then the second...: any
## first share of the hairs covers the whole beard (the levels of detail, the shader's lod_by_point).
func _mesh_of(cut: BeardCut, grown: Grown) -> HumanAssetData:
	var asset := HumanAssetData.new()
	asset.kind = &"beard"
	asset.id = StringName("beard_" + cut.key())
	asset.gender = &"male"
	asset.style = &"hairs"
	asset.scale_pairs = PackedInt32Array([-1, -1, -1, -1, -1, -1])
	asset.scale_ref = PackedFloat32Array([1.0, 1.0, 1.0])
	var strands: int = ceili(_normals.size() * MESH_SHARE)
	var skins: Array = []
	for s in strands:
		var bary: Vector3 = grown.weights[s]
		skins.append(_skin_weights(grown.roots.slice(s * 3, s * 3 + 3), PackedFloat32Array([bary.x, bary.y, bary.z])))
	for child in CHILDREN:
		for s in strands:
			var compact := PackedInt32Array()
			for k in 3:
				compact.append(_head.beard_vertex[grown.roots[s * 3 + k]])
			var bary: Vector3 = grown.weights[s]
			var root: Vector3 = grown.strands[s * POINTS]
			var shift := Vector3.ZERO if child == 0 \
					else Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).slide(_normals[s]) * CHILD_SPREAD
			var spread: float = _rng.randf_range(0.6, 1.8)
			var ident: float = _rng.randf()
			var colour: Color = grown.colours[s]
			var first: int = asset.vertex.size()
			var arc: float = 0.0
			var before: Vector3 = root + shift
			for k in MESH_POINTS:
				var t: float = float(k) / (MESH_POINTS - 1)
				var at: int = s * POINTS + roundi(t * (POINTS - 1))
				var p: Vector3 = grown.strands[at] + shift * lerpf(1.0, spread, t)
				arc += p.distance_to(before)
				before = p
				var along: Vector3 = (grown.strands[mini(at + 1, (s + 1) * POINTS - 1)] - grown.strands[maxi(at - 1, s * POINTS)]).normalized()
				for side in 2:
					asset.refs.append_array(compact)
					asset.weights.append_array([bary.x, bary.y, bary.z])
					asset.offsets.append(p - root)
					asset.vertex.append(asset.vertex.size())
					asset.uv.append(Vector2(side, t))
					asset.tangent.append_array([along.x, along.y, along.z, 1.0])
					asset.normal_fixed.append(_normals[s])
					asset.bones.append_array(skins[s][0])  # a hair is stiff: all of it follows the skin at its root
					asset.bone_weights.append_array(skins[s][1])
					asset.color.append(Color(clampf(arc / cut.reach(), 0.0, 1.0), ident, colour.b, colour.a))
			for k in MESH_POINTS - 1:
				var b: int = first + k * 2
				asset.index.append_array([b, b + 2, b + 1, b + 1, b + 2, b + 3])
	asset.lods = PackedFloat32Array(LODS)
	return asset
