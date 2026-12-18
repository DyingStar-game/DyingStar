class_name ProgressRing
extends Control
## A ring that fills as something goes on, the whole seconds left in its middle: a dispenser's delivery, the
## ore processor's run. Spinning, an arc goes round a faint track with nothing in the middle: the loading
## splash's "something is going on", for a wait nobody can count down.

## How much of the turn the spinning arc covers (0..1).
const SPIN_ARC := 0.28
## Turns a second of the spinning arc.
const SPIN_TURNS_PER_S := 0.9
const SEGMENTS := 96
## The track's opacity under the arc.
const TRACK_ALPHA := 0.15

var colour: Color = Color.WHITE
var width: float = 16.0
var font: Font
var font_size: int = 110
## How much is done (0..1) and the whole seconds left.
var progress: float = 0.0
var seconds: int = 0
## The seconds left written in the middle (needs a font).
var show_seconds: bool = true
## An arc going round instead of one that fills: no figure to show.
var spinning: bool = false:
	set(value):
		spinning = value
		set_process(value)
## Where the spinning arc starts (0..1 of a turn).
var _phase: float = 0.0


func _ready() -> void:
	set_process(spinning)


func _process(delta: float) -> void:
	_phase = fposmod(_phase + delta * SPIN_TURNS_PER_S, 1.0)
	queue_redraw()


## [param left_s] of [param total_s] s still to go.
func show_left(left_s: float, total_s: float) -> void:
	progress = filled(left_s, total_s)
	seconds = ceili(left_s)
	queue_redraw()


## How much is done (0..1) with [param left_s] of [param total_s] s still to go. Pure.
static func filled(left_s: float, total_s: float) -> float:
	return 1.0 - clampf(left_s / total_s, 0.0, 1.0) if total_s > 0.0 else 1.0


## The text in the middle: the seconds left, nothing while spinning or without a font.
func middle_text() -> String:
	return str(seconds) if show_seconds and not spinning and font != null else ""


func _draw() -> void:
	var centre: Vector2 = size * 0.5
	var radius: float = minf(size.x, size.y) * 0.5 - width
	draw_arc(centre, radius, 0.0, TAU, SEGMENTS, Color(colour, TRACK_ALPHA), width, true)
	var top: float = -PI * 0.5
	if spinning:
		var from: float = top + TAU * _phase
		draw_arc(centre, radius, from, from + TAU * SPIN_ARC, SEGMENTS, colour, width, true)
	elif progress > 0.0:
		draw_arc(centre, radius, top, top + TAU * progress, SEGMENTS, colour, width, true)
	var text: String = middle_text()
	if text != "":
		var height: float = font.get_ascent(font_size) - font.get_descent(font_size)
		draw_string(font, Vector2(0.0, centre.y + height * 0.5), text, HORIZONTAL_ALIGNMENT_CENTER,
				size.x, font_size, colour)
