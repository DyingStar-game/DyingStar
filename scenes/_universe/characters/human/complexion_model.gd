class_name ComplexionModel
extends Resource

## What the skin of a face is made of, over its UV square: the mean complexion of people of an age, a sex and a skin tone,
## what redness and tired eyes do to it, the ways one person's differs from another's, and how mottled each part of a face
## is. Statistics: the colours of the 13 faces of Multiface, filmed under an even light, and what age, sex and origin change
## on the photos of 2 769 adults of FFHQ, whose light would else be taken for skin (shade reddens it, a highlight whitens
## it); all laid on our head (tools/character/complexion). No part of anyone's skin is in it. Packed by
## pack_complexion.tscn: never edit by hand.
##
## Every grid covers the face's UV square, row by row from the top; those marked "left half" are symmetric and stored as
## their left half alone. Values are 16-bit floats, little-endian; a skin's colour is two numbers, ln(red / green) and
## ln(blue / green), over the cheeks' and the forehead's.

const PATH: String = "res://assets/_universe/characters/human/complexion_model.res"

## The mean skin: 128 x 128 (left half), per cell 8 traits (1, age, age squared, tone, tone squared, East Asian, sex, sex x
## age: ComplexionNative.Bake) x 2.
@export var mean: PackedByteArray
## Lightness (ln) the skin's colour does not tell: all of the lips', how much darker than the rest the lids are, how much lighter the
## cheekbones and the nose's ridge: 128 x 128 (left half) x the same 8 traits.
@export var own_light: PackedByteArray
## What one standard deviation of redness, then of shadows under the eyes, changes: 128 x 128 (left half) x 2 x (red / green,
## blue / green, lightness).
@export var axes: PackedByteArray
## The other ways people's skins differ, one standard deviation each: 128 x 128 (left half) x components x 2.
@export var parts: PackedByteArray
## Where the lips are, where the skin under the eyes is, and the cheeks' and forehead's skin every colour is told over, 0..1:
## 128 x 128 (left half) x 3.
@export var places: PackedByteArray
## How far the skin's mottling varies, per band (3 to 6 mm, 6 to 12, 12 to 24): 3 x 64 x 64 (left half) x (red / green, blue /
## green that goes with it, blue / green alone), standard deviations.
@export var mottle: PackedByteArray
## The painted skin a complexion takes the place of: the light and the dark one, 256 x 256 each, linear rgb.
@export var painted: PackedByteArray
## Where a complexion shows, 0..255: 256 x 256 bytes. It fades out before the ears, the neck and the scalp, which no photo
## shows well.
@export var cover: PackedByteArray
## Which of the face's lines are where, 0..255: 64 x 64 (left half) x 10 zones (ComplexionMaps.LINES_MAN's nine, then the upper lids'
## fold; made with the lines by tools/character/skin_detail/make_face_lines.py). How deep a person's are in each is baked with
## their colours.
@export var line_zones: PackedByteArray


static func load_shared() -> ComplexionModel:
	return load(PATH) as ComplexionModel if ResourceLoader.exists(PATH) else null
