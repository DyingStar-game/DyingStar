extends Node3D
## What a passenger hears of the ARES shuttle on its way down, from the way itself (ShuttleApproach): a
## child of the shuttle, told the time each frame (advance). The game's own ship sounds:
## - the engines' hum, always;
## - the main thrust behind the cabin, louder and higher as the shuttle brakes (the far way's braking into
##   orbit, the way down) and as it holds itself over the ground on the last metres;
## - a puff of the manoeuvring thrusters each time the hull starts, stops or reverses a turn (a roll in
##   orbit, the bank of an S turn), from the side of the hull;
## - the air: its rush with the pressure on the hull, and the roar of the hottest part of the way down
##   (`heat`, which the scene's light and shake follow too);
## - the hull taking the air, once, as that heat starts to rise (its rumble and groans), and the flames on it
##   for as long as it burns (a take laid again and again over itself, as loud as the heat);
## - the engines' stop once on the ground (touch_down).
## Quiet (set_quiet) while the opening shot looks at the shuttle from outside: nothing is heard there.
## The intro is played on this machine only: nothing here is replicated.

const SHIP := "res://assets/_universe/audio/sfx/vehicles/spaceship/"
const HUM := SHIP + "ship-engine-idle-loop-1.ogg"
const THRUST := SHIP + "ship-main-thrust-loop-1.ogg"
const ENGINE_STOP := SHIP + "ship-engine-stop.ogg"
const PUFFS: Array = [
	SHIP + "ship-rcs-puff-1.ogg", SHIP + "ship-rcs-puff-2.ogg", SHIP + "ship-rcs-puff-3.ogg", SHIP + "ship-rcs-puff-4.ogg",
]
const AIR := "res://assets/_universe/audio/ambience/wind_strong_001.ogg"
const ROAR := "res://assets/_universe/audio/ambience/sandstorm_001.ogg"
const HULL_ENTRY := SHIP + "ship-reentry-hull.ogg"
const FLAMES := SHIP + "ship-reentry-flames.ogg"
## The hull's take plays once `heat` has risen past this (0..1); the flames burn over FLAMES_FROM_HEAT, a new
## take every FLAMES_EVERY_S (each lasts 12 s, its sound from 1 s to 11 s: the takes overlap, no gap).
const HULL_ENTRY_AT_HEAT := 0.2
const FLAMES_FROM_HEAT := 0.05
const FLAMES_EVERY_S := 8.0
## Loudness (dB) of each layer at its fullest.
const HUM_DB := -11.0
const THRUST_DB := -1.0
const PUFF_DB := -9.0
const AIR_DB := -6.0
const ROAR_DB := -5.0
const ENGINE_STOP_DB := -4.0
const HULL_ENTRY_DB := -3.0
const FLAMES_DB := -4.0
## Playback speed of the thrust at its fullest (SpaceshipSound's own rise), of the air at its fullest.
const THRUST_PITCH := 1.2
const AIR_PITCH := 1.25
## Where the main thrust comes from, and the manoeuvring thrusters (shuttle frame, m; x is mirrored).
const ENGINES_AT := Vector3(0.0, 3.0, 14.0)
const PUFF_AT: Array = [Vector3(4.6, 3.0, -22.0), Vector3(4.6, 3.0, 12.0)]
## Reference distance and cut-off of the positional layers (m): heard all along the cabin, louder at the back.
const FALLOFF_M := 40.0
const DISTANCE_M := 300.0
## The thrust at rest (0..1), and how fast it follows what is asked (per second).
const THRUST_IDLE := 0.1
const THRUST_RESPONSE := 0.8
## Braking this hard is full thrust: the share of its speed the shuttle loses each second.
const BRAKING_FULL := 0.12
## The thrust holds the shuttle up under HOVER_FROM_M of altitude, all of it under HOVER_FULL_M.
const HOVER_FROM_M := 700.0
const HOVER_FULL_M := 40.0
const HOVER_THRUST := 0.85
## The air: its scale height (m), the speed at which its pressure is "one" (m/s) at ground level, and the
## speed its heat is counted against (m/s); HEAT_PEAK is the highest raw heat of the way (it makes `heat` 0..1).
const AIR_SCALE_HEIGHT_M := 9000.0
const AIR_REF_SPEED := 600.0
const HEAT_REF_SPEED := 8000.0
const HEAT_PEAK := 0.19
## A puff each time the hull's turn rate has changed by this much (degrees per second), never closer than
## PUFF_GAP_S (s); the rate is read over RATE_DT_S (s).
const PUFF_EVERY_DEG_S := 2.0
const PUFF_GAP_S := 0.45
const RATE_DT_S := 0.2
## Under this loudness a loop is stopped instead of playing unheard (dB).
const SILENT_DB := -60.0

