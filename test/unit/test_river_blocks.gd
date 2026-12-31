extends GutTest
## The rivers seen from afar (RiverCore.Within): a look for the wide ones leaves out the blocks of the file that hold none, and
## finds the very same stretches; looking again reads nothing back. On tarsis_4 a look asks for 175 to 285 blocks and 160 were
## kept: every look, twice a minute standing still and at every step in flight, read and made them all again (2026-12-24).

const FILE := "res://assets/planets/tarsis_4/rivers/tarsis_4_rivers.bin"
## Savanna, jungle, beach, waterfall, Alps, the great wooded range (lon, lat).
const PLACES: Array[Vector2] = [Vector2(-18.275, 11.675), Vector2(71.33, -5.12), Vector2(-45.3983, 5.53337),
		Vector2(77.2242, -1.5709), Vector2(55.0629, 32.09538), Vector2(-44.8045, 4.87776)]
## RiverWater's far rings: metres, the least half width drawn there.
const RINGS: Array[Vector2] = [Vector2(90000.0, 26.0), Vector2(380000.0, 130.0)]


func _net() -> RefCounted:
	var net: RefCounted = NativeScript.load_usable("res://scenes/planet/native/RiverNetNative.cs", ["Load", "Near"]).new()
	assert_true(net.Load(FILE))
	return net


## Near's answer as id -> its five numbers, without those under [param least] wide.
func _by_id(got: Array, least: float) -> Dictionary:
	var out := {}
	for i in (got[0] as PackedInt32Array).size():
		if got[1][i * 5 + 1] >= least:
			out[got[0][i]] = (got[1] as PackedFloat64Array).slice(i * 5, i * 5 + 5)
	return out


func test_the_wide_rivers_found_are_the_same() -> void:
	for place in PLACES:
		var dir := HEALPix.lonlat2vec(place.x, place.y)
		for ring in RINGS:
			var all := _by_id(_net().Near(dir, ring.x, 0.0), ring.y)
			var net := _net()
			assert_eq_deep(_by_id(net.Near(dir, ring.x, ring.y), 0.0), all)
			assert_eq_deep(_by_id(net.Near(dir, ring.x, ring.y), 0.0), all)  # and at the second look, the blocks known


func test_looking_again_is_cheap() -> void:
	var net := _net()
	for place in PLACES:
		var dir := HEALPix.lonlat2vec(place.x, place.y)
		var times := PackedFloat64Array()
		for look in 3:
			var t0 := Time.get_ticks_usec()
			for ring in RINGS:
				net.Near(dir, ring.x, ring.y)
			times.append((Time.get_ticks_usec() - t0) / 1000.0)
		gut.p("%s: first look %.0f ms, then %.1f and %.1f ms" % [place, times[0], times[1], times[2]])
		assert_lt(times[2], times[0] * 0.25, "the third look reads nothing back")
