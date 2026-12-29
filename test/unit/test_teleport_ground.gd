extends GutTest
## TeleportGround: a trip ends ON the ground one stands on, the rock of a massif included. On the relief alone it ended
## under the mountain, up to a kilometre below its rock.

const RADIUS := 6356000.0
const CENTRE := Vector2(-40.0, 25.0)
const RELIEF_M := 120.0


## A body with one Dying Mountain massif over a flat relief.
class OneMassifBody extends PlanetData:
	var zones: Array = []

	func get_chunk_mountain_zones(_level: int, _ipix: int) -> Array:
		return zones

	func get_chunk_volcanoes(_level: int, _ipix: int) -> Array:
		return []

	func get_modifier_pack() -> Variant:
		return null

	func crack_aware_surface_dist(_dir: Vector3, _nside: int = -1, _vtx_spacing_m: float = 0.0) -> float:
		return radius + RELIEF_M


func _body() -> OneMassifBody:
	var ring := PackedVector2Array()
	for i in 24:
		var t := TAU * i / 24.0
		ring.append(CENTRE + Vector2(0.18 * cos(t) / cos(deg_to_rad(CENTRE.y)), 0.18 * sin(t)))
	var data := OneMassifBody.new()
	data.radius = RADIUS
	data.export_nside = 1024
	data.zones = [MountainRelief.prepare_zone({"name": "essai", "seed": 4242, "amplitude_m": 2400.0, "lift_m": 0.0,
			"wavelength_m": 7000.0, "feather_m": 2000.0, "relief": VolcanoRelief.RELIEF_DM, "dm_lon": CENTRE.x,
			"dm_lat": CENTRE.y, "polygon": ring, "coverage": "partial"}, RADIUS * PI / 180.0)]
	return data


func test_one_lands_on_the_rock_of_a_massif() -> void:
	if not MountainRelief.dm_massif_available():
		pending("no C# assembly")
		return
	var data := _body()
	var planet := Planet.new()
	planet.planet_data = data
	var dest := TeleportDestination.new("a mountain", "essai", CENTRE.x, CENTRE.y, 2.0)
	var at := TeleportGround.local_pos_for(planet, dest)
	var rock := MountainRelief.rock_over(data, HEALPix.lonlat2vec(CENTRE.x, CENTRE.y))
	assert_gt(rock, 50.0, "the heart of a 2 400 m massif")
	assert_almost_eq(at.length(), RADIUS + RELIEF_M + rock + 2.0, 1.0)
	planet.free()


func test_off_the_massifs_one_lands_on_the_relief() -> void:
	var data := _body()
	assert_almost_eq(TeleportGround.stand_dist(data, HEALPix.lonlat2vec(CENTRE.x + 5.0, CENTRE.y)), RADIUS + RELIEF_M, 0.01)
