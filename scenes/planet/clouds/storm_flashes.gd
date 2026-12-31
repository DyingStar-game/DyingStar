class_name StormFlashes
extends Node3D
## The lightning of a planet with water (CloudSky makes one under the planet it is over): where the weather's rule has a
## thunderstorm (WaterWeather.storm_of), flashes that light their cloud from within, bolts down to the ground, and their thunder,
## late by its distance.
##
## The storms are cut in cells and the time in slots; whether a cell flashes in a slot, when, where and how is drawn from
## WeatherHash and the shared clock: every player sees the same bolt at the same instant. Nothing is done to anyone.
##
## Lives in the planet's own frame, at its centre.

const BOLT_SHADER := preload("res://scenes/planet/weather/dust_bolt.gdshader")
const CLAPS: Array[String] = [
	"res://assets/_universe/audio/sfx/environment/weather/thunder-near-1.ogg",
	"res://assets/_universe/audio/sfx/environment/weather/thunder-near-2.ogg",
	"res://assets/_universe/audio/sfx/environment/weather/thunder-near-3.ogg",
]
const RUMBLES: Array[String] = [
	"res://assets/_universe/audio/sfx/environment/weather/thunder-far-1.ogg",
	"res://assets/_universe/audio/sfx/environment/weather/thunder-far-2.ogg",
	"res://assets/_universe/audio/sfx/environment/weather/thunder-far-3.ogg",
]
const SEED := 74205
## A cell's side (m), a slot's length (s), how far storms are looked for (m), and a cell's odds to flash in a slot, full storm.
const CELL_M := 12000.0
const SLOT_S := 4.0
const REACH_M := 70000.0
const ODDS := 0.3
## The share of the flashes that come down to the ground, and how high the others are (m).
const TO_GROUND := 0.42
const HIGH_M := Vector2(3000.0, 6500.0)
## A flash is several strokes, each fading by e in STROKE_S; all over after LASTS_S.
const STROKE_S := 0.045
const LASTS_S := 0.75
## How bright a stroke is in the cloud (next to the sun on it), and its light on the land one metre away (falls as 1 / distance).
const IN_CLOUD := 7.0
const ON_LAND := 1500.0
const LIGHT_REACH_M := 26000.0
## A bolt hangs from this height (m, in the cloud) down to the ground.
const BOLT_TOP_M := 1500.0
const BOLTS := 3
## Heard this far (m); under NEAR_M it cracks, farther it rolls.
const SOUND_M_S := 343.0
const HEARD_M := 15000.0
## How loud a clap is (dB): the takes are recorded close to full scale, and two may roll at once.
const THUNDER_DB := -6.0
const NEAR_M := 3200.0

## How much of the open air the eye is in (0 under the ground).
var open_air := 1.0
## What CloudSky lights the clouds with: [position (m from the planet's centre, its frame), brightness], the brightest first.
var alight: Array = []

var _planet: Planet = null
var _weather: WaterWeather = null
var _strikes: Array[Dictionary] = []
var _slot := -1
var _lamp: OmniLight3D = null
var _bolts: Array[MeshInstance3D] = []
var _claps: Array = []  # [when it is heard (the shared clock), its player]


func setup(planet: Planet, weather: WaterWeather) -> void:
	name = "StormFlashes"
	_planet = planet
	_weather = weather
	_lamp = OmniLight3D.new()
	_lamp.name = "Flash"
	_lamp.light_color = Color(0.78, 0.86, 1.0)
	_lamp.omni_range = LIGHT_REACH_M
	_lamp.omni_attenuation = 1.0
	_lamp.light_specular = 0.6
	_lamp.visible = false
	add_child(_lamp)
	var noise := NoiseTexture2D.new()
	noise.width = 256
	noise.height = 256
	noise.seamless = true
	noise.noise = FastNoiseLite.new()
	(noise.noise as FastNoiseLite).frequency = 0.02
	for k in BOLTS:
		var material := ShaderMaterial.new()
		material.shader = BOLT_SHADER
		material.set_shader_parameter("noise", noise)
		material.set_shader_parameter("branches", 6)
		material.set_shader_parameter("core", 0.0035)
		material.set_shader_parameter("halo", 0.045)
		material.set_shader_parameter("halo_gain", 0.35)
		material.set_shader_parameter("crooked", Vector2(0.26, 0.10))
		material.set_shader_parameter("lean", 0.75)
		material.render_priority = 1
		AtmosphereRenderer.share_air(material)
		var bolt := MeshInstance3D.new()
		bolt.mesh = QuadMesh.new()
		(bolt.mesh as QuadMesh).size = Vector2.ONE
		bolt.material_override = material
		bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bolt.visible = false
		add_child(bolt)
		_bolts.append(bolt)


