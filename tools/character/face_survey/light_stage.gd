extends "res://tools/character/face_survey/photo_pairs.gd"

## A light stage for our characters: each look bare and from the front, in the ambient light alone, then under one lamp at a time.
## Light adds up, so any light a photo was taken in is some mix of these pictures: put on our head, what the photo has over it is no
## longer its light (../complexion/own_light.py). A dev tool.
##
## Needs a GPU (not --headless):
##   godot --path . res://tools/character/face_survey/light_stage.tscn -- --looks=<looks.json> --out=<dir> [--size=512] [--moved=<json>]
##
## --moved: { shape key: weight } added to every face (../real_heads/population.py --cheeks').
##
## Writes <out>/<name>_<k>.png, as linear light: k = 0 the ambient light's, then a lamp of RISES x SIDES (and of OVERHEAD) each, and
## <out>/lamps.json: the lamps' rise and side (degrees), in that order.

## The lamps: how high over the face, how far to its right (degrees), and those near its top.
const RISES: Array[float] = [-20.0, 5.0, 30.0, 55.0]
const SIDES: Array[float] = [-75.0, -45.0, -15.0, 15.0, 45.0, 75.0]
const OVERHEAD: float = 80.0
const OVERHEAD_SIDES: Array[float] = [-60.0, 0.0, 60.0]
## A lamp of energy 1 square on fair skin stays under the picture's white.
const EXPOSURE: float = 0.5
## Frames drawn once a lamp is lit, before the capture (its shadow map is a frame late).
const LAMP_FRAMES: int = 3
## Height of the scene the pictures show at the face (m).
const STAGE_VIEW: float = 0.30


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var out: String = String(args.get("out", "user://light_stage"))
	DirAccess.make_dir_recursive_absolute(out)
	_preview = (load("res://ui/character_creator/creator_preview.gd") as GDScript).new()
	_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_preview)
	_preview.set_process(false)
	_preview.stretch = false
	_preview._viewport.size = Vector2i.ONE * int(args.get("size", "512"))
	_preview._viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_measured()
	var world: Environment = (_preview._viewport.find_children("*", "WorldEnvironment", true, false)[0] as WorldEnvironment).environment
	world.tonemap_exposure = EXPOSURE
	world.ambient_light_color = Color.WHITE
	var lights: Array[Node] = _preview._viewport.find_children("*", "DirectionalLight3D", true, false)
	for light: Node in lights.slice(1):
		(light as DirectionalLight3D).visible = false
	var lamp := lights[0] as DirectionalLight3D
	lamp.light_energy = 1.0
	lamp.light_color = Color.WHITE
	var lamps: Array = _lamps()
	var told := FileAccess.open(out.path_join("lamps.json"), FileAccess.WRITE)
	told.store_string(JSON.stringify(lamps))
	told.close()
	await get_tree().process_frame
	var looks: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args["looks"]))
	var moved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args["moved"])) if args.has("moved") else {}
	for name: String in looks:
		var look: CharacterAppearance = CharacterAppearance.decode(String(looks[name]))
		if look == null:
			push_warning("no look %s" % name)
			continue
		for key: String in moved:
			var id: int = CharacterAppearance.modifier_id(key)
			look.modifiers[id] = float(look.modifiers.get(id, 0.0)) + float(moved[key]) / CharacterAppearance.slider_range(key)
		_stand(look)
		for i in SETTLE_FRAMES:
			_aim()
			await get_tree().process_frame
		for k in lamps.size() + 1:
			lamp.visible = k > 0
			world.ambient_light_energy = 1.0 if k == 0 else 0.0
			if k > 0:
				lamp.rotation_degrees = Vector3(-float(lamps[k - 1][0]), float(lamps[k - 1][1]), 0.0)
			for i in LAMP_FRAMES:
				_aim()
				await get_tree().process_frame
			RenderingServer.force_draw(false)
			_preview._viewport.get_texture().get_image().save_png(out.path_join("%s_%02d.png" % [name, k]))
		print("light stage: ", name)
	get_tree().quit()


static func _lamps() -> Array:
	var out: Array = []
	for rise in RISES:
		for side in SIDES:
			out.append([rise, side])
	for side in OVERHEAD_SIDES:
		out.append([OVERHEAD, side])
	return out


## [param look] with neither hair nor beard, still, its face let go.
func _stand(look: CharacterAppearance) -> void:
	look.garments = CharacterAppearance.outfit_garments(OUTFIT).map(func(i: int) -> Array: return [i, 0])
	look.hair = 0
	look.beard = 0
	_preview._looks.set_appearance_now(look)
	for player: Node in _preview.find_children("*", "AnimationPlayer", true, false):
		(player as AnimationPlayer).stop()
	for face: Node in _preview.find_children("*", "FaceLife", true, false):
		face.set_process(false)
	_preview.focus(&"face")
	_hold("")
	_preview._yaw = 0.0
	_preview._zoom = 1.0


func _aim() -> void:
	_preview._place_camera(1.0)
	_preview._camera.fov = rad_to_deg(2.0 * atan(STAGE_VIEW * 0.5 / CreatorPreview.FACE_DISTANCE))
