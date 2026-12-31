extends Node3D
## Looks for the NPCs people must recognise (a mayor, a merchant) and for the others, women and men apart: draws them,
## photographs them side by side and writes their codes (CharacterAppearance.encode) for the NPC client
## (services/npc, src/client/looks.yaml).
##
##   godot res://tools/npc/npc_looks.tscn -- --shots=/some/dir --out=/some/looks.yaml [--roles=mayor,merchant]
##
## A look is CharacterAppearance.random of the first seeds that give the sex and the age, dressed for the role.

## role -> the ages (years), how many of each sex, and the suits with the dyes (GarmentTint) they are worn in, per sex
## ({} = as drawn).
const ROLES := {
	"mayor": {
		"age": [46.0, 68.0], "count": 12, "seed": 1000,
		"male": [["mh_male_casualsuit01", 0]],
		"female": [["mh_female_casualsuit01", 5], ["mh_female_casualsuit01", 8], ["mh_female_casualsuit01", 4]],
	},
	"merchant": {
		"age": [28.0, 60.0], "count": 12, "seed": 5000,
		"male": [["mh_male_casualsuit02", 3], ["mh_male_casualsuit02", 8], ["mh_male_casualsuit02", 7]],
		"female": [["mh_female_casualsuit01", 3], ["mh_female_casualsuit01", 6], ["mh_female_casualsuit01", 7]],
	},
	"villager": { "age": [18.0, 77.0], "count": 40, "seed": 9000 },
}
const SHOES := { "male": "mh_shoes04", "female": "mh_shoes04_female" }
const STEP_M := 0.75
var _shots := ""
var _out := ""


func _ready() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			_shots = a.get_slice("=", 1)
		elif a.begins_with("--out="):
			_out = a.get_slice("=", 1)
	_stage()
	await get_tree().process_frame
	var lines := PackedStringArray(["# Written by the game's tools/npc/npc_looks.tscn; do not edit. role -> sex -> looks",
			"# (CharacterAppearance.encode, what the character creator makes)."])
	for role: String in ROLES:
		lines.append("%s:" % role)
		for sex: String in ["female", "male"]:
			var looks := _looks_of(ROLES[role], sex)
			lines.append("  %s:" % sex)
			for look: CharacterAppearance in looks:
				lines.append("    - \"%s\"" % look.encode())
			if _shots != "":
				await _photograph(looks.slice(0, 12), "%s_%s" % [role, sex])
	if _out != "":
		var f := FileAccess.open(_out, FileAccess.WRITE)
		f.store_string("\n".join(lines) + "\n")
	get_tree().quit()


func _looks_of(role: Dictionary, sex: String) -> Array:
	var ids: Array = CharacterAppearance.garment_entries().map(func(e: Dictionary) -> String: return e["id"])
	var youngest := HumanMacros.age_of(role["age"][0])
	var oldest := HumanMacros.age_of(role["age"][1])
	var out: Array = []
	var seed_value: int = role["seed"]
	while out.size() < int(role["count"]):
		seed_value += 1
		var look := CharacterAppearance.random(seed_value)
		var age: float = look.macros["age"]
		if look.is_female() != (sex == "female") or age < youngest or age > oldest:
			continue
		var suits: Array = role.get(sex, [])
		if not suits.is_empty():
			var suit: Array = suits[out.size() % suits.size()]
			look.garments = CharacterAppearance.dressed([[ids.find(suit[0]), suit[1]], [ids.find(SHOES[sex]), 0]], sex)
		look.canonicalise()
		out.append(look)
	return out


func _photograph(row: Array, title: String) -> void:
	var made: Array[Node] = []
	for i in row.size():
		var puppet: Node3D = load("res://scenes/_universe/characters/humanoids/human_puppet.tscn").instantiate()
		puppet.position = Vector3((i - (row.size() - 1) / 2.0) * STEP_M, 0, 0)
		add_child(puppet)
		made.append(puppet)
		var looks := puppet.find_children("*", "HumanAppearance", true, false)
		(looks[0] as HumanAppearance).set_appearance_now(row[i])
		var anim := puppet.find_children("*", "AnimationPlayer", true, false)
		if not anim.is_empty() and (anim[0] as AnimationPlayer).has_animation(&"ds_idle"):
			(anim[0] as AnimationPlayer).play(&"ds_idle")
	for _i in 40:
		await get_tree().process_frame
	RenderingServer.force_draw()
	var img := get_viewport().get_texture().get_image()
	img.save_png(_shots.path_join(title + ".png"))
	for n in made:
		n.queue_free()


func _stage() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.5, 0.55, 0.6)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.9, 0.9, 0.95)
	env.environment.ambient_light_energy = 0.8
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, 25, 0)
	add_child(sun)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.2
	camera.position = Vector3(0, 0.95, 6)
	add_child(camera)
	camera.make_current()
