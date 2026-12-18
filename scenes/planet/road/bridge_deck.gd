@tool
class_name BridgeDeck
## Builds the mesh and the collision of a bridge from a [BridgePlan], FOLLOWING
## THE ROAD CENTERLINE in plan and its two rims in profile.
##
## The previous implementation instanced a straight module and oriented it with
## a single Basis taken from the rim-to-rim chord, so a bridge over a curved
## road cut the corner and its ends drifted off the tarmac. Here the deck is
## extruded from the same polyline the ribbon is extruded from — every original
## centerline vertex is a station — so it cannot diverge from the road by more
## than the sagitta of one [member BridgeProfile.deck_segment_m] segment.
##
## ── Winding ────────────────────────────────────────────────────────────
## Triangles are emitted in Godot's CLOCKWISE-front convention BY CONSTRUCTION:
## the geometric normal (v1-v0)x(v2-v0) points INTO the solid. That is not a
## rendering detail — the NPC navmesh bake parses collision bodies through a
## pipeline that expects CW-front input and silently bakes ZERO polygons for
## outward-wound faces, which would seal NPCs off the deck while raycasts hit it
## fine (see PlanetTerrain._make_chunk_collision_body for the same problem on
## terrain chunks). Shading normals are supplied separately and point outward.
##
## ── Coordinates ────────────────────────────────────────────────────────
## Everything is emitted LOCAL to a single origin near the crossing, snapped to
## float32. Jolt's narrowphase runs in float32 relative to a body's origin even
## in a double build, so a shape whose vertices carry planet-scale coordinates
## has an ULP of about half a metre. The bridge body is placed at `origin` and
## its geometry never exceeds a few hundred metres from it.

## Two stations closer than this along the road are the same station.
const STATION_EPS_M := 0.01

## How far the underside of a ramp is pushed below the terrain, so the wedge
## merges into the ground instead of showing a gap under its lip.
const RAMP_UNDERSIDE_BURY_M := 0.30


## One surface being built: its triangles' vertices, with a normal, a UV and a colour each.
class Acc extends RefCounted:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()


## What every strip of one bridge shares: the frames at its [member stations] (along-road metres), the
## [member origin] its vertices are stated from, the tile its structural UVs run over, the collision
## [member faces], the structure's surface, and the road's {layout, uv_mode, tint} for its top.
class Deck extends RefCounted:
	var frames: Array
	var origin: Vector3
	var stations: PackedFloat64Array
	var tile_m: float
	var faces := PackedVector3Array()
	var struct := Acc.new()
	var road_ctx: Dictionary


