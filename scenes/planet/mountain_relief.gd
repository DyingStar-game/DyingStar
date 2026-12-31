@tool
class_name MountainRelief
## Procedural mountains: a deterministic height offset added INSIDE
## PlanetData.sample_height_for_direction, so the mesh, the collision, the
## normal probes, the server's below-surface catch, the road and rail grade
## profiles, the bridges and the spawners all stand on the same relief.
##
## Authored in QGIS (layers/mountains.py) as two kinds of feature, exported
## into terrainmodifier.pack by export_mountains.py:
##   · mountain_range — a polygon with a noise style (MountainNoise.Params);
##     its offset is feathered to zero over `feather_m` INSIDE the edge;
##   · ridge — a crest line with a height, a flank width, a profile from
##     rolling bell to knife edge, an optional asymmetry (the HIGH-slope side
##     is the LEFT of the drawing direction, like the cliff layer), roughness
##     and terraces.
## Every feature adds; overlapping features stack.
##
## Contract (same as BiomeRelief and the corundum cracks): [method offset] is
## a PURE function of the direction and the feature constants — no engine
## state, no RNG, integer-hash noise only (MountainNoise) — evaluated with
## the caller's vertex pitch, so two grids of the same pitch get bit-identical
## values and a coarser grid gets the same surface minus the octaves it
## cannot carry (never a faded one).

## Below this the exporter's expanded clip box would not cover the feather.
const FEATHER_MIN_M := 250.0
## Ceiling of a record's impurity_intensity (the exporter clamps to the same).
const IMPURITY_MAX := 3.0
## [method core] reads a zone's shape at wavelength / this: its two coarsest
## octaves only, whatever grid asks — the impurity colour baked from it must
## not pop between LODs, and the octave gate is what makes a pitch LOD-stable.
const CORE_PITCH_DIV := 8.0

## The C# twins (scenes/planet/native/Mountain*Native.cs): the same arithmetic,
## one call per sample instead of ~120 — 5.8 µs against 75 µs measured. The
## GDScript below stays the reference implementation and the fallback;
## test_mountain_relief.gd holds the two equal. Loaded lazily so a build
## without the assembly degrades to the GDScript path instead of failing.
static var _native_tried := false
static var _zone_script: Script = null
static var _ridge_script: Script = null
static var _set_script: Script = null
## Tests flip this to exercise the GDScript path on a planet.
static var use_native := true


static func native_available() -> bool:
	if not _native_tried:
		_native_tried = true
		# NativeScript, not load(): a stale assembly loads the .cs and then lacks the methods.
		_zone_script = NativeScript.load_usable("res://scenes/planet/native/MountainZoneNative.cs",
				["Configure", "Offset", "Core"])
		_ridge_script = NativeScript.load_usable("res://scenes/planet/native/MountainRidgeNative.cs",
				["Configure"])
		_set_script = NativeScript.load_usable("res://scenes/planet/native/MountainSetNative.cs",
				["AddZone", "AddRidge", "AddVolcano", "AddRockField", "Offset", "Rock", "Core",
				"Mask"])
		if _zone_script == null or _ridge_script == null or _set_script == null:
			_zone_script = null
			_ridge_script = null
			_set_script = null
	return _set_script != null


## One prepared mountain_range record.
class Zone:
	extends RefCounted
	var prm: MountainNoise.Params
	## Empty for a full-coverage record (env == 1 everywhere in the tile).
	var polygon := PackedVector2Array()
	var full := false
	## Ore / colour richness of the massif (the pack's impurity_intensity,
	## resolved at export — never derived here): scales [method core].
	var impurity := 1.0
	## lon/lat bounds of the polygon — the cheap reject.
	var bbox := Rect2()
	var name := ""
	## MountainZoneNative, null without the assembly.
	var native: RefCounted = null
	## A Dying Mountain massif (record `relief` = VolcanoRelief.RELIEF_DM): the DmMassifNative that shapes its fine
	## mesh (DmFineField), null for any other zone. Its terrain layer then adds nothing (lift and amplitude 0): the
	## ground under it stays the base, and the massif is the fine mesh the client draws and the server collides with.
	## The record's outline still tells where it stands (envelope: its mask).
	var dm: RefCounted = null
	## Its highest summits (m), as its shape was configured.
	var dm_height_m := 0.0
	## Names the massif's fine mesh field: one field a massif, whatever the tiles its record is cut into.
	var dm_key := ""
	## A plain inside a Dying Mountain massif (record `relief` = RELIEF_DM_HOLE): the key of the massif it opens,
	## "" for any other zone. Its envelope is taken out of the massif's mask; its terrain layer adds nothing.
	var dm_hole_of := ""
	## An Earth-like massif (record `dm_kind`): what its drawing needs (DM_EARTH.look), {} for any other zone.
	var earth := {}
