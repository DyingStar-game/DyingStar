extends GutTest
## A client's pads are measured on a worker and registered in shares (PlanetTerrain.queue_terrain_pad),
## not one by one on the main thread: 103 pads arriving with a village were ~8 ms each, 100-250 ms frames
## (2026-11-29 preprod log). The server registers at once (it seats its buildings on their platforms).

const RADIUS := 6356000.0


func _terrain(server: bool) -> Dictionary:
	var root := Node3D.new()
	var terrain := PlanetTerrain.new()
	terrain.name = "PlanetTerrain"
	var data := PlanetData.new()
	data.radius = RADIUS
	data.max_quadtree_depth = 14
	terrain.planet_data = data
	terrain.is_server = server
	root.add_child(terrain)
	add_child_autofree(root)
	return {"root": root, "terrain": terrain, "data": data}


func _building_on(holder: Node3D) -> TerrainPad:
	var building := Node3D.new()
	building.position = Vector3(RADIUS, 0.0, 0.0)
	var pad := TerrainPad.new()
	var box := CSGBox3D.new()
	box.name = "Ground"
	box.size = Vector3(22.0, 0.2, 40.0)
	pad.add_child(box)
	building.add_child(pad)
	holder.add_child(building)
	return pad


func _drained(terrain: PlanetTerrain) -> bool:
	return terrain._pad_queue.is_empty() and terrain._pad_jobs.is_empty() and terrain._pad_ready.is_empty()


func test_a_client_queues_the_pad_then_registers_it() -> void:
	var t := _terrain(false)
	var pad := _building_on(t["root"])
	await get_tree().process_frame  # the pad's _apply, deferred
	var terrain := t["terrain"] as PlanetTerrain
	assert_true(terrain.is_terrain_pad_queued(pad._uuid), "queued, not registered on the spot")
	for _f in 120:
		if _drained(terrain):
			break
		await get_tree().process_frame
	assert_true((t["data"] as PlanetData).has_pads(), "registered once measured")


func test_the_server_registers_the_pads_arriving_together() -> void:
	PlanetTerrain.server_pad_window_ms = 0
	var t := _terrain(true)
	_building_on(t["root"])
	var other := _building_on(t["root"])
	other.get_parent().position = Vector3(RADIUS, 0.0, 300.0)
	await get_tree().process_frame  # the pads' _apply, deferred: gathered
	var terrain := t["terrain"] as PlanetTerrain
	assert_eq(terrain._srv_pads.size(), 2, "gathered, not registered one by one")
	assert_true(terrain._pad_queue.is_empty(), "never the client's worker queue")
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(terrain._srv_pads.is_empty())
	assert_true((t["data"] as PlanetData).has_pads(), "registered together")
	PlanetTerrain.server_pad_window_ms = 500


func test_a_pad_gone_while_queued_never_registers() -> void:
	var t := _terrain(false)
	var pad := _building_on(t["root"])
	await get_tree().process_frame
	var building := pad.get_parent()
	building.get_parent().remove_child(building)
	building.free()
	var terrain := t["terrain"] as PlanetTerrain
	for _f in 120:
		if _drained(terrain):
			break
		await get_tree().process_frame
	assert_false((t["data"] as PlanetData).has_pads(), "its building left before its measure came back")


func test_the_server_measure_is_kept_off_a_village() -> void:
	var data := PlanetData.new()
	data.radius = RADIUS
	var rec := PadBed.record("prop:a", 10.0, 20.0, 0.0, 5.0, 5.0, 2.0, 0.0)
	rec["settled"] = {"z": 12.0, "span": 0.0, "talus_m": 4.0}
	assert_true(data.measure_pad_on(rec, []).is_empty(), "no measure: register_pads levels from the server's")
