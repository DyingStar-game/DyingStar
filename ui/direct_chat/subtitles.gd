class_name Subtitles
extends CanvasLayer
## What the people around us say, low on the screen (SubtitleQueue): what is said to us plainly, what we overhear smaller
## and dimmer, with an arrow towards a speaker out of view. One for the local player, made at the first word.

## Sets the background's opacity from how bright the scene is behind it.
const BACK_SHADER := preload("res://ui/direct_chat/subtitle_back.gdshader")
const LAYER := 14
const NODE_NAME := "Subtitles"
## The bottom edge, as a share of the screen's height, and the widest line, as a share of its width.
const BOTTOM_SHARE := 0.86
const WIDTH_SHARE := 0.5
const TO_ME_SIZE := 22
const OVERHEARD_SIZE := 17
const OVERHEARD_ALPHA := 0.8
const FADE_S := 0.15
## Somebody gives their name: how long the line is read before the name takes the stranger's place, and how long it shines (s).
const REVEAL_AFTER_S := 0.9
const REVEAL_SHINE_S := 1.2
## Room left to the label past the measured words (px), or it would wrap the last one.
const ROUNDING := 4.0
## Within this share of the screen from its middle a speaker needs no arrow.
const IN_VIEW := 0.5

var queue := SubtitleQueue.new()
var _box: VBoxContainer
var _rows: Dictionary = {}  # speaker -> { panel, label, body: WeakRef }


func _init() -> void:
	layer = LAYER
	name = NODE_NAME
	_box = VBoxContainer.new()
	_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_box.anchor_left = 0.5 - WIDTH_SHARE * 0.5
	_box.anchor_right = 0.5 + WIDTH_SHARE * 0.5
	_box.anchor_bottom = BOTTOM_SHARE
	_box.alignment = BoxContainer.ALIGNMENT_END
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", 6)
	add_child(_box)
	set_process(false)


## [param body] (a player or an NPC), shown as [param shown_name], says [param text]; [param to_me]: to us.
func say(body: Node3D, shown_name: String, text: String, to_me: bool) -> void:
	var speaker := str(body.get_instance_id())
	queue.say(speaker, shown_name, text, to_me, _now())
	if _rows.has(speaker):
		_rows[speaker]["body"] = weakref(body)
	_refresh({ speaker: weakref(body) })
	set_process(true)


## [param body] has just been spoken to: "…" until they answer.
func expect(body: Node3D, shown_name: String) -> void:
	var speaker := str(body.get_instance_id())
	queue.expect(speaker, shown_name, _now())
	_refresh({ speaker: weakref(body) })
	set_process(true)


## [param body] says who they are in the line just shown: their [param name] takes the stranger's place, shining.
func reveal(body: Node3D, name_given: String) -> void:
	var speaker := str(body.get_instance_id())
	await get_tree().create_timer(REVEAL_AFTER_S).timeout
	queue.rename(speaker, name_given)
	if _rows.has(speaker):
		_rows[speaker]["revealed"] = _now()


## Whether an answer of [param body] to us is awaited.
func is_expecting(body: Node3D) -> bool:
	var entry := queue._of(str(body.get_instance_id()))
	return entry != null and entry.lines[0][0] == SubtitleQueue.THINKING


## Whether [param body] is shown saying something now.
func is_speaking(body: Node3D) -> bool:
	return _rows.has(str(body.get_instance_id()))


func _process(_delta: float) -> void:
	if queue.tick(_now()):
		_refresh({})
	for speaker: String in _rows:
		_write(speaker)
	if _rows.is_empty():
		set_process(false)


static func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _refresh(bodies: Dictionary) -> void:
	var said := {}
	for e in queue.entries:
		said[e.speaker] = true
		if not _rows.has(e.speaker) and bodies.has(e.speaker):
			_rows[e.speaker] = _row(bodies[e.speaker])
	for speaker: String in _rows.keys():
		if not said.has(speaker):
			(_rows[speaker]["panel"] as Control).queue_free()
			_rows.erase(speaker)
	for speaker: String in _rows:
		_write(speaker)


