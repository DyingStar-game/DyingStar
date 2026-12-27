extends Control

## Real faces against ours, close up: per photo, the character FaceFromPhoto.make makes of it at once (before the creator
## looks at it and puts its brows, lids and hair right, PhotoMirror: photo_likeness.tscn draws that), of the sex and age the list
## says, drawn through the creator's own preview (its lights, its portrait lens) from the front and three-quarter, large enough to
## judge the skin and the features beside the photo. A dev tool: photos and what is made of them stay beside the photos
## (~/datasets), never in the project.
##
## Needs a GPU (not --headless):
##   godot --path . res://tools/character/face_survey/photo_pairs.tscn -- --list=<photos.tsv> --out=<dir>
##       [--size=1024] [--view=0.30] [--looks=<looks.json>] [--set=<fields.json>] [--bare]
##       [--light=creator|softbox|sun[:deg]|soft|day[:deg]|top[:deg]|panel[:m]] [--linear] [--variants=<variants.json>]
##       [--lift=0.0] [--side=0.0] [--turn=<degrees>] [--rise=<degrees>] [--front] [--poses]
##       [--sweep=<field>:<v1>,<v2>...] [--plain=<name>:<female 0|1>:<years>:<origin index>;...]
##       [--random=<first seed>:<count>[:<origin index>[:<years>]]] [--mods=<name>=<slider key>:<weight>,...;...]
##       [--overlay] [--express=<expression>,...] [--aa=none|msaa2|msaa4|smaa|fxaa|taa] [--texture]
##
## photos.tsv: per line "<path>\t<female 0|1>\t<years>" (more columns are left out). Writes <out>/<name>_front.png,
## <out>/<name>_three_quarter.png and <out>/looks.json (name -> encoded look). With --looks the photos are not
## read again: the looks of an earlier run are drawn as they are (a change of shader or texture, compared on the
## same faces). --set: per name, CharacterAppearance fields to overwrite before drawing ({"03066": {"skin_tone": 0.2,
## "eye_colour": 0}}: what the photo's colours should have read as, to judge the skin under the right tone).
## --bare draws them without hair nor beard (the skin and the shape alone). --variants: shader settings to try, drawn
## one after the other on each look ({"shiny": {"Face": {"roughness_floor": 0.1}}}: per variant, per body zone of
## CharacterMaterials, shader parameters), written as <name>_<variant>_<view>.png -- the zones' shared materials are
## changed for this run only. The zone "Hair" is the head of hair seen from close by (HairPortrait).
## --view is the height of the scene the image shows at the face (m; a head is ~0.24),
## --sweep draws each look once per value of one of its fields (--sweep=eyebrows:0,1,2: the eyebrow styles), written
## as <name>_<field><value>_<view>.png. --lift and --side move what its centre looks at up and to the image's right
## (m): --view=0.10 --lift=-0.012 is the eyes. --turn is how far the second view (written as three_quarter) is turned,
## in degrees: 75 is a profile, -75 the other one (--turn=-77 --view=0.15 --side=-0.02 --lift=-0.05: an ear and the
## jaw under it).
## --rise is how high over the face the camera stands (degrees; the creator's is 3.4 under it, FFHQ's photographers were
## mostly 1 to 14 over it): a jaw seen from under looks heavier.
## --front leaves that second view out: half the time for a large series whose landmarks alone are read.
## --poses writes <out>/poses.json, per picture where the camera stood in the frame of the body at rest (_pose): what is read
## on the picture can be laid back on the head it shows (tools/character/real_heads/features.py).
## --plain draws no photo's face but plain ones, no slider moved (--plain="m25:0:25:2;m70:0:70:2": what age alone does
## to a man's face).
## --mods draws each look once more per set of sliders added to it, the weights in their shape keys' units
## (--mods="wide=Mouth_Lips_Length:1;soft=Jaw_Definition:-1,Chin_Width:0.5": what a shape does to a face), written as
## <name>_<set>_<view>.png beside the look as it is.
## --random draws CharacterAppearance.random()'s faces for a run of seeds (r<seed>), framed as the photos' are: what
## landmarks measured on them can be compared with those of photos; with an origin index, the first <count> seeds
## from <first seed> whose face is mostly of that origin (-1: of any), and with <years> only those at least that old
## (--random=8000:150:-1:40: what age does to hair, few random people being old). Every run writes <out>/faces.tsv:
## name, female, years, origin, skin tone.
## --express draws each look once more per expression held (FaceLife.EXPRESSIONS keys, or "all"), written as
## <name>_<expression>_<view>.png: how its shapes and its lines take a smile or a frown.
## --overlay also writes, per photo, <name>_overlay.png: the face of the photo with its landmarks (green) and those of
## the head made of it set on the photo (red, FaceFit.placed), a line from each to the other, and <out>/overlay.tsv:
## per photo, the mean gap of the face's inside and of its outline, in hundredths of the distance between the eyes.
## Landmarks that meet under a face that looks like anyone say the head follows its photo and the likeness is lost
## elsewhere; landmarks that part say where the fit did not follow.
## --aa: how the picture's edges are smoothed, the creator's own way otherwise (several joined by +: --aa=msaa2+smaa, most
## players' settings): hairs are drawn differently under MSAA or TAA (HairPortrait.smooths).
## --texture draws the face's skin as where on its texture each pixel is, in place of its colours (red u, green v, blue what
## 16 v has past the point; all else black): which part of the complexion's map a lip shows (../complexion/match_photos.py).
## photo_pairs_sheet.py lays each photo beside its renders.

