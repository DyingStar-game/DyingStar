extends WallScreen
## Sandbox's card on a screen of the cabin, as ARES shows the planet to the newcomers: its air, its gravity,
## its day and its year, and, read live, the hour at M0001 and the temperature there. Played on this machine
## only, like the rest of the intro.
##
## The air, the year and the day's and night's temperatures are Tarsis 3's (Sandbox's) in the system's data
## (resourcesDynamic, data/system/tarsis.json): the game's planet carries its spin and radius, not those.

## The face (m: the rear bulkhead's screen panel, 1.8 x 1.0, less the frame), its pixels, the distance it is
## read from (m).
const SIZE_M := Vector2(1.4, 0.87)
const PX := Vector2i(1080, 672)
const RANGE_M := 12.0
const SUBSIDIARY := AresBrand.Subsidiary.SCIENCE
## tarsis.json, Sandbox: atmosphere.gases_pct (%), its pressure (bar), period_days (Earth days), mass_Me,
## radius_Re, temperatures.T_day_K / T_night_K.
const GASES: Array = [["N₂", 78.7], ["O₂", 19.5], ["Ar", 1.1], ["CO₂", 0.5], ["CH₄", 0.2]]
const PRESSURE_BAR := 1.02
const YEAR_EARTH_DAYS := 171.05
const MASS_EARTHS := 0.788
const RADIUS_EARTHS := 0.998
const DAY_K := 290.0
const NIGHT_K := 275.0
## The sun's height (degrees) from which the ground is at its night's and its day's temperature.
const NIGHT_SUN_DEG := -6.0
const DAY_SUN_DEG := 35.0
const KELVIN := 273.15

var _planet: Planet = null
var _anchor: Vector3 = Vector3.ZERO
var _hour: Label = null
var _temperature: Label = null


## [param planet]: Sandbox; [param anchor_local]: M0001, planet-local (its hour, its sun).
func setup(planet: Planet, anchor_local: Vector3) -> void:
	_planet = planet
	_anchor = anchor_local


func _ready() -> void:
	refresh_s = 5.0
	var root := build_screen(SIZE_M, PX, RANGE_M)
	if root == null:
		return
	var top: Array = WallScreen.header(root, SUBSIDIARY, "%%INTRO_SANDBOX_TITLE", 24, 52.0, 38)
	var column: VBoxContainer = top[0]
	(top[1] as Label).text = "Tarsis 3"
	var gases: PackedStringArray = []
	for gas: Array in GASES:
		gases.append("%s %s %%" % [gas[0], _number(float(gas[1]), 1)])  # no break inside a gas
	_line(column, "%%INTRO_SANDBOX_AIR", " · ".join(gases))
	_line(column, "%%INTRO_SANDBOX_PRESSURE", "%s bar" % _number(PRESSURE_BAR, 2))
	_line(column, "%%INTRO_SANDBOX_GRAVITY", "%s g" % _number(MASS_EARTHS / (RADIUS_EARTHS * RADIUS_EARTHS), 2))
	var spin_h: float = _planet.rotation_period_hours if _planet != null else 0.0
	_line(column, "%%INTRO_SANDBOX_ROTATION", _hours_text(spin_h))
	var year_h: float = YEAR_EARTH_DAYS * 24.0
	var solar_day_h: float = 1.0 / (1.0 / spin_h - 1.0 / year_h) if spin_h > 0.0 else 0.0
	_line(column, "%%INTRO_SANDBOX_DAY", _hours_text(solar_day_h))
	# In the planet's own days: nothing on the screen speaks of Earth.
	_line(column, "%%INTRO_SANDBOX_YEAR", tr("%%INTRO_SANDBOX_YEAR_VALUE")
			% _number(year_h / solar_day_h if solar_day_h > 0.0 else 0.0, 0))
	_hour = _line(column, "%%INTRO_SANDBOX_HOUR", "")
	_temperature = _line(column, "%%INTRO_SANDBOX_TEMPERATURE", "")
	_refresh()


## The hour at M0001 and its temperature, again.
func _refresh() -> void:
	if _hour == null or _planet == null:
		return
	var at: Vector3 = _planet.to_global(_anchor)
	var hour: float = _planet.get_local_solar_time(at)
	_hour.text = StageClock.format(hour) if hour >= 0.0 else "--:--"
	var sun: float = _planet.sun_elevation_at(at)
	var share: float = clampf((sun - NIGHT_SUN_DEG) / (DAY_SUN_DEG - NIGHT_SUN_DEG), 0.0, 1.0)
	var now_c: float = lerpf(NIGHT_K, DAY_K, share) - KELVIN
	_temperature.text = tr("%%INTRO_SANDBOX_TEMPERATURE_VALUE") % [_number(now_c, 0),
			_number(DAY_K - KELVIN, 0), _number(NIGHT_K - KELVIN, 0)]
	redraw()


## A line "what  value" in [param column]; returns the value's label.
func _line(column: VBoxContainer, what_key: String, value: String) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	var what := AresBrand.screen_label(what_key, 28, WallScreen.DIM)
	what.custom_minimum_size = Vector2(330, 0)
	row.add_child(what)
	var shown := AresBrand.screen_label(value, 30, WallScreen.TEXT)
	shown.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	shown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(shown)
	column.add_child(row)
	return shown


## [param hours] as "25 h 09".
static func _hours_text(hours: float) -> String:
	var minutes: int = roundi(hours * 60.0)
	@warning_ignore("integer_division")
	return "%d h %02d" % [minutes / 60, minutes % 60]


## [param value] with [param decimals] decimals, the comma for a decimal point in French.
static func _number(value: float, decimals: int) -> String:
	var text: String = String.num(value, decimals) if decimals > 0 else str(roundi(value))
	if decimals > 0 and not text.contains("."):
		text += "." + "0".repeat(decimals)
	return text.replace(".", ",") if TranslationServer.get_locale().begins_with("fr") else text
