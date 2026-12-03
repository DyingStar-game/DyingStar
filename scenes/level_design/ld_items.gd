class_name LdItems
extends RefCounted
## The level designers' OBJECTS — what a volume is when its `kind` is not empty: a lamp, a spotlight, a
## wall switch. They ride on LdVolume (its uuid, its plan, its pose, the selection, Ctrl+Z, the repetition,
## the prefabs all work as for any volume); what makes them different is their `item`, a small dictionary
## of settings, made safe here (clamp_item), and what they are made of and draw (parts, build).
##
## Lamps and switches meet through CIRCUITS: a lamp and a switch carry the same circuit name ("C1"), and
## the plan holds whether each circuit is on (LdPlan.circuits). One switch, every lamp of its circuit;
## two switches, a two-way switch.

const GRAVITY_AREA: PackedScene = preload("res://scenes/grid/physics_grid.tscn")

const LAMP := "lamp"
const SPOT := "spot"
const SWITCH := "switch"
## A gameplay marker (MARKERS: a spawn, an objective, cover, danger, a character's silhouette).
const MARKER := "marker"
## A measure between two points, visible to all: its far end is item.end (relative).
const RULER := "ruler"
## A box where gravity is item.gravity (m/s^2, 0 = weightless) — stretched like a box.
const GRAVITY := "gravity"
## A model of the project put down as it is (LdDecor: item.decor names it), sized by its model.
const DECOR := "decor"
## A pencil stroke drawn on a wall or the floor (the tool's DRAW function): item.points, relative to the
## volume, item.normal (the face it was drawn on), item.tint (LdPalette) and item.width (m).
const NOTE := "note"
## Every kind, in the order the wheel and the panel show them.
const ALL: Array[String] = [LAMP, SPOT, SWITCH, MARKER, RULER, GRAVITY, DECOR, NOTE]
## The kinds put down in one click; the others are drawn (a ruler: two clicks, a zone: stretched).
const ONE_CLICK: Array[String] = [LAMP, SPOT, SWITCH, MARKER, DECOR]
const NAME_KEYS: Dictionary = {
	LAMP: "%%LD_ITEM_LAMP", SPOT: "%%LD_ITEM_SPOT", SWITCH: "%%LD_ITEM_SWITCH", MARKER: "%%LD_ITEM_MARKER",
	RULER: "%%LD_ITEM_RULER", GRAVITY: "%%LD_ITEM_GRAVITY", DECOR: "%%LD_ITEM_DECOR", NOTE: "%%LD_ITEM_NOTE",
}
## The size each fixed-size kind occupies (m): what the beam aims at, and what is outlined. A gravity zone
## has its own size; a ruler is two small knobs.
const SIZES: Dictionary = {
	LAMP: Vector3(0.3, 0.3, 0.3), SPOT: Vector3(0.3, 0.3, 0.3), SWITCH: Vector3(0.12, 0.16, 0.05),
	MARKER: Vector3(0.6, 2.0, 0.6), RULER: Vector3(0.2, 0.2, 0.2),
}
## The markers, their name and colour.
const MARKERS: Dictionary = {
	"spawn": ["%%LD_MARKER_SPAWN", Color(0.35, 1.0, 0.45)],
	"objective": ["%%LD_MARKER_OBJECTIVE", Color(1.0, 0.85, 0.3)],
	"cover": ["%%LD_MARKER_COVER", Color(0.4, 0.7, 1.0)],
	"danger": ["%%LD_MARKER_DANGER", Color(1.0, 0.3, 0.25)],
	"human": ["%%LD_MARKER_HUMAN", Color(0.8, 0.8, 0.82)],
}
## What a marker is drawn as, in its volume's frame (m): a stake and its flag, or — "human" — a silhouette;
## its name over it. The same in the game (_build_marker) and in an exported scene (LdExport).
const MARKER_POLE_RADIUS_M := 0.03
const MARKER_POLE_HEIGHT_M := 1.8
const MARKER_POLE_AT := Vector3(0, -0.1, 0)
const MARKER_FLAG_SIZE := Vector3(0.45, 0.3, 0.02)
const MARKER_FLAG_AT := Vector3(0.24, 0.62, 0)
const MARKER_BODY_RADIUS_M := 0.25
const MARKER_BODY_HEIGHT_M := 1.8
const MARKER_TAG_AT := Vector3(0, 1.15, 0)
const RULER_COLOUR := Color(1.0, 0.86, 0.25)
## How far (m) an object's icon is shown.
const ICON_RANGE_M := 40.0
const GRAVITY_COLOUR := Color(0.45, 0.6, 1.0)
## Longest ruler (m) and strongest gravity (m/s^2).
const MAX_RULER_M := 500.0
const MAX_GRAVITY := 30.0
## A stroke's most points, farthest point from its origin (m), and its width bounds (m).
const MAX_NOTE_POINTS := 400
const MAX_NOTE_M := 60.0
const NOTE_WIDTH_M := Vector2(0.01, 0.3)
const DEFAULT_NOTE_WIDTH_M := 0.03
## Settings bounds.
const MAX_RANGE_M := 60.0
const MAX_ENERGY := 16.0
const MAX_ANGLE_DEG := 80.0
const CIRCUIT_MAX := 12
## What a new object gets.
const DEFAULT_ITEM: Dictionary = {
	"range": 8.0, "energy": 2.0, "colour": "#ffe2b8", "angle": 35.0, "pitch": -90.0, "circuit": "C1",
}


