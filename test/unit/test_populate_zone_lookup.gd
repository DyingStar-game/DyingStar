extends GutTest
## PlanetChunk.populate_zone_lookup / first_populate_zone_at: the vertex loop's first zone holding a vertex, found
## through a grid over the zones' boxes (a far shell's tile holds hundreds of zones, 2026-12-14), must be the one
## the loop over _dir_in_populate_zone finds, whatever the zones' order, overlaps and kinds.


func _loop_first(zones: Array, dir: Vector3) -> int:
	for zi in zones.size():
		if PlanetChunk._dir_in_populate_zone(dir, zones[zi]):
			return zi
	return -1


func _dir_at(lon: float, lat: float) -> Vector3:
	# The inverse of BiomeQuery._dir_to_lonlat (lon = atan2(-z, x)).
	var la := deg_to_rad(lat)
	var lo := deg_to_rad(lon)
	return Vector3(cos(la) * cos(lo), sin(la), -cos(la) * sin(lo))


func _polygon(rng: RandomNumberGenerator, c: Vector2, r: float) -> Array:
	var pts: Array = []
	var n := rng.randi_range(3, 12)
	for i in n:
		var a := TAU * float(i) / n
		var rr := r * rng.randf_range(0.4, 1.0)
		pts.append([c.x + rr * cos(a), c.y + rr * sin(a)])
	return pts


func _zones(rng: RandomNumberGenerator, count: int, with_full: bool) -> Array:
	var zones: Array = []
	for i in count:
		var z := {"coverage": "partial", "vertices": _polygon(rng, Vector2(rng.randf_range(-40.0, 40.0),
				rng.randf_range(-30.0, 30.0)), rng.randf_range(0.5, 12.0))}
		if i % 3 == 0:
			PlanetChunk.index_populate_zone(z)  # a third answered by the index, the rest by the whole outline
		if i % 7 == 0:
			z["coverage"] = "point"
		zones.append(z)
	if with_full:
		zones.insert(count >> 1, {"coverage": "full"})
	return zones


func test_lookup_answers_as_the_loop() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1214
	for with_full: bool in [false, true]:
		var zones := _zones(rng, 120, with_full)
		var lookup := PlanetChunk.populate_zone_lookup(zones)
		var bad := 0
		var held := 0
		for k in 4000:
			var dir := _dir_at(rng.randf_range(-55.0, 55.0), rng.randf_range(-45.0, 45.0))
			var want := _loop_first(zones, dir)
			if want >= 0:
				held += 1
			if PlanetChunk.first_populate_zone_at(lookup, zones, dir) != want:
				bad += 1
		assert_eq(bad, 0, "with a full zone: %s" % with_full)
		assert_gt(held, 500, "the samples meet zones")


func test_on_a_zone_edge_and_without_zones() -> void:
	var square := {"coverage": "partial", "vertices": [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]]}
	var zones: Array = [square]
	var lookup := PlanetChunk.populate_zone_lookup(zones)
	for at: Vector2 in [Vector2(10.0, 5.0), Vector2(0.0, 5.0), Vector2(5.0, 10.0), Vector2(10.0, 10.0)]:
		var dir := _dir_at(at.x, at.y)
		assert_eq(PlanetChunk.first_populate_zone_at(lookup, zones, dir), _loop_first(zones, dir), str(at))
	var empty := PlanetChunk.populate_zone_lookup([])
	assert_eq(PlanetChunk.first_populate_zone_at(empty, [], _dir_at(1.0, 1.0)), -1)
	var only_full: Array = [{"coverage": "point"}, {"coverage": "full"}]
	var lf := PlanetChunk.populate_zone_lookup(only_full)
	assert_eq(PlanetChunk.first_populate_zone_at(lf, only_full, _dir_at(1.0, 1.0)), 1)
