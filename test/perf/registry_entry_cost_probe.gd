extends Node
## Probe: Godot-tracked bytes per PropRegistry entry for a mining rock (the event as the server keeps it).
## godot --headless --path . res://test/perf/registry_entry_cost_probe.tscn ; prints PROBE lines.

const N := 20000


func _ready() -> void:
	var reg := PropRegistry.new()
	var m0: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	for i in N:
		var od: Dictionary = {
			"type": "miningrock", "uuid": "%08x-0000-4000-8000-%012x" % [i, i * 7919],
			"position": {"x": 4465613.947 + i, "y": 2669284.115, "z": -3663506.259},
			"rotation": {"x": 0.12, "y": 1.7, "z": -0.3},
			"scenename": "res://scenes/_universe/environment/terrain/rocks/rock_mining_md.tscn",
			"parent_id": "zone-%08x-0000-4000-8000-000000000000" % (i / 200),
			"ore_seed": 123456 + i, "mineral_id": "hematite", "host_rock_id": "basalt_dark",
			"inert_density": 2900.0, "ground_color": {"r": 0.4, "g": 0.35, "b": 0.3, "a": 1.0},
		}
		var ev: Dictionary = JSON.parse_string(JSON.stringify({"namespace": "server", "event": "initial_object",
			"data": {"object_uuid": od["uuid"], "object_type": "miningrock", "object_data": od}}))
		reg.upsert(ev)
	var m1: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	print("PROBE registry %d entries: %.1f MiB, %d bytes/entry" % [N, (m1 - m0) / 1048576.0, (m1 - m0) / N])
	# Same events kept as var_to_bytes blobs (decoded when the node is built).
	var blobs: Dictionary = {}
	for uuid in reg.entries:
		blobs[uuid] = var_to_bytes(reg.entries[uuid]["event"])
	var m2: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	print("PROBE same as var_to_bytes blobs: %.1f MiB, %d bytes/entry" % [(m2 - m1) / 1048576.0, (m2 - m1) / N])
	# Only the event, no registry entry wrapper / indexes.
	var events: Dictionary = {}
	for uuid in reg.entries:
		events[uuid] = reg.entries[uuid]["event"].duplicate(true)
	var m3: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	print("PROBE events alone (deep copies): %.1f MiB, %d bytes/entry" % [(m3 - m2) / 1048576.0, (m3 - m2) / N])
	var d: Array = []
	for i in N:
		d.append({})
	var m4: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	print("PROBE empty Dictionary: %d bytes" % ((m4 - m3) / N))
	var d2: Array = []
	for i in N:
		d2.append({"x": 1.0, "y": 2.0, "z": 3.0})
	var m5: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	print("PROBE {x,y,z} Dictionary: %d bytes" % ((m5 - m4) / N))
	get_tree().quit(0)
