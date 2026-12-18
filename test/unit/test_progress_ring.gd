extends GutTest
## The ring shared by the dispensers, the ore processor and the loading splash (ProgressRing): it fills with a
## countdown, or goes round with nothing in its middle.


func test_it_fills_as_the_time_goes() -> void:
	assert_almost_eq(ProgressRing.filled(10.0, 10.0), 0.0, 1.0e-6)
	assert_almost_eq(ProgressRing.filled(2.5, 10.0), 0.75, 1.0e-6)
	assert_almost_eq(ProgressRing.filled(-1.0, 10.0), 1.0, 1.0e-6)
	assert_almost_eq(ProgressRing.filled(3.0, 0.0), 1.0, 1.0e-6, "no length: done")


func test_the_countdown_shows_the_whole_seconds_left() -> void:
	var ring: ProgressRing = autofree(ProgressRing.new())
	ring.font = ThemeDB.fallback_font
	ring.show_left(2.2, 10.0)
	assert_eq(ring.middle_text(), "3")


func test_spinning_shows_no_figure() -> void:
	var ring: ProgressRing = autofree(ProgressRing.new())
	ring.font = ThemeDB.fallback_font
	ring.spinning = true
	ring.show_left(2.2, 10.0)
	assert_eq(ring.middle_text(), "", "the loading splash's ring: nothing to count down")
	ring.spinning = false
	ring.show_seconds = false
	assert_eq(ring.middle_text(), "")