## Name -> yaw (rad).
const VIEWS: Dictionary = {"front": 0.0, "three_quarter": 0.6}
## Frames drawn before a capture, once the look and the camera are set.
const SETTLE_FRAMES: int = 6
## --express: the steps a face is given to take its expression, and their length (s).
const HOLD_STEPS: int = 12
const HOLD_STEP_S: float = 0.1
## The outfit everyone wears (an outfit of the first catalogue: the garments it became).
const OUTFIT: int = 1
## --plain: the gender macro of a woman and of a man, and the weight of their origin.
const WOMAN: float = 0.1
const MAN: float = 0.9
const ORIGIN_WEIGHT: float = 0.9
const GameLook := preload("res://scenes/common/game_look.gd")
## --light=softbox: the key's, the fill's and the rim's direction (degrees), energy and width (degrees: a wide lamp's shadows are soft).
const SOFTBOX: Array = [[Vector3(-28.0, -38.0, 0.0), 1.65, 5.0], [Vector3(-6.0, 48.0, 0.0), 0.22, 0.0],
	[Vector3(-16.0, 158.0, 0.0), 0.2, 0.0]]
## --light=day: the air of the planet the game is played on (Sandbox) and the height of its plateau over the
## planet's sphere (m), as the Asset TurnTable's game lighting; the sky's ray-march steps ("High").
const DAY_PROFILE: String = "res://scenes/planet/atmospheres/tarsis_3.tres"
const DAY_ALTITUDE: float = 5634.0
const DAY_SKY_STEPS := Vector2i(32, 8)
## --overlay: the side of the picture written (px), the margin kept round the face's landmarks (share of their box)
## and the colours of the photo's landmarks, of the head's and of the line between them.
const OVERLAY_SIZE: int = 1024
const OVERLAY_MARGIN: float = 0.3
const OVERLAY_PHOTO := Color(0.1, 1.0, 0.2)
const OVERLAY_HEAD := Color(1.0, 0.15, 0.1)
const OVERLAY_LINK := Color(1.0, 0.9, 0.1)
## --texture: what is drawn in place of every material, the face's skin with "skin" on.
const TEXTURE_CODE: String = """shader_type spatial;
render_mode unshaded, fog_disabled;
uniform bool skin = false;
void fragment() {
	vec3 at = skin ? vec3(UV, fract(UV.y * 16.0)) : vec3(0.0);
	ALBEDO = mix(at / 12.92, pow((at + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), at));
}
"""

var _preview: CreatorPreview
var _where: ShaderMaterial = null  # --texture: the face's skin
var _nowhere: ShaderMaterial = null  # and all else


