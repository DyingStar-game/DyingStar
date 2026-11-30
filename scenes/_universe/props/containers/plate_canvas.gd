class_name PlateCanvas
extends Control
## A crate's e-ink plate (CratePlate) drawn by ONE control: its paper, logo, rules, picto, type, mission band
## and rows, each put down by _draw at the place the plate's layout gives it. The plate was a tree of 32
## containers, labels and texture rects: ~2 ms to build, ~3.4 ms to enter the tree (themes, styles), ~4 ms
## of layout and shaping in the next frame -- ~10 ms a plate, two plates a frame, the plates of a depot's
## shelves coming up one by one at 12-16 fps (2026-11-29 playtest, RTX 2060 windowed probe).
##
## The same sizes, inks and font as before (CratePlate.PAPER / INK, AresBrand's font and logo).

const PX := 512
const MARGIN := 26.0
const LOGO_PX := 50.0
const ICON_PX := 118.0
const ICON_MISSION_PX := 84.0
const FRAME_PAD := 12.0
const FRAME_BORDER := 4
const HEAD_GAP := 22.0
const TAG_PAD := 10.0
const ROW_ICON := 34.0
const ROW_GAP := 12.0
const ROW_NAME_W := 132.0
const BAND_PAD := 8.0
## The ARES mark, loaded with the script: loaded inside _draw, the one picture an UPDATE_ONCE viewport takes
## showed a plain block where the logo stands (the texture not on the GPU yet).
const MARK := preload("res://assets/textures/decals/ares_logo/ares_logo_mark.png")

var _content: Dictionary = {}
static var _font_cache: Font = null


func _init(content: Dictionary = {}) -> void:
	_content = content
	size = Vector2(PX, PX)
	custom_minimum_size = Vector2(PX, PX)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	_lay_out(true)


## The height (px) the plate's content takes, margins included: it must stay within PX.
func content_height() -> float:
	return _lay_out(false)


## Every text written on the plate, translated, in order (tests).
func texts() -> PackedStringArray:
	var out := PackedStringArray()
	for line: Array in _lines():
		out.append(str(line[1]))
	var mission := CrateContent.mission_of(_content)
	if not mission.is_empty():
		out.append(tr_key("%%PLATE_MISSION"))
		var player_name := str(mission.get("name", ""))
		if player_name != "":
			out.append(tr_key("%%PLATE_RESERVED") + " " + player_name)
		out.append(str(mission.get("title", "")))
	out.append(tr_key("%%PLATE_TYPE"))
	out.append(tr_key("%%PLATE_TYPE_INGOT" if CrateContent.is_ingot(_content) else "%%PLATE_TYPE_ORE"))
	return out


## The rows: [icon, name, value].
func _lines() -> Array:
	var ingot := CrateContent.is_ingot(_content)
	var rows: Array = [
		[CratePlate.ICON_MASS, tr_key("%%PLATE_MASS"), "%.1f kg" % float(_content.get("mass_kg", 0.0))],
		[CratePlate.ICON_CONTENT, tr_key("%%PLATE_CONTENT"), tr_key(CrateContent.content_key(_content))],
	]
	if not ingot:
		rows.append([CratePlate.ICON_ORE, tr_key("%%PLATE_PURITY"),
				"%d %%" % roundi(float(_content.get("purity", 0.0)) * 100.0)])
	rows.append([CratePlate.ICON_OWNER, tr_key("%%PLATE_OWNER"), str(_content.get("owner", CrateContent.OWNER_ARES))])
	return rows