## How bright a flash struck [param since] seconds ago is, 0..~1.2: its strokes, drawn from [param h].
static func brightness(since: float, h: int) -> float:
	if since < 0.0 or since > LASTS_S:
		return 0.0
	var out := 0.0
	var at := 0.0
	var count := 1 + int(WeatherHash.unit(WeatherHash.mix(h, 1, 0, 0)) * 3.999)
	for k in count:
		if since >= at:
			out += (1.0 if k == 0 else 0.55 + 0.4 * WeatherHash.unit(WeatherHash.mix(h, 2, k, 0))) * exp(-(since - at) / STROKE_S)
		at += 0.05 + 0.13 * WeatherHash.unit(WeatherHash.mix(h, 3, k, 0))
	return out


## The flashes of one slot round [param at] (longitude, latitude): [{t, h, lon, lat, height, down}]. Pure: the same for everyone.
static func strikes_of(slot: int, at: Vector2, radius: float, storm: Callable) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var here := WeatherRelief.cell_of(at.x, at.y, CELL_M, radius)
	var rows := ceili(REACH_M / CELL_M)
	for row in range(here.y - rows, here.y + rows + 1):
		var count := WeatherRelief.cell_of(at.x, rad_to_deg((row + 0.5) * CELL_M / radius), CELL_M, radius).z
		var mid := floori((at.x + 180.0) / 360.0 * count)
		for i in range(mid - rows, mid + rows + 1):
			var h := WeatherHash.mix(SEED, posmod(i, count), row, slot)
			var odds := WeatherHash.unit(h)
			if odds >= ODDS:
				continue
			var lon := -180.0 + (posmod(i, count) + WeatherHash.unit(WeatherHash.mix(h, 5, 0, 0))) / count * 360.0
			var lat := rad_to_deg((row + WeatherHash.unit(WeatherHash.mix(h, 6, 0, 0))) * CELL_M / radius)
			if odds >= ODDS * float(storm.call(lon, lat)):
				continue
			out.append({"t": (slot + WeatherHash.unit(WeatherHash.mix(h, 7, 0, 0))) * SLOT_S, "h": h, "lon": lon, "lat": lat,
				"height": lerpf(HIGH_M.x, HIGH_M.y, WeatherHash.unit(WeatherHash.mix(h, 8, 0, 0))),
				"down": WeatherHash.unit(WeatherHash.mix(h, 9, 0, 0)) < TO_GROUND, "odds": odds, "bolt": -1, "done": false})
	return out


