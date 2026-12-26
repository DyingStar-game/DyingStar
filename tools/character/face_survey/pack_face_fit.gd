extends Node

## Packs where MediaPipe's landmarks lie on our heads and how surely (corr.npz, tools/character/real_heads/
## reader_marks.py), and what a smile does to them (smile.npz, smile_learn.py), into the game's FaceFitData resource, for fitting a
## face to photos in the game. Either alone leaves the other as it is there. Run headless:
##   godot --headless --path . res://tools/character/face_survey/pack_face_fit.tscn -- --npz=<corr.npz> --smiles=<smile.npz>

var _zip := ZIPReader.new()


func _ready() -> void:
	var files: Dictionary = {}
	for a in OS.get_cmdline_user_args():
		for name: String in ["npz", "smiles"]:
			if a.begins_with("--%s=" % name):
				files[name] = a.trim_prefix("--%s=" % name)
	get_tree().quit(_pack(files))


func _pack(files: Dictionary) -> int:
	var data: FaceFitData = FaceFitData.load_shared()
	if data == null:
		data = FaceFitData.new()
	var read: bool = not files.is_empty()
	for name: String in files:
		if _zip.open(files[name]) != OK:
			push_error("cannot open '%s'" % files[name])
			return 1
		read = read and (_read_marks(data) if name == "npz" else _read_smiles(data))
		_zip.close()
	if not read or data.vertices.is_empty():
		push_error("nothing packed (--npz=<corr.npz>, --smiles=<smile.npz>)")
		return 1
	var err: int = ResourceSaver.save(data, FaceFitData.PATH, ResourceSaver.FLAG_COMPRESS)
	print("PACK face fit: %d landmarks (%d valid), %d smiles -> %s (%s)" % [FaceFitData.LANDMARKS, data.valid.count(1),
			data.smiles.size() / (FaceFitData.LANDMARKS * 3), FaceFitData.PATH, error_string(err)])
	return 0 if err == OK else 1


func _read_marks(data: FaceFitData) -> bool:
	data.vertices = _payload("vertices", "<i4").to_int32_array()
	data.bary = _payload("bary", "<f4").to_float32_array()
	data.valid = _payload("valid", "|b1")
	data.sureness = _payload("sureness", "<f4").to_float32_array()
	if data.vertices.size() == FaceFitData.LANDMARKS * 3 and data.valid.size() == FaceFitData.LANDMARKS \
			and data.sureness.size() == FaceFitData.LANDMARKS:
		return true
	push_error("unexpected sizes: %d vertices, %d valid, %d sureness" % [data.vertices.size(), data.valid.size(), data.sureness.size()])
	return false


func _read_smiles(data: FaceFitData) -> bool:
	data.smiles = PackedFloat32Array()
	for smile in FaceFitData.SMILES:
		data.smiles.append_array(_payload(smile.trim_prefix("Smile_").to_lower(), "<f4").to_float32_array())
	if data.smiles.size() == FaceFitData.SMILES.size() * FaceFitData.LANDMARKS * 3:
		return true
	push_error("unexpected size: %d numbers for %d smiles" % [data.smiles.size(), FaceFitData.SMILES.size()])
	return false


func _payload(name: String, want: String) -> PackedByteArray:
	var bytes: PackedByteArray = _zip.read_file(name + ".npy") if _zip.file_exists(name + ".npy") else PackedByteArray()
	if bytes.is_empty():
		push_error("no %s in this file" % name)
		return bytes
	var start: int = bytes.decode_u16(8) + 10 if bytes[6] < 2 else bytes.decode_u32(8) + 12
	var header: String = bytes.slice(10 if bytes[6] < 2 else 12, start).get_string_from_ascii()
	var descr: String = RegEx.create_from_string("'descr':\\s*'([^']+)'").search(header).get_string(1)
	if descr != want:
		push_error("%s: expected %s, got %s" % [name, want, descr])
	return bytes.slice(start)
