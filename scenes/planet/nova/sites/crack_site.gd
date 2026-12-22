extends RefCounted

## The canals of a corundum plateau (the crack network CrackCarve carves) as a landform of NovaSites: the foot of their
## walls, where the fallen rock lies, and their bed. Read from the network itself, so the rocks follow the carved walls.
## The ground's zone is not asked: a layer lies on its own variant's ground, and the plateaus' variants are the carved ones.

## How far from a wall its foot goes (m).
const FOOT_M := 34.0
const PlateauBlocks := preload("res://scenes/planet/plateau_blocks.gd")


## What [method zone] reads on chunk ([param nside], [param ipix]): [data, half a canal's width (m), whether something keeps
## the network off part of the chunk]; null on a body without the network and on a chunk no canal reaches.
static func chunk(data: RefCounted, nside: int, ipix: int) -> Variant:
	if not data.get("corundum_default_biome") or data.crack_width_m <= 0.0 or data.crack_spacing_m <= 0.0:
		return null
	var half: float = data.crack_width_m * 0.5
	var up := HEALPix.pix2vec_nest(nside, ipix)
	var side := HEALPix.pixel_side_length(nside, data.radius)
	# The distance to a canal changes by SNAP_REACH_SLOPE metres a metre at most.
	var canal := _edge(data, up) <= half + side * ArideDesertCorundumPlateauTerrain.SNAP_REACH_SLOPE
	var blocks: RefCounted = PlateauBlocks.native_script().new() if PlateauBlocks.native_script() != null else null
	if not canal and blocks == null:
		return null
	# A POI's sphere, a massif or a canyon near: the depth is asked at every point (dear), else nowhere.
	var masked: bool = not data.crack_pois_near(up, side).is_empty()
	var fxy := HEALPix.pix2face_xy(nside, ipix)
	for k in 5:
		if masked:
			break
		var at := Vector2(0.5, 0.5) if k == 4 else Vector2(k % 2, floorf(k * 0.5))
		masked = data.crack_factor(HEALPix._face_xy_to_vec(fxy.face, fxy.ix + at.x, fxy.iy + at.y, nside)) < 0.999
	return [data, half, masked, canal, blocks]


static func zone(state: Variant, up: Vector3, _altitude_m: float) -> String:
	var into: float = state[1] - _edge(state[0], up) if state[3] else -1.0
	if into <= 0.0 and state[4] != null:
		# Between two great blocks (PlateauBlocks).
		return "block/passage" if state[4].PassageAt(up * state[0].radius) > 0.6 else "block"
	if into <= 0.0 or (state[2] and state[0].crack_factor(up) < 0.5):
		return ""
	return crack_zone(into)


## The zone of a point [param into] metres inside a canal's wall.
static func crack_zone(into: float) -> String:
	return "crack/wall_foot" if into <= FOOT_M else "crack/bed"


static func _edge(data: RefCounted, up: Vector3) -> float:
	return ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(up, data.radius, data.crack_spacing_m,
			data.crack_width_m, 0.0, data.crack_noise())
