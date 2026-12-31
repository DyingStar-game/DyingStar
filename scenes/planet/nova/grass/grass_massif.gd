extends RefCounted
## An Earth-like massif (DmFineField, DmEarth) wears on its lower slopes the grass of the country it stands in: its finest tiles are
## ground of the grass's (GrassField), as the terrain's chunks are, and its shader is told what the terrain's is (dm_earth.gdshader,
## grass_floor.gdshaderinc). Loaded by path.

## Side (m) of the tiles that carry blades, the finest (DmFineField.LEVELS), and their quads a side.
const TILE_M := 256.0
const QUADS := 64
## Between these shares of the massif's rise the country's grass thins out, and the massif's own ground takes over.
const BARE := Vector2(0.10, 0.45)
## Those tiles as they are drawn: their pitch, how deep they sink where the rock has not risen, up to what height of it (m; DmFineField,
## DmFineMesh.FootM).
const PITCH_M := 4.0
const SINK_M := 16.0
const FOOT_M := 15.0
## No river near, in the second byte of a vertex's cover (GrassField.cover_of).
const NO_BANK := 63 << 8
## So deep (m) under the terrain, a tile's blades are left out; under so much of a massif, the terrain's.
const HIDDEN_M := 1.5
const BURIED_M := 4.0
## A tile's variants are asked, a chunk's massif looked for, this many times a side.
const CUTS := 4
const CHUNK_CUTS := 8


## Worker: a tile just built (DmFineField.tile_arrays) gets what the grass needs of it, on [param mesh]. Gives what tell() passes on:
## [the Nova variants at its corners -- south-west, south-east, north-west, north-east --, its side].
static func country(rel: RefCounted, mesh: Mesh, x0: float, y0: float, size: float, arr: Array) -> Array:
	var ids := PackedInt32Array()
	var cuts := CUTS if size <= TILE_M else 1
	for j in cuts + 1:
		for i in cuts + 1:
			ids.append(rel.data.nova_variant_at(rel.dir_at(x0 + i * size / cuts, y0 + j * size / cuts)))
	if size <= TILE_M:
		_carry(mesh, ids, arr)
	return [Vector4(ids[0], ids[cuts], ids[ids.size() - 1 - cuts], ids[ids.size() - 1]), size]


## The tile's vertices, the variant that grows on each, and what keeps it off (no river runs under a massif).
static func _carry(mesh: Mesh, ids: PackedInt32Array, arr: Array) -> void:
	var n := (QUADS + 1) * (QUADS + 1)
	var rise: PackedColorArray = arr[3]
	var look: PackedColorArray = arr[4]
	var vid := PackedInt32Array()
	vid.resize(n)
	var cover := PackedInt32Array()
	cover.resize(n)
	var grows := false
	@warning_ignore("integer_division")
	var step := QUADS / CUTS
	for k in n:
		@warning_ignore("integer_division")
		var y := k / (QUADS + 1)
		var x := k % (QUADS + 1)
		# The nearest of the points asked, or the next as one gets away from it: two countries mingle over the vertices between.
		var toss := (k * 7919) % step
		vid[k] = ids[mini((y + toss) / step, CUTS) * (CUTS + 1) + mini((x + toss) / step, CUTS)]
		var bare := smoothstep(BARE.x, BARE.y, rise[k].r)
		if drawn_over_plain(look[k].r) < -HIDDEN_M:
			bare = 1.0
		cover[k] = roundi(255.0 * bare) | NO_BANK
		grows = grows or bare < 1.0
	if grows:
		mesh.set_meta("nova_grid", (arr[0] as PackedVector3Array).slice(0, n))
		mesh.set_meta("nova_vid", vid)
		mesh.set_meta("nova_res", QUADS)
		mesh.set_meta("grass_cover", cover)


## How high over the plain (m) the finest tiles are drawn where the massif is [param high] metres high (DmFineMesh.BuildTile);
## under 0 they are under the terrain.
static func drawn_over_plain(high: float) -> float:
	return high - SINK_M * (1.0 - smoothstep(0.0, FOOT_M, high))


## Passes on to the tile [param mi] what country() said of it ([param edges], the tile's own), where it stands being [param origin].
static func tell(mi: MeshInstance3D, edges: Dictionary, origin: Vector3) -> void:
	if edges.has("country"):
		mi.set_instance_shader_parameter("country_ids", edges.country[0])
		mi.set_instance_shader_parameter("country_m", edges.country[1])
		# As the terrain's chunk_origin_mod: the same patches at the same place.
		mi.set_instance_shader_parameter("country_at", Vector3(fposmod(origin.x, 8192.0), fposmod(origin.y, 8192.0), fposmod(origin.z, 8192.0)))


