class_name DmFineMeshNode
## The fine mesh of a Dying Mountain volcano, laid over the 25 m terrain (DmFineMesh in
## native/DmFineMeshNative.cs builds it from the same height function as the terrain layer).
## Client side for now: the server's collision will be built from the same arrays.

## Grid pitch of the fine mesh (m).
const PITCH_M := 4.0
## Cells along one side of a piece (culled one by one).
const PIECE_CELLS := 64
## Pitch of the ground grid read under the volcano (m): the ground WITHOUT the volcano is smooth.
const GROUND_PITCH_M := 50.0
## The mesh's rim sinks this deep under the terrain (m), so no edge shows.
const RIM_SINK_M := 25.0
## The mesh is lifted this much (m) over the terrain it doubles at the foot.
const LIFT_M := 0.4
## Drawn up to this distance (m); terrain_biome.gdshaderinc sinks the terrain under it within the same range.
const RANGE_M := 6000.0

## Past this distance (m) a piece is drawn from the coarse grid (COARSE_PITCH_M) instead of the fine one.
const FINE_RANGE_M := 1800.0
const COARSE_PITCH_M := 16.0
## The coarse grid lies this much lower (m): it never shows through the fine one where both are drawn.
const COARSE_DROP_M := 1.5

const SHADER := "res://scenes/planet/volcano/dm_roche.gdshader"
const TEX := "res://assets/_universe/environment/terrain/"
const MASSIF_SHADER := "res://scenes/planet/volcano/dm_massif.gdshader"
const SHORE_SHADER := "res://scenes/planet/volcano/shore_cliff.gdshader"
const SHORE_WALL_SHADER := "res://scenes/planet/volcano/shore_wall.gdshader"

## The rock of a massif, one set drawn per massif: [dark, grey, pale, rust, share of rust]. Sober on purpose: real
## faces are greys first, the colour only comes in patches (dm_massif.gdshader).
const MASSIF_PALETTES := [
	[Color(0.250, 0.245, 0.245), Color(0.375, 0.365, 0.350), Color(0.460, 0.445, 0.405), Color(0.430, 0.320, 0.240), 0.45],  # grey granite
	[Color(0.235, 0.215, 0.210), Color(0.350, 0.320, 0.300), Color(0.445, 0.405, 0.360), Color(0.415, 0.275, 0.210), 0.70],  # iron rich
	[Color(0.215, 0.225, 0.240), Color(0.325, 0.335, 0.345), Color(0.430, 0.435, 0.430), Color(0.390, 0.330, 0.270), 0.20],  # slate
	[Color(0.235, 0.235, 0.215), Color(0.355, 0.345, 0.305), Color(0.455, 0.435, 0.370), Color(0.420, 0.345, 0.225), 0.55],  # ochre
	[Color(0.235, 0.220, 0.235), Color(0.355, 0.330, 0.335), Color(0.465, 0.425, 0.420), Color(0.400, 0.290, 0.260), 0.40],  # corundum
	[Color(0.195, 0.190, 0.190), Color(0.290, 0.280, 0.270), Color(0.390, 0.375, 0.350), Color(0.370, 0.280, 0.215), 0.35],  # dark basalt
]


