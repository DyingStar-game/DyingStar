class_name PhotoSeed
extends RefCounted
## The skin's seed (CharacterAppearance.skin_seed) of a character made from a photo.
##
## A seed settles by chance what no slider does: how deep the lines of each part of a face are, over those of its age (ComplexionMaps),
## how marked its lids' fold is, what its chin's dimple looks like, the temper it rests in, cheerful, sad or stern (FaceLife), and which
## half of it moves more than the other (CharacterAppearance.lopsided). On people nobody knows that is what makes them somebody. Of a
## person on a photo it is not for chance to say: a woman of 32 was given crow's feet twice as deep as at her age, one who smiled a sad
## mouth, one of 20 with an even smile a smirk.
##
## So first the skin is looked for whose lines are the photo's, or most people's where it does not tell (the seed modulo
## ComplexionMaps.SEEDS), then, of the seeds that give that skin, the one that keeps the photo's own smile, faintly, and as even.

## How many of a skin's seeds are looked among.
const AMONG: int = 4000
## The temper left of an ordinary smile on the photo (FaceFit's, 1), and the most of it.
const CHEER: float = 0.2
const CHEER_MOST: float = 0.22
## How far off its temper may be, for the price of its smile as uneven again as UNEVEN_PRICE's x, or its brows as its y: no photo tells
## these, and most people have little of it.
const TEMPER_PRICE: float = 0.03
const UNEVEN_PRICE := Vector2(0.03, 0.08)
## What a dimple of another shape than the photo's costs, as much as one zone's lines so many times deeper (their logarithm), squared;
## and one a whole height off (both ends of where chins have it).
const CLEFT_PRICE := Vector2(1.5, 2.0)


## The seed for the face of a photo that smiles as much as [param smile] (0 not at all, 1 an ordinary smile), as unevenly as [param uneven]
## (FaceFromPhoto.uneven_smile()), the skins' seeds looked among from [param from] on. [param lines]: how much deeper its lines are than
## most people's, zone by zone (the logarithm), where they are told; [param cleft]: of what shape its chin's dimple is (0 to 2) and at
## what height (0..1), or empty (both PhotoLines.wear()'s).
static func of(from: int, smile: float, uneven: float = 0.0, lines := PackedFloat32Array(), cleft := PackedFloat32Array()) -> int:
	var skin: int = ComplexionMaps.nearest_skin(lines, PackedFloat32Array() if cleft.is_empty() else PackedFloat32Array([
			cleft[0], cleft[1], CLEFT_PRICE.x, CLEFT_PRICE.y]))
	var cheer := Vector3(minf(CHEER * maxf(smile, 0.0), CHEER_MOST), 0.0, 0.0)
	var rounds: int = 0xFFFFFFFF / ComplexionMaps.SEEDS
	var first: int = from % rounds
	var best: int = skin
	var nearest: float = INF
	for i: int in AMONG:
		var tried: int = skin + (first + i) % rounds * ComplexionMaps.SEEDS
		var off: float = FaceLife.temper_of(tried).distance_squared_to(cheer) / (TEMPER_PRICE * TEMPER_PRICE)
		if off >= nearest:
			continue
		off += ((CharacterAppearance.lopsided_of(tried) - Vector2(uneven, 0.0)) / UNEVEN_PRICE).length_squared()
		if off < nearest:
			nearest = off
			best = tried
	return best
