extends Node
## The lava policy: simulated by default (no authored flow, no static crater lake, the simulated key), authored
## flows and lakes back under `--authored-lava`.
##
## The authored mode is checked with the debug flow (PlanetData.debug_lava_*), not with the flows the pack ships:
## the published Tarsis 3 pack carries none since the export of 2026-12-13 (lava is simulated, authored flows are
## a debug tool), and a test reading the live channel turned red with no code change. The debug flow stands in
## for the pack's only when the pack has none, so the authored path it goes through is the same.

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	var simulated := not "--authored-lava" in OS.get_cmdline_user_args()
	var data: PlanetData = SystemScenes.root_properties("res://scenes/systems/tarsis/tarsis_3.tscn").planet_data.duplicate(true)
	data.apply_chunk_manifest(); data.connect_tile_service()
	var volcano: VolcanoRelief.Volcano
	for ip in 12:
		var candidates := data.get_chunk_volcanoes(1, ip)
		if not candidates.is_empty():
			volcano = candidates[0]
			break
	if volcano == null:
		push_error("No shipped volcano for policy regression"); get_tree().quit(1); return
	if not simulated:
		# A flow from the summit down the flank (degrees), before anything reads the lava (has_lava caches).
		data.debug_lava_enabled = true
		data.debug_lava_points = PackedVector2Array([Vector2(volcano.lon, volcano.lat),
				Vector2(volcano.lon + 0.02, volcano.lat)])
	var key := data.grade_bake_key()
	var ok := data.has_lava() == (not simulated)
	ok = ok and data.get_whole_lava().is_empty() == simulated
	ok = ok and key.contains("simulated_lava_4") == simulated
	volcano.lake = true; volcano.activity = "dormant"
	var features := VolcanoFeatures.build(data, volcano)
	ok = ok and features.has_node("LavaLake") == (not simulated)
	features.free()
	print("LAVA_POLICY mode=", "simulated" if simulated else "normal", " pass=", ok)
	get_tree().quit(0 if ok else 1)