## The Dying Mountain rock material of a relief whose plane is (east, up, north). [param volcano_h] and
## [param crater_r] (m) tint a volcano (ash, oxides, dark crater); 0 for a mountain chain.
static func material(east: Vector3, up: Vector3, north: Vector3, dust: Color, volcano_h := 0.0,
		crater_r := 1.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHADER)
	m.set_shader_parameter("t_couleur", load(TEX + "dm_rock_albedo.jpg"))
	m.set_shader_parameter("t_mineraux", load(TEX + "dm_rock_mineraux.png"))
	m.set_shader_parameter("t_bruit", load(TEX + "dm_rock_bruit.png"))
	m.set_shader_parameter("moyenne", 0.03066)
	# Half the ground's colour, half the bench's dust: a very dark ground would spot the slopes with black.
	m.set_shader_parameter("poussiere", dust.lerp(Color(0.21, 0.19, 0.17), 0.5))
	# Fondu au pied (dm_roche.gdshader) : la couleur du sol, assombrie comme le rend la texture du terrain.
	m.set_shader_parameter("sol_couleur", dust.darkened(0.3))
	m.set_shader_parameter("altitude_volcan", volcano_h)
	m.set_shader_parameter("rayon_cratere", maxf(1.0, crater_r))
	# relief frame (planet axes, origin at its centre on the sphere) -> site frame: x east, y up, z south.
	var b := Basis(east, up, -north).transposed()
	if volcano_h > 0.0:
		# Near the base every flat is under the dust, as on the bench; the vent sits at (1200, -1200).
		m.set_shader_parameter("pied", Vector2(12.0, 45.0))
		m.set_shader_parameter("monde_vers_site", Transform3D(b, Vector3(1200.0, 0.0, -1200.0)))
	else:
		m.set_shader_parameter("monde_vers_site", Transform3D(b, Vector3.ZERO))
	return m


