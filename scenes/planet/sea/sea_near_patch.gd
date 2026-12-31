class_name SeaNearPatch
extends MeshInstance3D
## The level sea's fine mesh around the camera (ocean step 3): the only sea that is DISPLACED by the waves. The
## terrain's chunks are 22.9 m between vertices at best, so their sea stays flat and shades the waves as normals;
## within sea_patch_radius of the camera this mesh draws instead (the chunks' sea discards there, this mesh
## beyond: the same per-pixel test on both sides, sea_waves.gdshaderinc), and its displacement fades to nothing
## before that line, so the hand-over is the same flat surface with the same normals on both sides.
##
## Why nested square rings and not a projected grid: the rings' vertices are fixed in the world (the mesh moves by
## whole steps of its finest spacing), so a wave is sampled at the same points from frame to frame and does not
## swim; a projected grid resamples the waves every frame and shimmers under displacement, and has no place for the
## shore's depth. The levels double their spacing every ring (geometry clipmap, Losasso and Hoppe 2004) in ONE
## mesh: a ring's inner edge shares the even vertices of the finer ring inside it, and the finer ring's odd
## vertices there average their two even neighbours' displaced positions (UV2 holds the offset to them), so the
## edge is the coarse ring's straight segment: no crack. Every wave is filtered by the mesh's spacing, a
## continuous function of the grid position (4 Chebyshev radius / K), the same on both sides of an edge.
##
## The water depth under it comes from a small bathymetry texture (sea_bathy, 128 x 128 over 4 km, the tiles'
## heights sampled on a worker thread when the camera has moved 512 m): it holds each wave under breaking near
## the shore and colours technique C. The waterline itself stays the depth test's.
##
## Instance uniforms (sea_common / sea_waves): chunk_origin_mod (0), chunk_center_local (2) of the patch's centre,
## sea_patch (11) = 1, sea_patch_e1 / sea_patch_e2 (12, 13) the tangent basis, sea_bathy_offset (14).

## Grid quads across a level, per quality (0 basse, 1 moyenne, 2 haute), and the finest spacing (m): every level
## is then 4 x 2^l m in half-width, ten levels reach 2 km.
const GRID: Array[int] = [32, 64, 96]
const FINEST_M: Array[float] = [0.25, 0.125, 0.25 / 3.0]
const LEVELS := 10
## The hand-over to the chunks' sea (m from the camera, horizontal): inside the outer ring.
const RADIUS_M := 1800.0
## Above this height over the sea (m) the patch is put away: the waves are under the pixel.
const MAX_ALTITUDE_M := 3000.0
## Bathymetry: texels a side, metres covered, metres the camera moves before it is sampled again.
const BATHY_SIZE := 128
const BATHY_SPAN_M := 4096.0
const BATHY_MOVE_M := 512.0
## Ocean step 5: the half-width (texels, 32 m) of the box the shore's smooth bed is averaged over: 31 texels, ~1 km.
const SHORE_SMOOTH_TEXELS := 15
## How far the sea lies open around the camera (open_water): looked for in OPEN_DIRS directions, from OPEN_FIRST_M to
## OPEN_FAR_M in steps growing by OPEN_GROWTH, over the water that begins within OPEN_SHORE_M.
const OPEN_DIRS := 16
const OPEN_FIRST_M := 300.0
const OPEN_GROWTH := 1.25
const OPEN_FAR_M := 100000.0
const OPEN_SHORE_M := 2000.0

var quality := 1
var _data: PlanetData
var _anchor := Vector3.UP
var _b1 := Vector3.RIGHT
var _b2 := Vector3.FORWARD
var _sea_radius := 0.0
var _bathy_center := Vector3.INF
var _bathy_task := -1
var _bathy_pending: Image
var _bathy_pending_center := Vector3.ZERO
## The axes the bathymetry was laid along. The patch's own (follow's e1, e2) are the wind's and turn with it; a map of the
## bed read along the turned ones showed the bottom of another place (bare sand where the water is 3 m deep).
var _bathy_e1 := Vector3.RIGHT
var _bathy_e2 := Vector3.FORWARD
var _bathy_pending_e1 := Vector3.RIGHT
var _bathy_pending_e2 := Vector3.FORWARD
var _bathy_mutex := Mutex.new()
var _bathy_texture: ImageTexture
var _bathy_mat: Material
var _bathy_dirty := false
var _has_water := true
## Milliseconds the last bathymetry took on its worker, and its depths (min, max, samples without a height): the
## bench reads them.
var bathy_ms := 0.0
var bathy_range := Vector3.ZERO
## Ocean step 5: the smooth bed's mean slope over its shallow band (5 cm .. 3 m of water), what the analytic shore
## waves take their phase over (sea_shore's shore_ref_slope); 0 without such a band.
var shore_slope := 0.0
var _shore_slope_pending := 0.0
## Why the patch is hidden, when it is ("" when shown).
var hidden_reason := ""
var radius_m := RADIUS_M

