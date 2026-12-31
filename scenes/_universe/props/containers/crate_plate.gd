class_name CratePlate
extends MeshInstance3D

## The e-ink plate on a hauling crate's front, repeated on its top (a crate on a shelf is read from the
## front, one on the ground or in a truck bed from above): what the crate holds (type picto, type, mass, content,
## purity, owner), drawn ONCE into a texture — an e-ink display keeps its picture without power, and a
## crate shelf full of live SubViewports would cost a render pass each. Redrawn only when the content
## changes (show_content()). Client only: a dedicated server draws nothing.
##
## Matte grey paper, dark grey ink, a grey bezel around it — the look of the machines' own screens.
## Backlit at night: a Photocell switches a soft glow on at dusk, like the village's street lamps.
##
## Its text is drawn only up close: a depot's shelves hold two hundred crates, and drawing every plate as
## they stream in would stall the frame and hold 1 MB of texture each. The text is drawn when the camera
## comes within RENDER_RANGE_M (a few per frame at most) and dropped FORGET_MARGIN_M farther; the plate itself,
## blank paper beyond that, stays in sight up to DRAW_RANGE_M, backlit at night (playtest 2026-11-08: from
## afar the crates had lost their plates).

const PX := 512
## The display on the crate front (m), and the bezel's margin around it.
const SIZE_M := Vector2(0.22, 0.22)
const BEZEL_M := 0.008
const PAPER := Color(0.71, 0.71, 0.68)
const INK := Color(0.17, 0.17, 0.17)
const BEZEL := Color(0.32, 0.33, 0.34)
## The night backlight: a soft cold white, enough to read the plate, not to light the ground.
const BACKLIGHT := Color(0.85, 0.9, 1.0)
const BACKLIGHT_ENERGY := 0.35
## The plate is in sight within this distance (m) of the camera, blank once its text is dropped.
const DRAW_RANGE_M := 25.0
## Drawn when the camera comes this close (m): a little ahead of being shown.
const RENDER_RANGE_M := 6.0
## The same for a mission's crate: its band is to be found from across an aisle.
const MISSION_RENDER_RANGE_M := 12.0
## Its text is dropped this much (m) past the range it is drawn at, the paper left blank; drawn again
## on the way back.
const FORGET_MARGIN_M := 2.0
## How often each plate looks at the camera distance (s).
const CHECK_PERIOD_S := 0.5
## At most this many new drawings in one frame, the rest on the next ones (a content drawn already is worn
## at once). ~3 ms each since the plate is one control that draws itself (PlateCanvas); they were ~10 ms.
const RENDERS_PER_FRAME := 4
const ICON_DIR := "res://assets/ui/icons/mining/"
const ICON_ORE := preload(ICON_DIR + "icon_plate_ore.png")
const ICON_INGOT := preload(ICON_DIR + "icon_plate_ingot.png")
const ICON_MASS := preload(ICON_DIR + "icon_plate_mass.png")
const ICON_CONTENT := preload(ICON_DIR + "icon_plate_content.png")
const ICON_OWNER := preload(ICON_DIR + "icon_plate_owner.png")

## Where the plate's copy on the crate's top sits, in the crate's frame (facing up, behind the serial
## number's top label).
@export var top_position := Vector3(0.0, 0.1495, 0.01)

## One drawing of a content, worn by every plate showing that content: its SubViewport, drawn once
## (UPDATE_ONCE) and kept for its texture, its two papers (day, backlit), how many plates wear it. A drawing
## per plate, read back from the GPU (get_image), stalled every frame two plates were drawn in: 7-8 fps
## walking among a depot's shelves, the plates coming up two by two (2026-11-29 preprod log). The crates of
## a stocked depot mostly hold the same thing, and now share its drawing.
class Drawing:
	extends RefCounted
	var viewport: SubViewport = null
	var day: StandardMaterial3D = null
	var backlit: StandardMaterial3D = null
	var users: int = 0
	## Drawn once already: worn at once by a plate that asks for it.
	var ready: bool = false
	## Plates waiting for its first picture (untyped: one may be freed meanwhile).
	var waiting: Array = []

