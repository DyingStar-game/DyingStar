extends Node

## The looks of the hair library's renders (assets/_universe/characters/human/hair_library.json, what PhotoHair matches a
## photo's hair against): the cuts CharacterAppearance.random() draws -- those people wear, as often as they wear them,
## a woman's on a woman's plain head and a man's on a man's -- each on the same head, fair skin and dark hair (what the
## segmenter reads best), no beard. Drawn uniformly over the settings, as the first library was, most of its cuts were
## ones nobody wears, and a photo's nearest ones were as often long as short. Run headless:
##   godot --headless --path . res://tools/character/face_survey/hair_library_looks.tscn -- --out=<dir> [--count=200] [--seed=9000]
##       [--short=0] [--long=0]
## Writes <dir>/looks.json (name -> look: "f0000", "m0000"..., for photo_pairs.tscn --looks) and <dir>/cuts.txt
## ("<name> <female 0|1> <cut bytes, hex>" a line, for pack_hair_library.py); --count is per sex. No person's data.
## --short adds that many short cuts on the man's head ("s0000"...), drawn evenly over what a short cut can be (SHORT_*)
## instead of from random(): what random() draws comes from statistics that were themselves read through this library,
## so a cut it does not hold is never read, never learnt, and never drawn -- no render was short with a receding
## hairline, and such a man's photo matched the one receding render there was, long hair combed back (2026-12-13).
## With --count=0 the short cuts alone are written, to add to a library's renders.
## --long adds that many long cuts worn loose on the woman's head ("l0000"...), drawn evenly too (LONG_*), for the same
## reason: long hair lay flat on the skull, the tallest renders were the un-parted ones combed back, and every photo
## of full hair matched those -- so the statistics held next to no centre parting, and random() drew a library with
## none tall, parted and with a full hairline (2026-12-13). With --count=0 --short=0 they are written alone.

## A short cut's hair on top (m), drawn evenly: from just past the stubble to what still stands clear of the ears.
const SHORT_TOP := Vector2(0.012, 0.08)
## Its sides against the top, how far it stands off the head, how thick it is, and how low its hairline comes.
const SHORT_SIDES := Vector2(0.1, 0.75)
const SHORT_VOLUME := Vector2(0.05, 0.6)
const SHORT_DENSITY := Vector2(0.4, 0.7)
const SHORT_LOW_LINE := Vector2(0.0, 0.15)
## Its curl, one of these as likely as another: straight twice, waving, curly, coily.
const SHORT_CURLS: Array[float] = [0.05, 0.15, 0.35, 0.65, 0.9]
## The share of short cuts with a fringe, a receding hairline and a balding crown, and how far each goes.
const SHORT_FRINGE_SHARE: float = 0.25
const SHORT_FRINGE := Vector2(0.1, 0.5)
const SHORT_RECEDING_SHARE: float = 0.5
const SHORT_RECEDING := Vector2(0.1, 0.7)
const SHORT_BALDING_SHARE: float = 0.3
const SHORT_BALDING := Vector2(0.1, 0.6)

## A long cut's hair on top (m), drawn evenly: from a bob to the middle of the back.
const LONG_TOP := Vector2(0.12, 0.5)
## Its sides against the top, how far it stands off the head, how thick it is, and how low its hairline comes.
const LONG_SIDES := Vector2(0.5, 0.95)
const LONG_VOLUME := Vector2(0.0, 1.0)
const LONG_DENSITY := Vector2(0.4, 0.7)
const LONG_LOW_LINE := Vector2(0.0, 0.15)
## Its curl, one of these as likely as another, and its parting: four in six wear one (the middle twice).
const LONG_CURLS: Array[float] = [0.05, 0.15, 0.35, 0.65, 0.9]
const LONG_PARTS: Array[int] = [HairCut.Part.CENTRE, HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.RIGHT,
		HairCut.Part.CROWN, HairCut.Part.BACK]
## The share of long cuts with a fringe and with a receding hairline, and how far each goes.
const LONG_FRINGE_SHARE: float = 0.25
const LONG_FRINGE := Vector2(0.1, 0.7)
const LONG_RECEDING_SHARE: float = 0.25
const LONG_RECEDING := Vector2(0.1, 0.4)

