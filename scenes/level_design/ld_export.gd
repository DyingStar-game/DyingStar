class_name LdExport
extends RefCounted
## CLIENT: a plan of the level designers' sandbox taken OUT of the game, onto the level designer's PC
## (Documents/DyingStar/level_design):
##
##   tscn   a Godot scene to open in the editor and keep working on: the volumes as CSG nodes in one
##          CSGCombiner3D (the solids first, the percements after, as subtractions, so the holes are
##          cut as in the game), each in its plan colour; the lamps as OmniLight3D / SpotLight3D; the
##          markers, switches and rulers as Marker3D — a marker with its stake, flag and name under it, a
##          switch with the project's wall switch on its circuit, so both are SEEN in the editor; a
##          gravity zone as an Area3D; a decor as an instance of the project's scene. Every node carries
##          what it was (metadata/ld, JSON), so LdImport brings it back exactly — a room stays a room, a
##          lamp keeps its circuit.
##   png    the plan drawn from above, to scale: the 1 m grid, every volume's footprint in its colour,
##          the percements hatched, the objects' marks, the plan's overall dimensions and a scale bar.
##
## The scene is WRITTEN AS TEXT, not packed from nodes: nothing of the game is instanced to make it,
## and the file reads the same in any editor of the project.

const SUB_DIR := "level_design"
## The most pixels a capture is, on its longer side, and the most pixels per metre.
const CAPTURE_MAX_PX := 2400
const CAPTURE_MAX_PPM := 48.0
const CAPTURE_MARGIN_PX := 120.0
const FONT: FontFile = preload("res://ui/Poppins-Regular.ttf")
## The project's wall switch, shown where a level designer's switch stands (a path, never loaded here).
const SWITCH_SCENE := "res://scenes/_universe/props/lighting/wall_switch.tscn"


## Where the exports land, created if missing.
static func folder() -> String:
	return CapturePaths.documents_dir(SUB_DIR)


## A file name safe on every system, from [param label]: "Hangar Nord" -> "hangar_nord".
static func file_stem(label: String) -> String:
	var out := ""
	for c in LdLibrary.folded(label.strip_edges()):
		out += c if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") else "_"
	while out.contains("__"):
		out = out.replace("__", "_")
	out = out.trim_prefix("_").trim_suffix("_")
	return out if out != "" else "plan"


## Write [param plan] as a .tscn in folder(); returns the file's path ("" when it could not be written).
static func write_tscn(plan: LdPlan) -> String:
	var path: String = folder().path_join("%s_%s.tscn" % [file_stem(plan.label), CapturePaths.stamp()])
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_string(tscn_text(plan.label, plan.tint, plan.volumes()))
	file.close()
	return path


# ── The scene, as text ───────────────────────────────────────────────────────────────────────────

## The .tscn of a plan named [param label], of colour [param tint], made of [param volumes] (each placed
## by its transform in the plan's frame). Pure on its inputs, for the tests.
static func tscn_text(label: String, tint: int, volumes: Array) -> String:
	var ext: Array[String] = []  # decor scene paths, in order: ExtResource ids "1", "2"...
	var subs: Array[String] = []  # sub_resource blocks
	var tints: Dictionary = {}  # tint index -> sub_resource id
	var nodes: Array[String] = []
	var root_name: String = _node_name(label if label != "" else "Plan")
	nodes.append('[node name="%s" type="Node3D"]\nmetadata/ld_plan = %s\n' % [
			root_name, var_to_str(JSON.stringify({"label": label, "tint": tint}))])
	nodes.append('[node name="Volumes" type="CSGCombiner3D" parent="."]\nuse_collision = true\n')
	for group in ["Lights", "Markers", "Zones", "Decor"]:
		nodes.append('[node name="%s" type="Node3D" parent="."]\n' % group)
	var ordered: Array = volumes.filter(func(v: LdVolume) -> bool: return v.kind == "" and not v.cut)
	ordered.append_array(volumes.filter(func(v: LdVolume) -> bool: return v.kind == "" and v.cut))
	var used: Dictionary = {}
	for v: LdVolume in ordered:
		var name: String = _unique(used, _node_name(v.label if v.label != "" else _shape_word(v)))
		var material := ""
		if not v.cut:
			if not tints.has(v.tint):
				tints[v.tint] = "tint_%d" % v.tint
				subs.append('[sub_resource type="StandardMaterial3D" id="%s"]\nalbedo_color = %s\n' % [
						tints[v.tint], var_to_str(LdPalette.colour(v.tint))])
			material = tints[v.tint]
		nodes.append_array(_volume_nodes(v, name, material))
	for v: LdVolume in volumes.filter(func(x: LdVolume) -> bool: return x.kind != ""):
		var name: String = _unique(used, _node_name(_item_word(v)))
		nodes.append_array(_item_nodes(v, name, ext, subs))
	var head := '[gd_scene format=3]\n\n'
	for i in ext.size():
		head += '[ext_resource type="PackedScene" path="%s" id="%d"]\n' % [ext[i], i + 1]
	if not ext.is_empty():
		head += "\n"
	for block in subs:
		head += block + "\n"
	return head + "\n".join(nodes)