## A kind a client sent, or "" (a plain volume) when it is none of ALL.
static func valid_kind(value: Variant) -> String:
	var name := str(value) if value is String else ""
	return name if ALL.has(name) else ""


## The settings of an object of [param kind] from anything sent, within bounds; unknown keys dropped.
static func clamp_item(kind: String, raw: Variant) -> Dictionary:
	if kind == "":
		return {}
	var src: Dictionary = raw if raw is Dictionary else {}
	if kind == NOTE:
		return clamp_note(src)
	var out: Dictionary = DEFAULT_ITEM.duplicate()
	out["range"] = clampf(_num(src.get("range"), out["range"]), 0.5, MAX_RANGE_M)
	out["energy"] = clampf(_num(src.get("energy"), out["energy"]), 0.0, MAX_ENERGY)
	out["angle"] = clampf(_num(src.get("angle"), out["angle"]), 5.0, MAX_ANGLE_DEG)
	out["pitch"] = clampf(_num(src.get("pitch"), out["pitch"]), -90.0, 90.0)
	var colour: Variant = src.get("colour", out["colour"])
	out["colour"] = colour if colour is String and Color.html_is_valid(colour) else DEFAULT_ITEM["colour"]
	out["circuit"] = clean_circuit(src.get("circuit", out["circuit"]))
	match kind:
		SWITCH:
			return {"circuit": out["circuit"]}
		LAMP:
			out.erase("angle")
			out.erase("pitch")
		MARKER:
			var m: String = str(src.get("marker", "spawn"))
			return {"marker": m if MARKERS.has(m) else "spawn"}
		RULER:
			var end: Variant = LdRules._vec(src.get("end"))
			var v: Vector3 = (end as Vector3) if end != null else Vector3(1, 0, 0)
			return {"end": _dict(v.limit_length(MAX_RULER_M))}
		GRAVITY:
			return {"gravity": snappedf(clampf(_num(src.get("gravity"), 1.62), 0.0, MAX_GRAVITY), 0.01)}
		DECOR:
			var key: String = LdDecor.valid_key(src.get("decor", ""))
			return {"decor": key if key != "" else LdDecor.ENTRIES.keys()[0]}
	return out


## A stroke from anything sent: at most MAX_NOTE_POINTS finite points within MAX_NOTE_M of its origin
## (each [x, y, z] on the millimetre), a unit normal, a palette colour, a width within bounds.
static func clamp_note(src: Dictionary) -> Dictionary:
	var points: Array = []
	var raw_points: Variant = src.get("points", [])
	if raw_points is Array:
		for raw in (raw_points as Array).slice(0, MAX_NOTE_POINTS):
			var p: Variant = LdRules._vec(raw)
			if p != null and (p as Vector3).length() <= MAX_NOTE_M:
				var v: Vector3 = (p as Vector3).snapped(Vector3.ONE * 0.001)
				points.append([v.x, v.y, v.z])
	var n: Variant = LdRules._vec(src.get("normal"))
	var normal: Vector3 = (n as Vector3).normalized() if n != null and (n as Vector3).length() > 0.01 else Vector3.UP
	var width: float = clampf(_num(src.get("width"), DEFAULT_NOTE_WIDTH_M), NOTE_WIDTH_M.x, NOTE_WIDTH_M.y)
	return {"points": points, "normal": [normal.x, normal.y, normal.z], "tint": LdPalette.clamp_index(src.get("tint", 1)),
			"width": snappedf(width, 0.001)}


