@tool
class_name Photocell
extends Node3D

## A twilight switch, like the photocell on a street lamp: it switches the lights it drives on when
## the daylight HERE fails, and off when it comes back. It reads the light that reaches the ground
## (Planet.daylight_through_weather_at), not the star's height: under the corundum veil the star can
## stand 30° up in a dark sky, and a lamp there must be lit while the same star leaves a plateau village
## in full day; a dust storm or a dust wall over its village darkens it too.
## Opt-in: only the lights a Photocell drives react, so a building's ceiling lights stay as they are.
##
## Purely visual, worked out on every client from the shared clock (Globals.sim_time), the star's
## geometry and the air it crosses — the way the orbits are — and the storm's dust over the village, the
## one thing the server decides (the village's replicated dust_light). Every client checks on the same 2 s
## ticks of that clock and each lamp waits its own
## delay, drawn from the uuid of the prop it belongs to: the lamps of a village come on one after the
## other, and the same lamp at the same moment on every screen.
##
## The wait is counted in real seconds, from the tick the threshold was crossed on. When the clock
## JUMPS instead of running (the hour slider of the settings over the menu stage, whose clock is
## frozen; the dev clock) the lamps switch at once: night fell all at once. So does the first
## reading: arriving at night, the lamps are already on. Off a planet's surface (a station, open
## space) there is no dusk, and the lights stay as authored.

## The lights this photocell switches: a Light3D is shown or hidden, anything with set_lit(bool) —
## a NeonSign — is asked to. Empty: it drives its parent.
@export var targets: Array[Node] = []
## When the lamps switch and how long each waits (lux, seconds): the resource every lamp shares,
## photocell_tuning.tres, tuned once in the Inspector for all of them. A lamp that needs its own takes
## its own copy (Make Unique). The light read is Planet.daylight_through_weather_at: the share of the
## star's full overhead light reaching flat ground, under the veil as over the plateau, through a storm.
@export var tuning: PhotocellTuning = DEFAULT_TUNING:
	set(value):
		tuning = value
		update_configuration_warnings()

## The tuning every lamp shares unless given its own.
const DEFAULT_TUNING: PhotocellTuning = preload("res://scenes/common/photocell_tuning.tres")

## The tuning's thresholds as daylight shares, and its longest wait (s): read-only views of [member tuning].
var on_below_light: float:
	get:
		return (tuning if tuning != null else DEFAULT_TUNING).on_below_light()
var off_above_light: float:
	get:
		return (tuning if tuning != null else DEFAULT_TUNING).off_above_light()
var max_delay_s: float:
	get:
		return (tuning if tuning != null else DEFAULT_TUNING).max_delay_s

## How often the star is read, in seconds of the shared clock. It moves a fraction of a degree a
## minute, so this costs nothing and misses nothing.
const CHECK_PERIOD_S := 2.0
## Above this altitude over the body's surface there is no dusk to follow (an orbital station).
const MAX_ALTITUDE_M := 50000.0

## More than this many seconds of the shared clock between two readings is a jump, not time passing:
## readings come every CHECK_PERIOD_S while the clock runs.
const JUMP_S := 30.0
## At most this many photocells looked at in one frame by the driver's reading sweep.
const READS_PER_FRAME := 96
## Lamps closer than this (m, the side of a cube of the planet's frame) share one reading of the light.
const DAYLIGHT_CELL_M := 32.0

## Every photocell of this client, ticked together by ONE of them (the first, _driver): 79 lamps in the
## village ran a _process each, every frame, to find nearly always that nothing was due.
##
## The driver must be one that RUNS. A prop that leaves the player's zone stays in the tree, hidden and
## paused, until it is freed a leaf at a time (NetworkAgent._retire): its photocell kept the role and
## ticked nobody, so every lamp of the client froze as it was and the ones arriving stayed lit as
## authored -- street lamps on in broad daylight after a trip (preprod, 2026-11-14). A paused cell
## stands down (_notification) and only a cell that can process drives (_drives).
static var _cells: Array[Photocell] = []
static var _driver: Photocell = null
## The cells counting down a wait (update() started one): the only ones advance() has work for. Every
## frame the driver advanced all of them, 650 hauling crates' plates in a depot (2026-11-29 preprod log).
## Untyped: a freed cell is dropped when met, and a typed read of a freed object aborts the loop.
static var _waiting: Array = []
## Where the driver's reading sweep stands in _cells: at most READS_PER_FRAME cells a frame, so a new
## tick of the clock is read over a few frames, not all of them in the first one (14-28 ms frames).
static var _read_cursor := 0
## The daylight read this tick, per planet (instance id) and per DAYLIGHT_CELL_M cube of its frame:
## the crates of one depot stand in the same light and read it once.
static var _daylight: Dictionary = {}
static var _daylight_tick := -1