## The Earth-like massifs' fields under [param terrain] (PlanetTerrain).
static func fields_of(terrain: Node3D) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var held: Variant = terrain.get(&"_dm_chain_nodes")
	for f: Dictionary in (held as Dictionary).values() if held is Dictionary else []:
		var node: Variant = f.get("node")
		if is_instance_valid(node) and node.get(&"_rel") != null and not node._rel.earth.is_empty():
			out.append(node)
	return out


## Their tiles that carry grass, as GrassField.chunks_of wants them.
static func tiles_of(terrain: Node3D) -> Array:
	var out: Array = []
	for field in fields_of(terrain):
		for key: String in field._tiles:
			var mi: MeshInstance3D = field._tiles[key].node
			if mi != null and mi.mesh.has_meta("grass_cover"):
				var at := key.split("_")
				out.append({"mesh_instance": mi, "center": mi.position, "side": TILE_M, "ix": int(at[1]), "iy": int(at[2]),
						"face": 12 + absi(field._rel.look_seed) % 1000})
	return out


## Their shaders are told what the ground's is, and where the sun stands.
static func tell_shaders(terrain: Node3D, ground: ShaderMaterial, to_sun: Vector3) -> void:
	for field in fields_of(terrain):
		var m := field._mat as ShaderMaterial
		if m != null:
			for k: String in ["grass_floor", "grass_floor_m"]:
				m.set_shader_parameter(k, ground.get_shader_parameter(k))
			m.set_shader_parameter("star_dir_world", to_sun)


## GrassField.cover_of for the terrain's chunks of [param data]: the massifs over them, the rivers through them. Any thread.
static func over_chunk(center: Vector3, grid: PackedVector3Array, res: int, data: PlanetData) -> PackedInt32Array:
	var under := buries(center, grid, res, data)
	var banks := _banks(data, grid, center)
	var out := PackedInt32Array()
	if under.is_empty() and banks.is_empty():
		return out
	out.resize(grid.size())
	for k in grid.size():
		out[k] = (0 if under.is_empty() else under[k]) | (NO_BANK if banks.is_empty() else banks[k] << 8)
	return out


## How far from a river's water each vertex of [param grid] is (GrassField.cover_of's second byte), [] where none runs near.
static func _banks(data: PlanetData, grid: PackedVector3Array, center: Vector3) -> PackedByteArray:
	var rivers: Variant = data.get(&"_river_native")
	return rivers.BankSteps(grid, center) if rivers != null and rivers.has_method(&"BankSteps") else PackedByteArray()


## 255 at each vertex of a chunk that lies deep under a massif, [] where there is none.
static func buries(center: Vector3, grid: PackedVector3Array, res: int, data: PlanetData) -> PackedByteArray:
	var out := PackedByteArray()
	if res < CHUNK_CUTS:
		return out
	var level := mini(data.export_nside, MountainRelief.DM_MASK_NSIDE)
	var zones: Array = data.get_chunk_mountain_zones(level, HEALPix.vec2pix_nest(level, center.normalized()))
	if not zones.any(func(z: MountainRelief.Zone) -> bool: return z.dm != null):
		return out
	var over := PackedFloat64Array()
	var most := 0.0
	for j in CHUNK_CUTS + 1:
		for i in CHUNK_CUTS + 1:
			@warning_ignore("integer_division")
			var d := (center + grid[(j * res / CHUNK_CUTS) * (res + 1) + i * res / CHUNK_CUTS]).normalized()
			var at: Array = MountainRelief.dm_massif_at(data, d)
			over.append(drawn_over_plain(at[1].dm.HeightAt(d, data.radius, PITCH_M, at[0])) - data.marsh_over_rock(d) if at[1] != null else -SINK_M)
			most = maxf(most, over[over.size() - 1])
	if most < BURIED_M:
		return out
	out.resize(grid.size())
	for k in grid.size():
		@warning_ignore("integer_division")
		var y := float(k / (res + 1)) * CHUNK_CUTS / res
		var x := float(k % (res + 1)) * CHUNK_CUTS / res
		var i := mini(int(x), CHUNK_CUTS - 1)
		var j := mini(int(y), CHUNK_CUTS - 1)
		var o := j * (CHUNK_CUTS + 1) + i
		var high := lerpf(lerpf(over[o], over[o + 1], x - i), lerpf(over[o + CHUNK_CUTS + 1], over[o + CHUNK_CUTS + 2], x - i), y - j)
		out[k] = 255 if high > BURIED_M else 0
	return out