class Ridge:
	extends RefCounted
	var centerline := PackedVector2Array()
	## Cumulative length along the line (m), one per vertex.
	var cum := PackedFloat64Array()
	var length_m := 0.0
	## Bounds of the line expanded by its reach (deg) — the cheap reject.
	var bbox := Rect2()
	var height_m := 300.0
	## Crest-to-foot distance of a flank (m) at asymmetry 0.
	var width_m := 800.0
	## 0 = bell, 1 = knife edge.
	var sharpness := 0.5
	## Amplitude modulation along the crest, 0..0.9.
	var roughness := 0.3
	## Crest wander (m), 0 = a straight line.
	var warp_m := 0.0
	## -1..1: the LEFT flank (drawing direction) is width·(1+a), the right
	## width·(1-a). Positive = gentle left, steep right.
	var asymmetry := 0.0
	var terrace_step_m := 0.0
	var terrace_width := 0.15
	var seed := 0
	## See Zone.impurity.
	var impurity := 1.0
	var name := ""
	## MountainRidgeNative, null without the assembly.
	var native: RefCounted = null
	## A Dying Mountain chain (record `relief` = VolcanoRelief.RELIEF_DM): the DmChainNative that shapes its fine
	## mesh (DmFineField), null for any other ridge. Its terrain layer then adds nothing: the ground under it
	## stays the base, and the chain is the fine mesh the client draws and the server collides with.
	var dm: RefCounted = null
	## Names the chain's fine mesh field: one field a chain, whatever the tiles its record is repeated in.
	var dm_key := ""

	## Farthest a point can be from the line and still be moved by it (m).
	func reach_m() -> float:
		return width_m * (1.0 + absf(asymmetry)) + warp_m


## Prepare a decoded mountain_range record (ModifierPack._decode_populate
## output) — pure, so the pack decoder can do it outside its lock. [param m_per_deg] = radius·π/180 (a Dying
## Mountain massif's plane; 0 = Tarsis 3's).
static func prepare_zone(z: Dictionary, m_per_deg: float = 0.0) -> Zone:
	var out := Zone.new()
	out.prm = MountainNoise.Params.from_zone(z)
	out.prm.feather_m = maxf(out.prm.feather_m, FEATHER_MIN_M)
	out.name = str(z.get("name", ""))
	out.impurity = clampf(float(z.get("impurity_intensity", 1.0)), 0.0, IMPURITY_MAX)
	var poly: PackedVector2Array = z.get("polygon", PackedVector2Array())
	if str(z.get("relief", "")) == RELIEF_DM_HOLE:
		out.dm_hole_of = "%s_%d_%.5f_%.5f" % [out.name, out.prm.seed, float(z.get("dm_lon", 0.0)),
				float(z.get("dm_lat", 0.0))]
		out.prm.lift_m = 0.0
		out.prm.amplitude_m = 0.0
	elif str(z.get("relief", "")) == VolcanoRelief.RELIEF_DM and dm_massif_available():
		# The exporter names the whole outline's centre on every piece (dm_lon / dm_lat): one plane a massif.
		var centre := Vector2(float(z.get("dm_lon", 0.0)), float(z.get("dm_lat", 0.0)))
		if not z.has("dm_lon") and poly.size() >= 3:
			centre = _bounds(poly, 0.0).get_center()
		var height := maxf(out.prm.amplitude_m + out.prm.lift_m, 1.0)
		var massif: RefCounted = _dm_massif_script.new()
		massif.Configure(HEALPix.lonlat2vec(centre.x, centre.y), (m_per_deg * 180.0 / PI if m_per_deg > 0.0 else DM_RADIUS_DEFAULT_M), height,
				maxf(out.prm.wavelength_m, 200.0), out.prm.seed)
		if str(z.get("dm_kind", "")) != "" and DM_EARTH.shape(massif, str(z.dm_kind)):
			out.earth = DM_EARTH.look(z)
		out.dm = massif
		out.dm_height_m = height
		out.dm_key = "%s_%d_%.5f_%.5f" % [out.name, out.prm.seed, centre.x, centre.y]
		# The whole height goes to the fine mesh: the terrain layer of this massif adds nothing, nor does it tint the
		# ground (its ore colour would draw a grey band on the plain along its foot).
		out.prm.lift_m = 0.0
		out.prm.amplitude_m = 0.0
		out.impurity = 0.0
	if str(z.get("coverage", "partial")) == "full" or poly.size() < 3:
		out.full = true
		poly = PackedVector2Array()
	else:
		out.polygon = poly
		out.bbox = _bounds(poly, 0.0)
	if native_available():
		var p := out.prm
		var nz: RefCounted = _zone_script.new()
		nz.Configure(p.wavelength_m, p.octaves, p.persistence, p.ridge, p.exponent, p.warp,
				p.seed, p.lift_m, p.amplitude_m, p.terrace_step_m, p.terrace_width, p.feather_m,
				poly, out.impurity)
		if str(z.get("relief", "")) == DM_EARTH.RELIEF_PLAIN:
			DM_EARTH.plain(nz, z)
		out.native = nz
	return out


