extends GutTest
## HeadlessPlanet.wait_tiles: how the planet tools wait for the tiles they read.

const HeadlessPlanet := preload("res://tools/planettech/headless_planet.gd")


class FakePlanet:
	extends PlanetData
	## What each look at the tiles finds missing; the last one repeats.
	var looks: Array[int] = []
	var looked := 0

	func _grade_tiles_missing(_tiles: Dictionary) -> Dictionary:
		looked += 1
		return {"missing": looks[mini(looked, looks.size()) - 1], "hopeless": false}


func _planet(looks: Array[int]) -> FakePlanet:
	var data := FakePlanet.new()
	data.remote_source = RemoteTileSource.new()
	data.looks = looks
	return data


## Waits with a timeout of 100 ms and a report line that takes [param report_ms].
func _wait(data: PlanetData, report_ms: int) -> bool:
	return HeadlessPlanet.wait_tiles(data, {}, "test", func(_t: String) -> void: OS.delay_msec(report_ms),
			func(_t: String) -> void: pass, 100)


func test_a_report_longer_than_the_timeout_does_not_end_the_wait() -> void:
	# Over the 32 000 tiles of a whole planet the report took more than the 60 s: the bake failed after one look,
	# its tiles arrived meanwhile (2026-12-15).
	var data := _planet([464, 0])
	assert_true(_wait(data, 300), "the second look finds every tile")
	assert_eq(data.looked, 2)


func test_tiles_that_never_come_still_end_the_wait() -> void:
	assert_false(_wait(_planet([464]), 0))
