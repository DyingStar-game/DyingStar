extends Node
## Probe: which resources are already cached when the first scene starts (autoloads in), and roughly how
## many bytes each holds. GODOT_EDITOR_CUSTOM_FEATURES=dedicated_server godot --headless --path . \
##   res://test/perf/boot_resources_probe.tscn ; prints PROBE lines.

var _rows: Array = []
var _counts: Dictionary = {}


func _ready() -> void:
	get_tree().current_scene = null
	print("PROBE static at _ready=%d MiB" % (int(Performance.get_monitor(Performance.MEMORY_STATIC)) >> 20))
	_walk("res://")
	_rows.sort_custom(func(a, b): return a[1] > b[1])
	var total: int = 0
	for r in _rows:
		total += r[1]
	print("PROBE cached by type: %s" % str(_counts))
	print("PROBE estimated bytes of cached resources: %d MiB" % (total >> 20))
	for r in _rows.slice(0, 40):
		print("PROBE %8.1f MiB  %s  %s" % [r[1] / 1048576.0, r[2], r[0]])
	get_tree().quit(0)


func _walk(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	d.include_hidden = false
	for f in d.get_files():
		var p: String = dir.path_join(f)
		if f.ends_with(".import") or f.ends_with(".uid"):
			continue
		if ResourceLoader.has_cached(p):
			var res: Resource = ResourceLoader.get_cached_ref(p)
			_counts[res.get_class()] = int(_counts.get(res.get_class(), 0)) + 1
			_rows.append([p, _bytes(res), res.get_class()])
	for sub in d.get_directories():
		if sub.begins_with(".") or sub == "build" or sub == "assets_blender":
			continue
		_walk(dir.path_join(sub))


func _bytes(res: Resource) -> int:
	if res is Texture2D:
		var img: Image = (res as Texture2D).get_image()
		return img.get_data_size() if img != null else 0
	if res is Texture3D or res is TextureLayered:
		return 0
	if res is Mesh:
		var n: int = 0
		var m: Mesh = res
		for s in m.get_surface_count():
			for a in m.surface_get_arrays(s):
				if a is PackedVector3Array or a is PackedVector2Array or a is PackedFloat32Array \
						or a is PackedInt32Array or a is PackedColorArray or a is PackedByteArray:
					n += var_to_bytes(a).size()
		return n
	if res is FontFile:
		return (res as FontFile).data.size()
	if res is AudioStreamOggVorbis:
		return (res as AudioStreamOggVorbis).packet_sequence.packet_data.size() * 64
	if res is AudioStreamWAV:
		return (res as AudioStreamWAV).data.size()
	if res is JSON:
		return var_to_bytes((res as JSON).data).size()
	if res is PackedScene:
		return var_to_bytes((res as PackedScene)._bundled).size()
	return 0