## Prepare a decoded ridge record. [param m_per_deg] = radius·π/180.
static func prepare_ridge(z: Dictionary, m_per_deg: float) -> Ridge:
	var out := Ridge.new()
	out.name = str(z.get("name", ""))
	out.height_m = float(z.get("height_m", out.height_m))
	out.width_m = maxf(float(z.get("width_m", out.width_m)), 1.0)
	out.sharpness = clampf(float(z.get("sharpness", out.sharpness)), 0.0, 1.0)
	out.roughness = clampf(float(z.get("roughness", out.roughness)), 0.0, 0.9)
	out.warp_m = maxf(float(z.get("warp_m", out.warp_m)), 0.0)
	out.asymmetry = clampf(float(z.get("asymmetry", out.asymmetry)), -0.9, 0.9)
	out.terrace_step_m = maxf(float(z.get("terrace_step_m", out.terrace_step_m)), 0.0)
	out.terrace_width = clampf(float(z.get("terrace_width", out.terrace_width)), 0.01, 1.0)
	out.seed = int(z.get("seed", out.seed))
	out.impurity = clampf(float(z.get("impurity_intensity", 1.0)), 0.0, IMPURITY_MAX)
	var cl: PackedVector2Array = z.get("polygon", PackedVector2Array())
	out.centerline = cl
	if str(z.get("relief", "")) == VolcanoRelief.RELIEF_DM and cl.size() >= 2 and dm_chain_available():
		var dirs := PackedVector3Array()
		for p in cl:
			dirs.append(HEALPix.lonlat2vec(p.x, p.y))
		var radius_m := m_per_deg * 180.0 / PI
		var family := chain_family(dirs[0], radius_m, out.seed)
		var chain: RefCounted = _dm_chain_script.new()
		chain.ConfigureFamily(dirs, radius_m, out.height_m, out.width_m, out.seed, family)
		out.dm = chain
		out.dm_key = "%s_%d_%.5f_%.5f_f%d" % [out.name, out.seed, cl[0].x, cl[0].y, family]
		# The whole height goes to the fine mesh: the terrain layer of this ridge adds nothing.
		out.height_m = 0.0
	out.cum.resize(cl.size())
	var acc := 0.0
	for i in cl.size():
		if i > 0:
			acc += _seg_len_m(cl[i - 1], cl[i], m_per_deg)
		out.cum[i] = acc
	out.length_m = acc
	if cl.size() >= 2:
		var lat_c := PortableMath.cosine(deg_to_rad(clampf(cl[0].y, -89.5, 89.5)))
		out.bbox = _bounds(cl, out.reach_m() / m_per_deg / maxf(lat_c, 0.05))
	if native_available():
		var nr: RefCounted = _ridge_script.new()
		nr.Configure(cl, out.height_m, out.width_m, out.sharpness, out.roughness, out.warp_m,
				out.asymmetry, out.terrace_step_m, out.terrace_width, out.seed, m_per_deg,
				out.impurity)
		out.native = nr
	return out


## Bump when the terrain under a Dying Mountain chain changes (PlanetTerrain's "_dc" key suffix). 1: a ridge
## record marked Dying Mountain adds nothing to the terrain, its fine mesh is the surface.
const DM_CHAIN_VERSION := 1

