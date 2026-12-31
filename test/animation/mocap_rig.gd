extends RefCounted

## What the motion-capture converters (FlowHMR's SMPL-H .npz, the multi-camera keypoints .npz) share about our
## humanoid rig and about reading numpy archives.


## The rig's own body axes in skeleton space: X = its left, Y = up, Z = forward.
static func rig_axes(skeleton: Skeleton3D) -> Basis:
	var left: Vector3 = bone_origin(skeleton, &"LeftUpperLeg") - bone_origin(skeleton, &"RightUpperLeg")
	var up: Vector3 = bone_origin(skeleton, &"Head") - bone_origin(skeleton, &"Hips")
	var forward: Vector3 = left.cross(up).normalized()
	up = forward.cross(left).normalized()
	return Basis(left.normalized(), up, forward)


## Rest position of a bone in skeleton space (zero when the rig has no such bone).
static func bone_origin(skeleton: Skeleton3D, bone: StringName) -> Vector3:
	var idx: int = skeleton.find_bone(bone)
	return Vector3.ZERO if idx == -1 else skeleton.get_bone_global_rest(idx).origin


## Every bone index, each after its parent.
static func parents_first(skeleton: Skeleton3D) -> PackedInt32Array:
	var order: PackedInt32Array = []
	var pending: Array[int] = []
	for idx in skeleton.get_bone_count():
		if skeleton.get_bone_parent(idx) == -1:
			pending.append(idx)
	while not pending.is_empty():
		var idx: int = pending.pop_front()
		order.append(idx)
		for child in skeleton.get_bone_children(idx):
			pending.append(child)
	return order


## Minimal .npy reader: little-endian float32 / float64 / int64 / int32, bool and uint8, C order. Returns
## {"shape": Array, "data": PackedFloat32Array} or {"error": String}.
static func read_npy(zip: ZIPReader, file: String) -> Dictionary:
	if not zip.file_exists(file):
		return {"error": "%s missing from the archive" % file}
	var bytes: PackedByteArray = zip.read_file(file)
	if bytes.size() < 10 or bytes[0] != 0x93 or bytes.slice(1, 6).get_string_from_ascii() != "NUMPY":
		return {"error": "%s is not a .npy array" % file}
	var header_len: int = bytes.decode_u16(8)
	var start: int = 10 + header_len
	if bytes[6] >= 2:
		header_len = bytes.decode_u32(8)
		start = 12 + header_len
	var header: String = bytes.slice(10 if bytes[6] < 2 else 12, start).get_string_from_ascii()
	if header.contains("'fortran_order': True"):
		return {"error": "%s is Fortran-ordered" % file}
	var regex: RegEx = RegEx.create_from_string("'shape':\\s*\\(([^)]*)\\)")
	var shape: Array = []
	var found: RegExMatch = regex.search(header)
	if found != null:
		for part in found.get_string(1).split(",", false):
			shape.append(int(part.strip_edges()))
	var payload: PackedByteArray = bytes.slice(start)
	var data: PackedFloat32Array = []
	if header.contains("'<f4'"):
		data = payload.to_float32_array()
	elif header.contains("'<f8'"):
		data = PackedFloat32Array(payload.to_float64_array())
	elif header.contains("'<i8'"):
		for i in payload.size() / 8:
			data.append(float(payload.decode_s64(i * 8)))
	elif header.contains("'<i4'"):
		for i in payload.size() / 4:
			data.append(float(payload.decode_s32(i * 4)))
	elif header.contains("'|b1'") or header.contains("'|u1'"):
		for i in payload.size():
			data.append(float(payload[i]))
	else:
		return {"error": "%s has an unsupported dtype (%s)" % [file, header]}
	return {"shape": shape, "data": data}