var _planet: Planet = null
var _lit: bool = true
var _known: bool = false
## Real seconds left before this lamp switches; negative when it is not waiting.
var _wait_left: float = -1.0
var _tick: int = -1
var _last_read_s: float = NAN
## Whether a storm darkens this place enough to hold the lamps on (PhotocellTuning.storm_under).
var _in_storm: bool = false


func _ready() -> void:
	set_process(self == _driver)


func _enter_tree() -> void:
	_planet = null  # reparented under another frame: find the body again
	if _sits_out():
		return
	_join()


func _exit_tree() -> void:
	_leave()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_DISABLED:
			_leave()  # paused with its prop: neither read nor driving, until it is freed or woken
		NOTIFICATION_ENABLED:
			if is_inside_tree() and not _sits_out():
				_join()


## Where no photocell takes part: the editor (lights stay as authored) and the game server (no light).
static func _sits_out() -> bool:
	return Engine.is_editor_hint() or OS.has_feature("dedicated_server")


## Whether [param cell] can tick the others: alive, in the tree and not paused.
static func _drives(cell: Photocell) -> bool:
	return is_instance_valid(cell) and cell.is_inside_tree() and cell.can_process()


## Take part: read with the others, and drive them when none of them does.
func _join() -> void:
	if not _cells.has(self):
		_cells.append(self)
	if _drives(_driver) or not can_process():
		return
	if is_instance_valid(_driver):
		_driver.set_process(false)  # a driver found paused: it is driven from now on
	_driver = self
	set_process(true)


## Stand down, handing the others' clock over to a cell that runs.
func _leave() -> void:
	_cells.erase(self)
	_waiting.erase(self)
	if _driver != self:
		return
	set_process(false)
	_driver = null
	for cell: Photocell in _cells:
		if _drives(cell):
			_driver = cell
			cell.set_process(true)
			break


## The driver's: the waits running, then a slice of the readings due on this tick of the shared clock
## (a lamp just arrived reads within a few frames: its tick is none yet).
func _process(delta: float) -> void:
	var now: float = Globals.sim_time()
	var tick: int = floori(now / CHECK_PERIOD_S)
	if tick != _daylight_tick:
		_daylight_tick = tick
		_daylight.clear()
	for i in range(_waiting.size() - 1, -1, -1):
		var waiting = _waiting[i]
		if not is_instance_valid(waiting):
			_waiting.remove_at(i)
			continue
		var cell := waiting as Photocell
		cell.advance(delta)
		if cell._wait_left < 0.0:
			_waiting.remove_at(i)
	var n := _cells.size()
	for _i in mini(READS_PER_FRAME, n):
		if _read_cursor >= n:
			_read_cursor = 0
		var cell: Photocell = _cells[_read_cursor]
		_read_cursor += 1
		if cell._tick != tick:
			cell._read(now, tick)


## One reading of the light where this lamp stands, on [param tick] of the shared clock.
func _read(now: float, tick: int) -> void:
	_tick = tick
	var planet := _body()
	if planet == null or _altitude(planet) > MAX_ALTITUDE_M:
		return
	var jumped := not is_nan(_last_read_s) and absf(now - _last_read_s) > JUMP_S
	_last_read_s = now
	var light := _daylight_here(planet)
	update(light.x, jumped, light.y)