## How hot the way down is right now (0..1): the scene's glow and shake follow it.
var heat: float = 0.0
## How hard the main thrust pushes right now (0..1).
var thrust: float = THRUST_IDLE
## How hard the air presses on the hull (0 in space, towards 1 in thick fast air): its sound, and the
## cabin's shaking in the atmosphere (IntroShuttle).
var air: float = 0.0

var _approach: RefCounted = null
var _hum: AudioStreamPlayer = null
var _air: AudioStreamPlayer = null
var _roar: AudioStreamPlayer = null
var _thrust_loop: AudioStreamPlayer3D = null
var _puffs: Array[AudioStream] = []
var _last_rate: float = 0.0
var _rate_change: float = 0.0
var _since_puff: float = INF
var _landed: bool = false
var _entered: bool = false
var _quiet: bool = false
var _flames: Array[AudioStreamPlayer] = []
var _since_flames: float = INF


## [param approach]: the ShuttleApproach the shuttle follows.
func setup(approach: RefCounted) -> void:
	_approach = approach
	if Sfx3D.muted():
		return
	_hum = _loop(HUM, HUM_DB)
	_air = _loop(AIR, SILENT_DB)
	_roar = _loop(ROAR, SILENT_DB)
	_thrust_loop = AudioStreamPlayer3D.new()
	_thrust_loop.position = ENGINES_AT
	add_child(_thrust_loop)
	Sfx3D.configure(_thrust_loop, Sfx3D.as_looping(load(THRUST) as AudioStream), THRUST_DB, FALLOFF_M, DISTANCE_M,
			Sfx3D.Attenuation.FAR_REACHING)
	for path: String in PUFFS:
		_puffs.append(load(path) as AudioStream)
	if not _quiet:
		_hum.play()


## The sounds of the way after [param t] seconds, [param delta] seconds after the last call.
func advance(t: float, delta: float) -> void:
	if _approach == null:
		return
	var altitude: float = _approach.altitude_at(t)
	var speed: float = _approach.speed_at(t)
	var density: float = exp(-altitude / AIR_SCALE_HEIGHT_M)
	heat = clampf(sqrt(density) * pow(speed / HEAT_REF_SPEED, 3.0) / HEAT_PEAK, 0.0, 1.0)
	var asked: float = 0.0 if _landed else maxf(THRUST_IDLE, maxf(_braking(t), _hover(altitude)))
	thrust = move_toward(thrust, asked, THRUST_RESPONSE * delta)
	var pressure: float = density * pow(speed / AIR_REF_SPEED, 2.0)
	air = pressure / (pressure + 1.0)
	if _hum == null or _quiet:
		return  # muted, or not in the cabin yet
	_set_loop(_air, AIR_DB + linear_to_db(maxf(air, 0.001)), lerpf(0.8, AIR_PITCH, air))
	_set_loop(_roar, ROAR_DB + linear_to_db(maxf(heat, 0.001)), lerpf(0.9, 1.1, heat))
	if not _entered and heat >= HULL_ENTRY_AT_HEAT:
		_entered = true
		_once(HULL_ENTRY, HULL_ENTRY_DB)
		print("[IntroShuttle] hull entry sound at t=%.1f s (heat %.2f)" % [t, heat])
	_update_flames(delta)
	var mix: Vector2 = SpaceshipSound.loop_mix(thrust, THRUST_DB, THRUST_PITCH)
	_set_loop(_thrust_loop, mix.x, mix.y)
	_update_puffs(t, delta)


## Nothing heard while [param on] (the opening shot, outside), the cabin's sounds again after.
func set_quiet(on: bool) -> void:
	_quiet = on
	if _hum == null:
		return
	for player: Node in [_hum, _air, _roar, _thrust_loop]:
		if on:
			player.stop()
	if not on and not _landed:
		_hum.play()


