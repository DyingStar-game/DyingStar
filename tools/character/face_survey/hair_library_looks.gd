extends Node

## The looks of the hair library's renders (assets/_universe/characters/human/hair_library.json, what PhotoHair matches a
## photo's hair against): the cuts CharacterAppearance.random() draws -- those people wear, as often as they wear them,
## a woman's on a woman's plain head and a man's on a man's -- each on the same head, fair skin and dark hair (what the
## segmenter reads best), no beard. Drawn uniformly over the settings, as the first library was, most of its cuts were
## ones nobody wears, and a photo's nearest ones were as often long as short. Run headless:
##   godot --headless --path . res://tools/character/face_survey/hair_library_looks.tscn -- --out=<dir> [--count=200] [--seed=9000]
## Writes <dir>/looks.json (name -> look: "f0000", "m0000"..., for photo_pairs.tscn --looks) and <dir>/cuts.txt
## ("<name> <female 0|1> <cut bytes, hex>" a line, for pack_hair_library.py); --count is per sex. No person's data.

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
	DirAccess.make_dir_recursive_absolute(String(args["out"]))
	var file := FileAccess.open(String(args["out"]).path_join("looks.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(looks, "\t"))
	file.close()
	file = FileAccess.open(String(args["out"]).path_join("cuts.txt"), FileAccess.WRITE)
	file.store_string("\n".join(lines) + "\n")
	file.close()
	print("HAIR LIBRARY LOOKS %d -> %s (seeds up to %d)" % [looks.size(), args["out"], seed_value])
	get_tree().quit()