static var _dm_chain_tried := false
static var _dm_chain_script: Script = null


## The family (1 to 5, DmChainShape) a Dying Mountain chain is shaped by: fixed geographic provinces of 75 km
## give the region its dominant family, the chain's seed its accent. A function of the chain's first point and
## seed alone: the same on the client and the server, whatever the order the tiles load in. Family 6 (fractured
## tablelands) is left out of the mix.
static func chain_family(direction: Vector3, radius: float, seed_value: int) -> int:
	var p := direction * (radius / 75000.0)
	var province := posmod(hash(Vector3i(floori(p.x), floori(p.y), floori(p.z))), 100)
	var accent := posmod(hash(seed_value), 100)
	if accent < 4:
		return 5 if province < 40 else 3
	if province < 40:
		return 1 if accent < 78 else 2
	if province < 68:
		return 2 if accent < 80 else 4
	return 4 if accent < 50 else 2


## Bump when the terrain under a Dying Mountain massif changes (PlanetData.dm_massif_signature). 1: a
## mountain_range record marked Dying Mountain adds nothing to the terrain, its fine mesh is the surface.
const DM_MASSIF_VERSION := 2  # 2: no ore colour on the ground under a massif
## A mountain_range record with this `relief` is a plain inside a Dying Mountain massif (same name, seed and
## dm_lon / dm_lat as the massif): its outline, the plain grown by its feather, opens the massif's mask.
const RELIEF_DM_HOLE := "dying_mountain_hole"
## The planet radius a massif is configured with when the caller does not pass one (Tarsis 3's, m).
const DM_RADIUS_DEFAULT_M := 6356000.0

static var _dm_massif_tried := false
static var _dm_massif_script: Script = null


## Level of the pack a massif's mask is read at (tiles of ~100 km on Tarsis 3): a handful of tiles covers the whole
## view, and the outline piece of a coarse tile tells the same envelope inside it.
const DM_MASK_NSIDE := 64
## Around a volcano a massif opens over this distance beyond the volcano's reach (m).
const DM_VOLCANO_CLEAR_M := 2500.0
## The Earth-like kinds of massif (Tarsis 4).
const DM_EARTH := preload("res://scenes/planet/volcano/dm_earth.gd")


## Where a Dying Mountain massif stands at unit direction [param d] of [param data]'s planet: 0 off it, rising over its
## feather to 1 in its heart — its outline's envelope, opened by the plains inside it and around each volcano. Massif
## [param key] (Zone.dm_key) only, or the highest of all with "". Worker-thread safe: the client's mesh, the server's
## collision and the scatter (NovaSites) read the same mask.
static func dm_massif_mask(data: RefCounted, d: Vector3, key := "") -> float:
	return float(dm_massif_at(data, d, key)[0])


## How high (m) the rock of an Earth-like massif stands over the plain at unit direction [param d], 0 off them.
static func earth_rock_over(data: RefCounted, d: Vector3) -> float:
	var at := dm_massif_at(data, d)
	var zone: Zone = at[1]
	return maxf(float(zone.dm.HeightAt(d, data.radius, 8.0, float(at[0]))) - data.marsh_over_rock(d), 0.0) if zone != null \
			and not zone.earth.is_empty() else 0.0


## [mask, Zone] of the Dying Mountain massif at unit direction [param d] (dm_massif_mask; the zone whose DmMassifNative
## shapes it, null off every massif).
static func dm_massif_at(data: RefCounted, d: Vector3, key := "") -> Array:
	var level := mini(int(data.export_nside), DM_MASK_NSIDE)
	var tile := HEALPix.vec2pix_nest(level, d)
	var ll := HEALPix.vec2lonlat(d)
	var mpd: float = data.radius * PI / 180.0
	var best := {}
	var hole := {}
	var zone_of := {}
	for zz in data.get_chunk_mountain_zones(level, tile):
		var z: Zone = zz
		var k := z.dm_key if z.dm != null else z.dm_hole_of
		if k == "" or (key != "" and k != key):
			continue
		var e: float = z.native.Envelope(ll.x, ll.y, mpd, -1.0) if z.native != null else envelope(ll, z, mpd)
		if z.dm != null:
			best[k] = maxf(float(best.get(k, 0.0)), e)
			zone_of[k] = z
		else:
			hole[k] = maxf(float(hole.get(k, 0.0)), e)
	var out := 0.0
	var winner: Zone = null
	for k: String in best:
		# A plain inside the massif: its record is the plain grown by the feather, so the mask falls to 0 over that band
		# and stays 0 across the plain.
		var m := float(best[k]) * (1.0 - float(hole.get(k, 0.0)))
		if m > out:
			out = m
			winner = zone_of[k]
	if out <= 0.0:
		return [0.0, null]
	# A volcano inside the massif (Hugo, 13/12 : « un volcan peut se trouver au sein d'un massif ») stands in a hollow
	# of it: the mask falls to 0 within its reach and comes back over DM_VOLCANO_CLEAR_M beyond.
	for vv in data.get_chunk_volcanoes(level, tile):
		var v: VolcanoRelief.Volcano = vv
		var dist_m: float = d.angle_to(v.c) * data.radius
		var r := v.reach_m()
		if dist_m < r + DM_VOLCANO_CLEAR_M:
			out *= smoothstep(r, r + DM_VOLCANO_CLEAR_M, dist_m)
	return [out, winner if out > 0.0 else null]