## The light where this lamp stands: read once a tick for every lamp of its DAYLIGHT_CELL_M cube.
## x: the daylight through the weather; y: the share of it the storm's dust leaves (Planet.dust_light_at).
func _daylight_here(planet: Planet) -> Vector2:
	var per_planet: Dictionary = _daylight.get(planet.get_instance_id(), {})
	if per_planet.is_empty():
		_daylight[planet.get_instance_id()] = per_planet
	var key := Vector3i(((global_position - planet.global_position) / DAYLIGHT_CELL_M).floor())
	if not per_planet.has(key):
		per_planet[key] = Vector2(planet.daylight_through_weather_at(global_position), planet.dust_light_at(global_position))
	return per_planet[key]


## One reading of the daylight (Planet.daylight_through_weather_at). [param at_once]: the clock jumped, switch
## without the wait. [param dust_light]: the share of the daylight a storm's dust leaves (1: none).
func update(daylight: float, at_once: bool = false, dust_light: float = 1.0) -> void:
	var by := tuning if tuning != null else DEFAULT_TUNING
	_in_storm = dust_light < (by.storm_over if _in_storm else by.storm_under)
	if _in_storm:
		daylight = 0.0
	if not _known:
		_known = true
		# Between the two thresholds the history decides; with none, split the difference.
		_switch(daylight < (on_below_light + off_above_light) * 0.5, false)
		return
	var want := _lit
	if daylight < on_below_light:
		want = true
	elif daylight > off_above_light:
		want = false
	if want == _lit:
		_wait_left = -1.0  # back over the threshold before the wait was up
	elif at_once:
		_wait_left = -1.0
		_switch(want, true)
	elif _wait_left < 0.0:
		_wait_left = delay_s()
		if _in_storm and max_delay_s > 0.0:
			_wait_left *= minf(by.storm_max_delay_s / max_delay_s, 1.0)
		if not _waiting.has(self):
			_waiting.append(self)


## Let [param elapsed_s] real seconds pass: switch once the wait update() started is over.
func advance(elapsed_s: float) -> void:
	if _wait_left < 0.0:
		return
	_wait_left -= elapsed_s
	if _wait_left <= 0.0:
		_wait_left = -1.0
		_switch(not _lit, true)


## Whether the lights are on.
func is_lit() -> bool:
	return _lit


## This lamp's wait after the threshold, in [0, max_delay_s]: drawn from the uuid of the networked
## prop it belongs to, so every client draws the same one. Two photocells of one prop differ by name.
func delay_s() -> float:
	var key := String(name)
	var n: Node = get_parent()
	while n != null:
		var sync := PropSync.of(n)
		if sync != null and sync.uuid != "":
			key = "%s|%s" % [sync.uuid, n.get_path_to(self)]
			break
		n = n.get_parent()
	if n == null and is_inside_tree():
		key = str(global_position.snapped(Vector3.ONE * 0.1))  # not networked: its place will do
	return float(absi(key.hash()) % 10000) / 10000.0 * max_delay_s


func _switch(on: bool, animate: bool) -> void:
	_lit = on
	for target: Node in _driven():
		if target.has_method("set_lit"):
			target.set_lit(on, animate)
		elif target is Light3D:
			(target as Light3D).visible = on


func _driven() -> Array[Node]:
	var driven: Array[Node] = []
	for target: Node in targets:
		if is_instance_valid(target):
			driven.append(target)
	if targets.is_empty() and get_parent() != null:
		driven.append(get_parent())
	return driven


func _body() -> Planet:
	if _planet == null:
		var n: Node = get_parent()
		while n != null and not (n is Planet):
			n = n.get_parent()
		_planet = n as Planet
	return _planet


func _altitude(planet: Planet) -> float:
	if planet.map_radius_km <= 0.0:
		return 0.0  # size unknown: take it we stand on it
	return (global_position - planet.global_position).length() - planet.map_radius_km * 1000.0


func _get_configuration_warnings() -> PackedStringArray:
	var warnings: PackedStringArray = []
	if on_below_light >= off_above_light:
		warnings.append("The tuning's on_below_lux must stay under off_above_lux, or a lamp at the threshold blinks.")
	var parent := get_parent()
	if targets.is_empty() and parent != null and not (parent is Light3D) and not parent.has_method("set_lit"):
		warnings.append("Nothing to switch: list the lights in targets, or put the Photocell under a light.")
	return warnings
