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
