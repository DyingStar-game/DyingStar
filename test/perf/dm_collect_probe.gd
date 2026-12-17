extends Node
## What the fine ground of the Dying Mountain massifs costs its workers (DmFineField._collect_wanted): the field of
## one massif of tarsis_3 looked at from a row of places 3 km apart, as a ship passing over it.
##
##     godot --headless --path . res://test/perf/dm_collect_probe.tscn

const STEPS := 40
const STEP_M := 3000.0


func _ready() -> void:
	var data: PlanetData = SystemScenes.root_properties("res://scenes/systems/tarsis/tarsis_3.tscn").planet_data.duplicate(true)
	data.apply_chunk_manifest()
	data.connect_tile_service()
	data.warm_mountains()
	var zone: MountainRelief.Zone = null
	for ip in 12 * 16 * 16:
		for z: MountainRelief.Zone in data.get_chunk_mountain_zones(16, ip):
			if z.dm != null and zone == null:
				zone = z
		if zone != null:
			break
	if zone == null:
		print("[DmProbe] no massif in the pack")
		get_tree().quit(1)
		return
	var rel: DmFineField.Relief = DmFineField.relief_of_massif(data, zone)
	for round_k in 3:
		var field: DmFineField = DmFineField.build(rel, null)
		for altitude: float in [200000.0, 3000.0]:
			rel._touch.clear()
			if "_named" in rel:
				rel._named.clear()
			var spent := PackedFloat64Array()
			var tiles := 0
			for n in STEPS:
				var out := {}
				var t := Time.get_ticks_usec()
				field._collect_wanted(out, Vector2((n - STEPS * 0.5) * STEP_M, 0.0), altitude, {})
				spent.append((Time.get_ticks_usec() - t) / 1000.0)
				tiles = maxi(tiles, (out.wanted as Dictionary).size())
			var first := spent[0]
			spent.remove_at(0)
			var sum := 0.0
			for v in spent:
				sum += v
			print("[DmProbe] round %d %s from %.0f km: first look %.1f ms, then %.1f ms a look, %d tiles at most, unanswered %s, hash %d" % [
					round_k, zone.dm_key, altitude / 1000.0, first, sum / spent.size(), tiles, rel.get("unanswered"), _hash(rel)])
		field.free()
		await get_tree().create_timer(3.0).timeout  # the pack tiles asked for come meanwhile
	get_tree().quit()


## What the relief answered for every tile asked: the same before and after a faster test.
func _hash(rel: DmFineField.Relief) -> int:
	var keys: Array = rel._touch.keys()
	keys.sort()
	var text := ""
	for k: Vector3 in keys:
		text += "%s%s" % [k, rel._touch[k]]
	return text.hash()