## The CSG of one volume: a single shape, or a CSGCombiner3D of its parts (a room, stairs, a curved wall).
static func _volume_nodes(v: LdVolume, name: String, material: String) -> Array[String]:
	var out: Array[String] = []
	var parts: Array[Dictionary] = v.parts()
	var meta := "metadata/ld = %s\n" % var_to_str(JSON.stringify(_record(v)))
	var op := "operation = 2\n" if v.cut else ""
	if parts.size() == 1:
		out.append(_csg_part(parts[0], name, "Volumes", v.transform * LdShapes.part_frame(parts[0]), material, op + meta))
		return out
	out.append('[node name="%s" type="CSGCombiner3D" parent="Volumes"]\ntransform = %s\n%s%s' % [
			name, var_to_str(v.transform), op, meta])
	for i in parts.size():
		out.append(_csg_part(parts[i], "Part%d" % (i + 1), "Volumes/" + name, LdShapes.part_frame(parts[i]), material, ""))
	return out


## One part as a CSG shape under [param parent], placed by [param frame].
static func _csg_part(part: Dictionary, name: String, parent: String, frame: Transform3D, material: String,
		extra: String) -> String:
	var size: Vector3 = part["size"]
	var mat := 'material = SubResource("%s")\n' % material if material != "" else ""
	match str(part["kind"]):
		LdShapes.CYLINDER:
			return '[node name="%s" type="CSGCylinder3D" parent="%s"]\ntransform = %s\nradius = %s\nheight = %s\nsides = 32\n%s%s' % [
					name, parent, var_to_str(frame), _num(size.x * 0.5), _num(size.y), mat, extra]
		"wedge":
			var h: Vector3 = size * 0.5
			var at: Transform3D = frame * wedge_node(size)
			var profile := PackedVector2Array([Vector2(-h.z, -h.y), Vector2(h.z, -h.y), Vector2(h.z, h.y)])
			return '[node name="%s" type="CSGPolygon3D" parent="%s"]\ntransform = %s\npolygon = %s\ndepth = %s\n%s%s' % [
					name, parent, var_to_str(at), var_to_str(profile), _num(size.x), mat, extra]
	return '[node name="%s" type="CSGBox3D" parent="%s"]\ntransform = %s\nsize = %s\n%s%s' % [
			name, parent, var_to_str(frame), var_to_str(size), mat, extra]


## Where a ramp's CSGPolygon3D stands in its volume's (centred) frame: a right prism, its profile drawn in
## the (z, y) plane and extruded along the volume's x, so the node sits on the volume's SIDE, turned.
## LdImport undoes it to find the volume's centre again.
static func wedge_node(size: Vector3) -> Transform3D:
	return Transform3D(Basis(Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(-1, 0, 0)), Vector3(-size.x * 0.5, 0, 0))