func _ready() -> void:
	var args: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var out: String = String(args.get("out", "user://photo_pairs"))
	var size: int = int(args.get("size", "1024"))
	# Height of the scene the image shows at the face (m): a head is ~0.24.
	var view: float = float(args.get("view", "0.30"))
	var shift := Vector2(float(args.get("side", "0")), float(args.get("lift", "0")))
	# How far the second view is turned (deg): the three-quarter view, a profile near 75, its other side when negative.
	var turn: float = deg_to_rad(float(args.get("turn", "0"))) if args.has("turn") else float(VIEWS["three_quarter"])
	# How high over the face the camera stands (deg); NAN: the creator's own height.
	var rise: float = deg_to_rad(float(args["rise"])) if args.has("rise") else NAN
	DirAccess.make_dir_recursive_absolute(out)
	_preview = (load("res://ui/character_creator/creator_preview.gd") as GDScript).new()
	_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_preview)
	_preview.set_process(false)
	_preview.stretch = false
	_preview._viewport.size = Vector2i(size, size)
	_preview._viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	# The anti-aliasing of another view than the creator's (MSAA 4x): "msaa2", "smaa", "fxaa", "taa" or "none", joined by "+".
	if args.has("aa"):
		var aa: PackedStringArray = String(args["aa"]).split("+")
		_preview._viewport.msaa_3d = Viewport.MSAA_2X if aa.has("msaa2") else (Viewport.MSAA_4X if aa.has("msaa4") else Viewport.MSAA_DISABLED)
		_preview._viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA if aa.has("smaa") else (
				Viewport.SCREEN_SPACE_AA_FXAA if aa.has("fxaa") else Viewport.SCREEN_SPACE_AA_DISABLED)
		_preview._viewport.use_taa = aa.has("taa")
	_relight(String(args.get("light", "creator")))
	if args.has("linear") or args.has("texture"):
		_measured()
	if args.has("texture"):
		_unlit()
	await get_tree().process_frame
	var looks: Dictionary = {}
	if args.has("looks"):
		var stored: Variant = JSON.parse_string(FileAccess.get_file_as_string(args["looks"]))
		if stored is Dictionary:
			for name: String in stored:
				looks[name] = CharacterAppearance.decode(String(stored[name]))
	elif args.has("plain"):
		for spec: String in String(args["plain"]).split(";", false):
			var cols: PackedStringArray = spec.split(":")
			var base := CharacterAppearance.new()
			base.macros["gender"] = WOMAN if cols[1] == "1" else MAN
			base.macros["age"] = HumanMacros.age_of(float(cols[2]))
			base.origins[int(cols[3])] = ORIGIN_WEIGHT
			base.skin_tone = CharacterAppearance.ORIGIN_TONES[int(cols[3])]
			base.wrinkles = CharacterAppearance.wrinkles_at(base.years(), base.is_female())
			looks[cols[0]] = base
	elif args.has("random"):
		var span: PackedStringArray = String(args["random"]).split(":")
		var seed_value: int = int(span[0])
		while looks.size() < int(span[1]):
			var drawn_look: CharacterAppearance = CharacterAppearance.random(seed_value)
			var of_origin: bool = span.size() < 3 or int(span[2]) < 0 or drawn_look.main_origin() == int(span[2])
			if of_origin and (span.size() < 4 or drawn_look.years() >= float(span[3])):
				looks["r%03d" % seed_value] = drawn_look
			seed_value += 1
	else:
		looks = _fit(String(args.get("list", "")), out if args.has("overlay") else "")
	var fields: Dictionary = {}
	if args.has("set"):
		var given: Variant = JSON.parse_string(FileAccess.get_file_as_string(args["set"]))
		if given is Dictionary:
			fields = given
	var variants: Dictionary = {"": {}}
	if args.has("variants"):
		var tried: Variant = JSON.parse_string(FileAccess.get_file_as_string(args["variants"]))
		if tried is Dictionary:
			variants = tried
	var encoded: Dictionary = {}
	var drawn: Dictionary = {}
	for name: String in looks:
		if looks[name] == null:
			continue
		encoded[name] = (looks[name] as CharacterAppearance).encode()
		if not args.has("sweep"):
			drawn[name] = looks[name]
			continue
		var sweep: PackedStringArray = String(args["sweep"]).split(":")
		for value: String in sweep[1].split(","):
			var swept: CharacterAppearance = CharacterAppearance.decode(encoded[name])
			swept.set(sweep[0], int(value) if value.is_valid_int() else float(value))
			drawn["%s_%s%s" % [name, sweep[0], value]] = swept
			fields["%s_%s%s" % [name, sweep[0], value]] = (fields.get(name, {}) as Dictionary).duplicate()
			fields["%s_%s%s" % [name, sweep[0], value]].erase(sweep[0])
	if args.has("mods"):
		for name: String in drawn.keys():
			for spec: String in String(args["mods"]).split(";", false):
				var named: PackedStringArray = spec.split("=", true, 1)
				var moved: CharacterAppearance = CharacterAppearance.decode((drawn[name] as CharacterAppearance).encode())
				for pair: String in named[1].split(",", false):
					var key: String = pair.get_slice(":", 0)
					var id: int = CharacterAppearance.modifier_id(key)
					var value: float = float(pair.get_slice(":", 1)) / CharacterAppearance.slider_range(key)
					moved.modifiers[id] = float(moved.modifiers.get(id, 0.0)) + value
				drawn["%s_%s" % [name, named[0]]] = moved
				fields["%s_%s" % [name, named[0]]] = fields.get(name, {})
	var expressions := PackedStringArray([""])
	if String(args.get("express", "")) == "all":
		expressions.append_array(PackedStringArray(FaceLife.EXPRESSIONS.keys().filter(func(k: StringName) -> bool: return k != &"neutral")))
	else:
		expressions.append_array(String(args.get("express", "")).split(",", false))
	var poses: Dictionary = {}
	for name: String in drawn:
		var look: CharacterAppearance = drawn[name]
		var shown: CharacterAppearance = CharacterAppearance.decode(look.encode())
		shown.garments = CharacterAppearance.outfit_garments(OUTFIT).map(func(i: int) -> Array: return [i, 0])
		for field: String in fields.get(name, {}):
			shown.set(field, fields[name][field])
		if args.has("bare"):
			shown.hair = 0
			shown.beard = 0
		_preview._looks.set_appearance_now(shown)
		for player: Node in _preview.find_children("*", "AnimationPlayer", true, false):
			(player as AnimationPlayer).stop()
		for face: Node in _preview.find_children("*", "FaceLife", true, false):
			face.set_process(false)
		var motion: HairMotion = HairMotion.of(_preview)
		if motion != null:
			motion.set_process(false)
		_preview.focus(&"face")
		for drawing: Array in _drawings(variants.keys(), expressions):
			var variant: String = drawing[0]
			_hold(drawing[1])
			if args.has("texture"):
				_draw_texture()
			var undo: Array = _set_parameters(variants[variant])
			var suffix: String = "".join(drawing.filter(func(part: String) -> bool: return not part.is_empty()).map(
					func(part: String) -> String: return "_" + part))
			for view_name: String in ["front"] if args.has("front") else VIEWS.keys():
				_preview._yaw = turn if view_name == "three_quarter" else VIEWS[view_name]
				_preview._zoom = 1.0
				for i in SETTLE_FRAMES:
					_preview._place_camera(1.0)
					if not is_nan(rise):
						_raise_camera(rise)
					_preview._camera.fov = rad_to_deg(2.0 * atan(view * 0.5 / CreatorPreview.FACE_DISTANCE))
					_preview._camera.global_position += _preview._camera.global_basis * Vector3(shift.x, shift.y, 0.0)
					await get_tree().process_frame
				RenderingServer.force_draw(false)
				_preview._viewport.get_texture().get_image().save_png(out.path_join("%s%s_%s.png" % [name, suffix, view_name]))
				if args.has("poses"):
					poses["%s%s_%s" % [name, suffix, view_name]] = _pose()
			for entry: Array in undo:
				(entry[0] as ShaderMaterial).set_shader_parameter(entry[1], entry[2])
		print("photo pairs: %s" % name)
	if not args.has("looks"):
		var file := FileAccess.open(out.path_join("looks.json"), FileAccess.WRITE)
		file.store_string(JSON.stringify(encoded, "\t"))
		file.close()
	if args.has("poses"):
		var placed := FileAccess.open(out.path_join("poses.json"), FileAccess.WRITE)
		placed.store_string(JSON.stringify(poses))
		placed.close()
	var who := FileAccess.open(out.path_join("faces.tsv"), FileAccess.WRITE)
	for name: String in looks:
		if looks[name] != null:
			var look: CharacterAppearance = looks[name]
			who.store_line("%s\t%d\t%.1f\t%d\t%.3f" % [name, int(look.is_female()), look.years(), look.main_origin(), look.skin_tone])
	who.close()
	print("photo pairs: %d in %s" % [encoded.size(), out])
	get_tree().quit()