## Once a frame. [param eye]: the eye, in this node's frame.
func advance(eye: Vector3) -> void:
	var t := ClimateWeather.now()
	var slot := floori(t / SLOT_S)
	if slot != _slot:
		_slot = slot
		_strikes = _strikes.filter(func(s: Dictionary) -> bool: return absf(t - float(s["t"])) < LASTS_S and s["done"])
		# as if it stormed everywhere: the sky over each is read when its time comes, a few a frame
		_strikes.append_array(strikes_of(slot, HEALPix.vec2lonlat(eye.normalized()), _planet.planet_data.radius,
				func(_lon: float, _lat: float) -> float: return 1.0))
	for clap: Array in _claps.duplicate():
		if t >= float(clap[0]):
			_claps.erase(clap)
			(clap[1] as AudioStreamPlayer3D).play()
	alight = []
	var best := 0.0
	_strikes = _strikes.filter(func(s: Dictionary) -> bool: return s["done"] or t < float(s["t"]) or _storms(s))
	for s in _strikes:
		var since := t - float(s["t"])
		if since < 0.0 or since > LASTS_S:
			_put_out(s)
			continue
		if not s["done"]:
			_strike(s, eye)
		var b := brightness(since, s["h"])
		alight.append([s["at"], b * IN_CLOUD])
		var on_land := b / maxf(eye.distance_to(s["at"]), 500.0)
		if on_land > best:
			best = on_land
			_lamp.position = s["lamp"]
			_lamp.light_energy = b * ON_LAND * open_air
		if int(s["bolt"]) >= 0:
			_bolts[s["bolt"]].set_instance_shader_parameter("bright", minf(b * 2.0, 2.0) * exp(-eye.distance_to(s["at"]) / 30000.0))
			_bolts[s["bolt"]].set_instance_shader_parameter("open_air", open_air)
	_lamp.visible = best > 0.0 and open_air > 0.01
	alight.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) > float(b[1]))


## Whether the sky is stormy enough over a flash whose time has come.
func _storms(s: Dictionary) -> bool:
	var sky := _weather.rule_at(HEALPix.lonlat2vec(float(s["lon"]), float(s["lat"])), _weather.rule_now(_planet))
	return float(s["odds"]) < ODDS * WaterWeather.storm_of(sky)


func _put_out(s: Dictionary) -> void:
	if int(s["bolt"]) >= 0:
		_bolts[s["bolt"]].visible = false
		s["bolt"] = -1


## Where it stands, its bolt and its thunder.
func _strike(s: Dictionary, eye: Vector3) -> void:
	s["done"] = true
	var data: PlanetData = _planet.planet_data
	var up := HEALPix.lonlat2vec(float(s["lon"]), float(s["lat"]))
	var ground: float = data.radius + data.sample_height_for_direction(up, -1, -1, Vector2i(-1, -1), null, data.sample_nside_for(256))
	s["at"] = up * (ground + float(s["height"]) * (0.6 if s["down"] else 1.0))
	s["lamp"] = up * (ground + (900.0 if s["down"] else float(s["height"])))
	if s["down"]:
		for k in BOLTS:
			if _bolts[k].visible:
				continue
			var tall := BOLT_TOP_M + maxf(data.radius - ground, 0.0)
			var at := up * (ground + tall * 0.5)
			var across := up.cross(eye - at).normalized()
			_bolts[k].transform = Transform3D(Basis(across * tall * 0.8, up * tall, across.cross(up)), at)
			_bolts[k].set_instance_shader_parameter("seed", WeatherHash.unit(int(s["h"])) * 10.0 / ODDS)
			_bolts[k].set_instance_shader_parameter("bolt_alt_m", ground - data.radius + tall * 0.5)
			_bolts[k].visible = true
			s["bolt"] = k
			break
	_thunder(s, eye)


func _thunder(s: Dictionary, eye: Vector3) -> void:
	var at: Vector3 = s["lamp"]
	var distance := at.distance_to(eye)
	if Sfx3D.muted() or distance > HEARD_M or open_air < 0.02:
		return
	var takes := CLAPS if s["down"] and distance < NEAR_M else RUMBLES
	var u := WeatherHash.unit(WeatherHash.mix(int(s["h"]), 12, 0, 0))
	var path := takes[int(u * takes.size()) % takes.size()]
	if not ResourceLoader.exists(path):
		return
	var player := AudioStreamPlayer3D.new()
	Sfx3D.configure(player, load(path) as AudioStream, THUNDER_DB, 1800.0, HEARD_M * 1.2, Sfx3D.Attenuation.REALISTIC)
	player.pitch_scale = 0.88 + 0.24 * fposmod(u * 7.0, 1.0)
	player.attenuation_filter_cutoff_hz = lerpf(9000.0, 500.0, clampf(distance / HEARD_M, 0.0, 1.0))
	player.position = at
	player.finished.connect(player.queue_free)
	add_child(player)
	_claps.append([float(s["t"]) + distance / SOUND_M_S, player])