## The nodes of an object: a light, a marker, a zone, a decor's instance.
static func _item_nodes(v: LdVolume, name: String, ext: Array[String], subs: Array[String]) -> Array[String]:
	var meta := "metadata/ld = %s\n" % var_to_str(JSON.stringify(_record(v)))
	var item: Dictionary = v.item
	var colour := Color.html(str(item.get("colour", "#ffe2b8")))
	match v.kind:
		LdItems.LAMP:
			return [('[node name="%s" type="OmniLight3D" parent="Lights"]\ntransform = %s\nlight_color = %s\n'
					+ 'light_energy = %s\nomni_range = %s\nshadow_enabled = true\n%s') % [
					name, var_to_str(v.transform), var_to_str(colour), _num(float(item.get("energy", 2.0))),
					_num(float(item.get("range", 8.0))), meta]]
		LdItems.SPOT:
			var aim := Transform3D(v.transform.basis * Basis(Vector3.RIGHT, deg_to_rad(float(item.get("pitch", -90.0)))),
					v.transform.origin)
			return [('[node name="%s" type="SpotLight3D" parent="Lights"]\ntransform = %s\nlight_color = %s\n'
					+ 'light_energy = %s\nspot_range = %s\nspot_angle = %s\nshadow_enabled = true\n%s') % [
					name, var_to_str(aim), var_to_str(colour), _num(float(item.get("energy", 2.0))),
					_num(float(item.get("range", 8.0))), _num(float(item.get("angle", 35.0))), meta]]
		LdItems.GRAVITY:
			var shape_id := "zone_%d" % subs.size()
			subs.append('[sub_resource type="BoxShape3D" id="%s"]\nsize = %s\n' % [shape_id, var_to_str(v.size)])
			return [
				'[node name="%s" type="Area3D" parent="Zones"]\ntransform = %s\ngravity_space_override = 3\ngravity = %s\n%s' % [
						name, var_to_str(v.transform), _num(float(item.get("gravity", 1.62))), meta],
				'[node name="Shape" type="CollisionShape3D" parent="Zones/%s"]\nshape = SubResource("%s")\n' % [name, shape_id],
			]
		LdItems.DECOR:
			var key: String = str(item.get("decor", ""))
			if LdDecor.is_known(key):
				var path: String = str(LdDecor.entry(key)["scene"])
				if not ext.has(path):
					ext.append(path)
				var at: Transform3D = v.transform * Transform3D(Basis(), -LdDecor.box_of(key).get_center())
				return ['[node name="%s" parent="Decor" instance=ExtResource("%d")]\ntransform = %s\n%s' % [
						name, ext.find(path) + 1, var_to_str(at), meta]]
	var out: Array[String] = ['[node name="%s" type="Marker3D" parent="Markers"]\ntransform = %s\n%s' % [
			name, var_to_str(v.transform), meta]]
	match v.kind:
		LdItems.MARKER:
			out.append_array(_marker_nodes(str(item.get("marker", "spawn")), "Markers/" + name, subs))
		LdItems.SWITCH:
			if not ext.has(SWITCH_SCENE):
				ext.append(SWITCH_SCENE)
			# The game's switch has its back on the wall and its plate towards +Z; ours looks out along -Z.
			var on_wall := Transform3D(Basis(Vector3.UP, PI), Vector3(0, 0, LdItems.SIZES[LdItems.SWITCH].z * 0.5))
			out.append('[node name="WallSwitch" parent="Markers/%s" instance=ExtResource("%d")]\ntransform = %s\ncircuit = %s\n' % [
					name, ext.find(SWITCH_SCENE) + 1, var_to_str(on_wall), var_to_str(str(item.get("circuit", "")))])
	return out