## What is drawn of a look: [variant, expression] each.
func _drawings(variants: Array, expressions: PackedStringArray) -> Array:
	var out: Array = []
	for variant: String in variants:
		for expression: String in expressions:
			out.append([variant, expression])
	return out


## Set the figure's face in [param expression] (a FaceLife.EXPRESSIONS key, "" for none), as deep as it goes, without the
## drift and the glances of a living face.
func _hold(expression: String) -> void:
	for face: FaceLife in _preview.find_children("*", "FaceLife", true, false):
		face.expression = StringName(expression) if not expression.is_empty() else &"neutral"
		face.expression_strength = 0.0
		face.gaze_wander_deg = 0.0
		face.blink_min_s = 1000.0
		face.blink_max_s = 1000.0
		face.glance_range_m = 0.0
		for i in HOLD_STEPS:
			face._blink_in = 1000.0
			face._jitter_in = 1000.0
			face._jitter = Vector2.ZERO
			face._process(HOLD_STEP_S)


## Where the camera stands from the body at rest, as its Head bone is drawn: [x, y, z (m), its three axes, field of view
## (degrees), size of the picture (px)]. The skeleton's own pose would not do: its modifiers turn the head after it.
func _pose() -> Array:
	var drawn := Transform3D.IDENTITY
	for mesh: MeshInstance3D in _preview.find_children("*", "MeshInstance3D", true, false):
		if mesh.skin == null or mesh.mesh == null or mesh.get_skin_reference() == null:
			continue
		var skeleton: Skeleton3D = mesh.get_node_or_null(mesh.skeleton) as Skeleton3D
		for b in mesh.skin.get_bind_count():
			var bone: int = mesh.skin.get_bind_bone(b)
			var bone_name: String = String(mesh.skin.get_bind_name(b))
			if skeleton != null and (bone_name == "Head" or (bone != -1 and skeleton.get_bone_name(bone) == "Head")):
				drawn = skeleton.global_transform * RenderingServer.skeleton_bone_get_transform(mesh.get_skin_reference().get_skeleton(), b)
	var at: Transform3D = drawn.affine_inverse() * _preview._camera.global_transform
	var out: Array = [at.origin.x, at.origin.y, at.origin.z]
	for axis in 3:
		out.append_array([at.basis[axis].x, at.basis[axis].y, at.basis[axis].z])
	return out + [_preview._camera.fov, _preview._viewport.size.x]


