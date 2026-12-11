extends WallScreen
## A passenger's ARES badge, on the back of the seat in front of theirs: who ARES takes them for (a refugee
## from the Icare system, posted to the mining village M0001). The player's is the first thing they read
## about themselves; the other passengers' screens show theirs. Played on this machine only.

## The face (m, a seat back's), its pixels (the player's; the others' are drawn smaller), the distance it is
## read from (m).
const SIZE_M := Vector2(0.3, 0.19)
const PX := Vector2i(720, 456)
const PX_OTHERS := Vector2i(480, 304)
const RANGE_M := 4.0
const SUBSIDIARY := AresBrand.Subsidiary.CORP
## [what, its value] for each line (text keys).
const LINES: Array = [
	["%%INTRO_BADGE_STATUS", "%%INTRO_BADGE_STATUS_REFUGEE"],
	["%%INTRO_BADGE_ORIGIN", "%%INTRO_BADGE_ORIGIN_ICARE"],
	["%%INTRO_BADGE_POSTING", "%%INTRO_BADGE_POSTING_M0001"],
]

## The seat's name on the badge ("2F"), set before the screen enters the tree.
var seat_name: String = ""
## The player's own badge (the others' are smaller pictures and do not hum: a row of fans would drone).
var is_players: bool = true


func _ready() -> void:
	var px: Vector2i = PX if is_players else PX_OTHERS
	var root := build_screen(SIZE_M, px, RANGE_M)
	if root == null:
		return
	if not is_players:
		var hum := get_node_or_null(NodePath(ScreenHum.NODE_NAME))
		if hum != null:
			hum.queue_free()
	var scale_px: float = float(px.y) / float(PX.y)
	var top: Array = WallScreen.header(root, SUBSIDIARY, "%%INTRO_BADGE_TITLE", int(26 * scale_px), 52.0 * scale_px,
			int(34 * scale_px))
	var column: VBoxContainer = top[0]
	(top[1] as Label).text = seat_name
	for line: Array in LINES:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", int(18 * scale_px))
		var what := AresBrand.screen_label(String(line[0]), int(30 * scale_px), WallScreen.DIM)
		what.custom_minimum_size = Vector2(230 * scale_px, 0)
		row.add_child(what)
		row.add_child(AresBrand.screen_label(String(line[1]), int(34 * scale_px), WallScreen.TEXT))
		column.add_child(row)
	var notice := AresBrand.screen_label("%%INTRO_BADGE_NOTICE", int(22 * scale_px), WallScreen.DIM)
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice.size_flags_vertical = Control.SIZE_EXPAND_FILL
	notice.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	column.add_child(notice)
