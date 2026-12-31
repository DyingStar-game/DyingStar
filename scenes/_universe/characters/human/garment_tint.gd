class_name GarmentTint
extends RefCounted

## The colours a garment may be dyed in: the `tint` CharacterAppearance keeps beside each garment worn (0 = its own colours,
## else a position in DYES + 1). Only what is strongly blue in the garment's picture takes the dye -- a shirt, not its
## white sleeves, its trims or its logo -- with the picture's own lights and folds. (A garment with a `tint_mask` could say
## it itself; none has one yet.)
##
## The dye is laid by the shader (garment_dye.gdshaderinc), on the garment's own full-size picture: no picture is made.

## [hue, share of the saturation kept, share of the brightness kept]. Append only: a look stores the position.
const DYES: Array = [
	[0.015, 0.80, 0.80],  # brick
	[0.20, 0.55, 0.62],  # olive
	[0.11, 0.80, 1.00],  # mustard
	[0.60, 0.10, 0.80],  # grey
	[0.60, 0.15, 0.36],  # charcoal
	[0.46, 0.65, 0.65],  # green
	[0.10, 0.12, 1.20],  # sand
	[0.90, 0.45, 0.55],  # plum
]
## What changes nothing.
const PLAIN := Vector3(0.6, 1.0, 1.0)
## The tint of a garment whose dye is a parameter of who wears it (HumanAppearance.dye), its material being the same for
## everyone: another material on a skinned body is a hitch of some 40 ms, and the crowd changes colours all the time.
const WORN_BY_EACH := 255
## The hues that take the dye, and the saturation from which they do, a little then fully: denim is
## under it.
const HUE_FROM := 0.5
const HUE_TO := 0.72
const SATURATION_FROM := 0.52
const SATURATION_TO := 0.64

## The tint [param look] wears [param asset] in (0: its own colours, or not a garment of the look).
static func tint_of(asset: HumanAssetData, look: CharacterAppearance) -> int:
	if asset == null or look == null or asset.kind != &"garment":
		return 0
	var entries := CharacterAppearance.garment_entries()
	for g: Array in look.garments:
		if String(entries[g[0]]["id"]) == String(asset.id):
			return int(g[1]) if int(g[1]) <= DYES.size() or int(g[1]) == WORN_BY_EACH else 0
	return 0


## The dye of [param tint] as the shaders take it (its own colours: GarmentTint.PLAIN, which changes nothing).
static func vector(tint: int) -> Vector3:
	if tint == WORN_BY_EACH:
		return Vector3(-1.0, 1.0, 1.0)
	return Vector3(DYES[tint - 1][0], DYES[tint - 1][1], DYES[tint - 1][2]) if tint > 0 and tint <= DYES.size() else PLAIN


## One colour (sRGB) dyed in [param tint]. Pure.
static func dyed_colour(c: Color, tint: int) -> Color:
	if tint < 1 or tint > DYES.size() or c.h < HUE_FROM or c.h > HUE_TO:
		return c
	var share := smoothstep(SATURATION_FROM, SATURATION_TO, c.s)
	if share <= 0.0:
		return c
	var to: Array = DYES[tint - 1]
	return c.lerp(Color.from_hsv(to[0], c.s * to[1], minf(c.v * to[2], 1.0), c.a), share)
