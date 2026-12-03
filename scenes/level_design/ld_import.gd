class_name LdImport
extends RefCounted
## CLIENT: a Godot scene brought INTO the level designers' sandbox as a new plan — one exported from it
## (LdExport: every node says what it was, so it comes back exactly) or one made in the editor with CSG
## nodes (CSGBox3D, CSGCylinder3D; a subtraction becomes a percement; an instance of a decor's scene, that
## decor).
##
## The file is READ AS TEXT, never loaded by the engine: a scene from someone else's PC could hold
## scripts, and loading it would run their code. Only the lines this reads are trusted, and the server
## clamps every volume again (LdRules.volume_fields), as for any placement.
##
## Volumes and objects come out as {pos (m, from the scene's root, its floor at y = 0), fields}, at most
## LdRules.MAX_VOLUMES_PER_PLAN; the client sends them in batches of BATCH (ld_import).

const BATCH := 80
## Godot's defaults for what a scene leaves unwritten.
const DEFAULT_BOX := Vector3(2, 2, 2)
const DEFAULT_RADIUS := 0.5
const DEFAULT_HEIGHT := 2.0


## Read the .tscn at [param path] (an absolute path on the PC): {label, items} or {error}.
static func read(path: String) -> Dictionary:
	if path.get_extension().to_lower() != "tscn":
		return {"error": "not_a_scene"}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"error": "unreadable"}
	var text: String = file.get_as_text()
	file.close()
	var out: Dictionary = parse(text)
	if str(out.get("label", "")) == "":
		out["label"] = path.get_file().get_basename()
	return out


## The plan in [param text] (a .tscn's contents): {label, items: [{pos, fields}]}. Pure, for the tests.
static func parse(text: String) -> Dictionary:
	var ext: Dictionary = {}  # ext_resource id -> path
	var nodes: Array = []  # {name, type, parent, instance, props: {key: raw}}
	var current: Dictionary = {}
	for raw_line in text.split("\n"):
		var line: String = raw_line.strip_edges()
		if line.begins_with("[ext_resource"):
			current = {}
			ext[_attr(line, "id")] = _attr(line, "path")
		elif line.begins_with("[node"):
			current = {"name": _attr(line, "name"), "type": _attr(line, "type"), "parent": _attr(line, "parent"),
					"instance": _instance_id(line), "props": {}, "has_parent": line.contains(" parent=")}
			nodes.append(current)
		elif line.begins_with("["):
			current = {}
		elif not current.is_empty() and line.contains(" = "):
			var cut: int = line.find(" = ")
			current["props"][line.left(cut)] = line.substr(cut + 3)
	var label := ""
	var frames: Dictionary = {}  # node path from the root -> Transform3D from the root
	var claimed: Array[String] = []  # paths whose descendants a recorded node already stands for
	var items: Array = []
	for node: Dictionary in nodes:
		if not node["has_parent"]:
			var plan_meta: Dictionary = _json(node["props"].get("metadata/ld_plan", ""))
			label = str(plan_meta.get("label", node["name"]))
			frames["."] = Transform3D.IDENTITY
			continue
		var parent: String = node["parent"]
		var path: String = node["name"] if parent == "." else parent + "/" + node["name"]
		var frame: Transform3D = (frames.get(parent, Transform3D.IDENTITY) as Transform3D) * _transform(node["props"])
		frames[path] = frame
		if claimed.any(func(c: String) -> bool: return parent == c or parent.begins_with(c + "/")):
			continue
		var item: Dictionary = _item(node, frame, ext)
		if item.is_empty():
			continue
		claimed.append(path)
		items.append(item)
		if items.size() >= LdRules.MAX_VOLUMES_PER_PLAN:
			break
	_settle_on_floor(items)
	return {"label": label, "items": items}


## What one node brings in, or {}: its record when it has one, else what its CSG type or instance says.
static func _item(node: Dictionary, frame: Transform3D, ext: Dictionary) -> Dictionary:
	var props: Dictionary = node["props"]
	var turn: Vector3 = frame.basis.orthonormalized().get_euler() * (180.0 / PI)
	var yaw: float = turn.y
	var scale: Vector3 = frame.basis.get_scale().abs()
	var record: Dictionary = _json(props.get("metadata/ld", ""))
	if not record.is_empty():
		var fields: Dictionary = record.duplicate()
		var centre: Vector3 = frame.origin
		if str(fields.get("kind", "")) == LdItems.DECOR:
			# A decor's instance sits offset from its volume's centre (LdExport): put it back.
			centre = frame * LdDecor.box_of(str((fields.get("item", {}) as Dictionary).get("decor", ""))).get_center()
		elif str(node["type"]) == "CSGPolygon3D" and str(fields.get("shape", "")) == LdShapes.RAMP:
			# A ramp's polygon stands on its volume's side (LdExport.wedge_node): back to the centre, or the
			# ramp came back half its width aside (Mapper, 2026-12-02).
			centre = (frame * LdExport.wedge_node(_size_of(fields.get("size"))).affine_inverse()).origin
		if fields.has("rot_deg"):
			fields.erase("yaw_deg")  # the record's own turn, tilt included
		else:
			fields["yaw_deg"] = fposmod(float(fields.get("yaw_deg", yaw)), 360.0)
		return {"pos": centre, "fields": fields}
	var cut: bool = str(props.get("operation", "0")) == "2"
	match str(node["type"]):
		"CSGBox3D":
			var size: Vector3 = _vector(props.get("size", ""), DEFAULT_BOX) * scale
			return {"pos": frame.origin, "fields": {"shape": LdShapes.BOX, "size": size, "cut": cut, "rot_deg": _turn(turn)}}
		"CSGCylinder3D":
			var radius: float = _float(props.get("radius", ""), DEFAULT_RADIUS) * scale.x
			var height: float = _float(props.get("height", ""), DEFAULT_HEIGHT) * scale.y
			return {"pos": frame.origin, "fields": {"shape": LdShapes.CYLINDER,
					"size": Vector3(radius * 2.0, height, radius * 2.0), "cut": cut, "rot_deg": _turn(turn)}}
	var instance: String = node["instance"]
	if instance != "" and ext.has(instance):
		var key: String = decor_of(str(ext[instance]))
		if key != "":
			var centre: Vector3 = frame * LdDecor.box_of(key).get_center()
			return {"pos": centre, "fields": {"kind": LdItems.DECOR, "item": {"decor": key}, "rot_deg": _turn(turn)}}
	return {}