## What a marker shows in the editor, under its Marker3D at [param parent]: the stake and its flag (a
## silhouette for "human") in the marker's colour, and its name over it — as LdItems draws it in the game.
static func _marker_nodes(marker: String, parent: String, subs: Array[String]) -> Array[String]:
	var known: String = marker if LdItems.MARKERS.has(marker) else "spawn"
	var colour: Color = LdItems.MARKERS[known][1]
	var paint := "marker_%s" % known
	_sub_once(subs, paint, '[sub_resource type="StandardMaterial3D" id="%s"]\nalbedo_color = %s\n' % [paint, var_to_str(colour)])
	var out: Array[String] = []
	if known == "human":
		_sub_once(subs, "marker_body", '[sub_resource type="CapsuleMesh" id="marker_body"]\nradius = %s\nheight = %s\n' % [
				_num(LdItems.MARKER_BODY_RADIUS_M), _num(LdItems.MARKER_BODY_HEIGHT_M)])
		out.append(_mesh_node("Body", parent, LdItems.MARKER_POLE_AT, "marker_body", paint))
	else:
		_sub_once(subs, "marker_pole", ('[sub_resource type="CylinderMesh" id="marker_pole"]\ntop_radius = %s\n'
				+ 'bottom_radius = %s\nheight = %s\n') % [_num(LdItems.MARKER_POLE_RADIUS_M),
				_num(LdItems.MARKER_POLE_RADIUS_M), _num(LdItems.MARKER_POLE_HEIGHT_M)])
		_sub_once(subs, "marker_flag", '[sub_resource type="BoxMesh" id="marker_flag"]\nsize = %s\n' % var_to_str(
				LdItems.MARKER_FLAG_SIZE))
		var glow := paint + "_flag"
		_sub_once(subs, glow, '[sub_resource type="StandardMaterial3D" id="%s"]\nshading_mode = 0\nalbedo_color = %s\n' % [
				glow, var_to_str(colour)])
		out.append(_mesh_node("Pole", parent, LdItems.MARKER_POLE_AT, "marker_pole", paint))
		out.append(_mesh_node("Flag", parent, LdItems.MARKER_FLAG_AT, "marker_flag", glow))
	out.append(('[node name="Tag" type="Label3D" parent="%s"]\ntransform = %s\npixel_size = %s\nbillboard = 1\n'
			+ 'modulate = %s\ntext = %s\nfont_size = 40\noutline_size = 10\n') % [
			parent, var_to_str(Transform3D(Basis(), LdItems.MARKER_TAG_AT)), _num(0.004), var_to_str(colour.lightened(0.2)),
			var_to_str(known.capitalize())])
	return out


static func _mesh_node(name: String, parent: String, at: Vector3, mesh: String, material: String) -> String:
	return ('[node name="%s" type="MeshInstance3D" parent="%s"]\ntransform = %s\nmesh = SubResource("%s")\n'
			+ 'surface_material_override/0 = SubResource("%s")\n') % [name, parent, var_to_str(Transform3D(Basis(), at)),
			mesh, material]


## Add [param block] (a sub_resource of id [param id]) to [param subs] unless it is there already.
static func _sub_once(subs: Array[String], id: String, block: String) -> void:
	var mark := 'id="%s"]' % id
	if not subs.any(func(b: String) -> bool: return b.contains(mark)):
		subs.append(block)


## What a volume is, as LdImport reads it back: its fields (LdRules.volume_fields' keys) and its turn.
static func _record(v: LdVolume) -> Dictionary:
	var fields: Dictionary = v.fields()
	var turn: Vector3 = LdRules.clean_rotation(v.rotation_degrees)
	fields["rot_deg"] = {"x": turn.x, "y": turn.y, "z": turn.z}
	return fields


static func _shape_word(v: LdVolume) -> String:
	if v.cut:
		return "Cut"
	return str(v.shape).capitalize()


static func _item_word(v: LdVolume) -> String:
	if v.kind == LdItems.MARKER:
		return str(v.item.get("marker", "marker")).capitalize()
	if v.kind == LdItems.DECOR:
		return str(v.item.get("decor", "decor")).capitalize()
	if v.kind == LdItems.SWITCH:
		return "Switch %s" % str(v.item.get("circuit", ""))
	return str(v.kind).capitalize()