## The rock of the Dying Mountain massif at unit direction [param d]: Vector4(height over the ground (m), its unit
## normal xyz), Vector4.ZERO off every massif. The scatter lays objects on it (NovaSites, MassifSite).
static func dm_massif_surface(data: RefCounted, d: Vector3) -> Vector4:
	var at := dm_massif_at(data, d)
	var m := float(at[0])
	if m <= 0.0 or at[1] == null:
		return Vector4.ZERO
	var native: RefCounted = (at[1] as Zone).dm
	var radius: float = data.radius
	const STEP_M := 6.0
	var e := Vector3.UP.cross(d)
	if e.length_squared() < 1e-8:
		e = Vector3.RIGHT
	e = e.normalized()
	var n := d.cross(e).normalized()
	var h := float(native.HeightAt(d, radius, 2.0, m))
	var he := float(native.HeightAt((d + e * (STEP_M / radius)).normalized(), radius, 2.0, m))
	var hn := float(native.HeightAt((d + n * (STEP_M / radius)).normalized(), radius, 2.0, m))
	var normal := (d - e * ((he - h) / STEP_M) - n * ((hn - h) / STEP_M)).normalized()
	return Vector4(h, normal.x, normal.y, normal.z)


## How far (m) the massif's rock stands over the ground at unit direction [param d], 0 where there is none: off every massif, and
## where a marsh lies over it (PlanetData.marsh_over_rock).
static func rock_over(data: RefCounted, d: Vector3) -> float:
	var rock := dm_massif_surface(data, d).x
	return maxf(rock - data.marsh_over_rock(d), 0.0) if rock > 0.0 else 0.0


## The massif's wall under a wide piece centred at unit [param d], reaching [param reach] (m) from its middle along the
## rock: [height over the plain (m), unit normal, how far the rock lies behind that plane at the worst sample (m)], the
## plane fitted to 9 heights spread over the piece. [] off every massif and on flat ground. [param from]: the rock at
## [param d] (dm_massif_surface). Any thread, the same on every machine.
static func dm_massif_wall(data: RefCounted, d: Vector3, reach: float, from: Vector4) -> Array:
	var at := dm_massif_at(data, d)
	var m := float(at[0])
	var here := Vector3(from.y, from.z, from.w)
	var down := here - d * here.dot(d)
	if m <= 0.0 or at[1] == null or reach <= 0.0 or down.length_squared() < 1e-4:
		return []
	var native: RefCounted = (at[1] as Zone).dm
	var radius: float = data.radius
	down = down.normalized()
	var along := d.cross(down).normalized()
	# The piece lies on the slope: seen from above it is shorter down the slope than along it.
	var a := 0.85 * reach * clampf(here.dot(d), 0.35, 1.0)
	var b := 0.85 * reach
	var hs := PackedFloat64Array()
	var mean := 0.0
	var fall := 0.0
	var tilt := 0.0
	for i in 9:
		@warning_ignore("integer_division")
		var x := float(i / 3 - 1)
		var y := float(i % 3 - 1)
		var h := float(native.HeightAt((d + (down * (x * a) + along * (y * b)) / radius).normalized(), radius, 2.0, m))
		hs.append(h)
		mean += h / 9.0
		fall += x * h / 6.0
		tilt += y * h / 6.0
	var normal := (d - down * (fall / a) - along * (tilt / b)).normalized()
	var gap := 0.0
	for i in 9:
		@warning_ignore("integer_division")
		gap = maxf(gap, mean + fall * float(i / 3 - 1) + tilt * float(i % 3 - 1) - hs[i])
	return [mean, normal, gap * normal.dot(d)]


