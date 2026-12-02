class_name LoadingTips
extends Label
## Tips along the bottom of the loading splash, one at a time, faded in and out: what the game can do that a
## new player may not find alone. A tip naming a key asks InputLabel for it, so a player who rebound it reads
## their own key.

## [translation key, the action whose key fills its %s (or &"" for none)], in no particular order.
const TIPS: Array = [
	["%%TIP_DATAPAD", &"toggle_services"],
	["%%TIP_MISSIONS", &"datapad_missions"],
	["%%TIP_STAR_MAP", &"star_map"],
	["%%TIP_CONTROLS_HELP", &"controls_help"],
	["%%TIP_CHAT", &"write_in_chat"],
	["%%TIP_VOICE", &"voice_push_to_talk"],
	["%%TIP_FLASHLIGHT", &"toggle_flashlight"],
	["%%TIP_SCREENSHOT", &"screenshot"],
	["%%TIP_BUG_REPORT", &"bug_report"],
	["%%TIP_SQUAD", &""],
	["%%TIP_REPAIRS", &""],
	["%%TIP_TRUCK_PAYLOAD", &""],
	["%%TIP_DUST_ALARM", &""],
	["%%TIP_DISPENSERS", &""],
]
## How long (s) a tip stays, and its fades in and out.
const SHOWN_S := 7.0
const FADE_S := 0.6
const FONT_SIZE := 22

var _order: Array[int] = []
var _shown: float = 0.0


func _ready() -> void:
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_font_size_override("font_size", FONT_SIZE)
	add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.8))
	add_theme_constant_override("shadow_offset_y", 2)
	_next()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_shown += delta
	if _shown >= SHOWN_S:
		_next()
	modulate.a = fade(_shown, SHOWN_S, FADE_S)


## How opaque a tip is [param t] s after it came, shown [param shown_s] s with [param fade_s] s fades. Pure.
static func fade(t: float, shown_s: float, fade_s: float) -> float:
	if fade_s <= 0.0:
		return 1.0
	return clampf(minf(t, shown_s - t) / fade_s, 0.0, 1.0)


## The text of [param tip] (a TIPS entry) in the current language, its key filled in. A tip whose action has
## no binding, or whose translation has nothing to fill, is shown as it is.
static func text_of(tip: Array) -> String:
	var line: String = TranslationServer.translate(str(tip[0]))
	var action: StringName = tip[1]
	if action == &"" or not "%s" in line:
		return line
	var key: String = InputLabel.for_action(action)
	return line % ("[%s]" % key if key != "" else "—")


## The next tip, every one shown once before any comes back, in a shuffled order.
func _next() -> void:
	if _order.is_empty():
		for i in TIPS.size():
			_order.append(i)
		_order.shuffle()
	text = text_of(TIPS[_order.pop_back()])
	_shown = 0.0