## A node name Godot accepts: PascalCase from the words of [param text], letters and digits only.
static func _node_name(text: String) -> String:
	var out := ""
	for word in LdLibrary.folded(text).replace("_", " ").split(" ", false):
		var clean := ""
		for c in word:
			if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
				clean += c
		if clean != "":
			out += clean.left(1).to_upper() + clean.substr(1)
	return out if out != "" else "Node"


## [param name], or name2, name3... when already taken (recorded in [param used]).
static func _unique(used: Dictionary, name: String) -> String:
	var n: int = int(used.get(name, 0)) + 1
	used[name] = n
	return name if n == 1 else "%s%d" % [name, n]


static func _num(value: float) -> String:
	return var_to_str(snappedf(value, 0.0001))


# ── The capture: the plan from above, to scale ──────────────────────────────────────────────────

## Draw [param plan] from above and save it as a PNG in folder(), under [param host] for the frame it
## takes to render; returns the file's path ("" when it failed). Awaitable.
static func write_png(plan: LdPlan, host: Node) -> String:
	var drawing := PlanDrawing.new()
	drawing.setup(plan.label, plan.volumes(), props_in(plan))
	var size: Vector2i = drawing.canvas_size()
	var view := SubViewport.new()
	view.size = size
	view.transparent_bg = false
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	view.disable_3d = true
	view.add_child(drawing)
	host.add_child(view)
	await RenderingServer.frame_post_draw
	var image: Image = view.get_texture().get_image()
	view.queue_free()
	if image == null:
		return ""
	var path: String = folder().path_join("%s_%s.png" % [file_stem(plan.label), CapturePaths.stamp()])
	return path if image.save_png(path) == OK else ""


## The game's props (LdProps) standing over [param plan]'s area: [{points (plan frame XZ), text}].
static func props_in(plan: LdPlan) -> Array:
	var out: Array = []
	if not plan.area.has("x0"):
		return out
	var area := Rect2(Vector2(float(plan.area["x0"]), float(plan.area["z0"])),
			Vector2(float(plan.area["x1"]) - float(plan.area["x0"]), float(plan.area["z1"]) - float(plan.area["z0"]))).grow(2.0)
	var to_plan: Transform3D = plan.transform.affine_inverse()
	for prop in LdProps.of_sandbox(plan.get_parent()):
		var box: AABB = LdProps.box_of(prop)
		var frame: Transform3D = to_plan * prop.transform
		var at: Vector3 = frame * box.get_center()
		if area.has_point(Vector2(at.x, at.z)):
			out.append({"points": LdShapes.hull_xz(frame, box.get_center(), box.size), "text": LdProps.name_of(prop)})
	return out