## What this mesh tells its shader of itself, and its surface from below (show_below), null until the eye was in the water once.
const OWN: Array[StringName] = [&"sea_patch", &"chunk_origin_mod", &"chunk_center_local", &"sea_patch_e1", &"sea_patch_e2",
		&"sea_bathy_offset",
		&"star_dir_world"]
var _below: MeshInstance3D = null


func setup(data: PlanetData, p_quality: int) -> void:
	_data = data
	quality = clampi(p_quality, 0, 2)
	_sea_radius = data.radius + data.sea_level()
	mesh = build_mesh(GRID[quality], FINEST_M[quality], LEVELS)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The vertices are moved in the shader: the bounds must hold the whole patch, curvature and waves included.
	var half := 4.0 * pow(2.0, LEVELS - 1) + 64.0
	custom_aabb = AABB(Vector3(-half, -half, -half), Vector3(2.0 * half, 2.0 * half, 2.0 * half))
	set_instance_shader_parameter(&"sea_patch", 1.0)
	radius_m = minf(RADIUS_M, 0.9 * 4.0 * pow(2.0, LEVELS - 1))


## The rings as one mesh: VERTEX = (grid x, 0, grid z) metres, UV2 = offset to the two even neighbours of an odd
## vertex on a ring's outer edge (0 elsewhere).
static func build_mesh(grid: int, finest: float, levels: int) -> ArrayMesh:
	var verts := PackedVector3Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	@warning_ignore("integer_division")
	var half: int = grid / 2
	@warning_ignore("integer_division")
	var hole: int = grid / 4
	for level in levels:
		var s := finest * pow(2.0, level)
		var base := verts.size()
		var row := grid + 1
		for j in range(-half, half + 1):
			for i in range(-half, half + 1):
				verts.append(Vector3(i * s, 0.0, j * s))
				var off := Vector2.ZERO
				var outer := absi(i) == half or absi(j) == half
				if outer and level < levels - 1:
					if absi(j) == half and absi(i) != half and posmod(i, 2) == 1:
						off = Vector2(s, 0.0)
					elif absi(i) == half and absi(j) != half and posmod(j, 2) == 1:
						off = Vector2(0.0, s)
				uv2.append(off)
		for j in grid:
			for i in grid:
				var x0 := i - half
				var z0 := j - half
				# Quads inside the hole belong to the finer level.
				if level > 0 and x0 >= -hole and x0 + 1 <= hole and z0 >= -hole and z0 + 1 <= hole:
					continue
				var a := base + j * row + i
				var b := a + 1
				var c := a + row
				var d := c + 1
				# Diagonal toward the centre on every quadrant: the rings look the same each way.
				if (x0 < 0) == (z0 < 0):
					idx.append_array([a, d, b, a, c, d])
				else:
					idx.append_array([a, c, b, b, c, d])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


