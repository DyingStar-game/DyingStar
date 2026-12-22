extends GutTest
## The performance log's heartbeat (ClientPerf) is written a line a frame: written at once, its prints were a
## freeze of 15 to 35 ms every 2 s in the very sessions meant to explain freezes (2026-12-22).


func after_each() -> void:
	ClientPerf._outbox.clear()
	ClientPerf._threads_due = false


func test_the_heartbeat_waits_in_the_outbox_and_leaves_a_line_a_frame() -> void:
	ClientPerf._report()
	var lines: int = ClientPerf._outbox.size()
	assert_gt(lines, 5, "the heartbeat's lines, none written yet")
	assert_true(ClientPerf._outbox[0].begins_with("[CPerf] "), "in the order they are read in")
	ClientPerf._write_one()
	assert_false(ClientPerf._threads_due, "first the threads, read in a frame of their own")
	lines = ClientPerf._outbox.size()
	ClientPerf._write_one()
	assert_eq(ClientPerf._outbox.size(), lines - 1, "then one line")


func test_what_is_left_is_written_before_the_next_heartbeat() -> void:
	ClientPerf._outbox = PackedStringArray(["[CPerf] a line of test_client_perf_spread", "[CPerf] another"])
	ClientPerf._write_all()
	assert_true(ClientPerf._outbox.is_empty())
