class_name ShoreCliffRelief
extends RefCounted
## The shore cliffs' terrain layer (Dying Cliffs), the reference of ShoreCliffNative.cs / ShoreCliffShape.cs (ADR 0016):
## the same operations in the same order, so both give the same ground bit for bit (test/unit/test_shore_cliff.gd).
## It is what changes the TERRAIN and its collision, the part every machine must agree on: the offset the 25 m terrain
## takes (Offset), the cells it refines along the lip (NearEdge) and where the scatter lays nothing (KeepOut). Without
## the C# assembly PlanetData.prepare_shores falls back on it: the cliffs' plateau, lip and trench are the same, only
## the fine relief and the wall's own mesh (drawing and fine collision, C# only, as the Dying Mountain massifs') are
## left out.
##
## Same contract as the C#: + − × ÷, floor, sqrt, MountainNoise's integer hash and DmVolcanRelief's sine and smooth
## step only (a one-ulp libm difference between client and server would move the ground).

# PI / 180 and not ShoreCliffShape's literal 0.017453292519943295: GDScript reads that literal 2 ulp off (…9d37 for
# …9d39), and every point of the plane moved by a nanometre; PI / 180 is the C# literal's double exactly.
const _D2R := PI / 180.0
## ShoreCliffShape's constants (keep them equal).
const TRENCH_DEPTH := 320.0
const TRENCH_W := 40.0
const TRENCH_RISE := 50.0
const OUT_AMP := 6.0
const FINE_LAND := 46.0
const _BIG_A := 34.0
const _BIG_B := 23.0
const _GRID_M := 128.0
const _BLOCK_SEGS := 32
## ShoreCliffNative's: the cube index, a line's free end in the band map and the scatter's margin.
const _CELLS_PER_FACE := 1024
const _KEEP_MARGIN := 4.0

var _radius := 1.0
var _lines: Array[Line] = []
var _ready := false
var _index := {}


