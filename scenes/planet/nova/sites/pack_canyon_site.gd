extends RefCounted

## The canyons of the modifier pack (CanyonLines) as a landform of NovaSites: where a point of the
## ground the chunk draws (already carved) stands in them, by CanyonPackSetNative.ShadeAt — x the canyon's weight,
## y the floor's (0.95 in the bed), z the band (0 floor, 1 cliff, 2 talus, 3 bench, 4 cone, 5 above the rim).

## The debris weight from which a canyon point is the foot of a wall: cones (1), talus (0.85), benches (0.6) and the
## floor along the walls (0.25 + 0.5 × the share of the way to the wall).
const FOOT_W := 0.55


## The pack canyon set reaching chunk ([param nside], [param ipix]), null when none does.
static func chunk(data: RefCounted, nside: int, ipix: int) -> Variant:
	if not data.has_pack_canyons():
		return null
	return data.pack_canyon_chunk_set(nside, ipix, 1.5 * HEALPix.pixel_side_length(nside, data.radius))


static func zone(state: Variant, up: Vector3, altitude_m: float) -> String:
	return canyon_zone(debris_weight((state as RefCounted).ShadeAt(up, altitude_m)))


## A canyon's zone (NovaSites) from its debris weight [param w]: the foot of its walls or the middle of its bed,
## "" where nothing lies.
static func canyon_zone(w: float) -> String:
	if w <= 0.0:
		return ""
	return "canyon/wall_foot" if w >= FOOT_W else "canyon/bed"


## A pack canyon point's debris weight: a cone 1, a talus
## 0.85, a bench 0.6, the floor from 0.75 against the walls to 0.25 in the bed; 0 on a cliff, above the rim and off
## the canyon.
static func debris_weight(shade: Vector4) -> float:
	if shade.x <= 0.5:
		return 0.0
	match roundi(shade.z):
		4:
			return 1.0
		2:
			return 0.85
		3:
			return 0.6
		0:
			return 0.25 + 0.5 * (1.0 - clampf(shade.y, 0.0, 1.0))
	return 0.0