func _row(body: WeakRef) -> Dictionary:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var back := StyleBoxFlat.new()
	back.bg_color = Color(ServiceStyle.BG, 1.0)
	back.set_corner_radius_all(6)
	back.content_margin_left = 14
	back.content_margin_right = 14
	back.content_margin_top = 5
	back.content_margin_bottom = 6
	panel.add_theme_stylebox_override("panel", back)
	var tint := ShaderMaterial.new()
	tint.shader = BACK_SHADER
	panel.material = tint
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override("normal_font", ServiceStyle.FONT)
	label.add_theme_font_override("bold_font", ServiceStyle.FONT_BOLD)
	label.add_theme_color_override("default_color", Color.WHITE)
	panel.add_child(label)
	_box.add_child(panel)
	panel.modulate.a = 0.0
	return { "panel": panel, "label": label, "body": body, "bbcode": "", "born": _now() }


func _write(speaker: String) -> void:
	var row: Dictionary = _rows[speaker]
	var entry := queue._of(speaker)
	if entry == null:
		return
	var panel: Control = row["panel"]
	panel.modulate.a = clampf((_now() - float(row["born"])) / FADE_S, 0.0, 1.0)
	# The words alone are dimmer: their background keeps them readable in front of a bright scene.
	(row["label"] as Control).modulate.a = 1.0 if entry.to_me else OVERHEARD_ALPHA
	var screen := get_viewport().get_visible_rect().size
	var box := panel.get_global_rect()
	(panel.material as ShaderMaterial).set_shader_parameter("area",
			Vector4(box.position.x / screen.x, box.position.y / screen.y, box.size.x / screen.x, box.size.y / screen.y))
	var side := _side(row["body"].get_ref())
	var before := "◀  " if side < 0 else ""
	var words := "  %s%s" % [entry.text(), "  ▶" if side > 0 else ""]
	var who := "[b][color=#%s]%s[/color][/b]" % [_name_color(row).to_html(false), _plain(entry.name)]
	var bbcode := before + who + _plain(words)
	if bbcode == row["bbcode"]:
		return
	row["bbcode"] = bbcode
	var size := TO_ME_SIZE if entry.to_me else OVERHEARD_SIZE
	var label: RichTextLabel = row["label"]
	label.add_theme_font_size_override("normal_font_size", size)
	label.add_theme_font_size_override("bold_font_size", size)
	var widest: float = screen.x * WIDTH_SHARE - 30.0
	label.custom_minimum_size.x = fitting_width(before, entry.name, words, size, widest)
	label.text = bbcode


## The name's colour: white when it has just been given, then as every name.
static func _name_color(row: Dictionary) -> Color:
	var shine: float = 1.0 - (_now() - float(row.get("revealed", -REVEAL_SHINE_S))) / REVEAL_SHINE_S
	return ServiceStyle.ACCENT.lerp(Color.WHITE, clampf(shine, 0.0, 1.0))


## The narrowest width (px) that holds [param before], the bold [param who] and [param words] in as few lines as
## [param widest] does: the background hugs the words, and a long line is cut in even ones, not with a word left alone.
static func fitting_width(before: String, who: String, words: String, size: int, widest: float) -> float:
	var text := TextParagraph.new()
	text.add_string(before, ServiceStyle.FONT, size)
	text.add_string(who, ServiceStyle.FONT_BOLD, size)
	text.add_string(words, ServiceStyle.FONT, size)
	var whole := ceilf(text.get_non_wrapped_size().x) + ROUNDING
	if whole <= widest:
		return whole
	text.width = widest - ROUNDING
	var lines := text.get_line_count()
	var low := widest / lines * 0.5
	var high := widest
	while high - low > 4.0:
		var middle := (low + high) * 0.5
		text.width = middle - ROUNDING
		if text.get_line_count() <= lines:
			high = middle
		else:
			low = middle
	return ceilf(high)


## What a person typed is text, never markup.
static func _plain(text: String) -> String:
	return text.replace("[", "[lb]")


## Where the speaker is when out of view: -1 on the left, 1 on the right, 0 in view (or gone).
func _side(body: Variant) -> int:
	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_instance_valid(body) or not (body as Node3D).is_inside_tree():
		return 0
	if (body as Node3D).is_ancestor_of(camera):
		return 0  # ourselves
	return side_of(camera.global_transform, camera.fov, get_viewport().get_visible_rect().size.aspect(),
			(body as Node3D).global_position)


## Pure: see [method _side]. [param fov]: vertical (deg).
static func side_of(camera: Transform3D, fov: float, aspect: float, at: Vector3) -> int:
	var local := camera.affine_inverse() * at
	var half := tan(deg_to_rad(fov * 0.5)) * aspect
	if local.z < 0.0 and absf(local.x) <= -local.z * half * (0.5 + IN_VIEW):
		return 0
	return -1 if local.x < 0.0 else 1