## One line (ShoreCliffShape), land on its left.
class Line:
	extends RefCounted
	var id := 0
	var cx := 0.0
	var cy := 0.0
	var cz := 0.0
	var ex := 0.0
	var ey := 0.0
	var ez := 0.0
	var nx := 0.0
	var ny := 0.0
	var nz := 0.0
	var radius := 1.0
	var lip := 0.0
	var drop := 0.0
	var land_flat := 0.0
	var land_blend := 0.0
	var sea_flat := 0.0
	var sea_blend := 0.0
	var end_taper := 0.0
	var seed_value := 0
	var x := PackedFloat64Array()
	var y := PackedFloat64Array()
	var s := PackedFloat64Array()
	var length := 0.0
	var min_x := 0.0
	var min_y := 0.0
	var max_x := 0.0
	var max_y := 0.0
	var gx0 := 0.0
	var gy0 := 0.0
	var gnx := 0
	var gny := 0
	var cells := {}
	var bx0 := PackedFloat64Array()
	var by0 := PackedFloat64Array()
	var bx1 := PackedFloat64Array()
	var by1 := PackedFloat64Array()
	var open_start := false
	var open_end := false
	var j1x := 0.0
	var j1y := 0.0
	var j2x := 0.0
	var j2y := 0.0

	func band() -> float:
		return maxf(land_flat + land_blend, sea_flat + sea_blend) + 20.0

	func _init(p_id: int, lon: PackedFloat64Array, lat: PackedFloat64Array, p_radius: float, p_lip: float,
			p_drop: float, p_land_flat: float, p_land_blend: float, p_sea_flat: float, p_sea_blend: float,
			p_end_taper: float, p_seed: int) -> void:
		id = p_id
		radius = p_radius
		lip = p_lip
		drop = maxf(p_drop, 1.0)
		land_flat = p_land_flat
		land_blend = maxf(p_land_blend, 1.0)
		sea_flat = p_sea_flat
		sea_blend = maxf(p_sea_blend, 1.0)
		end_taper = maxf(p_end_taper, 1.0)
		seed_value = p_seed
		var n := lon.size()
		var ux := PackedFloat64Array()
		var uy := PackedFloat64Array()
		var uz := PackedFloat64Array()
		ux.resize(n)
		uy.resize(n)
		uz.resize(n)
		var sx := 0.0
		var sy := 0.0
		var sz := 0.0
		for i in n:
			var u := ShoreCliffRelief.unit(lon[i], lat[i])
			ux[i] = u[0]
			uy[i] = u[1]
			uz[i] = u[2]
			sx += ux[i]
			sy += uy[i]
			sz += uz[i]
		var l := sqrt(sx * sx + sy * sy + sz * sz)
		cx = sx / l
		cy = sy / l
		cz = sz / l
		var le := sqrt(cz * cz + cx * cx)
		if le < 1e-12:
			ex = 1.0
			ey = 0.0
			ez = 0.0
		else:
			ex = cz / le
			ey = 0.0
			ez = -cx / le
		nx = cy * ez - cz * ey
		ny = cz * ex - cx * ez
		nz = cx * ey - cy * ex
		x.resize(n)
		y.resize(n)
		s.resize(n)
		min_x = INF
		min_y = INF
		max_x = -INF
		max_y = -INF
		for i in n:
			x[i] = ((ux[i] - cx) * ex + (uy[i] - cy) * ey + (uz[i] - cz) * ez) * radius
			y[i] = ((ux[i] - cx) * nx + (uy[i] - cy) * ny + (uz[i] - cz) * nz) * radius
			if i > 0:
				var dx := x[i] - x[i - 1]
				var dy := y[i] - y[i - 1]
				s[i] = s[i - 1] + sqrt(dx * dx + dy * dy)
			min_x = minf(min_x, x[i])
			max_x = maxf(max_x, x[i])
			min_y = minf(min_y, y[i])
			max_y = maxf(max_y, y[i])
		length = s[n - 1]
		var b := band()
		min_x -= b
		min_y -= b
		max_x += b
		max_y += b
		gx0 = min_x
		gy0 = min_y
		gnx = int(floor((max_x - min_x) / _GRID_M)) + 1
		gny = int(floor((max_y - min_y) / _GRID_M)) + 1
		@warning_ignore("integer_division")
		var nb := (n - 1 + _BLOCK_SEGS - 1) / _BLOCK_SEGS
		bx0.resize(nb)
		by0.resize(nb)
		bx1.resize(nb)
		by1.resize(nb)
		for k in nb:
			var x0 := INF
			var y0 := INF
			var x1 := -INF
			var y1 := -INF
			for i in range(k * _BLOCK_SEGS, mini((k + 1) * _BLOCK_SEGS, n - 1) + 1):
				x0 = minf(x0, x[i])
				x1 = maxf(x1, x[i])
				y0 = minf(y0, y[i])
				y1 = maxf(y1, y[i])
			bx0[k] = x0 - b
			by0[k] = y0 - b
			bx1[k] = x1 + b
			by1[k] = y1 + b
		var yaw := 6.283185307179586 * MountainNoise.cell(1, 9, 3, seed_value)
		var sc1 := DmVolcanRelief.sincos(yaw)
		var sc2 := DmVolcanRelief.sincos(yaw + 1.2217304763960306)
		j1x = sc1[1]
		j1y = sc1[0]
		j2x = sc2[1]
		j2y = sc2[0]

	func _seg_dist(i: int, px: float, py: float) -> float:
		var ax := x[i]
		var ay := y[i]
		var dx := x[i + 1] - ax
		var dy := y[i + 1] - ay
		var ss := dx * dx + dy * dy
		var t := ((px - ax) * dx + (py - ay) * dy) / ss if ss > 1e-12 else 0.0
		t = 0.0 if t < 0 else (1.0 if t > 1 else t)
		var qx := px - (ax + t * dx)
		var qy := py - (ay + t * dy)
		return sqrt(qx * qx + qy * qy)

	func _seg_normal(i: int) -> Vector2:
		var dx := x[i + 1] - x[i]
		var dy := y[i + 1] - y[i]
		var l := sqrt(dx * dx + dy * dy)
		if l < 1e-9:
			return Vector2.ZERO
		return Vector2(-dy / l, dx / l)

	## ShoreCliffShape.Cell: the segments of grid cell (gx, gy) that can be the nearest for one of its points.
	func _cell(gx: int, gy: int) -> PackedInt32Array:
		var key := gy * gnx + gx
		if cells.has(key):
			return cells[key]
		var cx0 := gx0 + gx * _GRID_M
		var cy0 := gy0 + gy * _GRID_M
		var cx1 := cx0 + _GRID_M
		var cy1 := cy0 + _GRID_M
		var b := band()
		var ccx := cx0 + 0.5 * _GRID_M
		var ccy := cy0 + 0.5 * _GRID_M
		var half := 0.7071067811865476 * _GRID_M
		var n := x.size()
		var order: Array = []
		for k in bx0.size():
			if bx1[k] < cx0 or bx0[k] > cx1 or by1[k] < cy0 or by0[k] > cy1:
				continue
			var ddx := maxf(maxf(bx0[k] + b - ccx, ccx - (bx1[k] - b)), 0.0)
			var ddy := maxf(maxf(by0[k] + b - ccy, ccy - (by1[k] - b)), 0.0)
			order.append([sqrt(ddx * ddx + ddy * ddy), k])
		# C#'s List.Sort is not stable: equal distances keep no order, but the kept segments are sorted below and the
		# break only skips blocks past the best, so any order of equals gives the same cell.
		order.sort_custom(func(u: Array, v: Array) -> bool: return u[0] < v[0])
		var segs := PackedInt32Array()
		var near := PackedFloat64Array()
		var best := INF
		for o: Array in order:
			var dk: float = o[0]
			var k: int = o[1]
			if dk - half > best:
				break
			for i in range(k * _BLOCK_SEGS, mini((k + 1) * _BLOCK_SEGS, n - 1)):
				if maxf(x[i], x[i + 1]) + b < cx0 or minf(x[i], x[i + 1]) - b >= cx1:
					continue
				if maxf(y[i], y[i + 1]) + b < cy0 or minf(y[i], y[i + 1]) - b >= cy1:
					continue
				var x0 := int(floor((minf(x[i], x[i + 1]) - b - gx0) / _GRID_M))
				var x1 := int(floor((maxf(x[i], x[i + 1]) + b - gx0) / _GRID_M))
				var y0 := int(floor((minf(y[i], y[i + 1]) - b - gy0) / _GRID_M))
				var y1 := int(floor((maxf(y[i], y[i + 1]) + b - gy0) / _GRID_M))
				if gx < x0 or gx > x1 or gy < y0 or gy > y1:
					continue
				var far := maxf(maxf(_seg_dist(i, cx0, cy0), _seg_dist(i, cx1, cy0)),
						maxf(_seg_dist(i, cx0, cy1), _seg_dist(i, cx1, cy1)))
				best = minf(best, far)
				segs.append(i)
				near.append(_seg_dist(i, ccx, ccy) - half)
		var keep := PackedInt32Array()
		for q in segs.size():
			if near[q] <= best:
				keep.append(segs[q])
		keep.sort()
		cells[key] = keep
		return keep

	func end_fade(a: float) -> float:
		var d := minf(INF if open_start else a, INF if open_end else length - a)
		return 1.0 if is_inf(d) else DmVolcanRelief.smooth(d / end_taper)

	func faces(dx: float, dy: float, dz: float) -> bool:
		var l := sqrt(dx * dx + dy * dy + dz * dz)
		return (dx * cx + dy * cy + dz * cz) > 0.98 * l

	## (x east, y north) in the line's plane of a direction of the planet (any length).
	func plane(dx: float, dy: float, dz: float) -> Vector2:
		var l := sqrt(dx * dx + dy * dy + dz * dz)
		var ux := dx / l - cx
		var uy := dy / l - cy
		var uz := dz / l - cz
		return Vector2((ux * ex + uy * ey + uz * ez) * radius, (ux * nx + uy * ny + uz * nz) * radius)

	func in_box(px: float, py: float) -> bool:
		return px >= min_x and px <= max_x and py >= min_y and py <= max_y

	## ShoreCliffShape.Nearest: [signed distance (m, + land), taper], or [] out of every band.
	func nearest(px: float, py: float) -> Array:
		if not in_box(px, py):
			return []
		var gx := int(floor((px - gx0) / _GRID_M))
		var gy := int(floor((py - gy0) / _GRID_M))
		if gx < 0 or gy < 0 or gx >= gnx or gy >= gny:
			return []
		var segs := _cell(gx, gy)
		if segs.is_empty():
			return []
		var best := INF
		var bt := 0.0
		var bs := -1
		for i in segs:
			var ax := x[i]
			var ay := y[i]
			var dx := x[i + 1] - ax
			var dy := y[i + 1] - ay
			var ss := dx * dx + dy * dy
			var t := ((px - ax) * dx + (py - ay) * dy) / ss if ss > 1e-12 else 0.0
			t = 0.0 if t < 0 else (1.0 if t > 1 else t)
			var qx := px - (ax + t * dx)
			var qy := py - (ay + t * dy)
			var dd := qx * qx + qy * qy
			if dd < best:
				best = dd
				bs = i
				bt = t
		if bs < 0:
			return []
		var d := sqrt(best)
		if d > band():
			return []
		var nn := _seg_normal(bs)
		var nxl := nn.x
		var nyl := nn.y
		var n := x.size()
		if bt <= 0.0 and bs > 0:
			var m := _seg_normal(bs - 1)
			nxl += m.x
			nyl += m.y
		elif bt >= 1.0 and bs < n - 2:
			var m := _seg_normal(bs + 1)
			nxl += m.x
			nyl += m.y
		var qpx := x[bs] + bt * (x[bs + 1] - x[bs])
		var qpy := y[bs] + bt * (y[bs + 1] - y[bs])
		var side := (px - qpx) * nxl + (py - qpy) * nyl
		var sd := d if side >= 0 else -d
		var a := s[bs] + bt * (s[bs + 1] - s[bs])
		if (bs == 0 and bt <= 0.0) or (bs == n - 2 and bt >= 1.0):
			var along: float
			if bs == 0:
				along = (px - x[0]) * (x[1] - x[0]) + (py - y[0]) * (y[1] - y[0])
			else:
				along = (px - x[n - 1]) * (x[n - 1] - x[n - 2]) + (py - y[n - 1]) * (y[n - 1] - y[n - 2])
			if (bs == 0 and along < 0) or (bs == n - 2 and along > 0):
				return []
		return [sd, end_fade(a)]

	## ShoreCliffShape.Outline: how far (m) the big block at (px, py) moves the lip's outline inland (+).
	func outline(px: float, py: float) -> float:
		var v := (px * j2x + py * j2y) / _BIG_B
		var fv := floorf(v)
		var j := int(fv)
		var sj := j * 0.6180339887498949 + 0 * 0.1373
		var shift := sj - floorf(sj)
		var u := (px * j1x + py * j1y) / _BIG_A + shift
		var fu := floorf(u)
		var i := int(fu)
		var g := MountainNoise.hash_i(i, j, 5, seed_value + 101)
		return -((g & 1023) / 1023.0 - 0.5) * OUT_AMP

	## ShoreCliffShape.TerrainTarget: the height the 25 m terrain takes at (px, py) for the ground h it had there.
	func terrain_target(px: float, py: float, h: float) -> float:
		var nt := nearest(px, py)
		if nt.is_empty() or float(nt[1]) <= 0.0:
			return h
		var sd: float = nt[0]
		var taper: float = nt[1]
		var e := sd + outline(px, py) * taper
		if e >= 0.0:
			var w := 1.0 if sd <= land_flat else 1.0 - DmVolcanRelief.smooth((sd - land_flat) / land_blend)
			return h + w * taper * (lip - h)
		var sp := -e
		var ws := 1.0 if sp <= sea_flat else 1.0 - DmVolcanRelief.smooth((sp - sea_flat) / sea_blend)
		var trench := 1.0 if sp <= TRENCH_W else 1.0 - DmVolcanRelief.smooth((sp - TRENCH_W) / TRENCH_RISE)
		return h + ws * taper * (lip - drop - h) - taper * TRENCH_DEPTH * trench

	func near_edge(dx: float, dy: float, dz: float, reach: float) -> bool:
		var p := plane(dx, dy, dz)
		var nt := nearest(p.x, p.y)
		if nt.is_empty() or float(nt[1]) <= 0.0:
			return false
		return absf(float(nt[0])) <= reach + 0.5 * OUT_AMP + 1.0

	func keep_out(px: float, py: float, inland: float) -> bool:
		var nt := nearest(px, py)
		if nt.is_empty() or float(nt[1]) <= 0.0:
			return false
		return float(nt[0]) + outline(px, py) * float(nt[1]) < FINE_LAND + inland

	func vertex_unit(i: int) -> Array:
		var vx := cx + (ex * x[i] + nx * y[i]) / radius
		var vy := cy + (ey * x[i] + ny * y[i]) / radius
		var vz := cz + (ez * x[i] + nz * y[i]) / radius
		var l := sqrt(vx * vx + vy * vy + vz * vz)
		return [vx / l, vy / l, vz / l]

	func radius_2d() -> float:
		var r := 0.0
		for i in x.size():
			r = maxf(r, x[i] * x[i] + y[i] * y[i])
		return sqrt(r)


