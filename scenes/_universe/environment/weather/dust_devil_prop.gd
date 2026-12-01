class_name DustDevilProp
extends Node3D
## A dust devil the server networks (WeatherSeeder), drawn from the relief's hashes as before
## (WeatherRelief.devils_near) but decided once, by the server: a networked prop parented to its planet, like a
## ForcedDustWall. It holds no physics and draws nothing by itself: it is DATA that ClimateWeather.devils_near reads
## (WeatherRelief.devil_from), so the drawing (WeatherPhenomena), the wind and the dust, the sound follow it on every
## machine. What a devil would do to light props (its spin, its wind, its size) is all here for the server's physics
## to come; nothing pushes anything yet.
##
## It is carried from (origin_lon, origin_lat) at born_at by the air it was born in (air_east, air_north, m/s), on the
## shared clock (Globals.sim_time()): nothing moves on the wire. The server deletes it at dies_at.

const GROUP := &"dust_devil_props"
## Horizon's type of the prop (items_def/dust_devil_def.json, and ds_genericprops/props/ in horizonserver).
const TYPE_NAME := "dust_devil"
const SCENE := "res://scenes/_universe/environment/weather/dust_devil_prop.tscn"
## The numbers the prop carries (its channels), each a float on the wire.
const KEYS := ["origin_lon", "origin_lat", "air_east", "air_north", "radius_m", "height_m", "wind_m_s", "spin", "peak",
	"born_at", "dies_at"]

var origin_lon: float = 0.0
var origin_lat: float = 0.0
var air_east: float = 0.0
var air_north: float = 0.0
var radius_m: float = 50.0
var height_m: float = 500.0
var wind_m_s: float = 15.0
var spin: float = 1.0
var peak: float = 1.0
var born_at: float = 0.0
var dies_at: float = 0.0
## Stable id derived from the uuid: the key the presenters keep the devil under.
var id: int = 0


func _ready() -> void:
	add_to_group(GROUP)
	var net := PropSync.of(self)
	if net != null:
		id = hash(net.uuid)
	# Only the server deletes it; a client keeps it until Horizon says it is gone (it has faded out by then).
	set_process(GameOrchestrator.is_server())


## Called by PropSync with the (possibly partial) channel data Horizon sent. Every number through float():
## Horizon's JSON hands a whole number back as an int.
func apply_prop_data(data: Dictionary) -> void:
	for key: String in KEYS:
		if data.has(key):
			set(key, float(data[key]))


## SERVER: gone once its life is over (the server's clock is the one it was born on). Also ends one a restart found
## persisted long after its end.
func _process(_delta: float) -> void:
	if dies_at > 0.0 and ClimateWeather.now() >= dies_at:
		set_process(false)
		queue_free()


## What WeatherRelief.devil_from reads.
func data() -> Dictionary:
	var out := {"id": id}
	for key: String in KEYS:
		out[key] = get(key)
	return out


## The prop's network data for a devil (WeatherRelief.devils_near's [param devil], seen at [param t]): its uuid stable
## (PropSpawn.stable_uuid of the planet and the devil's draw, a cell's for a life), so a devil seen again, or after a
## restart, is the same prop. Parented to the planet [param planet_uuid] at [param at_local] (where it stands now, in
## the planet's frame: its GORC zone).
static func spawn_data(planet_uuid: String, devil: Dictionary, t: float, at_local: Vector3) -> Dictionary:
	var made := WeatherRelief.natural_devil_data(devil, t)
	var out := {
		"type": TYPE_NAME,
		"uuid": stable_uuid(planet_uuid, int(devil["id"])),
		"scenename": SCENE.trim_prefix("res://"),
		"parent_id": planet_uuid,
		"position": {"x": at_local.x, "y": at_local.y, "z": at_local.z},
		"rotation": {"x": 0.0, "y": 0.0, "z": 0.0},
	}
	for key: String in KEYS:
		out[key] = made[key]
	return out


## The stable uuid of the devil drawn as [param draw] (its hash: a cell's, for a life) over [param planet_uuid].
static func stable_uuid(planet_uuid: String, draw: int) -> String:
	return PropSpawn.stable_uuid("dust_devil|%s|%d" % [planet_uuid, draw])
