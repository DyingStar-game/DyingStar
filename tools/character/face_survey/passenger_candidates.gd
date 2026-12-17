extends Control

## People to choose the intro shuttle's passengers from: for each passenger of ShuttleCabin, who sits there now and
## COUNT others of the same sex and age (within AGE_SLACK years), drawn by CharacterAppearance.random() -- seeds that
## fall on that age, never an age changed afterwards: face, wrinkles and hair go together. Of varied origins (at most
## MAX_PER_GROUP of one group a passenger), each in the outfit they drew. Rendered through the character creator's
## own preview: face from the front and three-quarter, then the whole body standing.
## Writes <out>/<passenger>_<seed>_<view>.png (seed "now" for who sits there today) and <out>/candidates.json, whose
## "look" (CharacterAppearance.encode) is what passenger_looks.gd keeps.
##
## Needs a GPU (not --headless):
##   godot --path . res://tools/character/face_survey/passenger_candidates.tscn -- --out=/tmp/passengers
##   [--passengers=3,7] those only; [--from=200000] the first seed tried (another 10: a seed no earlier run reached);
##   [--count=10]; [--skip=12,57] seeds refused; [--list] no render, candidates.json only

const ShuttleCabin := preload("res://levels/intro_shuttle/shuttle_cabin.gd")
## View name -> [yaw (rad), image size (px), framing, camera zoom].
const VIEWS: Dictionary = {
	"front": [0.0, Vector2i(480, 600), &"face", 1.0],
	"three_quarter": [0.6, Vector2i(480, 600), &"face", 1.0],
	"body": [0.35, Vector2i(400, 800), &"body", 1.4],
}
## Years a candidate may be from the passenger they would replace.
const AGE_SLACK: float = 2.0
## Candidates of one passenger drawn from the same of random()'s six groups of origins.
const MAX_PER_GROUP: int = 2
const GROUPS: int = 6
## Frames drawn before a capture, once the look and the camera are set.
const SETTLE_FRAMES: int = 4

var _out: String = ""
var _preview: CreatorPreview


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_out = String(args.get("out", "user://passenger_candidates"))
	DirAccess.make_dir_recursive_absolute(_out)
	var only: PackedStringArray = String(args.get("passengers", "")).split(",", false)
	var seats: int = ShuttleCabin.SEATED.size() + ShuttleCabin.STANDING.size()
	var wanted: Array[int] = []
	for i in seats:
		if only.is_empty() or only.has(str(i)):
			wanted.append(i)
	var plan: Array = _pick_people(wanted, int(args.get("from", "1")), int(args.get("count", "10")),
			String(args.get("skip", "")).split(",", false))
	var f := FileAccess.open(_out.path_join("candidates.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(plan, "\t"))
	f.close()
	if not args.has("list"):
		await _render(plan)
	print("passenger candidates: done, %s" % _out)
	get_tree().quit()


## Per passenger {"passenger", "female", "years", "people": [{"id", "years", "origins", "look"}...]}, the first of
## the people being who sits there now ("now"). Every seed serves once.
func _pick_people(wanted: Array[int], first_seed: int, count: int, skip: PackedStringArray) -> Array:
	var plan: Array = []
	for i in wanted:
		var now := CharacterAppearance.from_uuid("Refugee%02d" % i)
		plan.append({"passenger": i, "female": now.is_female(), "years": now.years(), "people": [_person("now", now)],
				"groups": {}})
	var missing: int = plan.size() * count
	var seed_value: int = first_seed
	while missing > 0:
		if not skip.has(str(seed_value)):
			var look := CharacterAppearance.random(seed_value)
			var group: int = mini(_main_origin(look), GROUPS - 1)
			for entry: Dictionary in plan:
				if (entry["people"] as Array).size() > count or entry["female"] != look.is_female() \
						or absf(look.years() - float(entry["years"])) > AGE_SLACK \
						or int(entry["groups"].get(group, 0)) >= MAX_PER_GROUP:
					continue
				entry["groups"][group] = int(entry["groups"].get(group, 0)) + 1
				(entry["people"] as Array).append(_person(str(seed_value), look))
				missing -= 1
				break
		seed_value += 1
	print("passenger candidates: seeds %d..%d" % [first_seed, seed_value - 1])
	return plan


static func _person(id: String, look: CharacterAppearance) -> Dictionary:
	return {"id": id, "years": look.years(), "origins": Array(look.origins), "look": look.encode()}


static func _main_origin(look: CharacterAppearance) -> int:
	var main: int = 0
	for i in CharacterAppearance.ORIGINS:
		if look.origins[i] > look.origins[main]:
			main = i
	return main


func _render(plan: Array) -> void:
	_preview = (load("res://ui/character_creator/creator_preview.gd") as GDScript).new()
	_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_preview)
	_preview.set_process(false)
	_preview.stretch = false
	_preview._viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await get_tree().process_frame
	for entry: Dictionary in plan:
		for person: Dictionary in entry["people"]:
			_preview._looks.set_appearance_now(CharacterAppearance.decode(person["look"]))
			_settle_pose()
			for view: String in VIEWS:
				var setup: Array = VIEWS[view]
				_preview._viewport.size = setup[1]
				_preview.focus(setup[2])
				_preview._yaw = setup[0]
				_preview._zoom = setup[3]
				for i in SETTLE_FRAMES:
					_preview._place_camera(1.0)
					await get_tree().process_frame
				RenderingServer.force_draw(false)
				_preview._viewport.get_texture().get_image().save_png(
						_out.path_join("%02d_%s_%s.png" % [entry["passenger"], person["id"], view]))
		print("passenger candidates: passenger %d rendered" % entry["passenger"])


## Everyone in the same instant of the idle clip, the face and the hair at rest: the people are compared, not a moment.
func _settle_pose() -> void:
	for node: Node in _preview.find_children("*", "AnimationPlayer", true, false):
		var player := node as AnimationPlayer
		if player.has_animation(&"Idle"):
			player.play(&"Idle")
			player.seek(0.0, true)
			player.pause()
	for face: Node in _preview.find_children("*", "FaceLife", true, false):
		face.set_process(false)
	var motion: HairMotion = HairMotion.of(_preview)
	if motion != null:
		motion.set_process(false)