## ShoreCliffShape.Unit: the unit direction of (lon, lat) in degrees.
static func unit(lon_deg: float, lat_deg: float) -> Array:
	var so: Array = DmVolcanRelief.sincos(lon_deg * _D2R)
	var sa: Array = DmVolcanRelief.sincos(lat_deg * _D2R)
	return [float(sa[1]) * float(so[1]), float(sa[0]), -float(sa[1]) * float(so[0])]


# The C# API's names (PlanetData calls either object the same way).
# gdlint: disable=function-name
func Configure(radius: float) -> void:
	_radius = radius


## Every line of a shore lines file (the generator's JSON, tests and tools): ShoreCliffNative.AddLinesJson's defaults. Returns
## the number of lines added.
func AddLinesJson(text: String) -> int:
	var doc: Variant = JSON.parse_string(text)
	if not (doc is Dictionary) or not (doc as Dictionary).has("lines"):
		return 0
	var added := 0
	for line: Dictionary in doc["lines"]:
		if not line.has("points"):
			continue
		var pts: Array = line["points"]
		if pts.size() < 2:
			continue
		var lon := PackedFloat64Array()
		var lat := PackedFloat64Array()
		for p: Array in pts:
			lon.append(float(p[0]))
			lat.append(float(p[1]))
		var l := Line.new(int(line.get("id", 0)), lon, lat, _radius, float(line.get("lip_m", 3345.0)),
				float(line.get("drop_m", 200.0)), float(line.get("land_flat_m", 160.0)), float(line.get("land_blend_m", 360.0)),
				float(line.get("sea_flat_m", 140.0)), float(line.get("sea_blend_m", 420.0)),
				float(line.get("end_taper_m", 300.0)), int(line.get("seed", 0)))
		l.open_start = line.get("open_start", false) == true
		l.open_end = line.get("open_end", false) == true
		_lines.append(l)
		added += 1
	return added


