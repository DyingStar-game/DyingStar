extends GutTest
## A mining zone's draw is persisted when it starts and the field "generated" only when its last rock is
## out: a zone that went to sleep, or was let go of (the server keeps only what is near its players), resumes
## the same draw — same seed, same rock uuids, created if absent — instead of staying half-filled for good.


func test_a_draw_started_and_not_finished_resumes() -> void:
	var zone := MiningZone.new()
	assert_false(zone._resuming(), "never drawn: a fresh field, if the field is empty")
	zone.last_generation_datetime = 1764600000
	assert_true(zone._resuming(), "drawn, not finished: resume it, rocks or not")
	zone.generated = true
	assert_false(zone._resuming(), "finished")
	zone.free()


func test_the_never_sentinel_is_the_planner_s() -> void:
	assert_eq(MiningZone.NEVER_GENERATED, 946724400, "the value MiningZonePlanner seeds a new zone with")
	var zone := MiningZone.new()
	assert_eq(zone.last_generation_datetime, MiningZone.NEVER_GENERATED)
	zone.free()