## Content key (var_to_str) -> Drawing.
static var _drawings: Dictionary = {}
## Where the drawings' viewports live, under the tree's root (a plate may go while others still wear one).
static var _drawing_holder: Node = null
## The drawing this plate wears or waits for, "" when none.
var _drawing_key: String = ""
## The backlight is on (Photocell: dusk).
var _lit := false
## The copy on the top: same mesh, same material, so one drawing shows on both.
var _top: MeshInstance3D = null
var _shown: Dictionary = {}
var _drawing := false
## The picture shows _shown: false when the content changed, or the picture was dropped.
var _drawn := false
## Waiting in _queue for a draw slot.
var _queued := false
## Frame number -> plates drawn in it, shared by every plate (see RENDERS_PER_FRAME).
static var _render_frame := -1
static var _renders_this_frame := 0
## The blank paper, day [0] and backlit [1], and the bezel's mesh and metal: shared by every plate.
static var _paper: Array[StandardMaterial3D] = []
static var _quad: QuadMesh = null
static var _bezel_mesh: BoxMesh = null
static var _bezel_metal: StandardMaterial3D = null
## Every plate with content, looked at by ONE loop (_drive): 645 plates ran a _process each, every frame,
## for a camera distance they needed twice a second (2026-11-29). Untyped: a freed plate stays listed
## until the loop meets it, and a typed read of a freed object aborts the loop.
static var _plates: Array = []
## Plates near enough to be drawn, waiting for one of a frame's RENDERS_PER_FRAME slots.
static var _queue: Array = []
static var _cursor := 0
static var _driving := false
static var _last_drive_ms := 0


func _ready() -> void:
	mesh = _shared_quad()
	material_override = _paper_for(false)
	visibility_range_end = DRAW_RANGE_M
	_add_bezel(self)
	if not OS.has_feature("dedicated_server"):
		add_child(Photocell.new())  # drives its parent: set_lit() below
		PerfTasks.deferred("crate_plate:add_top", _add_top)
	visible = false
	set_process(false)


## The plate's copy on the crate's top, a sibling (the front plate's own transform must not carry it).
func _add_top() -> void:
	if get_parent() == null:
		return
	_top = MeshInstance3D.new()
	_top.name = "PlateTop"
	_top.mesh = mesh
	_top.material_override = material_override
	_top.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_top.visibility_range_end = DRAW_RANGE_M
	_top.position = top_position
	_top.rotation.x = -PI / 2.0  # the quad faces +Z: turned to face up
	_top.visible = visible
	_add_bezel(_top)
	get_parent().add_child(_top)


## Photocell contract: the backlight on at dusk, off at dawn. The glow is the plate's own picture, so
## the ink stays dark on a lit paper.
func set_lit(on: bool, _animate: bool = false) -> void:
	_lit = on
	var drawing: Drawing = _drawings.get(_drawing_key) if _drawn else null
	if drawing != null:
		_wear(drawing.backlit if on else drawing.day)
	else:
		_wear(_paper_for(on))


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_release_drawing()


## Put [param material] on the plate and on its copy on the top.
func _wear(material: Material) -> void:
	material_override = material
	if _top != null:
		_top.material_override = material


## The blank paper every undrawn plate shares, backlit or not.
static func _paper_for(lit: bool) -> StandardMaterial3D:
	if _paper.is_empty():
		for backlit: bool in [false, true]:
			var paper := StandardMaterial3D.new()
			_dress_paper(paper)
			paper.emission_enabled = backlit
			_paper.append(paper)
	return _paper[1 if lit else 0]


## Matte paper read by the light falling on it, not a lit screen; its backlight ready to switch on.
## [day, backlit] when [param material] is one of the shared blank papers, else []: PropDormancy draws a
## sleeping crate's plate with the paper, and switches its batch at dusk as the plates switch theirs.
static func paper_pair(material: Material) -> Array:
	if material == null or _paper.is_empty():
		return []
	# Typed: asked about a shader material (a drawing, a sand pass), has() logs an error. Not paper either way.
	if material is StandardMaterial3D and _paper.has(material):
		return [_paper[0], _paper[1]]
	# A drawn plate falling asleep far off: its batch draws blank paper (the text is not read from there, and
	# the drawing's viewport goes once no plate wears it).
	for drawing: Drawing in _drawings.values():
		if material == drawing.day or material == drawing.backlit:
			return [_paper[0], _paper[1]]
	return []