## ShoreCliffNative.AddLinesPack: the SHORE_CLIFF block (kind 15, "whole_line_v1") of a modifier pack tile, the
## same bytes read the same way (i32 1e-7 degree, millimetres over 1000.0). Returns the number of lines added.
func AddLinesPack(block: PackedByteArray, count: int, key_sids: PackedInt32Array) -> int:
	if key_sids.size() < 10:
		return 0
	const DEFAULTS_MM: Array[int] = [3345000, 200000, 160000, 360000, 140000, 420000, 300000]
	var added := 0
	var p := 0
	for _r in count:
		if p + 12 > block.size():
			break
		var coverage := block.decode_u8(p + 2)
		var props := block.decode_u8(p + 3)
		var id := block.decode_s32(p + 4)
		var n := block.decode_u16(p + 8)
		p += 12
		var v: Array[int] = DEFAULTS_MM.duplicate()
		v.append_array([0, 0, 0])
		for _q in props:
			if block.decode_u8(p + 2) == 2:
				var slot := key_sids.find(block.decode_u16(p))
				if slot >= 0 and slot < 10:
					v[slot] = block.decode_s32(p + 4)
			p += 8
		if coverage != 1:
			continue
		if p + n * 8 > block.size():
			break
		var lon := PackedFloat64Array()
		var lat := PackedFloat64Array()
		lon.resize(n)
		lat.resize(n)
		for i in n:
			lon[i] = block.decode_s32(p) * 1.0e-7
			lat[i] = block.decode_s32(p + 4) * 1.0e-7
			p += 8
		if n < 2:
			continue
		var l := Line.new(id, lon, lat, _radius, v[0] / 1000.0, v[1] / 1000.0, v[2] / 1000.0, v[3] / 1000.0,
				v[4] / 1000.0, v[5] / 1000.0, v[6] / 1000.0, v[7])
		l.open_start = v[8] != 0
		l.open_end = v[9] != 0
		_lines.append(l)
		added += 1
	return added