## A stroke's points, relative to its volume.
static func note_points(item: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	for raw in item.get("points", []):
		var p: Variant = LdRules._vec(raw)
		if p != null:
			out.append(p)
	return out


## The box a stroke fills, relative to its volume: its points, grown by its width (never thinner than
## a few centimetres, so the beam can find it).
static func note_box(item: Dictionary) -> AABB:
	var points: PackedVector3Array = note_points(item)
	if points.is_empty():
		return AABB(Vector3(-0.05, -0.05, -0.05), Vector3.ONE * 0.1)
	var box := AABB(points[0], Vector3.ZERO)
	for p in points:
		box = box.expand(p)
	return box.grow(maxf(float(item.get("width", DEFAULT_NOTE_WIDTH_M)), 0.04))


## The size an object of [param kind] with [param item] occupies: its kind's, or its model's (a decor);
## [param fallback] for the sized ones (a gravity zone).
static func size_of(kind: String, item: Dictionary, fallback: Vector3) -> Vector3:
	if kind == DECOR:
		return LdDecor.size_of(str(item.get("decor", "")))
	return SIZES.get(kind, fallback)


## The colour circuit [param circuit] is drawn in (its links, its name by the icons, its chip): one per
## name, spread round the colour wheel so neighbouring circuits read apart.
static func circuit_colour(circuit: String) -> Color:
	var hue: float = fposmod(float(circuit.hash() % 9973) * 0.618034, 1.0)
	return Color.from_hsv(hue, 0.55, 1.0)


## True for the kinds a circuit links (lamps, spotlights, switches).
static func on_circuit(kind: String) -> bool:
	return kind == LAMP or kind == SPOT or kind == SWITCH


## The circuits of [param volumes] (one plan's): {name: {lamps, switches}}, sorted by name. Pure, for
## the tests.
static func circuits_of(volumes: Array) -> Dictionary:
	var found: Dictionary = {}
	for v in volumes:
		if not is_instance_valid(v) or not on_circuit((v as LdVolume).kind):
			continue
		var name: String = str((v as LdVolume).item.get("circuit", "C1"))
		var counts: Dictionary = found.get(name, {"lamps": 0, "switches": 0})
		counts["switches" if (v as LdVolume).kind == SWITCH else "lamps"] += 1
		found[name] = counts
	var names: Array = found.keys()
	names.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	var out: Dictionary = {}
	for name in names:
		out[name] = found[name]
	return out


## A circuit name: letters and digits, upper case, CIRCUIT_MAX at most; "C1" when nothing usable.
static func clean_circuit(value: Variant) -> String:
	var text := (str(value) if value is String else "").to_upper()
	var out := ""
	for c in text:
		if (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c == "-":
			out += c
	return out.substr(0, CIRCUIT_MAX) if out != "" else "C1"


## What an object is made of, for the aim and the outline: one box of its kind's size; a ruler, a knob at
## each end and one in the middle.
static func parts(kind: String, size: Vector3, item: Dictionary = {}) -> Array[Dictionary]:
	if kind == NOTE:
		var nb: AABB = note_box(item)
		return [{"kind": LdShapes.BOX, "size": nb.size, "origin": nb.get_center()}]
	var box: Vector3 = SIZES.get(kind, size)
	if kind == RULER:
		var end: Vector3 = ruler_end(item)
		return [{"kind": LdShapes.BOX, "size": box, "origin": Vector3.ZERO},
				{"kind": LdShapes.BOX, "size": box, "origin": end * 0.5},
				{"kind": LdShapes.BOX, "size": box, "origin": end}]
	return [{"kind": LdShapes.BOX, "size": box, "origin": Vector3.ZERO}]


## The box an object fills, in its volume's frame.
static func bounds(kind: String, size: Vector3, item: Dictionary = {}) -> AABB:
	if kind == RULER:
		var end: Vector3 = ruler_end(item)
		return AABB(Vector3.ZERO, Vector3.ZERO).expand(end).grow(0.1)
	if kind == NOTE:
		return note_box(item)
	return LdShapes.local_aabb(SIZES.get(kind, size))


## A ruler's far end, relative to its start.
static func ruler_end(item: Dictionary) -> Vector3:
	var end: Variant = LdRules._vec(item.get("end"))
	return end if end != null else Vector3.ZERO


## The direction a spotlight shines, in its volume's frame, from its pitch (deg, -90 = straight down).
static func spot_direction(pitch_deg: float) -> Vector3:
	var p: float = deg_to_rad(pitch_deg)
	return Vector3(0.0, sin(p), -cos(p)).normalized()


## The pitch a spotlight put on a face of [param normal] (volume frame) gets: away from the face —
## down from a ceiling, up from the floor, level out of a wall.
static func pitch_for_face(normal: Vector3) -> float:
	if normal.y > 0.7:
		return 90.0
	if normal.y < -0.7:
		return -90.0
	return 0.0


## The icon an object shows over itself in the world (LdIcons name), or "" for none (a decor).
static func icon_of(kind: String, item: Dictionary) -> String:
	match kind:
		MARKER:
			return "marker_" + str(item.get("marker", "spawn"))
		DECOR, NOTE:
			return ""
	return "item_" + kind


## The colour of that icon.
static func icon_colour(kind: String, item: Dictionary) -> Color:
	match kind:
		MARKER:
			return (MARKERS.get(str(item.get("marker", "spawn")), MARKERS["spawn"]) as Array)[1]
		RULER:
			return RULER_COLOUR
		GRAVITY:
			return GRAVITY_COLOUR
		LAMP, SPOT:
			return Color.html(str(item.get("colour", "#ffe2b8")))
		NOTE:
			return note_colour(item)
	return Color(0.92, 0.94, 0.97)


## A stroke's ink: its palette colour, the bare grid's white drawn as a dark pencil.
static func note_colour(item: Dictionary) -> Color:
	var index: int = LdPalette.clamp_index(item.get("tint", 1))
	return Color(0.12, 0.12, 0.14) if index == 0 else LdPalette.colour(index)


## CLIENT: the object's icon over it — the same size on screen whatever the distance, read up to
## ICON_RANGE_M — so a lamp, a switch, a zone are found at a glance among the volumes.
static func add_icon(volume: LdVolume) -> Node:
	var texture: Texture2D = LdIcons.of(icon_of(volume.kind, volume.item))
	if texture == null:
		return null
	var sprite := Sprite3D.new()
	sprite.texture = texture
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.fixed_size = true
	sprite.pixel_size = 0.00055
	sprite.modulate = icon_colour(volume.kind, volume.item)
	sprite.shaded = false
	sprite.visibility_range_end = ICON_RANGE_M
	var box: AABB = volume.bounds()
	sprite.position = Vector3(box.get_center().x, box.end.y + 0.35, box.get_center().z)
	volume.add_child(sprite)
	if on_circuit(volume.kind):
		# Its circuit's name beside the icon, in the circuit's colour: which lamp a switch works, at a glance.
		var tag := Label3D.new()
		var circuit: String = str(volume.item.get("circuit", "C1"))
		tag.text = circuit
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.fixed_size = true
		tag.pixel_size = 0.0009
		tag.font_size = 26
		tag.outline_size = 8
		tag.modulate = circuit_colour(circuit)
		tag.outline_modulate = Color(0, 0, 0, 0.85)
		tag.no_depth_test = true
		tag.visibility_range_end = ICON_RANGE_M
		tag.position = Vector3(0.0, 0.0, 0.0)
		tag.offset = Vector2(34, 0)
		sprite.add_child(tag)
	return sprite


## CLIENT and SERVER: build what [param volume] (of a kind) is made of under it; returns the nodes made.
## The server builds only the switch's touch area (it checks reach against it); lights are the clients'.
static func build(volume: LdVolume, server: bool, circuit_on: bool) -> Array[Node]:
	var made: Array[Node] = []
	var item: Dictionary = volume.item
	match volume.kind:
		LAMP, SPOT:
			if server:
				return made
			var bulb := MeshInstance3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = 0.1
			sphere.height = 0.2
			bulb.mesh = sphere
			var glow := StandardMaterial3D.new()
			glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			glow.albedo_color = Color.html(item.get("colour", "#ffffff")) if circuit_on else Color(0.25, 0.25, 0.25)
			bulb.material_override = glow
			bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			volume.add_child(bulb)
			made.append(bulb)
			var light: Light3D
			if volume.kind == SPOT:
				var spot := SpotLight3D.new()
				spot.spot_range = float(item.get("range", 8.0))
				spot.spot_angle = float(item.get("angle", 35.0))
				var dir: Vector3 = spot_direction(float(item.get("pitch", -90.0)))
				spot.basis = PlayerSunLight.aim_basis(-dir, Vector3.UP, Vector3.RIGHT)
				light = spot
			else:
				var omni := OmniLight3D.new()
				omni.omni_range = float(item.get("range", 8.0))
				light = omni
			light.light_energy = float(item.get("energy", 2.0))
			light.light_color = Color.html(item.get("colour", "#ffffff"))
			light.shadow_enabled = true
			light.visible = circuit_on
			volume.add_child(light)
			made.append(light)
		MARKER:
			if not server:
				made.append_array(_build_marker(volume, str(item.get("marker", "spawn"))))
		RULER:
			if not server:
				made.append_array(_build_ruler(volume, ruler_end(item)))
		GRAVITY:
			made.append_array(_build_gravity(volume, server, float(item.get("gravity", 1.62))))
		NOTE:
			if not server:
				made.append(build_note(volume, item))
		DECOR:
			# The model is only seen: the server keeps the box of collision below and no meshes.
			var model: Node3D = null if server else LdDecor.instance(str(item.get("decor", "")))
			if model != null:
				volume.add_child(model)
				made.append(model)
			# Its own collision (the game's walls and shelves of it), on both sides: walked on, and the
			# footsteps read it; one box of its size for a bare model.
			made.append_array(LdDecor.add_collision(volume, str(item.get("decor", "")), volume.size))
		SWITCH:
			var plate := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = SIZES[SWITCH]
			plate.mesh = box
			var face := StandardMaterial3D.new()
			face.albedo_color = Color(0.92, 0.92, 0.9) if circuit_on else Color(0.55, 0.55, 0.55)
			plate.material_override = face
			if not server:
				volume.add_child(plate)
				made.append(plate)
			else:
				plate.free()
			var touch := LdSwitchTarget.new()
			touch.label = "%%LD_SWITCH_USE"
			var shape := CollisionShape3D.new()
			var touch_box := BoxShape3D.new()
			touch_box.size = SIZES[SWITCH] + Vector3(0.06, 0.06, 0.08)
			shape.shape = touch_box
			touch.add_child(shape)
			volume.add_child(touch)
			made.append(touch)
	return made


## CLIENT: a stroke as a flat ribbon lying on the face it was drawn on, in its ink, unlit, seen from both
## sides and casting no shadow.
static func build_note(parent: Node3D, item: Dictionary) -> MeshInstance3D:
	var points: PackedVector3Array = note_points(item)
	var n: Variant = LdRules._vec(item.get("normal"))
	var normal: Vector3 = (n as Vector3) if n != null else Vector3.UP
	var half: float = float(item.get("width", DEFAULT_NOTE_WIDTH_M)) * 0.5
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = note_colour(item)
	var mesh := ImmediateMesh.new()
	if points.size() >= 2:
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, material)
		for i in points.size():
			var along: Vector3 = points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]
			var side: Vector3 = along.cross(normal)
			side = side.normalized() * half if side.length_squared() > 1e-10 else Vector3.ZERO
			mesh.surface_add_vertex(points[i] + side)
			mesh.surface_add_vertex(points[i] - side)
		mesh.surface_end()
	var line := MeshInstance3D.new()
	line.mesh = mesh
	line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(line)
	return line