## Follow the camera at planet-local [param local_cam]: the patch's centre on the sea under it, snapped to the
## finest spacing on the anchor's tangent plane (gnomonic), and its tangent basis there; hidden high up.
func follow(local_cam: Vector3, anchor: Vector3, b1: Vector3, b2: Vector3, material: Material, layers_mask: int) -> void:
	_anchor = anchor
	_b1 = b1
	_b2 = b2
	var altitude := local_cam.length() - _sea_radius
	_poll_bathy()
	if altitude >= MAX_ALTITUDE_M or material == null:
		hidden_reason = "altitude %.0f m" % altitude if material != null else "no material"
		visible = false
		return
	var a := anchor * _sea_radius
	var up_c := local_cam.normalized()
	# The camera's ground point on the anchor's tangent plane (gnomonic), snapped, and back onto the sphere.
	var on_plane := up_c * (_sea_radius / up_c.dot(anchor))
	var u := (on_plane - a).dot(b1)
	var v := (on_plane - a).dot(b2)
	var step: float = FINEST_M[quality]
	u = roundf(u / step) * step
	v = roundf(v / step) * step
	var center := (a + b1 * u + b2 * v).normalized() * _sea_radius
	var up := center.normalized()
	var e1 := (b1 - up * b1.dot(up)).normalized()
	var e2 := up.cross(e1).normalized()
	position = center
	set_instance_shader_parameter(&"chunk_origin_mod", Vector3(fposmod(center.x, 8192.0), fposmod(center.y, 8192.0),
			fposmod(center.z, 8192.0)))
	set_instance_shader_parameter(&"chunk_center_local", center)
	set_instance_shader_parameter(&"sea_patch_e1", e1)
	set_instance_shader_parameter(&"sea_patch_e2", e2)
	if _bathy_center != Vector3.INF:
		set_instance_shader_parameter(&"sea_bathy_offset", center - _bathy_center)
	if (_bathy_center == Vector3.INF or center.distance_to(_bathy_center) > BATHY_MOVE_M) and _bathy_task < 0:
		_start_bathy(center, e1, e2)
	# Shown once the bathymetry under it is the camera's (and has water): never a stale one from a jump away.
	var fresh := _bathy_center != Vector3.INF and center.distance_to(_bathy_center) <= 2.0 * BATHY_MOVE_M
	visible = fresh and _has_water
	hidden_reason = "" if visible else ("waiting for the bathymetry" if not fresh else "no water in the bathymetry")
	if not visible:
		return
	if material_override != material:
		material_override = material
	layers = layers_mask
	# A texture set on a material rebuilds its uniform set: only when the bathymetry or the material changed.
	if _bathy_texture != null and material is ShaderMaterial and (_bathy_mat != material or _bathy_dirty):
		(material as ShaderMaterial).set_shader_parameter(&"sea_bathy", _bathy_texture)
		(material as ShaderMaterial).set_shader_parameter(&"sea_bathy_span", BATHY_SPAN_M)
		(material as ShaderMaterial).set_shader_parameter(&"sea_bathy_e1", _bathy_e1)
		(material as ShaderMaterial).set_shader_parameter(&"sea_bathy_e2", _bathy_e2)
		_bathy_mat = material
		_bathy_dirty = false


## Tells [param sheet] the depths under this mesh, [param table] what the breaking leaves of the waves there (SeaSheet.bed_under).
func tell_bed(sheet: SeaSheet, table: PackedVector4Array) -> void:
	if visible and _bathy_texture != null:
		sheet.bed_under(_bathy_texture, BATHY_SPAN_M, _bathy_e1, _bathy_e2, position - _bathy_center, bathy_range.x, table)
	else:
		sheet.no_bed()


## The same surface seen from below, drawn with [param material] (sea_underside.gdshader); null: no more.
func show_below(material: ShaderMaterial) -> void:
	if material == null or not visible:
		if _below != null:
			_below.visible = false
		return
	if _below == null:
		_below = MeshInstance3D.new()
		_below.name = "Underside"
		_below.mesh = mesh
		_below.custom_aabb = custom_aabb
		_below.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_below)
	_below.visible = true
	_below.layers = layers
	_below.material_override = material
	for k: StringName in OWN:
		var value: Variant = get_instance_shader_parameter(k)
		if value != null:
			_below.set_instance_shader_parameter(k, value)