## ShoreCliffNative.Finish: the cube index of the lines near each cell.
func Finish() -> void:
	_ready = not _lines.is_empty()
	_index.clear()
	var cells := {}
	var cell_min := _radius * 2.0 / _CELLS_PER_FACE / 3.0
	for i in _lines.size():
		var l := _lines[i]
		var ring := int(ceil((l.band() + 50.0) / cell_min))
		var seen := {}
		var nv := l.x.size()
		var step := maxf(l.length / maxi(nv - 1, 1), 1.0)
		var stride := maxi(1, int(0.5 * cell_min / step))
		var v := 0
		while v < nv:
			var u := l.vertex_unit(v)
			_mark(u[0], u[1], u[2], ring, seen)
			v += stride
		var ue := l.vertex_unit(nv - 1)
		_mark(ue[0], ue[1], ue[2], ring, seen)
		for key: int in seen:
			if not cells.has(key):
				cells[key] = []
			(cells[key] as Array).append(i)
	# Packed arrays are values in GDScript: built as Arrays, then packed once.
	for key: int in cells:
		_index[key] = PackedInt32Array(cells[key])


static func _cell_of(x: float, y: float, z: float) -> Array:
	var ax := absf(x)
	var ay := absf(y)
	var az := absf(z)
	var face: int
	var u: float
	var v: float
	if ax >= ay and ax >= az:
		face = 0 if x > 0 else 1
		u = y / ax
		v = z / ax
	elif ay >= az:
		face = 2 if y > 0 else 3
		u = x / ay
		v = z / ay
	else:
		face = 4 if z > 0 else 5
		u = x / az
		v = y / az
	var iu := clampi(int((u + 1.0) * 0.5 * _CELLS_PER_FACE), 0, _CELLS_PER_FACE - 1)
	var iv := clampi(int((v + 1.0) * 0.5 * _CELLS_PER_FACE), 0, _CELLS_PER_FACE - 1)
	return [face, iu, iv]