## Is the C# half of the Dying Mountain massifs there (DmMassifNative)? Without it a massif record keeps the
## zone's terrain layer.
static func dm_massif_available() -> bool:
	if not _dm_massif_tried:
		_dm_massif_tried = true
		_dm_massif_script = NativeScript.load_usable("res://scenes/planet/native/DmMassifNative.cs",
				["Configure", "BuildTile", "HeightAt"])
	return _dm_massif_script != null


## Is the C# half of the Dying Mountain chains there (DmChainNative)? Without it a chain record keeps the
## ridge's terrain layer.
static func dm_chain_available() -> bool:
	if not _dm_chain_tried:
		_dm_chain_tried = true
		_dm_chain_script = NativeScript.load_usable("res://scenes/planet/native/DmChainNative.cs",
				["ConfigureFamily", "BuildTile", "TouchesTile"])
	return _dm_chain_script != null


## A MountainSetNative summing [param zones], [param ridges] and
## [param volcanoes] (VolcanoRelief.Volcano) in one call per sample (see
## PlanetData._mountain_offset), and holding the [param rocks]
## (RockFieldRelief.Field) its Rock() lays over them; null without the
## assembly, when use_native is off, or when there is nothing to sum.
static func build_set(zones: Array, ridges: Array, volcanoes: Array = [],
		rocks: Array = []) -> RefCounted:
	if not use_native or not native_available() \
			or (zones.is_empty() and ridges.is_empty() and volcanoes.is_empty() \
			and rocks.is_empty()):
		return null
	var s: RefCounted = _set_script.new()
	for z in zones:
		if (z as Zone).native == null:
			return null
		s.AddZone((z as Zone).native)
	for r in ridges:
		if (r as Ridge).native == null:
			return null
		s.AddRidge((r as Ridge).native)
	for v in volcanoes:
		if (v as VolcanoRelief.Volcano).native == null:
			return null
		s.AddVolcano((v as VolcanoRelief.Volcano).native)
	for f in rocks:
		if (f as RockFieldRelief.Field).native == null:
			return null
		s.AddRockField((f as RockFieldRelief.Field).native)
	return s


## Total mountain offset (m) at [param dir]. [param eff_spacing_m] is the
## grid's vertex pitch (> 0 — PlanetData floors it at the finest pitch).
## Volcanoes are summed last, the order the C# set keeps.
static func offset(dir: Vector3, radius: float, zones: Array, ridges: Array,
		eff_spacing_m: float, volcanoes: Array = []) -> float:
	var total := 0.0
	var m_per_deg := radius * PI / 180.0
	var have_ll := false
	var ll := Vector2.ZERO
	for zv in zones:
		var z: Zone = zv
		var env := 1.0
		if not z.full:
			if not have_ll:
				ll = HEALPix.vec2lonlat(dir)
				have_ll = true
			env = envelope(ll, z, m_per_deg)
			if env <= 0.0:
				continue
		var prm := z.prm
		var h := prm.lift_m
		var s := MountainNoise.shape(dir, radius, prm, eff_spacing_m)
		if s >= 0.0:
			h += MountainNoise.terrace(prm.amplitude_m * s, prm.terrace_step_m, prm.terrace_width)
		total += env * h
	for rv in ridges:
		var rd: Ridge = rv
		if eff_spacing_m >= rd.width_m:
			continue
		if not have_ll:
			ll = HEALPix.vec2lonlat(dir)
			have_ll = true
		total += ridge_height(ll, dir, radius, rd)
	for vv in volcanoes:
		total += VolcanoRelief.offset(dir, radius, vv, eff_spacing_m)
	return total