## Build the geometry for [param plan].
##
## [param sampler] is the same terrain Callable BridgePlan was given — the ramp
## undersides have to follow the ground they are buried in.
##
## Returns { mesh: ArrayMesh, shape: ConcavePolygonShape3D, origin: Vector3,
## stations: PackedFloat64Array }, or an empty dictionary when the plan cannot
## be built. Surface 0 is the driving surface (asphalt), surface 1 the
## structure; the caller assigns the materials, which keeps this file free of
## resource loading and therefore unit-testable with no assets.
##
## [param uv_mode] / [param tint] texture the driving surface (RoadRibbon):
## lane UVs and a per-station vertex tint for the melted-corundum highway.
## A highway's median strip goes to surface 1 (structure) rather than being
## left open — a deck over a gorge has no ground to show through.
static func build(profile: BridgeProfile, plan: Dictionary, road: Dictionary,
		radius: float, sampler: Callable, uv_mode: int = RoadRibbon.UvMode.FLOW,
		tint: Callable = Callable()) -> Dictionary:
	if profile == null or plan.is_empty() or not bool(plan.get("ok", false)):
		return {}
	var cl: PackedVector2Array = road.get("centerline", PackedVector2Array())
	var cum: PackedFloat64Array = road.get("_cum_lengths", PackedFloat64Array())
	if cl.size() < 2 or cum.size() != cl.size():
		return {}

	var stations := _stations(profile, plan, cum)
	if stations.size() < 2:
		return {}

	var road_w: float = float(plan.get("road_width_m", 0.0))
	if road_w <= 0.0:
		road_w = 2.0 * RoadTerrain.get_half_width_m(road)
	var road_type := RoadTerrain.get_road_type(road)
	var tile_m: float = RoadTerrain.get_tile_size(road_type)
	var road_ctx := {
		"layout": RoadTerrain.lane_layout(road_type, RoadTerrain.lanes_of(road), 0.5 * road_w),
		"uv_mode": uv_mode,
		"tint": tint,
	}

	var deck := Deck.new()
	deck.frames = _frames(cl, cum, stations)
	deck.origin = PlanetChunk.snap_to_f32(
			(plan["mid_dir"] as Vector3) * (radius + float(plan["rim_alt_m"])))
	deck.stations = stations
	deck.tile_m = tile_m
	deck.road_ctx = road_ctx

	# Deck: the slab the road runs on, half-width covering the road plus the two
	# parapets standing on it, flared where it dives into the ground.
	var deck_hw := PackedFloat64Array()
	var top_r := PackedFloat64Array()
	var bot_r := PackedFloat64Array()
	_profiles(profile, plan, radius, sampler, stations, deck.frames,
			road_w, deck_hw, top_r, bot_r)

	var top := Acc.new()   # surface 0 — asphalt; deck.struct is surface 1 — sides, underside, parapets

	_prism(deck, deck_hw, top_r, bot_r, top, true)

	# Parapets: outer face flush with the unflared deck edge, so they border the
	# road rather than eat into it. Their thickness is a PHYSICS budget — a
	# shape thinner than the distance a vehicle covers in one physics step can
	# be crossed outright, and this project has seen the server tick fall to
	# 10 Hz, where 45 km/h covers 1.25 m per step.
	var pw: float = profile.parapet_width_m
	var ph: float = profile.parapet_height_m
	if pw > 0.0 and ph > 0.0:
		var centre: float = 0.5 * road_w + 0.5 * pw
		for side in [1.0, -1.0]:
			var hw := PackedFloat64Array()
			var pt := PackedFloat64Array()
			var pb := PackedFloat64Array()
			for i in stations.size():
				hw.append(0.5 * pw)
				pt.append(top_r[i] + ph)
				pb.append(top_r[i])
			_prism(deck, hw, pt, pb, deck.struct, false, side * centre)

	# Stations are ABSOLUTE along-road distances, so U can reach ~16 000 tiles on
	# a hundred-kilometre road. That is past float32's useful precision for a
	# texture coordinate and the asphalt visibly swims; shift both surfaces back
	# to near zero, exactly as the ribbon does for the same reason.
	_recenter_uvs(top)
	_recenter_uvs(deck.struct)
	var mesh := ArrayMesh.new()
	_commit(mesh, top)
	_commit(mesh, deck.struct)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(deck.faces)
	# Solid from both sides: a deck a body can reach from underneath (a crate
	# dropped in the gorge, a vehicle bouncing) must not be a one-way surface.
	shape.backface_collision = true
	return {"mesh": mesh, "shape": shape, "origin": deck.origin,
			"stations": stations}


## Along-road distances the deck is built at.
##
## Every original centerline vertex inside the structure is included, which is
## what guarantees the deck is the SAME polyline the ribbon extrudes and cannot
## cut a corner the road takes; deck_segment_m then only bounds the sagitta
## between them (4 m gives 4 cm on a 50 m-radius bend).
static func _stations(profile: BridgeProfile, plan: Dictionary,
		cum: PackedFloat64Array) -> PackedFloat64Array:
	var lo: float = float(plan["toe_lo_along"])
	var hi: float = float(plan["toe_hi_along"])
	if hi - lo < STATION_EPS_M:
		return PackedFloat64Array()
	var raw := PackedFloat64Array([lo, float(plan["deck_lo_along"]),
			float(plan["deck_hi_along"]), hi])
	var step: float = maxf(profile.deck_segment_m, 0.25)
	var d := lo + step
	while d < hi:
		raw.append(d)
		d += step
	for c in cum:
		if c > lo and c < hi:
			raw.append(c)
	# A profile viaduct's deck follows a kinked profile (GradeProfile.plan_of):
	# its knots inside the deck are stations too, or the kink would be cut.
	for e in plan.get("extra_stations", PackedFloat64Array()):
		if float(e) > lo and float(e) < hi:
			raw.append(float(e))
	var sorted := Array(raw)
	sorted.sort()
	var out := PackedFloat64Array()
	for v in sorted:
		if out.is_empty() or float(v) - out[out.size() - 1] > STATION_EPS_M:
			out.append(float(v))
	return out