## Set the camera [param rise] (radians) over the face it looks at, as far from it as it was.
func _raise_camera(rise: float) -> void:
	var from := Vector3(sin(_preview._yaw) * cos(rise), sin(rise), cos(_preview._yaw) * cos(rise))
	_preview._camera.look_at_from_position(_preview._aim + from * _preview._distance, _preview._aim)


## Set a variant's shader parameters ({zone: {parameter: value}}) on the zones' close-up materials; returns what to
## put back: [material, parameter, former value] each.
func _set_parameters(zones: Dictionary) -> Array:
	var undo: Array = []
	for zone: String in zones:
		var material := (_hair_material() if zone == "Hair" else CharacterMaterials.human_material(StringName(zone), null)) as ShaderMaterial
		if material == null:
			continue
		for parameter: String in zones[zone]:
			undo.append([material, parameter, material.get_shader_parameter(parameter)])
			var value: Variant = zones[zone][parameter]
			if value is Array and (value as Array).size() == 2:
				value = Vector2(value[0], value[1])
			elif value is Array and (value as Array).size() == 3:
				value = Vector3(value[0], value[1], value[2])
			elif value is Array and (value as Array).size() == 4:
				value = Vector4(value[0], value[1], value[2], value[3])
			material.set_shader_parameter(parameter, value)
	return undo