## How deep inside a massif [param dir] is, for the rock impurity fields
## (RockImpurity): per zone, envelope × the two coarsest octaves of its shape
## × impurity; per ridge, its flank profile × end taper × impurity. Features
## add, like the relief — 0 on the plain, ~1 on a crest of intensity 1, more
## where features overlap or the intensity is above 1 (the consumer clamps).
## Pure, LOD-independent (a fixed pitch per zone, no pitch gate on ridges)
## and pinned equal to MountainSetNative.Core by test_mountain_relief.gd.
static func core(dir: Vector3, radius: float, zones: Array, ridges: Array,
		volcanoes: Array = []) -> float:
	var total := 0.0
	var m_per_deg := radius * PI / 180.0
	var have_ll := false
	var ll := Vector2.ZERO
	for zv in zones:
		var z: Zone = zv
		if z.impurity <= 0.0:
			continue
		var env := 1.0
		if not z.full:
			if not have_ll:
				ll = HEALPix.vec2lonlat(dir)
				have_ll = true
			env = envelope(ll, z, m_per_deg)
			if env <= 0.0:
				continue
		var s := MountainNoise.shape(dir, radius, z.prm, z.prm.wavelength_m / CORE_PITCH_DIV)
		if s > 0.0:
			total += env * s * z.impurity
	for rv in ridges:
		var rd: Ridge = rv
		if rd.impurity <= 0.0:
			continue
		if not have_ll:
			ll = HEALPix.vec2lonlat(dir)
			have_ll = true
		var prof := _ridge_profile(ll, dir, radius, rd)
		if prof.x > 0.0:
			total += prof.x * prof.y * rd.impurity
	for vv in volcanoes:
		total += VolcanoRelief.core(dir, radius, vv)
	return total


## How much the ground at [param dir] belongs to a mountain feature, in
## [0, 1]: the feather envelope of the ranges, the flank profile × end taper
## of the ridges, the largest of them. Independent of the relief's height and
## of the impurity — what the corundum crack network fades out under (a
## massif is not cut by the plateau's canyons). Pure, no pitch; pinned equal
## to MountainSetNative.Mask.
## [param fade_m] is the ramp: 0 on a range's outline (or a ridge's foot),
## 1 that many metres inside — its own width, NOT the relief's feather, which
## can be kilometres and would carry a canyon up to the crest.
static func mask(dir: Vector3, radius: float, zones: Array, ridges: Array, fade_m: float,
		volcanoes: Array = []) -> float:
	var m := 0.0
	var m_per_deg := radius * PI / 180.0
	var have_ll := false
	var ll := Vector2.ZERO
	for zv in zones:
		var z: Zone = zv
		if z.full:
			return 1.0
		if not have_ll:
			ll = HEALPix.vec2lonlat(dir)
			have_ll = true
		m = maxf(m, envelope(ll, z, m_per_deg, fade_m))
		if m >= 1.0:
			return 1.0
	for rv in ridges:
		var rd: Ridge = rv
		if not have_ll:
			ll = HEALPix.vec2lonlat(dir)
			have_ll = true
		var prof := _ridge_profile(ll, dir, radius, rd)
		if prof.x > 0.0:
			m = maxf(m, smoothstep(0.0, fade_m, prof.z) * prof.y)
	for vv in volcanoes:
		m = maxf(m, VolcanoRelief.mask(dir, radius, vv, fade_m))
	return clampf(m, 0.0, 1.0)


## Feather weight of [param zone] at [param ll]: 0 outside the polygon, 1
## deeper than feather_m inside, smooth in between. [param feather_m] > 0
## replaces the zone's own feather (the crack mask fades over its own width).
static func envelope(ll: Vector2, zone: Zone, m_per_deg: float, feather_m: float = -1.0) -> float:
	if zone.full:
		return 1.0
	if not zone.bbox.has_point(ll):
		return 0.0
	var poly := zone.polygon
	if not _point_in_polygon(ll, poly):
		return 0.0
	var lat_scale := PortableMath.cosine(deg_to_rad(clampf(ll.y, -89.5, 89.5)))
	if lat_scale < 1e-6:
		lat_scale = 1e-6
	var feather := feather_m if feather_m > 0.0 else zone.prm.feather_m
	var feather_deg := feather / m_per_deg
	var best_sq := INF
	var n := poly.size()
	var j := n - 1
	for i in n:
		best_sq = minf(best_sq, RoadTerrain._dist_sq_to_segment(ll, poly[j], poly[i], lat_scale))
		j = i
	if best_sq >= feather_deg * feather_deg:
		return 1.0
	return smoothstep(0.0, feather, sqrt(best_sq) * m_per_deg)