## A node's turn (deg) as a request carries it.
static func _turn(deg: Vector3) -> Dictionary:
	return {"x": deg.x, "y": deg.y, "z": deg.z}


## The decor whose scene is [param path] (a named one first, else a file of LdCatalog), or "".
static func decor_of(path: String) -> String:
	for key: String in LdDecor.ENTRIES:
		if str(LdDecor.ENTRIES[key]["scene"]) == path:
			return key
	return path if LdCatalog.has(path) else ""


## Lift everything so the lowest bottom stands on y = 0: a scene made in the editor may sit anywhere.
static func _settle_on_floor(items: Array) -> void:
	var lowest: float = INF
	for item: Dictionary in items:
		var size: Variant = item["fields"].get("size")
		var half: float = (_size_of(size).y * 0.5)
		lowest = minf(lowest, (item["pos"] as Vector3).y - half)
	if lowest == INF or absf(lowest) < 0.001:
		return
	for item: Dictionary in items:
		item["pos"] = (item["pos"] as Vector3) - Vector3(0, lowest, 0)


static func _size_of(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if value is Dictionary:
		return Vector3(float(value.get("x", 0)), float(value.get("y", 0)), float(value.get("z", 0)))
	return Vector3.ZERO


# ── Reading the text ─────────────────────────────────────────────────────────────────────────────

## The value of attribute [param key] in a [section] line, or "".
static func _attr(line: String, key: String) -> String:
	var mark: String = " %s=\"" % key
	var at: int = line.find(mark)
	if at < 0:
		return ""
	var start: int = at + mark.length()
	return line.substr(start, line.find("\"", start) - start)


static func _instance_id(line: String) -> String:
	var at: int = line.find("instance=ExtResource(\"")
	if at < 0:
		return ""
	var start: int = at + "instance=ExtResource(\"".length()
	return line.substr(start, line.find("\"", start) - start)


## The numbers inside "Name(a, b, c...)".
static func _numbers(raw: String) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var open: int = raw.find("(")
	var close: int = raw.rfind(")")
	if open < 0 or close <= open:
		return out
	for part in raw.substr(open + 1, close - open - 1).split(",", false):
		if not part.strip_edges().is_valid_float():
			return PackedFloat64Array()
		out.append(part.strip_edges().to_float())
	return out


static func _transform(props: Dictionary) -> Transform3D:
	var n := _numbers(str(props.get("transform", "")))
	if n.size() == 12:
		# A scene writes a basis ROW by row (xx, yx, zx, then the y's, the z's): its axes are the columns.
		return Transform3D(Vector3(n[0], n[3], n[6]), Vector3(n[1], n[4], n[7]), Vector3(n[2], n[5], n[8]),
				Vector3(n[9], n[10], n[11]))
	var at := Transform3D.IDENTITY
	at.origin = _vector(props.get("position", ""), Vector3.ZERO)
	return at


static func _vector(raw: Variant, fallback: Vector3) -> Vector3:
	var n := _numbers(str(raw))
	return Vector3(n[0], n[1], n[2]) if n.size() == 3 else fallback


static func _float(raw: Variant, fallback: float) -> float:
	var s := str(raw).strip_edges()
	return s.to_float() if s.is_valid_float() else fallback


## A JSON record written as a quoted string ("{\"shape\": ...}"), or {} — the quotes undone by hand,
## never by the engine's own parser.
static func _json(raw: Variant) -> Dictionary:
	var s := str(raw).strip_edges()
	if s.length() < 2 or not s.begins_with("\"") or not s.ends_with("\""):
		return {}
	var body: String = s.substr(1, s.length() - 2).replace("\\\"", "\"").replace("\\\\", "\\")
	var parsed: Variant = JSON.parse_string(body)
	return parsed if parsed is Dictionary else {}


## [param items] as the wire carries them: positions and sizes as {x, y, z}.
static func wire(items: Array) -> Array:
	var out: Array = []
	for item: Dictionary in items:
		var fields: Dictionary = (item["fields"] as Dictionary).duplicate()
		if fields.get("size") is Vector3:
			var s: Vector3 = fields["size"]
			fields["size"] = {"x": s.x, "y": s.y, "z": s.z}
		var p: Vector3 = item["pos"]
		out.append({"pos": {"x": p.x, "y": p.y, "z": p.z}, "fields": fields})
	return out