func _start_bathy(center: Vector3, e1: Vector3, e2: Vector3) -> void:
	var data := _data
	var sea := data.sea_level()
	_bathy_task = PerfTasks.add_task("sea_near_patch", func() -> void:
		var t0 := Time.get_ticks_usec()
		# R: the water's depth over the ground as drawn (tiles and the biome's relief); G (ocean step 5): over the tiles
		# alone, smoothed over a kilometre (SHORE_SMOOTH_TEXELS): the bed the shore's waves feel. Their phase grows by
		# k / slope per metre of depth (190 rad/m on the 0.23 % beach): a centimetre of relief, or the 734 m texels of the
		# tiles, bent their crests into loops.
		# B, A (ocean step 6, a body with a computed beach: PlanetData.shore_profile): the signed distance to the waterline
		# of the exported surface (m, positive inland) and its slope, what the bores' phase runs over (sea_shore's
		# shore_phase_beach): smooth and near-linear where the depth is not, so a 32 m texel holds it.
		var beach := data.shore_on()
		var img := Image.create_empty(BATHY_SIZE, BATHY_SIZE, false, Image.FORMAT_RGBAF if beach else Image.FORMAT_RGF)
		var tiles := PackedFloat32Array()
		tiles.resize(BATHY_SIZE * BATHY_SIZE)
		var wet := false
		var lo := INF
		var hi := -INF
		var bad := 0
		# Near another biome the ground keeps a part of its relief only (PlanetChunk.relief_fades).
		var dirs: Array[PackedVector3Array] = []
		for j in BATHY_SIZE:
			var row := PackedVector3Array()
			for i in BATHY_SIZE:
				row.append((center + e1 * (((i + 0.5) / BATHY_SIZE - 0.5) * BATHY_SPAN_M)
						+ e2 * (((j + 0.5) / BATHY_SIZE - 0.5) * BATHY_SPAN_M)).normalized())
			dirs.append(row)
		var kept := PlanetChunk.relief_fades_at(data, dirs, BATHY_SIZE - 1)
		for j in BATHY_SIZE:
			for i in BATHY_SIZE:
				var dir := dirs[j][i]
				var tile_h := data.sample_height_for_direction(dir)
				var relief := BiomeRelief.offset(dir, data.radius, data.biome_at(dir))
				var ground := tile_h + relief * (1.0 if kept.is_empty() else kept[j * BATHY_SIZE + i])
				var depth := sea - ground
				var smooth := sea - tile_h
				# A river comes down to the sea here, its own water stands there: this patch is cut out (sea_surface.gdshader). So is it on its
				# banks, over the ground as the river raised it: between two texels it would come back over the river, under its water.
				if data.has_rivers():
					var by_bank: bool = data._river_native.Bank(dir).x < 1.5 * BATHY_SPAN_M / BATHY_SIZE
					if by_bank:
						depth = sea - data._river_native.Ground(dir, ground, 0.0)
					if data._river_native.Covers(dir) or (by_bank and depth <= 0.0 and depth > -3.0):
						depth = -1.0
				if is_nan(depth) or is_inf(depth):
					bad += 1
					depth = 100.0  # no height here (yet): open water, the depth test still draws the shore
				if is_nan(smooth) or is_inf(smooth):
					smooth = 100.0
				wet = wet or depth > 0.0
				lo = minf(lo, depth)
				hi = maxf(hi, depth)
				tiles[j * BATHY_SIZE + i] = smooth
				var xg := data.shore_at(dir) if beach else Vector3.ZERO
				img.set_pixel(i, j, Color(depth, 0.0, clampf(xg.y, -50000.0, 50000.0), xg.z))
		# Up a river, past the texels that touch the sea, lower than the swash's own cut (sea_refraction.gdshader): its shell, lifted over what it
		# takes for a beach, stood as a pale sheet over the river.
		if data.has_rivers():
			for j in BATHY_SIZE:
				for i in BATHY_SIZE:
					var c := img.get_pixel(i, j)
					if c.r != -1.0:
						continue
					var by_sea := false
					for q in 9:
						@warning_ignore("integer_division")
						by_sea = by_sea or img.get_pixel(clampi(i + q % 3 - 1, 0, BATHY_SIZE - 1), clampi(j + q / 3 - 1, 0, BATHY_SIZE - 1)).r > 0.0
					if not by_sea:
						img.set_pixel(i, j, Color(-3.0, c.g, c.b, c.a))
		var smoothed := SeaNearPatch.box_blur(tiles, BATHY_SIZE, SHORE_SMOOTH_TEXELS)
		var slope_sum := 0.0
		var slope_n := 0
		var texel := BATHY_SPAN_M / BATHY_SIZE
		for j in range(1, BATHY_SIZE - 1):
			for i in range(1, BATHY_SIZE - 1):
				var d := smoothed[j * BATHY_SIZE + i]
				if d > 0.05 and d < 3.0:
					var gx := smoothed[j * BATHY_SIZE + i + 1] - smoothed[j * BATHY_SIZE + i - 1]
					var gy := smoothed[(j + 1) * BATHY_SIZE + i] - smoothed[(j - 1) * BATHY_SIZE + i]
					slope_sum += sqrt(gx * gx + gy * gy) / (2.0 * texel)
					slope_n += 1
		for j in BATHY_SIZE:
			for i in BATHY_SIZE:
				var c := img.get_pixel(i, j)
				img.set_pixel(i, j, Color(c.r, smoothed[j * BATHY_SIZE + i], c.b, c.a))
		_bathy_mutex.lock()
		_bathy_pending = img
		_bathy_pending_center = center
		_bathy_pending_e1 = e1
		_bathy_pending_e2 = e2
		bathy_ms = (Time.get_ticks_usec() - t0) / 1000.0
		bathy_range = Vector3(lo, hi, bad)
		_shore_slope_pending = slope_sum / slope_n if slope_n > 0 else 0.0
		_has_water = wet
		_bathy_mutex.unlock())