static func _dress_paper(paper: StandardMaterial3D) -> void:
	paper.albedo_color = PAPER
	paper.roughness = 1.0
	paper.metallic_specular = 0.1
	paper.emission = BACKLIGHT
	paper.emission_energy_multiplier = BACKLIGHT_ENERGY


static func _shared_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = SIZE_M
	return _quad


## The grey frame around the display [param on], just behind it.
static func _add_bezel(on: MeshInstance3D) -> void:
	if _bezel_mesh == null:
		_bezel_mesh = BoxMesh.new()
		_bezel_mesh.size = Vector3(SIZE_M.x + BEZEL_M * 2.0, SIZE_M.y + BEZEL_M * 2.0, 0.004)
		_bezel_metal = StandardMaterial3D.new()
		_bezel_metal.albedo_color = BEZEL
		_bezel_metal.metallic = 0.6
		_bezel_metal.roughness = 0.45
	var frame := MeshInstance3D.new()
	frame.mesh = _bezel_mesh
	frame.position.z = -0.0022
	frame.material_override = _bezel_metal
	frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	frame.visibility_range_end = DRAW_RANGE_M
	on.add_child(frame)


## Show [param content] (CrateContent format). Empty content = no plate.
func show_content(content: Dictionary) -> void:
	if OS.has_feature("dedicated_server"):
		return
	var told := CrateContent.shown(content)
	if told == _shown:
		return
	_shown = told
	_drawn = false  # its old picture kept meanwhile
	visible = not content.is_empty()
	if _top != null:
		_top.visible = visible
	if visible:
		_watch(self)
		_look(self)  # a plate that changes (kept for a mission) redraws now, not on the loop's next round


## How near (m) the camera must be for the plate of [param content] to be drawn.
static func render_range(content: Dictionary) -> float:
	return RENDER_RANGE_M if CrateContent.mission_of(content).is_empty() else MISSION_RENDER_RANGE_M


## One of this frame's RENDERS_PER_FRAME draws, or false: try again on the next frame.
static func _take_render_slot() -> bool:
	var frame := Engine.get_process_frames()
	if frame != _render_frame:
		_render_frame = frame
		_renders_this_frame = 0
	if _renders_this_frame >= RENDERS_PER_FRAME:
		return false
	_renders_this_frame += 1
	return true


## Have [param plate] looked at by the loop, which starts with the first plate.
static func _watch(plate: CratePlate) -> void:
	if not _plates.has(plate):
		_plates.append(plate)
	if not _driving:
		_driving = true
		_last_drive_ms = Time.get_ticks_msec()
		PerfTasks.deferred("crate_plate:drive", _drive)


## The loop: every plate is looked at once per CHECK_PERIOD_S, a slice of them each frame, and the plates
## found near enough are drawn RENDERS_PER_FRAME a frame. It ends when no plate is left.
static func _drive() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	while tree != null and not _plates.is_empty():
		await tree.process_frame
		var tok: int = ClientPerf.scope_begin()
		var now := Time.get_ticks_msec()
		var count := clampi(ceili(_plates.size() * (now - _last_drive_ms) / (CHECK_PERIOD_S * 1000.0)), 1, _plates.size())
		_last_drive_ms = now
		for _i in count:
			if _plates.is_empty():
				break
			if _cursor >= _plates.size():
				_cursor = 0
			var plate = _plates[_cursor]
			if not is_instance_valid(plate) or (plate as CratePlate)._shown.is_empty():
				_plates.remove_at(_cursor)  # freed, or emptied: show_content() lists it again
				continue
			_cursor += 1
			_look(plate)
		_draw_queued()
		ClientPerf.scope_end("plate:drive", tok)
	_driving = false
	_cursor = 0


## Queue [param plate] for a draw if the camera is near, or drop its picture if far.
static func _look(plate: CratePlate) -> void:
	if plate._drawing or not plate.is_inside_tree() or not plate.can_process():
		return  # paused with its retired prop, or between two parents (carried)
	var d := _camera_distance(plate)
	var reach := render_range(plate._shown)
	if not plate._drawn and d <= reach:
		if not plate._queued:
			plate._queued = true
			_queue.append(plate)
	elif plate._drawn and d > reach + FORGET_MARGIN_M:
		plate._forget()


