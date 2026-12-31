extends Node3D

## CLIENT: the wind that runs ahead of a dust wall: dust chased along the village's ground around the camera, and its sound,
## growing until the wall is there (which then has its own). For the eyes and ears only: nothing is pushed by it, the
## weather's wind (WeatherRelief) is not changed. A child of the village (poi_villages.gd), used by path (no class_name).

const DUST := preload("res://scenes/common/ground_dust.tres")
const WIND := preload("res://assets/_universe/audio/ambience/wind_strong_001.ogg")
## The most clouds of dust alive at once, and how long one lives (s).
const CLOUDS := 200
const CLOUD_S := 2.0
## They rise within this of the camera (m), and run at this speed (m/s) in the strongest gust.
const AROUND_M := 32.0
const GUST_M_S := 13.0
const LOUDEST_DB := -9.0
const SILENT_DB := -60.0

## func() -> [how strong the gusts are (0..1), how much of it is this node's to show (0..1: none once the wall is there),
## where the storm comes from (this frame, flat, unit)].
var wind_now := Callable()
## func(at: Vector3) -> the height of the ground there, or INF where no dust may rise (a wall, a building).
var ground_at := Callable()
var _dust: DustEmitter = null
var _voice: AudioStreamPlayer = null
var _due := 0.0
var _level := SILENT_DB


## The gusts' swell at time [param t] (0.35..1): they come and go.
static func swell(t: float) -> float:
	return clampf(0.68 + 0.22 * sin(t * 0.9) + 0.14 * sin(t * 2.3 + 1.0), 0.35, 1.0)


func _ready() -> void:
	_dust = DustEmitter.new(self, DUST, CLOUDS, CLOUD_S)
	# A thin veil along the ground, not balls cut by it.
	_dust.look_parameters = { &"opacity": 0.2, &"edge_softness": 1.0, &"proximity_fade": 1.6 }
	if Sfx3D.muted():
		return
	_voice = AudioStreamPlayer.new()
	_voice.stream = Sfx3D.as_looping(WIND)
	_voice.volume_db = SILENT_DB
	# Muffled indoors with the weather's own.
	_voice.bus = &"WeatherAmbience" if AudioServer.get_bus_index(&"WeatherAmbience") >= 0 else &"SFX"
	add_child(_voice)


func _process(delta: float) -> void:
	var now: Array = wind_now.call() if wind_now.is_valid() else [0.0, 0.0, Vector3.ZERO]
	var blows: float = now[0] * now[1] * swell(Time.get_ticks_msec() / 1000.0)
	var camera := get_viewport().get_camera_3d()
	if _voice != null:
		var near := camera != null and to_local(camera.global_position).length() < 600.0
		var wanted := LOUDEST_DB + linear_to_db(maxf(blows, 0.001)) if near else SILENT_DB
		_level = move_toward(_level, clampf(wanted, SILENT_DB, LOUDEST_DB), 25.0 * delta)
		_voice.volume_db = _level
		if _level <= SILENT_DB + 0.5:
			_voice.stop()
		elif not _voice.playing:
			_voice.play()
	if blows < 0.03 or camera == null or now[2] == Vector3.ZERO:
		return
	var from: Vector3 = now[2]
	var gust := global_basis * (-from * GUST_M_S * blows)
	_dust.gust_world = gust
	var eye := to_local(camera.global_position)
	_due += delta * CLOUDS / CLOUD_S * blows * 0.9
	while _due >= 1.0:
		_due -= 1.0
		# Upwind rather than down: they run past.
		var at := Vector3(eye.x + randf_range(-AROUND_M, AROUND_M), 0.0, eye.z + randf_range(-AROUND_M, AROUND_M)) + from * AROUND_M * 0.4
		var y: float = ground_at.call(at) if ground_at.is_valid() else 0.0
		if y == INF or absf(eye.y - y) > 60.0:
			continue
		at.y = y + randf_range(0.2, 0.6)
		_dust.puff(to_global(at), &"sand", lerpf(0.35, 0.9, blows), gust * 0.8, 1, 0.5, randf_range(0.9, 2.0))


func _exit_tree() -> void:
	_dust.release()