## The material of the head of hair in the picture (HairPortrait's), null without one.
func _hair_material() -> Material:
	for node: Node in _preview.find_children("*", "MeshInstance3D", true, false):
		var material := (node as MeshInstance3D).material_override as ShaderMaterial
		if material != null and material.shader == HairPortrait.SHADER:
			return material
	return null


## The looks FaceFromPhoto makes of the list's photos, by the photo's base name. [param overlay]: where to write each
## photo's landmarks against its look's (--overlay), or empty.
func _fit(list: String, overlay: String = "") -> Dictionary:
	var looks: Dictionary = {}
	var gaps: PackedStringArray = []
	if list.is_empty() or not FaceFromPhoto.available():
		push_error("needs --list=<photos.tsv> (or --looks=<looks.json>) and the C# detector and solver")
		return looks
	for line in FileAccess.get_file_as_string(list).split("\n", false):
		var cols: PackedStringArray = line.split("\t")
		if cols.size() < 3:
			continue
		var image: Image = Image.load_from_file(cols[0])
		if image == null:
			continue
		var said: Dictionary = {"female": cols[1] == "1", "years": float(cols[2])}
		var made: Dictionary = FaceFromPhoto.make([image] as Array[Image], null, said)
		if made["look"] == null:
			push_warning("no face in %s" % cols[0])
			continue
		var name: String = cols[0].get_file().get_basename()
		looks[name] = made["look"]
		if not overlay.is_empty():
			var gap: Vector2 = _overlay(image, made, overlay.path_join(name + "_overlay.png"))
			gaps.append("%s\t%.1f\t%.1f" % [name, gap.x * 100.0, gap.y * 100.0])
	if not overlay.is_empty():
		var file := FileAccess.open(overlay.path_join("overlay.tsv"), FileAccess.WRITE)
		file.store_string("\n".join(gaps) + "\n")
		file.close()
	return looks


## Writes the face of [param photo] with its landmarks and those of the look [param made] of it (FaceFromPhoto.make's)
## set on the photo, wearing the photo's expression. Returns the mean gap between the two over the face's inside (x) and
## over its outline (y), in shares of the distance between the eyes.
func _overlay(photo: Image, made: Dictionary, path: String) -> Vector2:
	var seen: PackedVector3Array = made["landmarks"]
	var ours: PackedVector2Array = FaceFit.placed(made["look"], seen, made["weights"])
	if ours.is_empty():
		return Vector2.ZERO
	var box := Rect2(seen[0].x, seen[0].y, 0.0, 0.0)
	for p: Vector3 in seen:
		box = box.expand(Vector2(p.x, p.y))
	var side: float = maxf(box.size.x, box.size.y) * (1.0 + 2.0 * OVERLAY_MARGIN)
	var corner: Vector2 = box.get_center() - Vector2(side, side) * 0.5
	var picture := Image.create_empty(OVERLAY_SIZE, OVERLAY_SIZE, false, Image.FORMAT_RGB8)
	var source: Image = photo.duplicate()
	source.convert(Image.FORMAT_RGB8)
	var cut := Rect2i(Vector2i(corner.floor()), Vector2i(ceili(side), ceili(side))).intersection(
			Rect2i(Vector2i.ZERO, source.get_size()))
	var face: Image = source.get_region(cut)
	var scale: float = OVERLAY_SIZE / side
	face.resize(maxi(roundi(cut.size.x * scale), 1), maxi(roundi(cut.size.y * scale), 1), Image.INTERPOLATE_CUBIC)
	picture.blit_rect(face, Rect2i(Vector2i.ZERO, face.get_size()), Vector2i(((Vector2(cut.position) - corner) * scale).round()))
	var eyes: float = ((seen[33] + seen[133]) * 0.5).distance_to((seen[362] + seen[263]) * 0.5)
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	var inside := Vector2.ZERO  # the gaps' sum, how many
	var outline := Vector2.ZERO
	for i in seen.size():
		if weights[i] <= 0.0:
			continue
		var from: Vector2 = (Vector2(seen[i].x, seen[i].y) - corner) * scale
		var to: Vector2 = (ours[i] - corner) * scale
		var gap: float = Vector2(seen[i].x, seen[i].y).distance_to(ours[i]) / eyes
		if FaceFit.FACE_OVAL.has(i):
			outline += Vector2(gap, 1.0)
		else:
			inside += Vector2(gap, 1.0)
		for step in ceili(from.distance_to(to)) + 1:
			_dot(picture, from.move_toward(to, step), 0, OVERLAY_LINK)
		_dot(picture, from, 2, OVERLAY_PHOTO)
		_dot(picture, to, 2, OVERLAY_HEAD)
	picture.save_png(path)
	return Vector2(inside.x / maxf(inside.y, 1.0), outline.x / maxf(outline.y, 1.0))