static func _build_marker(volume: LdVolume, marker: String) -> Array[Node]:
	var made: Array[Node] = []
	var spec: Array = MARKERS.get(marker, MARKERS["spawn"])
	var colour: Color = spec[1]
	var material := StandardMaterial3D.new()
	material.albedo_color = colour
	if marker == "human":
		var body := MeshInstance3D.new()
		var capsule := CapsuleMesh.new()
		capsule.radius = MARKER_BODY_RADIUS_M
		capsule.height = MARKER_BODY_HEIGHT_M
		body.mesh = capsule
		body.position = MARKER_POLE_AT
		body.material_override = material
		volume.add_child(body)
		made.append(body)
	else:
		var pole := MeshInstance3D.new()
		var stick := CylinderMesh.new()
		stick.top_radius = MARKER_POLE_RADIUS_M
		stick.bottom_radius = MARKER_POLE_RADIUS_M
		stick.height = MARKER_POLE_HEIGHT_M
		pole.mesh = stick
		pole.position = MARKER_POLE_AT
		pole.material_override = material
		volume.add_child(pole)
		made.append(pole)
		var flag := MeshInstance3D.new()
		var plate := BoxMesh.new()
		plate.size = MARKER_FLAG_SIZE
		flag.mesh = plate
		flag.position = MARKER_FLAG_AT
		var glow := StandardMaterial3D.new()
		glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		glow.albedo_color = colour
		flag.material_override = glow
		volume.add_child(flag)
		made.append(flag)
	var tag := Label3D.new()
	tag.text = spec[0]
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.font_size = 40
	tag.pixel_size = 0.004
	tag.outline_size = 10
	tag.modulate = colour.lightened(0.2)
	tag.outline_modulate = Color(0, 0, 0, 0.8)
	tag.visibility_range_end = 60.0
	tag.position = MARKER_TAG_AT
	volume.add_child(tag)
	made.append(tag)
	return made