## Per-station { up, tangent, normal } frame, built from the actual 3-D
## positions rather than from an east/north bearing.
##
## Building the frame from the 3-D positions keeps the deck independent of the
## longitude convention (atan2(-z, x), a right-handed (east, north, up) frame):
## an east/north bearing frame would silently mirror the deck if it changed.
static func _frames(cl: PackedVector2Array, cum: PackedFloat64Array,
		stations: PackedFloat64Array) -> Array:
	var ups: Array[Vector3] = []
	for s in stations:
		var p := RoadBridge.lonlat_at(cl, cum, s)
		ups.append(RoadBridge.lonlat_to_dir(p.x, p.y))
	var out: Array = []
	var n := ups.size()
	for i in n:
		var u: Vector3 = ups[i]
		var a: Vector3 = ups[maxi(i - 1, 0)]
		var b: Vector3 = ups[mini(i + 1, n - 1)]
		var t: Vector3 = b - a
		t -= u * t.dot(u)
		if t.length_squared() < 1e-24:
			# Degenerate only if two stations collapsed; keep a usable frame
			# rather than emitting NaNs into a collision shape.
			t = u.cross(Vector3.UP)
			if t.length_squared() < 1e-24:
				t = u.cross(Vector3.RIGHT)
		t = t.normalized()
		out.append({"up": u, "t": t, "n": u.cross(t).normalized()})
	return out


## Half-width, top radius and bottom radius at each station.
static func _profiles(profile: BridgeProfile, plan: Dictionary, radius: float,
		sampler: Callable, stations: PackedFloat64Array, frames: Array,
		road_w: float, hw_out: PackedFloat64Array,
		top_out: PackedFloat64Array, bot_out: PackedFloat64Array) -> void:
	var deck_lo: float = float(plan["deck_lo_along"])
	var deck_hi: float = float(plan["deck_hi_along"])
	# One radius per END: the deck follows its two rims rather than being pinned
	# to the higher one, so neither end starts on a step.
	var r_lo: float = float(plan.get("deck_lo_r", plan["deck_top_r"]))
	var r_hi: float = float(plan.get("deck_hi_r", plan["deck_top_r"]))
	var deck_len: float = maxf(deck_hi - deck_lo, 1e-6)
	var tan_lo: float = float(plan.get("ramp_lo_tan", profile.ramp_tan()))
	var tan_hi: float = float(plan.get("ramp_hi_tan", profile.ramp_tan()))
	var ramp_lo: float = maxf(float(plan.get("ramp_lo_m", 0.0)), 1e-6)
	var ramp_hi: float = maxf(float(plan.get("ramp_hi_m", 0.0)), 1e-6)
	var base_hw: float = 0.5 * road_w + profile.parapet_width_m
	for i in stations.size():
		var s: float = stations[i]
		var d := 0.0
		var t_side := 0.0
		var ramp_len := 1.0
		# The deck is the straight run between its two end radii; a ramp leaves
		# the end it belongs to and keeps descending from there, so the join is
		# a change of gradient and never a step.
		var top: float = r_lo + (r_hi - r_lo) * ((s - deck_lo) / deck_len)
		# A plan may pin the deck top to a profile of its own instead of the
		# straight run between the ends (railway viaducts do).
		if plan.has("top_r_at") and s >= deck_lo and s <= deck_hi:
			top = float((plan["top_r_at"] as Callable).call(s))
		if s < deck_lo:
			d = deck_lo - s
			t_side = tan_lo
			ramp_len = ramp_lo
			top = r_lo - d * t_side
		elif s > deck_hi:
			d = s - deck_hi
			t_side = tan_hi
			ramp_len = ramp_hi
			top = r_hi - d * t_side
		# The flare absorbs the lateral disagreement between this deck, built
		# from the WHOLE-road record (decimated at the pack's coarsest level),
		# and the ribbon, built from the chunk's fine tile: the two polylines
		# can differ by up to the decimation tolerance, ~1.5 m for a 6 m road.
		# Widening only the buried end hides that without widening the bridge.
		hw_out.append(base_hw + profile.ramp_flare_m * clampf(d / ramp_len, 0.0, 1.0))
		top_out.append(top)
		var bottom: float = top - profile.deck_thickness_m
		if d > 0.0:
			# On a ramp the underside must be UNDER the terrain, or the wedge
			# stands on a visible lip. Over the gorge it must not be, or the
			# slab would be as deep as the gorge.
			var ground: float = (radius
					+ float(sampler.call((frames[i] as Dictionary)["up"]))
					+ RoadTerrain.SURFACE_THICKNESS_M)
			bottom = minf(bottom, ground - RAMP_UNDERSIDE_BURY_M)
		bot_out.append(bottom)