## A square dot of [param radius] px round [param at] on [param picture].
func _dot(picture: Image, at: Vector2, radius: int, colour: Color) -> void:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var p := Vector2i(roundi(at.x) + dx, roundi(at.y) + dy)
			if p.x >= 0 and p.y >= 0 and p.x < picture.get_width() and p.y < picture.get_height():
				picture.set_pixelv(p, colour)


## Pictures to measure, not to look at: no tone curve nor colour adjustment, so that a pixel is proportional to the
## light it sends back (a quarter of it, for the sun not to clip). Under --light=soft, a pixel over the ambient light
## is the share of that light a surface returns: what tells a material that answers the sky and a lamp differently.
func _measured() -> void:
	var world: WorldEnvironment = _preview._viewport.find_children("*", "WorldEnvironment", true, false)[0]
	world.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	world.environment.tonemap_exposure = 0.25
	world.environment.adjustment_enabled = false
	world.environment.glow_enabled = false


## --texture: a pixel is the colour its shader gives, and nothing else.
func _unlit() -> void:
	var world: WorldEnvironment = _preview._viewport.find_children("*", "WorldEnvironment", true, false)[0]
	world.environment.tonemap_exposure = 1.0
	world.camera_attributes = null
	_preview._camera.attributes = null
	var shader := Shader.new()
	shader.code = TEXTURE_CODE
	_where = ShaderMaterial.new()
	_where.shader = shader
	_where.set_shader_parameter("skin", true)
	_nowhere = ShaderMaterial.new()
	_nowhere.shader = shader


## --texture: the figure as it is now, its face's skin drawn as where on its texture it is.
func _draw_texture() -> void:
	var skin: Material = CharacterMaterials.human_material(&"Face", null)
	for mesh: MeshInstance3D in _preview.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			mesh.set_surface_override_material(i, _where if mesh.get_active_material(i) in [skin, _where] else _nowhere)
		if mesh.material_override != null and mesh.material_override != skin:
			mesh.material_override = _nowhere