static func _key(face: int, iu: int, iv: int) -> int:
	return (face * _CELLS_PER_FACE + iu) * _CELLS_PER_FACE + iv


static func _mark(x: float, y: float, z: float, ring: int, seen: Dictionary) -> void:
	var c := _cell_of(x, y, z)
	for a in range(maxi(int(c[1]) - ring, 0), mini(int(c[1]) + ring, _CELLS_PER_FACE - 1) + 1):
		for b in range(maxi(int(c[2]) - ring, 0), mini(int(c[2]) + ring, _CELLS_PER_FACE - 1) + 1):
			seen[_key(c[0], a, b)] = true


func _near(x: float, y: float, z: float) -> PackedInt32Array:
	var c := _cell_of(x, y, z)
	return _index.get(_key(c[0], c[1], c[2]), PackedInt32Array())


func HasLines() -> bool:
	return _ready


func LineCount() -> int:
	return _lines.size()


## ShoreCliffNative.Offset: what the shore cliffs make of the ground h (m) at unit dir (0 out of every band).
func Offset(dir: Vector3, h: float, _vtx_spacing: float = 0.0) -> float:
	return OffsetD(dir.x, dir.y, dir.z, h)


func OffsetD(dx: float, dy: float, dz: float, h: float) -> float:
	if not _ready:
		return 0.0
	for i in _near(dx, dy, dz):
		var l := _lines[i]
		if not l.faces(dx, dy, dz):
			continue
		var p := l.plane(dx, dy, dz)
		if not l.in_box(p.x, p.y):
			continue
		var t := l.terrain_target(p.x, p.y, h)
		if t != h:
			return t - h
	return 0.0