## Height (m) the ridge [param rd] adds at [param ll] / [param dir].
static func ridge_height(ll: Vector2, dir: Vector3, radius: float, rd: Ridge) -> float:
	var prof := _ridge_profile(ll, dir, radius, rd)
	if prof.x <= 0.0:
		return 0.0
	var h := rd.height_m * prof.x * prof.y
	if rd.roughness > 0.0:
		h *= 1.0 + rd.roughness * MountainNoise.snoise(dir * (radius / (2.0 * rd.width_m)), rd.seed + 11)
	return MountainNoise.terrace(h, rd.terrace_step_m, rd.terrace_width)


## The ridge's (flank profile, end taper, metres inside the foot of the
## flank) at [param ll] / [param dir], the first two in [0, 1] —
## Vector3.ZERO past its reach. ridge_height multiplies the first two by the
## height (in that order, which the C# twin keeps), core by the impurity;
## mask fades over the third.
static func _ridge_profile(ll: Vector2, dir: Vector3, radius: float, rd: Ridge) -> Vector3:
	if rd.centerline.size() < 2 or not rd.bbox.has_point(ll):
		return Vector3.ZERO
	var m_per_deg := radius * PI / 180.0
	var lat_scale := PortableMath.cosine(deg_to_rad(clampf(ll.y, -89.5, 89.5)))
	if lat_scale < 1e-6:
		lat_scale = 1e-6
	var cl := rd.centerline
	var best_sq := INF
	var best_i := 0
	for i in cl.size() - 1:
		var dsq := RoadTerrain._dist_sq_to_segment(ll, cl[i], cl[i + 1], lat_scale)
		if dsq < best_sq:
			best_sq = dsq
			best_i = i
	var d_m := sqrt(best_sq) * m_per_deg
	if d_m >= rd.reach_m():
		return Vector3.ZERO
	# Which flank: sign of the cross product in the metric frame, left > 0.
	var a := cl[best_i]
	var b := cl[best_i + 1]
	var ex := (b.x - a.x) * lat_scale
	var ey := b.y - a.y
	var px := (ll.x - a.x) * lat_scale
	var py := ll.y - a.y
	var cross := ex * py - ey * px
	var w_side := rd.width_m * (1.0 + rd.asymmetry) if cross > 0.0 else rd.width_m * (1.0 - rd.asymmetry)
	if rd.warp_m > 0.0:
		d_m = maxf(d_m + rd.warp_m * MountainNoise.snoise(dir * (radius / (4.0 * rd.width_m)), rd.seed + 7), 0.0)
	var t := d_m / w_side
	if t >= 1.0:
		return Vector3.ZERO
	var bell := 1.0 - smoothstep(0.0, 1.0, t)
	var knife := 1.0 - t
	var prof := lerpf(bell, knife, rd.sharpness)
	# Position along the crest, for the end taper.
	var seg_sq := ex * ex + ey * ey
	var ts := 0.0
	if seg_sq > 1e-24:
		ts = clampf((px * ex + py * ey) / seg_sq, 0.0, 1.0)
	var s := rd.cum[best_i] + ts * (rd.cum[best_i + 1] - rd.cum[best_i])
	var end_d := minf(s, rd.length_m - s)
	var taper := smoothstep(0.0, minf(rd.width_m, rd.length_m * 0.5), end_d)
	return Vector3(prof, taper, w_side - d_m)


static func _point_in_polygon(p: Vector2, poly: PackedVector2Array) -> bool:
	var n := poly.size()
	var inside := false
	var j := n - 1
	for i in n:
		var vi := poly[i]
		var vj := poly[j]
		if ((vi.y > p.y) != (vj.y > p.y)) \
				and (p.x < (vj.x - vi.x) * (p.y - vi.y) / (vj.y - vi.y) + vi.x):
			inside = not inside
		j = i
	return inside


static func _bounds(pts: PackedVector2Array, pad_deg: float) -> Rect2:
	if pts.is_empty():
		return Rect2()
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	lo -= Vector2(pad_deg, pad_deg)
	hi += Vector2(pad_deg, pad_deg)
	return Rect2(lo, hi - lo)


static func _seg_len_m(a: Vector2, b: Vector2, m_per_deg: float) -> float:
	var lat_scale := PortableMath.cosine(deg_to_rad(clampf((a.y + b.y) * 0.5, -89.5, 89.5)))
	var dx := (b.x - a.x) * lat_scale
	var dy := b.y - a.y
	return sqrt(dx * dx + dy * dy) * m_per_deg