## --light=day: out of doors as the game shows it -- its sky shader over Sandbox's air, [param sun] tinted and dimmed
## by that air, the team's look of the frame (GameLook: the numbers the game itself reads, as the Asset TurnTable's
## game lighting does). A sky that lights the shade and that a wet eye reflects (the studio's is black). A sky and
## a sun of this tool's own drew a skin grey and pink (the cheeks' hue 25 degrees in Lab, where the game's village
## shows 57).
func _game_day(env: Environment, sun: DirectionalLight3D) -> void:
	var profile: AtmosphereProfile = load(DAY_PROFILE)
	var to_star: Vector3 = sun.global_basis.z.normalized()
	var lit: Dictionary = GameLook.sun_light(profile, DAY_ALTITUDE, to_star.y)
	sun.light_color = lit["color"]
	sun.light_energy = lit["energy"]
	sun.shadow_opacity = GameLook.SUN_SHADOW_OPACITY
	sun.shadow_blur = GameLook.SUN_SHADOW_BLUR
	var material := ShaderMaterial.new()
	material.shader = load("res://scenes/_universe/environment/sky.gdshader")
	var values: Dictionary = GameLook.sky_uniforms(profile)
	values.merge(GameLook.haze_uniforms(profile), true)
	values.merge({
		"planet_center": Vector3(0.0, -(profile.planet_radius + DAY_ALTITUDE), 0.0),
		"to_star": to_star,
		"view_steps": DAY_SKY_STEPS.x,
		"light_steps": DAY_SKY_STEPS.y,
		"sky_exposure": GameLook.sky_exposure(profile, GameLook.SUN_ENERGY),
		"use_transmittance_lut": false,
		"sky_bounce": Vector3.ZERO,
		"star_angular_diameter": profile.star_angular_diameter,
		"star_brightness": 1.0,
		"star_limb_softness": 0.5,
		"star_disc_dust": 1.0,
	}, true)
	for key: String in values:
		material.set_shader_parameter(key, values[key])
	var sky := Sky.new()
	sky.sky_material = material
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	GameLook.apply_look(env)


## Other lights than the creator's studio, to judge the skin as the game shows it: "sun[:degrees to the side]" a
## hard sun from the side (60 degrees by default; less, and its shadow's edge falls on the cheek) and a dim sky (a
## planet's noon), "day[:degrees to the side]" the game's own day (_game_day), "soft" an overcast sky alone,
## "top[:degrees behind]" a lamp overhead in a dim room: it grazes the forehead and the cheeks, where a relief shows
## the most; "panel[:metres above the head]" the game's LED panel there instead (3 m by default). And "softbox", a portrait
## studio's in place of the creator's (SOFTBOX): what its own could become.
func _relight(light: String) -> void:
	if light == "creator":
		return
	var lamps: Array[Node] = _preview._viewport.find_children("*", "DirectionalLight3D", true, false)
	if light == "softbox":
		for i in SOFTBOX.size():
			lamps[i].rotation_degrees = SOFTBOX[i][0]
			lamps[i].light_energy = SOFTBOX[i][1]
			lamps[i].light_angular_distance = SOFTBOX[i][2]
		return
	for i in lamps.size():
		var lamp := lamps[i] as DirectionalLight3D
		if light.begins_with("panel"):
			lamp.visible = false
		elif light.begins_with("top"):
			lamp.visible = i == 0
			lamp.rotation_degrees = Vector3(-90.0 - float(light.get_slice(":", 1)), 0.0, 0.0)
			lamp.light_energy = 3.0
		elif light.begins_with("sun") or light.begins_with("day"):
			lamp.visible = i == 0
			lamp.rotation_degrees = Vector3(-50.0, -float(light.get_slice(":", 1)) if light.contains(":") else -60.0, 0.0)
			lamp.light_energy = 3.0
			# The sun's disc: a point light's shine on a wet eye is smaller than a pixel.
			lamp.light_angular_distance = 0.5 if light.begins_with("day") else 0.0
		else:
			lamp.visible = false
	var world: WorldEnvironment = _preview._viewport.find_children("*", "WorldEnvironment", true, false)[0]
	var dim: bool = light.begins_with("top") or light.begins_with("panel")
	world.environment.ambient_light_energy = 0.1 if dim else (0.5 if light.begins_with("sun") else 1.6)
	if light.begins_with("panel"):
		# The game's own ceiling lamp (an AreaLight3D, which a shader's light() only gets if it asks for it).
		var panel: Node3D = (load("res://scenes/_universe/props/lighting/led_panel_1x1m.tscn") as PackedScene).instantiate()
		lamps[0].get_parent().add_child(panel)
		var above: float = maxf(float(light.get_slice(":", 1)), 0.0)
		panel.position = Vector3(0.0, 1.7 + (above if above > 0.0 else 3.0), 0.0)
	if light.begins_with("day"):
		_game_day(world.environment, lamps[0] as DirectionalLight3D)
