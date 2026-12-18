extends GutTest
## VehicleImpacts: a blow the server measured (CharpyWatch) travels as a shot counter with its strength,
## place and kind, and is heard once by every client -- never replayed on arrival.


func _part() -> VehicleImpacts:
	var part := VehicleImpacts.new()
	part.min_energy_j = 1000.0
	part.full_energy_j = 100000.0
	return part


## What Horizon hands back: JSON, ints turned to floats.
func _through_json(data: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(data))


func test_strength_is_a_log_scale_from_the_threshold_to_full() -> void:
	assert_eq(VehicleImpacts.strength(999.0, 1000.0, 100000.0), 0.0, "under the threshold: silent")
	assert_eq(VehicleImpacts.strength(1000.0, 1000.0, 100000.0), 0.0)
	assert_almost_eq(VehicleImpacts.strength(10000.0, 1000.0, 100000.0), 0.5, 1e-6, "one decade of two")
	assert_eq(VehicleImpacts.strength(100000.0, 1000.0, 100000.0), 1.0)
	assert_eq(VehicleImpacts.strength(1e7, 1000.0, 100000.0), 1.0, "never louder than full")
	assert_eq(VehicleImpacts.strength(5000.0, 0.0, 100000.0), 0.0, "a zero threshold is no scale")


func test_kind_comes_from_the_watch() -> void:
	assert_eq(VehicleImpacts.kind_of("vehicle"), VehicleImpacts.Kind.VEHICLE)
	assert_eq(VehicleImpacts.kind_of("rigid"), VehicleImpacts.Kind.RIGID)
	assert_eq(VehicleImpacts.kind_of("static"), VehicleImpacts.Kind.STATIC)
	assert_eq(VehicleImpacts.kind_of("anything else"), VehicleImpacts.Kind.STATIC)


func test_a_light_touch_records_nothing() -> void:
	var part := _part()
	assert_eq(part.record(500.0, Vector3.ZERO, VehicleImpacts.Kind.STATIC), 0.0)
	var data: Dictionary = {}
	part.write_changes(data)
	assert_eq(int(data[VehicleImpacts.KEY][0]), 0, "the counter has not moved")


func test_a_blow_crosses_the_wire_and_is_heard_once() -> void:
	var server := _part()
	var client := _part()
	var data: Dictionary = {}
	server.write_changes(data)
	client.read(_through_json(data))
	assert_eq(client.take_heard().size(), 0, "the first value is the starting point, not a blow")

	var hit := server.record(10000.0, Vector3(0.5, 1.234, -2.0), VehicleImpacts.Kind.VEHICLE)
	assert_almost_eq(hit, 0.5, 1e-6)
	data = {}
	server.write_changes(data)
	assert_eq(data[VehicleImpacts.KEY], [1, 50, 50, 123, -200, VehicleImpacts.Kind.VEHICLE], "cm, %")
	client.read(_through_json(data))
	var heard := client.take_heard()
	assert_eq(heard.size(), 1)
	assert_almost_eq(float(heard[0].strength), 0.5, 1e-6)
	assert_almost_eq(heard[0].position as Vector3, Vector3(0.5, 1.23, -2.0), Vector3.ONE * 1e-5)
	assert_eq(int(heard[0].kind), VehicleImpacts.Kind.VEHICLE)
	assert_eq(client.take_heard().size(), 0, "played once")

	client.read(_through_json(data))
	assert_eq(client.take_heard().size(), 0, "the same value sent again is no new blow")
	data = {}
	server.write_changes(data)
	assert_false(data.has(VehicleImpacts.KEY), "nothing new, nothing sent")


func test_two_blows_between_two_sends_keep_the_strongest() -> void:
	var server := _part()
	server.write_changes({})
	server.record(10000.0, Vector3(1, 0, 0), VehicleImpacts.Kind.STATIC)
	server.record(100000.0, Vector3(2, 0, 0), VehicleImpacts.Kind.RIGID)
	server.record(2000.0, Vector3(3, 0, 0), VehicleImpacts.Kind.STATIC)
	var data: Dictionary = {}
	server.write_changes(data)
	assert_eq(data[VehicleImpacts.KEY], [1, 100, 200, 0, 0, VehicleImpacts.Kind.RIGID], "one blow, the hardest")
	server.record(2000.0, Vector3(3, 0, 0), VehicleImpacts.Kind.STATIC)
	data = {}
	server.write_changes(data)
	assert_eq(int(data[VehicleImpacts.KEY][0]), 2, "after a send, a light blow is a new one")


func test_a_vehicle_coming_into_view_replays_nothing() -> void:
	var late := _part()
	late.read({VehicleImpacts.KEY: [57.0, 80.0, 0.0, 0.0, 0.0, 0.0]})
	assert_eq(late.take_heard().size(), 0)


func test_a_malformed_value_is_ignored() -> void:
	var part := _part()
	part.read({VehicleImpacts.KEY: [3.0, 50.0]})
	part.read({VehicleImpacts.KEY: "broken"})
	part.read({VehicleImpacts.KEY: [4.0, 50.0, 0.0, 0.0, 0.0, 0.0]})
	assert_eq(part.take_heard().size(), 0, "only a full value counts, and the first is the starting point")


func test_the_server_carries_on_counting_from_the_database() -> void:
	var server := _part()
	server.read({VehicleImpacts.KEY: [57.0, 80.0, 0.0, 0.0, 0.0, 0.0]})
	server.take_heard()
	server.record(50000.0, Vector3.ZERO, VehicleImpacts.Kind.STATIC)
	var data: Dictionary = {}
	server.write_changes(data)
	assert_eq(int(data[VehicleImpacts.KEY][0]), 58, "a counter going back would be a blow")


func test_the_key_is_whitelisted_by_horizon() -> void:
	var def: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/vehicle_def.json"))
	var allowed: Array = []
	for channel in def["channels"]:
		allowed.append_array(channel["properties"])
	assert_has(allowed, VehicleImpacts.KEY, "or Horizon drops it in silence")
