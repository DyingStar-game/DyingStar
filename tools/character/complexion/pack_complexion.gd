extends Node

## Packs the faces' complexion model (complexion.npz, tools/character/complexion/fit_complexion.py) into the game's
## ComplexionModel resource. Run headless:
##   godot --headless --path . res://tools/character/complexion/pack_complexion.tscn -- --npz=<complexion.npz>
## or, the lines of the face drawn anew (tools/character/skin_detail/make_face_lines.py), with their zones alone, the skin staying as it is:
##   ... -- --zones=<line_zones.npz>

## Array of the npz -> its numpy type; the names are ComplexionModel's.
const ARRAYS: Dictionary = {"mean": "<f2", "own_light": "<f2", "axes": "<f2", "parts": "<f2", "places": "<f2", "mottle": "<f2",
		"painted": "<f2", "cover": "|u1", "line_zones": "|u1"}

var _zip := ZIPReader.new()


func _ready() -> void:
	var npz: String = ""
	var arrays: Array = ARRAYS.keys()
	var model := ComplexionModel.new()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--npz="):
			npz = a.trim_prefix("--npz=")
		elif a.begins_with("--zones="):
			npz = a.trim_prefix("--zones=")
			arrays = ["line_zones"]
			model = ComplexionModel.load_shared()
	get_tree().quit(_pack(npz, arrays, model))


## [param arrays] of the npz at [param path] put into [param model], and it saved: 0, else 1.
func _pack(path: String, arrays: Array, model: ComplexionModel) -> int:
	if path.is_empty() or model == null or _zip.open(path) != OK:
		push_error("cannot open '%s' (--npz=<complexion.npz> or --zones=<line_zones.npz>)" % path)
		return 1
	for name: String in arrays:
		var data: PackedByteArray = _payload(name, ARRAYS[name])
		if data.is_empty():
			return 1
		model.set(name, data)
	_zip.close()
	var native: Object = (load(ComplexionMaps.NATIVE_PATH) as Script).new()
	if not native.call("Configure", model.mean, model.own_light, model.axes, model.parts, model.places, model.mottle,
			model.painted, model.cover, model.line_zones):
		push_error("the game refuses this model: sizes")
		return 1
	var err: int = ResourceSaver.save(model, ComplexionModel.PATH, ResourceSaver.FLAG_COMPRESS)
	print("PACK complexion: %d KiB -> %s (%s)" % [FileAccess.get_file_as_bytes(ComplexionModel.PATH).size() / 1024,
			ComplexionModel.PATH, error_string(err)])
	return 0 if err == OK else 1


## An array's bytes, row-major; empty (and an error) unless it is of the type [param want].
func _payload(name: String, want: String) -> PackedByteArray:
	var bytes: PackedByteArray = _zip.read_file(name + ".npy")
	if bytes.size() < 12:
		push_error("%s: not in the npz" % name)
		return PackedByteArray()
	var start: int = bytes.decode_u16(8) + 10 if bytes[6] < 2 else bytes.decode_u32(8) + 12
	var header: String = bytes.slice(10 if bytes[6] < 2 else 12, start).get_string_from_ascii()
	var descr: String = RegEx.create_from_string("'descr':\\s*'([^']+)'").search(header).get_string(1)
	if descr != want or header.contains("'fortran_order': True"):
		push_error("%s: expected %s row by row, got %s" % [name, want, header])
		return PackedByteArray()
	return bytes.slice(start)
