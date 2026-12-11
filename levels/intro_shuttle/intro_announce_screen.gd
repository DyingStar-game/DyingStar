extends WallScreen
## The crew's screen above the shuttle's front window: the way's name at rest; while the crew's call holds
## (the seat belt fastened, IntroSeatRules), the call scrolling across it in amber, as it is longer than the
## screen is wide. The call's sounds come from it: the vehicle lift's departure alarm, softer, when it starts,
## and the game's screen unlock as the belt locks and unlocks. Played on this machine only, like the rest of
## the intro.

## The face (m, the front one in the model's panel: x -1.6..1.6, y 2.42..2.86), its pixels, the distance it is read from (m).
const SIZE_M := Vector2(3.0, 0.34)
const PX := Vector2i(2000, 226)
const RANGE_M := 20.0
const SUBSIDIARY := AresBrand.Subsidiary.HAULING
const REST_KEY := "%%INTRO_ROUTE_TITLE"
const CALL_KEY := "%%INTRO_ANNOUNCE_SEATS"
const FONT_PX := 64
const CALL_COLOUR := Color(1.0, 0.72, 0.25)
## How fast the call scrolls (pixels of the screen a second) and the gap between two of its passes (px).
const SCROLL_PX_S := 260.0
const SCROLL_GAP_PX := 240.0
## The lift's departure alarm (the vehicle lift's, softer here) and how many times it sounds.
const ALARM := preload("res://assets/_universe/audio/sfx/structures/vehicle_lift/lift-departure-alarm.ogg")
const ALARM_DB := -8.0  # the file itself is recorded 14 dB under the screen unlock
const ALARM_TIMES := 2
## How far the screen's sounds carry (m, unit size and reach): the whole cabin.
const SOUND_UNIT_M := 4.0
const SOUND_REACH_M := 25.0

## The face's width (m): SIZE_M's, or narrower where the screen hangs between two others.
var width_m: float = SIZE_M.x

var _strip: Control = null
var _label: Label = null
var _calling: bool = false


func _ready() -> void:
	var share: float = width_m / SIZE_M.x
	var root := build_screen(Vector2(width_m, SIZE_M.y), Vector2i(roundi(PX.x * share), PX.y), RANGE_M)
	if root == null:
		return
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 24)
	row.add_theme_constant_override("separation", 32)
	root.add_child(row)
	var logo: Control = AresBrand.logo_control(SUBSIDIARY, PX.y * 0.5)
	logo.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(logo)
	_strip = Control.new()  # the text's window: the call scrolls through it
	_strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_strip.clip_contents = true
	row.add_child(_strip)
	_label = AresBrand.screen_label(REST_KEY, FONT_PX, WallScreen.TEXT)
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_strip.add_child(_label)
	_strip.resized.connect(_lay_out)


## The crew's call shown ([param on]), scrolling, or the screen back at rest. Shown, it sounds the alarm.
func set_call(on: bool) -> void:
	_calling = on
	if _label != null:
		_label.text = tr(CALL_KEY if on else REST_KEY)
		_label.add_theme_color_override("font_color", CALL_COLOUR if on else WallScreen.TEXT)
		_lay_out()
	if on:
		_sound_alarm()


## The game's screen unlock, from this screen (the belt locked or unlocked).
func chime() -> void:
	if not Sfx3D.muted():
		Sfx3D.play(self, ScreenAttract.UNLOCK_SOUND, ScreenAttract.UNLOCK_DB, SOUND_UNIT_M, SOUND_REACH_M,
				Sfx3D.Attenuation.VERY_SHORT)


func _process(delta: float) -> void:
	super._process(delta)
	if not _calling or _label == null:
		return
	# Scrolling, it is drawn every frame it is seen (at rest, once on a change: WallScreen).
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_label.position.x -= SCROLL_PX_S * delta
	if _label.position.x < -_label.size.x - SCROLL_GAP_PX:
		_label.position.x = _strip.size.x


## The text in its window: at rest, centred; the call, entering from the right.
func _lay_out() -> void:
	_label.size = _label.get_minimum_size()
	_label.position.y = (_strip.size.y - _label.size.y) * 0.5
	_label.position.x = _strip.size.x if _calling else (_strip.size.x - _label.size.x) * 0.5
	if not _calling:
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		redraw()


func _sound_alarm() -> void:
	if Sfx3D.muted():
		return
	for i in ALARM_TIMES:
		if i > 0:
			await get_tree().create_timer(ALARM.get_length()).timeout
		if not is_inside_tree():
			return
		Sfx3D.play(self, ALARM, ALARM_DB, SOUND_UNIT_M, SOUND_REACH_M, Sfx3D.Attenuation.VERY_SHORT)