## How far the sea lies open around [param center] (planet-local, m), what a wind or a swell can raise waves over: the
## longest stretch of water, each direction's averaged (their geometric mean) with those within 45 degrees of it, as a wind's
## effective fetch is: a narrow arm, however long, counts for little more than its width. [param is_water] tells whether the
## sea is there, from a unit direction and its distance to the centre (m). -1 without any water near.
static func open_water(center: Vector3, is_water: Callable) -> float:
	var up := center.normalized()
	var radius := center.length()
	var e1 := up.cross(Vector3.UP if absf(up.y) < 0.9 else Vector3.RIGHT).normalized()
	var e2 := up.cross(e1)
	var reach := PackedFloat32Array()
	var any := false
	for k in OPEN_DIRS:
		var d := e1 * cos(TAU * k / OPEN_DIRS) + e2 * sin(TAU * k / OPEN_DIRS)
		var from := -1.0
		var length := 0.0
		var r := OPEN_FIRST_M
		while r <= OPEN_FAR_M:
			if is_water.call(up * cos(r / radius) + d * sin(r / radius), r):
				if from < 0.0:
					from = 0.0 if r == OPEN_FIRST_M else r
				length = r - from
			elif from >= 0.0 or r > OPEN_SHORE_M:
				break
			r *= OPEN_GROWTH
		if from >= 0.0:
			any = true
			if length + from >= OPEN_FAR_M / OPEN_GROWTH:
				length = OPEN_FAR_M
		reach.append(length)
	if not any:
		return -1.0
	var best := 0.0
	for k in OPEN_DIRS:
		var sum := 0.0
		for j in range(-2, 3):
			sum += log(maxf(reach[posmod(k + j, OPEN_DIRS)], 100.0))
		best = maxf(best, exp(sum / 5.0))
	return best


## A box average of the [param size] x [param size] grid [param v] over (2 [param r] + 1)^2 cells, separable, edges
## clamped: a slope is kept, the texels' corners rounded.
static func box_blur(v: PackedFloat32Array, size: int, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(size * size)
	var out := PackedFloat32Array()
	out.resize(size * size)
	var n := float(2 * r + 1)
	for j in size:
		for i in size:
			var s := 0.0
			for d in range(-r, r + 1):
				s += v[j * size + clampi(i + d, 0, size - 1)]
			tmp[j * size + i] = s / n
	for j in size:
		for i in size:
			var s := 0.0
			for d in range(-r, r + 1):
				s += tmp[clampi(j + d, 0, size - 1) * size + i]
			out[j * size + i] = s / n
	return out


func _poll_bathy() -> void:
	if _bathy_task < 0 or not WorkerThreadPool.is_task_completed(_bathy_task):
		return
	PerfTasks.wait(_bathy_task, "sea_near_patch")
	_bathy_task = -1
	_bathy_mutex.lock()
	var img := _bathy_pending
	var c := _bathy_pending_center
	_bathy_e1 = _bathy_pending_e1
	_bathy_e2 = _bathy_pending_e2
	_bathy_pending = null
	_bathy_mutex.unlock()
	if img == null:
		return
	if _bathy_texture == null:
		_bathy_texture = ImageTexture.create_from_image(img)
	else:
		_bathy_texture.update(img)
	_bathy_dirty = true  # its axes at least are new
	_bathy_center = c
	shore_slope = _shore_slope_pending


func _exit_tree() -> void:
	if _bathy_task >= 0:
		PerfTasks.wait(_bathy_task, "sea_near_patch")
		_bathy_task = -1