## Put the plate down (or only measure it, [param paint] false); returns the height used.
func _lay_out(paint: bool) -> float:
	var font := _font()
	var ink := CratePlate.INK
	var paper := CratePlate.PAPER
	var x0 := MARGIN
	var w := PX - 2.0 * MARGIN
	var mission := CrateContent.mission_of(_content)
	var sep := 9.0 if mission.is_empty() else 5.0
	if paint:
		draw_rect(Rect2(Vector2.ZERO, Vector2(PX, PX)), paper)
	var y := MARGIN
	# The CORP. logo, printed in ink.
	var scale := LOGO_PX / AresBrand.MARK_SIZE.y
	if paint:
		draw_texture_rect(MARK, Rect2(Vector2(x0, y), AresBrand.MARK_SIZE * scale), false, ink)
		var name_size := int(AresBrand.NAME_CAP_PX * AresBrand.CAP_TO_SIZE * scale)
		var at := Vector2(x0, y) + Vector2(AresBrand.NAME_AT.x, AresBrand.NAME_AT.y - AresBrand.NAME_CAP_PX * 0.25) * scale
		draw_string(font, at + Vector2(0, font.get_ascent(name_size)), AresBrand.name_of(AresBrand.Subsidiary.CORP),
				HORIZONTAL_ALIGNMENT_LEFT, -1, name_size, ink)
	y += LOGO_PX + sep
	y = _rule(paint, x0, y, w, 3.0, sep)
	# The head: the framed picto, the TYPE tag and the kind beside it.
	var ingot := CrateContent.is_ingot(_content)
	var icon_px := ICON_PX if mission.is_empty() else ICON_MISSION_PX
	var frame := icon_px + 2.0 * FRAME_PAD
	var tx := x0 + frame + HEAD_GAP
	var tw := w - frame - HEAD_GAP
	var tag_text := tr_key("%%PLATE_TYPE")
	var tag_h := font.get_height(20)
	var kind_text := tr_key("%%PLATE_TYPE_INGOT" if ingot else "%%PLATE_TYPE_ORE")
	var kind_h := font.get_multiline_string_size(kind_text, HORIZONTAL_ALIGNMENT_LEFT, tw, 38).y
	var column_h := tag_h + 4.0 + kind_h
	var head_h := maxf(frame, column_h)
	if paint:
		var box := StyleBoxFlat.new()
		box.bg_color = Color(0, 0, 0, 0)
		box.border_color = ink
		box.set_border_width_all(FRAME_BORDER)
		box.set_corner_radius_all(14)
		box.draw(get_canvas_item(), Rect2(x0, y + (head_h - frame) * 0.5, frame, frame))
		_icon(CratePlate.ICON_INGOT if ingot else CratePlate.ICON_ORE,
				Rect2(x0 + FRAME_PAD, y + (head_h - frame) * 0.5 + FRAME_PAD, icon_px, icon_px), ink)
		var cy := y + (head_h - column_h) * 0.5
		var tag_w := font.get_string_size(tag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x + 2.0 * TAG_PAD
		var tag := StyleBoxFlat.new()
		tag.bg_color = ink
		tag.set_corner_radius_all(8)
		tag.draw(get_canvas_item(), Rect2(tx, cy, tag_w, tag_h))
		draw_string(font, Vector2(tx + TAG_PAD, cy + font.get_ascent(20)), tag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, paper)
		draw_multiline_string(font, Vector2(tx, cy + tag_h + 4.0 + font.get_ascent(38)), kind_text,
				HORIZONTAL_ALIGNMENT_LEFT, tw, 38, -1, ink)
	y += head_h + sep
	# A mission's band, paper on ink: "MISSION" and whose load, then the mission's name.
	if not mission.is_empty():
		var line1 := maxf(font.get_height(26), font.get_height(17))
		var line2 := font.get_height(19)
		var band_h := 2.0 * BAND_PAD + line1 + line2
		if paint:
			var band := StyleBoxFlat.new()
			band.bg_color = ink
			band.set_corner_radius_all(8)
			band.draw(get_canvas_item(), Rect2(x0, y, w, band_h))
			var bx := x0 + BAND_PAD
			var bw := w - 2.0 * BAND_PAD
			var title_text := tr_key("%%PLATE_MISSION")
			draw_string(font, Vector2(bx, y + BAND_PAD + font.get_ascent(26)), title_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, paper)
			var player_name := str(mission.get("name", ""))
			if player_name != "":
				var used := font.get_string_size(title_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x + 8.0
				var whose := _fit(font, tr_key("%%PLATE_RESERVED") + " " + player_name, 17, bw - used)
				draw_string(font, Vector2(bx + used, y + BAND_PAD + (line1 - font.get_height(17)) * 0.5 + font.get_ascent(17)),
						whose, HORIZONTAL_ALIGNMENT_RIGHT, bw - used, 17, paper)
			draw_string(font, Vector2(bx, y + BAND_PAD + line1 + font.get_ascent(19)),
					_fit(font, str(mission.get("title", "")), 19, bw), HORIZONTAL_ALIGNMENT_LEFT, -1, 19, paper)
		y += band_h + sep
	y = _rule(paint, x0, y, w, 3.0, sep)
	# The rows: picto, name, value on the right.
	var rows := _lines()
	for i in rows.size():
		if i > 0:
			y = _rule(paint, x0, y, w, 1.0, sep)
		var row: Array = rows[i]
		var row_h := maxf(ROW_ICON, maxf(font.get_height(18), font.get_height(21)))
		if paint:
			_icon(row[0], Rect2(x0, y + (row_h - ROW_ICON) * 0.5, ROW_ICON, ROW_ICON), ink)
			var nx := x0 + ROW_ICON + ROW_GAP
			draw_string(font, Vector2(nx, y + (row_h - font.get_height(18)) * 0.5 + font.get_ascent(18)), str(row[1]),
					HORIZONTAL_ALIGNMENT_LEFT, -1, 18, ink)
			var vx := nx + ROW_NAME_W + ROW_GAP
			var vw := x0 + w - vx
			draw_string(font, Vector2(vx, y + (row_h - font.get_height(21)) * 0.5 + font.get_ascent(21)),
					_fit(font, str(row[2]), 21, vw), HORIZONTAL_ALIGNMENT_RIGHT, vw, 21, ink)
		y += row_h + sep
	return y - sep + MARGIN


func _rule(paint: bool, x0: float, y: float, w: float, px: float, sep: float) -> float:
	if paint:
		draw_rect(Rect2(x0, y, w, px), CratePlate.INK)
	return y + px + sep


## [param texture] (white on transparent) printed in [param ink], fitted in [param rect] keeping its aspect.
func _icon(texture: Texture2D, rect: Rect2, ink: Color) -> void:
	if texture == null:
		return
	var tex := texture.get_size()
	var k := minf(rect.size.x / tex.x, rect.size.y / tex.y)
	var fit := tex * k
	draw_texture_rect(texture, Rect2(rect.position + (rect.size - fit) * 0.5, fit), false, ink)


## [param text] cut with an ellipsis to fit [param width] px at [param font_size].
static func _fit(font: Font, text: String, font_size: int, width: float) -> String:
	if width <= 0.0 or font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= width:
		return text
	var cut := text
	while cut.length() > 1 and font.get_string_size(cut + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
		cut = cut.substr(0, cut.length() - 1)
	return cut + "…"


static func _font() -> Font:
	if _font_cache == null:
		_font_cache = AresBrand.font()
		if _font_cache == null:
			_font_cache = ThemeDB.fallback_font
	return _font_cache


## [param key] in the language of the game (the plate is drawn into a texture).
static func tr_key(key: String) -> String:
	return TranslationServer.translate(key)