## The plan seen from above: +X to the right, +Z down, as a map reads it.
class PlanDrawing extends Node2D:
	const PAPER := Color(0.97, 0.97, 0.95)
	const INK := Color(0.12, 0.13, 0.16)
	const GRID_1 := Color(0.0, 0.0, 0.0, 0.06)
	const GRID_5 := Color(0.0, 0.0, 0.0, 0.14)
	const CUT := Color(0.85, 0.2, 0.2)
	## A prop of the game: a light grey hatch, so it reads apart from the plan's own volumes.
	const PROP_FILL := Color(0.55, 0.57, 0.6, 0.35)

	var _label: String = ""
	var _shapes: Array = []  # {points: PackedVector2Array (m, plan frame XZ), colour, cut, label}
	var _marks: Array = []  # {at: Vector2 (m), colour, text}
	var _strokes: Array = []  # {points: PackedVector2Array (m), colour, width (m)}
	var _props: Array = []  # {points: PackedVector2Array (m), text}
	var _names: Array = []  # {at: Vector2 (m), text}: a decor's name on it
	var _box := Rect2()
	var _ppm: float = 20.0

	func setup(label: String, volumes: Array, props: Array = []) -> void:
		_label = label
		var first := true
		_props = props
		for prop: Dictionary in props:
			for p in prop["points"]:
				_box = Rect2(p, Vector2.ZERO) if first else _box.expand(p)
				first = false
		for v: LdVolume in volumes:
			if v.kind == LdItems.NOTE:
				var line := PackedVector2Array()
				for p in LdItems.note_points(v.item):
					var q: Vector3 = v.transform * p
					line.append(Vector2(q.x, q.z))
					_box = Rect2(line[-1], Vector2.ZERO) if first else _box.expand(line[-1])
					first = false
				_strokes.append({"points": line, "colour": LdItems.note_colour(v.item),
						"width": float(v.item.get("width", LdItems.DEFAULT_NOTE_WIDTH_M))})
				continue
			if v.kind == LdItems.DECOR:
				var key: String = str(v.item.get("decor", ""))
				_names.append({"at": Vector2(v.position.x, v.position.z),
						"text": LdDecor.name_of(key)})
			if v.kind != "" and v.kind != LdItems.DECOR and v.kind != LdItems.GRAVITY:
				var at := Vector2(v.position.x, v.position.z)
				_marks.append({"at": at, "colour": LdItems.icon_colour(v.kind, v.item), "text": LdExport._item_word(v)})
				_box = Rect2(at, Vector2.ZERO) if first else _box.expand(at)
				first = false
				continue
			for part: Dictionary in v.parts():
				var frame: Transform3D = v.transform * LdShapes.part_frame(part)
				var points := LdShapes.footprint(part, frame)
				_shapes.append({"points": points, "colour": LdPalette.colour(v.tint), "cut": v.cut,
						"zone": v.kind == LdItems.GRAVITY})
				for p in points:
					_box = Rect2(p, Vector2.ZERO) if first else _box.expand(p)
					first = false
		if first:
			_box = Rect2(-5, -5, 10, 10)
		_box = _box.grow(1.0)
		var longest: float = maxf(_box.size.x, _box.size.y)
		_ppm = minf(LdExport.CAPTURE_MAX_PPM, (LdExport.CAPTURE_MAX_PX - 2.0 * LdExport.CAPTURE_MARGIN_PX) / longest)

	func canvas_size() -> Vector2i:
		return Vector2i(_box.size * _ppm + Vector2.ONE * 2.0 * LdExport.CAPTURE_MARGIN_PX) + Vector2i(0, 60)

	func _px(m: Vector2) -> Vector2:
		return (m - _box.position) * _ppm + Vector2.ONE * LdExport.CAPTURE_MARGIN_PX

	func _draw() -> void:
		var canvas := Vector2(canvas_size())
		draw_rect(Rect2(Vector2.ZERO, canvas), PAPER)
		# The grid: every metre, stronger every five.
		for x in range(floori(_box.position.x), ceili(_box.end.x) + 1):
			draw_line(_px(Vector2(x, _box.position.y)), _px(Vector2(x, _box.end.y)), GRID_5 if x % 5 == 0 else GRID_1, 1.0)
		for z in range(floori(_box.position.y), ceili(_box.end.y) + 1):
			draw_line(_px(Vector2(_box.position.x, z)), _px(Vector2(_box.end.x, z)), GRID_5 if z % 5 == 0 else GRID_1, 1.0)
		for s: Dictionary in _shapes:
			if s["cut"]:
				continue
			var pts: PackedVector2Array = (s["points"] as PackedVector2Array).duplicate()
			for i in pts.size():
				pts[i] = _px(pts[i])
			var fill: Color = s["colour"]
			fill.a = 0.18 if s["zone"] else 0.55
			draw_colored_polygon(pts, fill)
			pts.append(pts[0])
			draw_polyline(pts, INK, 1.5)
		for s: Dictionary in _shapes:
			if not s["cut"]:
				continue
			var pts: PackedVector2Array = (s["points"] as PackedVector2Array).duplicate()
			for i in pts.size():
				pts[i] = _px(pts[i])
			draw_colored_polygon(pts, Color(PAPER, 0.9))
			pts.append(pts[0])
			for i in pts.size() - 1:
				draw_dashed_line(pts[i], pts[i + 1], CUT, 2.0, 6.0)
		for prop: Dictionary in _props:
			var pp: PackedVector2Array = (prop["points"] as PackedVector2Array).duplicate()
			if pp.size() < 3:
				continue
			for i in pp.size():
				pp[i] = _px(pp[i])
			draw_colored_polygon(pp, PROP_FILL)
			pp.append(pp[0])
			draw_polyline(pp, INK, 1.5)
			var mid := Vector2.ZERO
			for i in pp.size() - 1:
				mid += pp[i]
			_caption(mid / (pp.size() - 1), str(prop["text"]), 12)
		for n: Dictionary in _names:
			_caption(_px(n["at"]), str(n["text"]), 12)
		for s: Dictionary in _strokes:
			var line: PackedVector2Array = (s["points"] as PackedVector2Array).duplicate()
			for i in line.size():
				line[i] = _px(line[i])
			if line.size() >= 2:
				draw_polyline(line, s["colour"], maxf(1.5, float(s["width"]) * _ppm), true)
		for m: Dictionary in _marks:
			draw_circle(_px(m["at"]), 6.0, m["colour"])
			draw_circle(_px(m["at"]), 6.0, INK, false, 1.5)
			draw_string(LdExport.FONT, _px(m["at"]) + Vector2(9, 5), str(m["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, INK)
		_draw_dimensions()
		var footer: float = canvas.y - 30.0
		draw_string(LdExport.FONT, Vector2(LdExport.CAPTURE_MARGIN_PX, 50), _label, HORIZONTAL_ALIGNMENT_LEFT, -1, 30, INK)
		draw_string(LdExport.FONT, Vector2(LdExport.CAPTURE_MARGIN_PX, 76), Time.get_datetime_string_from_system(false, true),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(INK, 0.6))
		# The scale bar: 5 m (or 1 m on a small plan).
		var bar: float = 5.0 if _ppm * 5.0 < canvas.x * 0.4 else 1.0
		var a := Vector2(LdExport.CAPTURE_MARGIN_PX, footer)
		draw_line(a, a + Vector2(bar * _ppm, 0), INK, 4.0)
		draw_string(LdExport.FONT, a + Vector2(bar * _ppm + 10, 6), LdFormat.metres(bar), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, INK)

	## [param text] centred on [param at] (px), small, in ink.
	func _caption(at: Vector2, text: String, size: int) -> void:
		if text == "":
			return
		var width: float = LdExport.FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		draw_string(LdExport.FONT, at + Vector2(-width * 0.5, size * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, INK)

	## The overall width over the drawing and the overall length beside it, in metres.
	func _draw_dimensions() -> void:
		var inner := _box.grow(-1.0)
		var top: float = _px(inner.position).y - 40.0
		var x0: float = _px(inner.position).x
		var x1: float = _px(inner.end).x
		draw_line(Vector2(x0, top), Vector2(x1, top), INK, 1.5)
		for x in [x0, x1]:
			draw_line(Vector2(x, top - 8), Vector2(x, top + 8), INK, 1.5)
		var width := LdFormat.metres(inner.size.x)
		draw_string(LdExport.FONT, Vector2((x0 + x1) * 0.5 - 30, top - 10), width, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, INK)
		var left: float = x0 - 40.0
		var z0: float = _px(inner.position).y
		var z1: float = _px(inner.end).y
		draw_line(Vector2(left, z0), Vector2(left, z1), INK, 1.5)
		for z in [z0, z1]:
			draw_line(Vector2(left - 8, z), Vector2(left + 8, z), INK, 1.5)
		draw_set_transform(Vector2(left - 12, (z0 + z1) * 0.5 + 30), -PI / 2.0)
		draw_string(LdExport.FONT, Vector2.ZERO, LdFormat.metres(inner.size.y), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, INK)
		draw_set_transform(Vector2.ZERO)
