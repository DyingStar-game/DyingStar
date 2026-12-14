extends WallScreen
## The shuttle's route on a screen at the front of the cabin: its ground track down to M0001 seen from above
## (north up, the landing point in the middle; the distance drawn on a log scale, so the last kilometres
## and the thousands of the way in both fit), the shuttle on it, and the countdown to the landing.
## Played on this machine only, like the rest of the intro: it reads the way (ShuttleApproach) and the
## scene's clock (setup).

## The face (m), its pixels, the distance it is read from (m).
const SIZE_M := Vector2(1.0, 0.56)
const PX := Vector2i(1200, 672)
const RANGE_M := 14.0
## Points of the way drawn, and the rings of distance (km) round the landing point.
const SAMPLES := 200
const RINGS_KM: Array = [1.0, 10.0, 100.0, 1000.0]
## The track's colours: the way still to fly, the part flown, the shuttle.
const AHEAD_COLOUR := Color(1.0, 1.0, 1.0, 0.35)
const RING_COLOUR := Color(1.0, 1.0, 1.0, 0.12)
const RING_TEXT_COLOUR := Color(1.0, 1.0, 1.0, 0.4)
const SHUTTLE_COLOUR := Color(1.0, 1.0, 1.0)
const SUBSIDIARY := AresBrand.Subsidiary.HAULING

var _approach: RefCounted = null
var _time: Callable
var _frame: SurfaceFrame = null
## Each sample's [time (s), point on the map (unit disc)].
var _track: Array = []
var _far_km: float = 1.0
var _map: Control = null
var _countdown: Label = null
var _status: Label = null


## [param approach]: the way (ShuttleApproach); [param time]: returns how far into it the shuttle is (s).
func setup(approach: RefCounted, time: Callable) -> void:
	_approach = approach
	_time = time
	_frame = SurfaceFrame.new(approach.landing_dir * approach.radius, approach.radius,
			func(_dir: Vector3) -> float: return approach.radius)
	_far_km = 1.0
	for i in SAMPLES + 1:
		var t: float = approach.duration_s * float(i) / SAMPLES
		_far_km = maxf(_far_km, _ground_km(t))
	_track.clear()
	for i in SAMPLES + 1:
		var t: float = approach.duration_s * float(i) / SAMPLES
		_track.append([t, _on_map(t)])


func _ready() -> void:
	refresh_s = 1.0
	var root := build_screen(SIZE_M, PX, RANGE_M)
	if root == null:
		return
	var top: Array = WallScreen.header(root, SUBSIDIARY, "%%INTRO_ROUTE_TITLE", 28, 56.0, 40)
	var column: VBoxContainer = top[0]
	(top[1] as Label).text = "M0001"
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 30)
	column.add_child(body)
	_map = Control.new()
	_map.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map.size_flags_stretch_ratio = 1.4
	_map.draw.connect(_draw_map)
	body.add_child(_map)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.alignment = BoxContainer.ALIGNMENT_CENTER
	side.add_theme_constant_override("separation", 10)
	body.add_child(side)
	side.add_child(AresBrand.screen_label("%%INTRO_ROUTE_LANDING_IN", 30, WallScreen.DIM))
	_countdown = AresBrand.screen_label("--:--", 96, AresBrand.colour(SUBSIDIARY))
	side.add_child(_countdown)
	_status = AresBrand.screen_label("", 28, WallScreen.TEXT)
	side.add_child(_status)
	_refresh()


## Once a second while seen: the countdown, the shuttle's height and speed, its place on the map (by its
## ground distance, written beside it).
func _refresh() -> void:
	if _approach == null or _countdown == null:
		return
	var t: float = _time.call()
	var left: int = ceili(maxf(_approach.duration_s - t, 0.0))
	_countdown.text = "%02d:%02d" % [left / 60, left % 60]
	_status.text = tr("%%INTRO_ROUTE_STATUS") % [_approach.altitude_at(t) / 1000.0, _approach.speed_at(t)]
	_map.queue_redraw()
	redraw()


func _draw_map() -> void:
	if _approach == null:
		return
	var centre: Vector2 = _map.size * 0.5
	var reach: float = minf(_map.size.x, _map.size.y) * 0.47
	var font: Font = AresBrand.font() if AresBrand.font() != null else ThemeDB.fallback_font
	for km: float in RINGS_KM:
		if km > _far_km:
			break
		var r: float = _scale(km) * reach
		_map.draw_arc(centre, r, 0.0, TAU, 96, RING_COLOUR, 2.0, true)
		_map.draw_string(font, centre + Vector2(r * 0.71 + 6.0, -r * 0.71), "%d km" % int(km),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 20, RING_TEXT_COLOUR)
	var t: float = _time.call()
	var flown := PackedVector2Array()
	var ahead := PackedVector2Array()
	for sample: Array in _track:
		var at: Vector2 = centre + (sample[1] as Vector2) * reach
		if float(sample[0]) <= t:
			flown.append(at)
		else:
			if ahead.is_empty() and not flown.is_empty():
				ahead.append(flown[flown.size() - 1])
			ahead.append(at)
	if ahead.size() > 1:
		_map.draw_polyline(ahead, AHEAD_COLOUR, 3.0, true)
	if flown.size() > 1:
		_map.draw_polyline(flown, AresBrand.colour(SUBSIDIARY), 5.0, true)
	_map.draw_circle(centre, 9.0, AresBrand.colour(SUBSIDIARY))
	_map.draw_string(font, centre + Vector2(14.0, 30.0), "M0001", HORIZONTAL_ALIGNMENT_LEFT, -1, 26, WallScreen.TEXT)
	var here: Vector2 = centre + _on_map(t) * reach
	_map.draw_circle(here, 12.0, SHUTTLE_COLOUR)
	_map.draw_arc(here, 20.0, 0.0, TAU, 32, SHUTTLE_COLOUR, 3.0, true)
	# Its ground distance beside it: the map places it by that, not by its altitude (the line under the clock).
	var km: float = _ground_km(t)
	if km >= 1.0:
		_map.draw_string(font, here + Vector2(28.0, 8.0), "%d km" % roundi(km), HORIZONTAL_ALIGNMENT_LEFT, -1, 24,
				SHUTTLE_COLOUR)


## The shuttle's ground distance to the landing point after [param t] seconds (km, straight over the ground).
func _ground_km(t: float) -> float:
	var dir: Vector3 = (_approach.position_at(t) as Vector3).normalized()
	return _approach.landing_dir.angle_to(dir) * _approach.radius / 1000.0


## Where the shuttle is on the map after [param t] seconds: the unit disc, north up, log of the distance.
func _on_map(t: float) -> Vector2:
	var km: float = _ground_km(t)
	if km < 0.001:
		return Vector2.ZERO
	var bearing: float = deg_to_rad(_frame.bearing_to(_approach.position_at(t)))
	return Vector2(sin(bearing), -cos(bearing)) * _scale(km)


## [param km] from the landing point as a share of the map's reach (0..1).
func _scale(km: float) -> float:
	return clampf(log(1.0 + km) / log(1.0 + _far_km), 0.0, 1.0)