static func _build_ruler(volume: LdVolume, end: Vector3) -> Array[Node]:
	var made: Array[Node] = []
	var line_mesh := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = RULER_COLOUR
	line_mesh.surface_begin(Mesh.PRIMITIVE_LINES, material)
	line_mesh.surface_add_vertex(Vector3.ZERO)
	line_mesh.surface_add_vertex(end)
	line_mesh.surface_end()
	var line := MeshInstance3D.new()
	line.mesh = line_mesh
	line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	volume.add_child(line)
	made.append(line)
	for at in [Vector3.ZERO, end]:
		var knob := MeshInstance3D.new()
		var ball := SphereMesh.new()
		ball.radius = 0.06
		ball.height = 0.12
		knob.mesh = ball
		knob.material_override = material
		knob.position = at
		volume.add_child(knob)
		made.append(knob)
	var reading := Label3D.new()
	reading.text = LdFormat.metres(end.length())
	reading.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	reading.fixed_size = true
	reading.pixel_size = 0.0012
	reading.font_size = 28
	reading.outline_size = 10
	reading.modulate = RULER_COLOUR
	reading.outline_modulate = Color(0, 0, 0, 0.85)
	reading.position = end * 0.5 + Vector3(0, 0.15, 0)
	reading.visibility_range_end = 120.0
	volume.add_child(reading)
	made.append(reading)
	return made