## ShoreCliffNative.NearEdge: the terrain's cells refined along the lip (CaveRefine).
func NearEdge(dir: Vector3, reach: float) -> bool:
	if not _ready:
		return false
	for i in _near(dir.x, dir.y, dir.z):
		var l := _lines[i]
		if l.faces(dir.x, dir.y, dir.z) and l.near_edge(dir.x, dir.y, dir.z, reach):
			return true
	return false


## ShoreCliffNative.KeepOut: where the scatter lays nothing.
func KeepOut(dir: Vector3, reach: float) -> bool:
	if not _ready:
		return false
	for i in _near(dir.x, dir.y, dir.z):
		var l := _lines[i]
		if not l.faces(dir.x, dir.y, dir.z):
			continue
		var p := l.plane(dir.x, dir.y, dir.z)
		if l.in_box(p.x, p.y) and l.keep_out(p.x, p.y, reach + _KEEP_MARGIN):
			return true
	return false


## ShoreCliffNative.LinesNear: indices of the lines whose band comes within reach (m) of unit dir.
func LinesNear(dir: Vector3, reach: float) -> PackedInt32Array:
	var o := PackedInt32Array()
	for i in _lines.size():
		var l := _lines[i]
		var d := dir.length()
		var cos_a := (dir.x * l.cx + dir.y * l.cy + dir.z * l.cz) / d
		if cos_a <= 0.0:
			continue
		var ang := acos(minf(cos_a, 1.0)) * _radius
		if ang > reach + l.radius_2d() + l.band():
			continue
		var p := l.plane(dir.x, dir.y, dir.z)
		if p.x >= l.min_x - reach and p.x <= l.max_x + reach and p.y >= l.min_y - reach and p.y <= l.max_y + reach:
			o.append(i)
	return o


## The fine relief is C# only (ShoreCliffNative.Fine): none here.
func Fine(_i: int) -> RefCounted:
	return null


func LineId(i: int) -> int:
	return _lines[i].id


func LineSeed(i: int) -> int:
	return _lines[i].seed_value
