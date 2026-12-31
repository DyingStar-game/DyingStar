extends RefCounted

## The canals of a corundum plateau (the crack network CrackCarve carves) as a landform of NovaSites: the foot of their
## walls, where the fallen rock lies, and their bed. Read from the network itself, so the rocks follow the carved walls.
## The ground's zone is not asked: a layer lies on its own variant's ground, and the plateaus' variants are the carved ones.

## How far past the toe of the heap at a wall's foot (CanalTalus) its last stones lie (m).
const PAST_TOE_M := 5.0
const PlateauBlocks := preload("res://scenes/planet/plateau_blocks.gd")
const CanalTalus := preload("res://scenes/planet/canal_talus.gd")


## What [method zone] reads on chunk ([param nside], [param ipix]): [data, half a canal's width (m), whether something keeps
## the network off part of the chunk, whether a canal reaches it, the plateau's blocks, the heaps at the walls' foot]; null on
## a body without the network and on a chunk no canal reaches.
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
	return [data, half, masked, canal, blocks, CanalTalus.native_for(data, up * data.radius, 0.0) if canal else null]


static func zone(state: Variant, up: Vector3, _altitude_m: float) -> String:
	var into: float = state[1] - _edge(state[0], up) if state[3] else -1.0
	if into <= 0.0 and state[4] != null:
		# Between two great blocks (PlateauBlocks).
		return "block/passage" if state[4].PassageAt(up * state[0].radius) > 0.6 else "block"
	if into <= 0.0 or (state[2] and state[0].crack_factor(up) < 0.5):
		return ""
	return "crack/wall_foot" if state[5] != null and state[5].Holds(up, PAST_TOE_M) else "crack/bed"


## The heap of fallen rock at unit [param up] (NovaSites.lift_at): its height over the canal's floor and its normal.
static func surface(state: Variant, up: Vector3) -> Vector4:
	if state[5] == null:
		return Vector4.ZERO
	var heap: Vector4 = state[5].Surface(up)
	if heap.x > 0.0 and state[2]:
		heap.x *= state[0].crack_factor(up)
	return heap


static func _edge(data: RefCounted, up: Vector3) -> float:
	return ArideDesertCorundumPlateauTerrain.crack_edge_distance_m(up, data.radius, data.crack_spacing_m,
			data.crack_width_m, 0.0, data.crack_noise())
