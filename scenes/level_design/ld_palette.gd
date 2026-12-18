class_name LdPalette
extends RefCounted
## The colours a level designer paints volumes with. A volume stores an index (`tint`), never a colour:
## a short, safe value on the wire, and a palette that can be retuned without touching the builds.
## Index 0 is the bare grid: drawn with the floor's own texture (ld_grid.gdshader, `bare`), shown as its
## grey wherever a colour stands for it (the wheel, the panel, the map, the capture).

const COLOURS: Array[Color] = [
	Color(0.5, 0.5, 0.52),       # grid: the floor's grey
	Color(1.0, 0.42, 0.38),      # red
	Color(1.0, 0.66, 0.30),      # orange
	Color(1.0, 0.90, 0.38),      # yellow
	Color(0.52, 0.92, 0.46),     # green
	Color(0.40, 0.88, 0.92),     # cyan
	Color(0.46, 0.62, 1.0),      # blue
	Color(0.74, 0.52, 1.0),      # purple
	Color(1.0, 0.56, 0.84),      # pink
	Color(0.78, 0.62, 0.46),     # brown
]
## Localisation keys of the colours, in the same order (the wheel and the panel name them).
const NAME_KEYS: Array[String] = [
	"%%LD_TINT_GRID", "%%LD_TINT_RED", "%%LD_TINT_ORANGE", "%%LD_TINT_YELLOW", "%%LD_TINT_GREEN",
	"%%LD_TINT_CYAN", "%%LD_TINT_BLUE", "%%LD_TINT_PURPLE", "%%LD_TINT_PINK", "%%LD_TINT_BROWN",
]


## A valid index from anything a client sent: out of range or not a number is the bare grid.
static func clamp_index(value: Variant) -> int:
	if not (value is int or value is float):
		return 0
	var i := int(value)
	return i if i >= 0 and i < COLOURS.size() else 0


static func colour(index: int) -> Color:
	return COLOURS[clamp_index(index)]
