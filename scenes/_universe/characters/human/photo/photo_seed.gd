class_name PhotoSeed
extends RefCounted
## The skin's seed (CharacterAppearance.skin_seed) of a character made from a photo.
##
## A seed settles by chance what no slider does: how deep the lines of each part of a face are, over those of its age (ComplexionMaps),
## how marked its lids' fold is, and the temper it rests in, cheerful, sad or stern (FaceLife). On people nobody knows that is what makes
## them somebody. Of a person on a photo it is not for chance to say: a woman of 32 was given crow's feet twice as deep as at her age, one
## who smiled a sad mouth. So of several hundred seeds the one is kept that gives most people's lines, and the photo's own smile, faintly.

## How many seeds are looked among.
const AMONG: int = 600
## The temper left of an ordinary smile on the photo (FaceFit's, 1), and the most of it.
const CHEER: float = 0.2
const CHEER_MOST: float = 0.22
## How far off its temper may be for the price of one zone's lines a third deeper than most people's.
const TEMPER_PRICE: float = 0.03


## The seed, from [param from] on, for the face of a photo that smiles as much as [param smile] (0 not at all, 1 an ordinary smile).
static func of(from: int, smile: float) -> int:
	var most: PackedFloat32Array = ComplexionMaps.line_depths(1.0, 0.0, -1)
	most.append(ComplexionMaps.LID_FOLD / ComplexionMaps.LINES_FULL)
	var cheer := Vector3(minf(CHEER * maxf(smile, 0.0), CHEER_MOST), 0.0, 0.0)
	var best: int = from
	var nearest: float = INF
	for i: int in AMONG:
		var tried: int = (from + i) & 0xFFFFFFFF
		var off: float = 0.1 * FaceLife.temper_of(tried).distance_squared_to(cheer) / (TEMPER_PRICE * TEMPER_PRICE)
		if off >= nearest:
			continue
		var own: PackedFloat32Array = ComplexionMaps.line_depths(1.0, 0.0, tried % ComplexionMaps.SEEDS)
		own.append(ComplexionMaps.lid_fold(0.0, 0.0, tried % ComplexionMaps.SEEDS))
		for zone: int in own.size():
			off += pow(log(own[zone] / most[zone]), 2.0)
		if off < nearest:
			nearest = off
			best = tried
	return best