## Emit one closed prism of [param deck]: top, underside, two flanks and two end caps, the top to
## [param top_acc] and the rest to the structure, [param hw] its half-width and [param top_r] /
## [param bot_r] its top and bottom radii at each station.
##
## [param lateral] shifts the whole prism sideways along the frame normal, which
## is how the two parapets are placed without a second code path.
## [param top_is_road] gives the top strip the ribbon's own flow-aligned UVs, and the deck's road_ctx
## {layout, uv_mode, tint} then splits it into the lane layout's strips (the median strip going to the
## structure).
static func _prism(deck: Deck, hw: PackedFloat64Array, top_r: PackedFloat64Array,
		bot_r: PackedFloat64Array, top_acc: Acc, top_is_road: bool, lateral: float = 0.0) -> void:
	var side_acc := deck.struct
	var n := deck.stations.size()
	var tl := PackedVector3Array()
	var tr := PackedVector3Array()
	var bl := PackedVector3Array()
	var br := PackedVector3Array()
	for i in n:
		var f: Dictionary = deck.frames[i]
		var u: Vector3 = f["up"]
		var nn: Vector3 = f["n"]
		var c: Vector3 = nn * lateral
		# n is the LEFT of travel: the `l` row is the right-hand edge, which
		# keeps every strip below in its CW-front order.
		tl.append(_local(u * top_r[i] + c - nn * hw[i], deck.origin))
		tr.append(_local(u * top_r[i] + c + nn * hw[i], deck.origin))
		bl.append(_local(u * bot_r[i] + c - nn * hw[i], deck.origin))
		br.append(_local(u * bot_r[i] + c + nn * hw[i], deck.origin))

	for i in n - 1:
		var f0: Dictionary = deck.frames[i]
		var f1: Dictionary = deck.frames[i + 1]
		var u0: Vector3 = f0["up"]
		var u1: Vector3 = f1["up"]
		var n0: Vector3 = f0["n"]
		var n1: Vector3 = f1["n"]
		# Top — outward is +up, so the geometric normal comes out -up: CW-front.
		if top_is_road:
			_road_top(deck, hw, top_r, top_acc, i)
		else:
			_strip_plain(deck, top_acc, PackedVector3Array([tl[i], tr[i], tl[i + 1], tr[i + 1]]), u0, u1, i)
		# Underside.
		_strip_plain(deck, side_acc, PackedVector3Array([br[i], bl[i], br[i + 1], bl[i + 1]]), -u0, -u1, i)
		# Flanks.
		_strip_plain(deck, side_acc, PackedVector3Array([bl[i], tl[i], bl[i + 1], tl[i + 1]]), -n0, -n1, i)
		_strip_plain(deck, side_acc, PackedVector3Array([tr[i], br[i], tr[i + 1], br[i + 1]]), n0, n1, i)

	var last := n - 1
	var ft: Dictionary = deck.frames[0]
	var lt: Dictionary = deck.frames[last]
	# Caps, wound so the geometric normal points into the prism at both ends.
	_tri(deck, side_acc, tl[0], bl[0], br[0], -(ft["t"] as Vector3))
	_tri(deck, side_acc, tl[0], br[0], tr[0], -(ft["t"] as Vector3))
	_tri(deck, side_acc, tl[last], tr[last], br[last], lt["t"] as Vector3)
	_tri(deck, side_acc, tl[last], br[last], bl[last], lt["t"] as Vector3)