## The shuttle stands on its legs: the engines stop.
func touch_down() -> void:
	if _landed:
		return
	_landed = true
	if _hum == null:
		return
	Sfx3D.play_pitched(self, load(ENGINE_STOP) as AudioStream, ENGINE_STOP_DB, FALLOFF_M, DISTANCE_M,
			Sfx3D.Attenuation.FAR_REACHING, 1.0, ENGINES_AT)
	var fade := create_tween()
	fade.tween_property(_hum, "volume_db", SILENT_DB, 4.0)
	fade.tween_callback(_hum.stop)


## How hard the shuttle brakes (0..1): the share of its speed lost each second, against BRAKING_FULL.
func _braking(t: float) -> float:
	var before: float = _approach.speed_at(t - 0.5)
	var after: float = _approach.speed_at(t + 0.5)
	if before < 1.0 or after < 1.0:
		return 0.0
	return clampf(log(before / after) / BRAKING_FULL, 0.0, 1.0)


## How much of the thrust holds the shuttle over the ground (0..HOVER_THRUST).
static func _hover(altitude: float) -> float:
	return HOVER_THRUST * (1.0 - smoothstep(HOVER_FULL_M, HOVER_FROM_M, altitude))


## A puff each time the hull's turn rate has changed enough: thrusters fire to start, stop or reverse a turn,
## not to keep one going.
func _update_puffs(t: float, delta: float) -> void:
	_since_puff += delta
	var now: Basis = _approach.pose_at(t).basis
	var before: Basis = _approach.pose_at(t - RATE_DT_S).basis
	var turned: Quaternion = (before.inverse() * now).get_rotation_quaternion()
	# Which way it turns matters (a roll reversing keeps its rate and changes its sign): the rate along the
	# axis it mostly turns around.
	var rate: float = rad_to_deg(turned.get_angle()) / RATE_DT_S
	var axis: Vector3 = turned.get_axis()
	var signed_rate: float = rate * (1.0 if axis.z + axis.x * 0.5 >= 0.0 else -1.0)
	_rate_change += absf(signed_rate - _last_rate)
	_last_rate = signed_rate
	if _rate_change < PUFF_EVERY_DEG_S or _since_puff < PUFF_GAP_S or _landed:
		return
	_rate_change = 0.0
	_since_puff = 0.0
	var at: Vector3 = PUFF_AT[randi() % PUFF_AT.size()]
	at.x *= 1.0 if randf() < 0.5 else -1.0
	Sfx3D.play_pitched(self, _puffs[randi() % _puffs.size()], PUFF_DB, FALLOFF_M * 0.5, DISTANCE_M * 0.5,
			Sfx3D.Attenuation.FAR_REACHING, randf_range(0.92, 1.08), at)


## The flames on the hull: a new take every FLAMES_EVERY_S while it burns, every take as loud as the heat.
func _update_flames(delta: float) -> void:
	_since_flames += delta
	if heat >= FLAMES_FROM_HEAT and _since_flames >= FLAMES_EVERY_S:
		_since_flames = 0.0
		var take: AudioStreamPlayer = _once(FLAMES, SILENT_DB)
		take.finished.connect(func() -> void: _flames.erase(take))
		_flames.append(take)
	var db: float = FLAMES_DB + linear_to_db(maxf(heat, 0.001))
	for playing: AudioStreamPlayer in _flames:
		playing.volume_db = db


## [param path] played once, heard the same anywhere in the cabin, at [param db]; gone when done.
func _once(path: String, db: float) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.stream = load(path) as AudioStream
	player.bus = Sfx3D.SFX_BUS
	player.volume_db = db
	player.finished.connect(player.queue_free)
	add_child(player)
	player.play()
	return player


## A looping layer heard the same anywhere in the cabin, on the game's SFX bus.
func _loop(path: String, db: float) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.stream = Sfx3D.as_looping(load(path) as AudioStream)
	player.bus = Sfx3D.SFX_BUS
	player.volume_db = db
	add_child(player)
	return player


## A loop at [param db] and [param pitch]; stopped while it would not be heard.
func _set_loop(player: Variant, db: float, pitch: float) -> void:
	if db <= SILENT_DB:
		if player.playing:
			player.stop()
		return
	player.volume_db = db
	player.pitch_scale = pitch
	if not player.playing:
		player.play()