## A gravity zone: on the SERVER, the area that sets the gravity of whoever is in it (a gravity area of
## the game, above the block's own); on a client, a faint blue box and its value.
static func _build_gravity(volume: LdVolume, server: bool, gravity: float) -> Array[Node]:
	var made: Array[Node] = []
	if server:
		var area: Area3D = GRAVITY_AREA.instantiate()
		area.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
		area.gravity = gravity
		area.priority = 1
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = volume.size
		shape.shape = box
		area.add_child(shape)
		volume.add_child(area)
		made.append(area)
		return made
	var fill := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = volume.size
	fill.mesh = mesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color(GRAVITY_COLOUR, 0.06)
	fill.material_override = material
	fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	volume.add_child(fill)
	made.append(fill)
	made.append(LdGeometry.add_outline(volume, [{"kind": LdShapes.BOX, "size": volume.size, "origin": Vector3.ZERO}],
			GRAVITY_COLOUR))
	var reading := Label3D.new()
	reading.text = "g = %s m/s²" % LdFormat.number(gravity)
	reading.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	reading.font_size = 44
	reading.pixel_size = 0.005
	reading.outline_size = 10
	reading.modulate = GRAVITY_COLOUR.lightened(0.3)
	reading.outline_modulate = Color(0, 0, 0, 0.8)
	reading.position = Vector3(0, volume.size.y * 0.5 + 0.3, 0)
	volume.add_child(reading)
	made.append(reading)
	return made


static func _dict(v: Vector3) -> Dictionary:
	return {"x": v.x, "y": v.y, "z": v.z}


static func _num(value: Variant, fallback: float) -> float:
	return float(value) if value is float or value is int else fallback