## The driving surface between stations [param i] and i+1: one strip per
## carriageway of the lane layout (outer edges following the deck's own,
## flared, half-width; inner edges on the median), the median strip to the
## structure. Without a layout, the whole width as one strip.
static func _road_top(deck: Deck, hw: PackedFloat64Array, top_r: PackedFloat64Array, top_acc: Acc,
		i: int) -> void:
	var f0: Dictionary = deck.frames[i]
	var f1: Dictionary = deck.frames[i + 1]
	var u0: Vector3 = f0["up"]
	var u1: Vector3 = f1["up"]
	var n0: Vector3 = f0["n"]
	var n1: Vector3 = f1["n"]
	var origin := deck.origin
	var tile_m := deck.tile_m
	var layout: Dictionary = deck.road_ctx.get("layout", {})
	var uv_mode: int = int(deck.road_ctx.get("uv_mode", RoadRibbon.UvMode.FLOW))
	var tint: Callable = deck.road_ctx.get("tint", Callable())
	var strips: Array = layout.get("strips", [])
	var median: Vector2 = layout.get("median", Vector2.ZERO)
	var c0 := Color.WHITE
	var c1 := Color.WHITE
	if tint.is_valid():
		c0 = tint.call(u0)
		c1 = tint.call(u1)
	var s0: float = deck.stations[i]
	var s1: float = deck.stations[i + 1]
	if strips.is_empty():
		strips = [Vector2(-INF, INF)]
	var last := strips.size() - 1
	for si in strips.size():
		var sv: Vector2 = strips[si]
		# The outer edges are the deck's own (flared, parapet-wide) half-width
		# — the parapets stand on the top — the inner ones the lane layout's.
		var lo0: float = -hw[i] if si == 0 else sv.x
		var hi0: float = hw[i] if si == last else sv.y
		var lo1: float = -hw[i + 1] if si == 0 else sv.x
		var hi1: float = hw[i + 1] if si == last else sv.y
		var uv_strip := sv if sv.x > -INF else Vector2(lo0, hi0)
		# Right-hand (lo, n being the left) edge first: CW-front from above.
		_strip(deck, top_acc,
				PackedVector3Array([
					_local(u0 * top_r[i] + n0 * lo0, origin),
					_local(u0 * top_r[i] + n0 * hi0, origin),
					_local(u1 * top_r[i + 1] + n1 * lo1, origin),
					_local(u1 * top_r[i + 1] + n1 * hi1, origin)]),
				u0, u1,
				PackedVector2Array([
					RoadRibbon.surface_uv(uv_mode, s0, lo0, uv_strip, tile_m),
					RoadRibbon.surface_uv(uv_mode, s0, hi0, uv_strip, tile_m),
					RoadRibbon.surface_uv(uv_mode, s1, lo1, uv_strip, tile_m),
					RoadRibbon.surface_uv(uv_mode, s1, hi1, uv_strip, tile_m)]),
				c0, c1)
	if median != Vector2.ZERO:
		_strip(deck, deck.struct,
				PackedVector3Array([
					_local(u0 * top_r[i] + n0 * median.x, origin),
					_local(u0 * top_r[i] + n0 * median.y, origin),
					_local(u1 * top_r[i + 1] + n1 * median.x, origin),
					_local(u1 * top_r[i + 1] + n1 * median.y, origin)]),
				u0, u1,
				PackedVector2Array([Vector2(s0 / tile_m, 1.0), Vector2(s0 / tile_m, 0.0),
					Vector2(s1 / tile_m, 1.0), Vector2(s1 / tile_m, 0.0)]))