## Draw the queued plates still near, as many as this frame's slots allow.
static func _draw_queued() -> void:
	while not _queue.is_empty():
		var plate = _queue[0]
		if not is_instance_valid(plate):
			_queue.remove_at(0)
			continue
		var p := plate as CratePlate
		if p._drawn or p._drawing or not p.is_inside_tree() \
				or _camera_distance(p) > render_range(p._shown) + FORGET_MARGIN_M:
			p._queued = false
			_queue.remove_at(0)
			continue
		# A content drawn already is worn at once; only a new drawing takes one of the frame's slots.
		if not _drawings.has(var_to_str(p._shown)) and not _take_render_slot():
			return
		p._queued = false
		_queue.remove_at(0)
		p._render()


static func _camera_distance(plate: CratePlate) -> float:
	var camera := plate.get_viewport().get_camera_3d()
	return INF if camera == null else camera.global_position.distance_to(plate.global_position)


## Drop the picture (far away): the blank shared paper again, too far to be read anyway.
func _forget() -> void:
	_drawn = false
	_release_drawing()
	_wear(_paper_for(_lit))


## Wear the drawing of what the plate shows: the one already made for that content, or a new one, drawn on
## the next frame (its plates wear it then, _settle).
func _render() -> void:
	var key := var_to_str(_shown)
	if key != _drawing_key:
		_release_drawing()
		var drawing: Drawing = _drawings.get(key)
		if drawing == null:
			drawing = _new_drawing(_shown)
			_drawings[key] = drawing
		drawing.users += 1
		_drawing_key = key
	var worn: Drawing = _drawings[key]
	if worn.ready:
		_wear(worn.backlit if _lit else worn.day)
		_drawn = true
		return
	_drawing = true
	if not worn.waiting.has(self):
		worn.waiting.append(self)


## A drawing of [param content]: its viewport under the holder, drawn once on the next frame, and its two
## papers showing that viewport's texture (no read-back: the GPU keeps the picture).
static func _new_drawing(content: Dictionary) -> Drawing:
	var drawing := Drawing.new()
	var vp := SubViewport.new()
	vp.name = "PlateDrawing"
	vp.size = Vector2i(PX, PX)
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp.add_child(build_layout(content))
	if not is_instance_valid(_drawing_holder):
		_drawing_holder = Node.new()
		_drawing_holder.name = "CratePlateDrawings"
		(Engine.get_main_loop() as SceneTree).root.add_child(_drawing_holder)
	_drawing_holder.add_child(vp)
	drawing.viewport = vp
	for backlit: bool in [false, true]:
		var paper := StandardMaterial3D.new()
		_dress_paper(paper)
		paper.albedo_texture = vp.get_texture()
		paper.emission_texture = paper.albedo_texture
		paper.albedo_color = Color.WHITE
		paper.emission_enabled = backlit
		if backlit:
			drawing.backlit = paper
		else:
			drawing.day = paper
	_settle(drawing)
	return drawing


## Once [param drawing] has its picture: worn by the plates waiting for it.
static func _settle(drawing: Drawing) -> void:
	await RenderingServer.frame_post_draw
	drawing.ready = true
	var key: Variant = _drawings.find_key(drawing)
	for waiting in drawing.waiting:
		if not is_instance_valid(waiting):
			continue
		var plate := waiting as CratePlate
		plate._drawing = false
		if key != null and plate._drawing_key == key:
			plate._wear(drawing.backlit if plate._lit else drawing.day)
			plate._drawn = var_to_str(plate._shown) == key  # the content changed meanwhile: drawn again
	drawing.waiting.clear()


## Stop wearing the drawing: freed with its viewport when no plate wears it any more.
func _release_drawing() -> void:
	if _drawing_key == "":
		return
	var drawing: Drawing = _drawings.get(_drawing_key)
	_drawing_key = ""
	_drawing = false
	if drawing == null:
		return
	drawing.waiting.erase(self)
	drawing.users -= 1
	if drawing.users <= 0:
		_drawings.erase(_drawings.find_key(drawing))
		if is_instance_valid(drawing.viewport):
			drawing.viewport.queue_free()


## The plate's drawing for [param content], PX square: one control that draws it all (PlateCanvas). Static
## so a test can build it without a crate.
static func build_layout(content: Dictionary) -> PlateCanvas:
	return PlateCanvas.new(content)


## [param key] in the language of the game: the plate is drawn into a texture, where a Label's own
## auto-translation is not to be relied on.
static func tr_key(key: String) -> String:
	return TranslationServer.translate(key)