## The rock of a Dying Mountain massif (dm_massif.gdshader), in the plane (east, up, north). [param look_seed], its
## record's seed, draws its palette and where it reads the noise: the same on every machine, another for the next massif.
static func massif_material(east: Vector3, up: Vector3, north: Vector3, dust: Color, look_seed: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(MASSIF_SHADER)
	m.set_shader_parameter("t_rock", load(TEX + "dm_rock_scans.png"))
	m.set_shader_parameter("t_noise", load(TEX + "dm_rock_noise3d.png"))
	m.set_shader_parameter("t_blocks", load(TEX + "dm_rock_blocks3d.png"))
	m.set_shader_parameter("t_block_id", load(TEX + "dm_rock_blocks3d_id.png"))
	# Its beds and joints: turned and leaning its own way.
	m.set_shader_parameter("joints", Basis(Vector3.RIGHT, 0.12 + 0.3 * _look_draw(look_seed, 5))
			* Basis(Vector3.UP, TAU * _look_draw(look_seed, 4)))
	m.set_shader_parameter("poussiere", dust.lerp(Color(0.21, 0.19, 0.17), 0.5))
	m.set_shader_parameter("monde_vers_site", Transform3D(Basis(east, up, -north).transposed(), Vector3.ZERO))
	var palette: Array = MASSIF_PALETTES[int(_look_draw(look_seed, 0) * MASSIF_PALETTES.size())]
	m.set_shader_parameter("rock_dark", palette[0])
	m.set_shader_parameter("rock_grey", palette[1])
	m.set_shader_parameter("rock_pale", palette[2])
	m.set_shader_parameter("rock_rust", palette[3])
	m.set_shader_parameter("rust_share", palette[4])
	m.set_shader_parameter("massif_offset", Vector3(_look_draw(look_seed, 1), _look_draw(look_seed, 2), _look_draw(look_seed, 3)))
	return m


## A shore cliff's rock (Dying Cliffs, shore_cliff.gdshader): chameleon corundum in big flat faces, its blocks those of
## the line's relief ([param fine], a ShoreCliffFineNative: its joints and block sizes); [param slabs]: the ground's slabs
## inland of it (DmFineField._shore_slabs, {} for none), carried on by the rim on the top; [param radius]: the body's (m).
static func shore_material(east: Vector3, up: Vector3, north: Vector3, fine: RefCounted, radius: float,
		slabs := {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHORE_SHADER)
	m.set_shader_parameter("t_rock", load(TEX + "dm_rock_scans.png"))
	m.set_shader_parameter("t_noise", load(TEX + "dm_rock_noise3d.png"))
	m.set_shader_parameter("monde_vers_site", Transform3D(Basis(east, up, -north).transposed(), Vector3.ZERO))
	m.set_shader_parameter("joints", fine.Joints())
	m.set_shader_parameter("block_size", fine.BlockSizes())
	m.set_shader_parameter("lip_alt", float(fine.Lip()))
	m.set_shader_parameter("planet_radius", radius)
	_rock_hue(m, slabs)
	if slabs.has("prm"):
		m.set_shader_parameter("slab_rock", load(TEX + "dm_rock_scans.png"))
		m.set_shader_parameter("slab_prm", slabs.prm)
		for k in ["c0", "c1", "c2"]:
			var c: Color = slabs[k]
			m.set_shader_parameter("slab_" + k, Vector3(c.r, c.g, c.b))
	return m


## A shore cliff's wall drawn by its own mesh (Dying Cliffs, shore_wall.gdshader, ShoreWallField): photographed rock
## on the three axes (two scales), chameleon corundum hues drifting slowly in broad stretches, dark hollows; its lid on
## the top carries the ground's slabs ([param slabs], DmFineField._shore_slabs). [param lip]: the lip's altitude (m).
static func shore_wall_material(east: Vector3, up: Vector3, north: Vector3, radius: float, lip: float,
		slabs := {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(SHORE_WALL_SHADER)
	m.set_shader_parameter("t_rock", load(TEX + "dm_rock_scans.png"))
	m.set_shader_parameter("t_noise", load(TEX + "dm_rock_noise3d.png"))
	m.set_shader_parameter("monde_vers_site", Transform3D(Basis(east, up, -north).transposed(), Vector3.ZERO))
	m.set_shader_parameter("lip_alt", lip)
	m.set_shader_parameter("planet_radius", radius)
	_rock_hue(m, slabs)
	if slabs.has("prm"):
		m.set_shader_parameter("slab_rock", load(TEX + "dm_rock_scans.png"))
		m.set_shader_parameter("slab_prm", slabs.prm)
		for k in ["c0", "c1", "c2"]:
			var c: Color = slabs[k]
			m.set_shader_parameter("slab_" + k, Vector3(c.r, c.g, c.b))
	return m


## The cliff's rock drawn toward its plateau's rock (NovaBody.rock_hue_mod, [param slabs].mod): its four hues multiplied
## by it, then mixed with the rock's own colour at their lightness ([param slabs].tint, NovaBody.rock_wall_tint).
## Nothing set for white corundum (the shader's own hues, the look of the first site).
static func _rock_hue(m: ShaderMaterial, slabs: Dictionary) -> void:
	var mod: Color = slabs.get("mod", Color.WHITE)
	var tint: Color = slabs.get("tint", Color(1.0, 1.0, 1.0, 0.0))
	if mod == Color.WHITE and tint.a <= 0.0:
		return
	for k: String in SHORE_HUES:
		m.set_shader_parameter(k, wall_hue(SHORE_HUES[k], mod, tint))


## A shore cliff wall hue [param h] on a plateau rock: times its pull [param mod], then mixed with lum(h) × the rock's
## chroma by its share ([param tint].a). terrain_biome's shore_wall_rock does the same.
static func wall_hue(h: Color, mod: Color, tint: Color) -> Color:
	var c := Color(minf(h.r * mod.r, 1.0), minf(h.g * mod.g, 1.0), minf(h.b * mod.b, 1.0))
	var lum := 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
	return c.lerp(Color(minf(lum * tint.r, 1.0), minf(lum * tint.g, 1.0), minf(lum * tint.b, 1.0)), tint.a)


## The shore cliff's hues on white corundum, as shore_cliff.gdshader and shore_wall.gdshader set them.
const SHORE_HUES := {"hue_rose": Color(0.56, 0.34, 0.34), "hue_bordeaux": Color(0.43, 0.23, 0.26),
		"hue_green": Color(0.37, 0.41, 0.37), "hue_ochre": Color(0.52, 0.42, 0.30)}


## A number in [0, 1[ from a massif's seed, its [param k]-th draw (integers only: no libm, no engine hash).
static func _look_draw(look_seed: int, k: int) -> float:
	var x := (look_seed * 73856093 + (k + 1) * 19349663) & 0x7FFFFFFF
	for i in 3:
		x = ((x ^ (x >> 15)) * 48271 + 11) & 0x7FFFFFFF
	return x / 2147483648.0