## One quad of a strip, as two CW-front triangles. [param quad] holds the near
## pair and then the far one (a, b, c, d); the outward normal is the cross
## product implied by that order (see the class header). [param na] / [param nc]
## are the near and far normals, [param uvs] the four corners' UVs, and
## [param ca] / [param cc] tint the near and the far pair.
static func _strip(deck: Deck, acc: Acc, quad: PackedVector3Array, na: Vector3, nc: Vector3,
		uvs: PackedVector2Array, ca: Color = Color.WHITE, cc: Color = Color.WHITE) -> void:
	var a := quad[0]
	var b := quad[1]
	var c := quad[2]
	var d := quad[3]
	var v := acc.v
	var n := acc.n
	var uv := acc.uv
	var col := acc.col
	var faces := deck.faces
	v.append(a); v.append(b); v.append(c); v.append(b); v.append(d); v.append(c)
	n.append(na); n.append(na); n.append(nc); n.append(na); n.append(nc); n.append(nc)
	uv.append(uvs[0]); uv.append(uvs[1]); uv.append(uvs[2])
	uv.append(uvs[1]); uv.append(uvs[3]); uv.append(uvs[2])
	col.append(ca); col.append(ca); col.append(cc); col.append(ca); col.append(cc); col.append(cc)
	faces.append(a); faces.append(b); faces.append(c); faces.append(b); faces.append(d); faces.append(c)


## Same, with structural UVs between stations [param i] and i+1: along the road over the tile size,
## across the section by index. The structure is never read as a texture flow, so this only has to be
## stable and non-degenerate.
static func _strip_plain(deck: Deck, acc: Acc, quad: PackedVector3Array, na: Vector3, nc: Vector3,
		i: int) -> void:
	var u0: float = deck.stations[i] / deck.tile_m
	var u1: float = deck.stations[i + 1] / deck.tile_m
	_strip(deck, acc, quad, na, nc,
			PackedVector2Array([Vector2(u0, 0.0), Vector2(u0, 1.0), Vector2(u1, 0.0), Vector2(u1, 1.0)]))


static func _tri(deck: Deck, acc: Acc, a: Vector3, b: Vector3, c: Vector3, outward: Vector3) -> void:
	var v := acc.v
	var n := acc.n
	var uv := acc.uv
	var col := acc.col
	var faces := deck.faces
	v.append(a); v.append(b); v.append(c)
	n.append(outward); n.append(outward); n.append(outward)
	uv.append(Vector2.ZERO); uv.append(Vector2(1.0, 0.0)); uv.append(Vector2(1.0, 1.0))
	col.append(Color.WHITE); col.append(Color.WHITE); col.append(Color.WHITE)
	faces.append(a); faces.append(b); faces.append(c)


## Shift an accumulator's UVs by whole tiles so they sit near the origin. Whole
## tiles only, so a tiling texture is unchanged.
static func _recenter_uvs(acc: Acc) -> void:
	var uv := acc.uv
	if uv.is_empty():
		return
	var min_u := uv[0].x
	var min_v := uv[0].y
	for i in range(1, uv.size()):
		min_u = minf(min_u, uv[i].x)
		min_v = minf(min_v, uv[i].y)
	var off := Vector2(floorf(min_u), floorf(min_v))
	if off.is_zero_approx():
		return
	for i in uv.size():
		uv[i] -= off
	acc.uv = uv


## Add one accumulator to [param mesh] as a surface, with tangents — the road
## materials are normal-mapped and SurfaceTool is what generates them.
static func _commit(mesh: ArrayMesh, acc: Acc) -> void:
	var v := acc.v
	if v.is_empty():
		return
	var nrm := acc.n
	var uv := acc.uv
	var col := acc.col
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in v.size():
		st.set_normal(nrm[i])
		st.set_uv(uv[i])
		st.set_color(col[i])
		st.add_vertex(v[i])
	st.generate_tangents()
	st.commit(mesh)


static func _local(world: Vector3, origin: Vector3) -> Vector3:
	return PlanetChunk.snap_to_f32(world - origin)