func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if not args.has("out"):
		push_error("needs --out=<dir>")
		get_tree().quit(1)
		return
	var count: int = int(args.get("count", "200"))
	var seed_value: int = int(args.get("seed", "9000"))
	var looks: Dictionary = {}
	var lines: PackedStringArray = []
	var made: Array[int] = [0, 0]  # per sex: men, women
	var seen: Dictionary = {}
	while made[0] < count or made[1] < count:
		var drawn: CharacterAppearance = CharacterAppearance.random(seed_value)
		seed_value += 1
		var female: int = int(drawn.is_female())
		var cut: String = drawn.cut.to_bytes().hex_encode()
		if drawn.hair == 0 or made[female] >= count or seen.has([female, cut]):
			continue
		seen[[female, cut]] = true
		var look: CharacterAppearance = CharacterAppearance.preset("default_female" if female == 1 else "default_male")
		look.hair = drawn.hair
		look.cut = HairCut.from_bytes(drawn.cut.to_bytes())
		look.beard = 0
		var name: String = "%s%04d" % ["f" if female == 1 else "m", made[female]]
		looks[name] = look.encode()
		lines.append("%s %d %s" % [name, female, look.cut.to_bytes().hex_encode()])
		made[female] += 1
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for i: int in int(args.get("short", "0")):
		var cut := HairCut.new()
		cut.set_top_length(rng.randf_range(SHORT_TOP.x, SHORT_TOP.y))
		cut.sides = rng.randf_range(SHORT_SIDES.x, SHORT_SIDES.y)
		cut.volume = rng.randf_range(SHORT_VOLUME.x, SHORT_VOLUME.y)
		cut.density = rng.randf_range(SHORT_DENSITY.x, SHORT_DENSITY.y)
		cut.low_line = rng.randf_range(SHORT_LOW_LINE.x, SHORT_LOW_LINE.y)
		cut.curl = SHORT_CURLS[rng.randi() % SHORT_CURLS.size()]
		var fringed: bool = rng.randf() < SHORT_FRINGE_SHARE
		var fringe: float = rng.randf_range(SHORT_FRINGE.x, SHORT_FRINGE.y)
		var receding: bool = rng.randf() < SHORT_RECEDING_SHARE
		var recession: float = rng.randf_range(SHORT_RECEDING.x, SHORT_RECEDING.y)
		var balding: bool = rng.randf() < SHORT_BALDING_SHARE
		var crown_bald: float = rng.randf_range(SHORT_BALDING.x, SHORT_BALDING.y)
		cut.fringe = fringe if fringed else 0.0
		cut.recession = recession if receding else 0.0
		cut.crown_bald = crown_bald if balding else 0.0
		var look: CharacterAppearance = CharacterAppearance.preset("default_male")
		look.hair = 1
		look.cut = HairCut.from_bytes(cut.to_bytes())
		look.beard = 0
		var name: String = "s%04d" % i
		looks[name] = look.encode()
		lines.append("%s 0 %s" % [name, look.cut.to_bytes().hex_encode()])
	var long_rng := RandomNumberGenerator.new()  # its own numbers: the short cuts keep theirs
	long_rng.seed = hash([int(args.get("seed", "9000")), "long"])
	for i: int in int(args.get("long", "0")):
		var cut := HairCut.new()
		cut.set_top_length(long_rng.randf_range(LONG_TOP.x, LONG_TOP.y))
		cut.sides = long_rng.randf_range(LONG_SIDES.x, LONG_SIDES.y)
		cut.volume = long_rng.randf_range(LONG_VOLUME.x, LONG_VOLUME.y)
		cut.density = long_rng.randf_range(LONG_DENSITY.x, LONG_DENSITY.y)
		cut.low_line = long_rng.randf_range(LONG_LOW_LINE.x, LONG_LOW_LINE.y)
		cut.curl = LONG_CURLS[long_rng.randi() % LONG_CURLS.size()]
		cut.part = LONG_PARTS[i % LONG_PARTS.size()]
		var fringed: bool = long_rng.randf() < LONG_FRINGE_SHARE
		var fringe: float = long_rng.randf_range(LONG_FRINGE.x, LONG_FRINGE.y)
		var receding: bool = long_rng.randf() < LONG_RECEDING_SHARE
		var recession: float = long_rng.randf_range(LONG_RECEDING.x, LONG_RECEDING.y)
		cut.fringe = fringe if fringed else 0.0
		cut.recession = recession if receding else 0.0
		var look: CharacterAppearance = CharacterAppearance.preset("default_female")
		look.hair = 1
		look.cut = HairCut.from_bytes(cut.to_bytes())
		look.beard = 0
		var name: String = "l%04d" % i
		looks[name] = look.encode()
		lines.append("%s 1 %s" % [name, look.cut.to_bytes().hex_encode()])
	DirAccess.make_dir_recursive_absolute(String(args["out"]))
	var file := FileAccess.open(String(args["out"]).path_join("looks.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(looks, "\t"))
	file.close()
	file = FileAccess.open(String(args["out"]).path_join("cuts.txt"), FileAccess.WRITE)
	file.store_string("\n".join(lines) + "\n")
	file.close()
	print("HAIR LIBRARY LOOKS %d -> %s (seeds up to %d)" % [looks.size(), args["out"], seed_value])
	get_tree().quit()
