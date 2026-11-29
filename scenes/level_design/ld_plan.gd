class_name LdPlan
extends NetStaticBody
## One "plan" of the level designers' sandbox: a layer of volumes (LdVolume, its children) with a name,
## an owner, a lock and a visibility. Several plans live side by side in the block, each at its own
## origin; hiding, locking or deleting one never touches a colleague's.
##
## Networked as `ld_plan` under the sandbox. It draws only its name at its origin and, discreetly on the
## floor, its FOOTPRINT — the rectangle its volumes stand in, with its size — and it decides which
## percements cut which volumes of it (LdCutters), once per frame at most.

const TYPE_NAME := "ld_plan"
const SCENE_PATH := "scenes/level_design/ld_plan.tscn"
const GROUP := &"ld_plan"
## The plan's name on the floor is read up to this distance (m).
const NAME_RANGE_M := 120.0
## The footprint is drawn this far (m) around the volumes, this high (m) over the floor (in it, it
## would flicker), and its size read up to FOOTPRINT_RANGE_M.
const FOOTPRINT_MARGIN_M := 0.25
const FOOTPRINT_LIFT_M := 0.02
const FOOTPRINT_RANGE_M := 60.0
## How strongly the footprint's lines and its floor take the plan's colour.
const FOOTPRINT_LINE_ALPHA := 0.7
const FOOTPRINT_FILL_ALPHA := 0.12

var label: String = ""
var owner_id: String = ""
var owner_name: String = ""
var locked: bool = false
var shown: bool = true
## The plan's colour (LdPalette index, never the bare grid): its footprint, its name.
var tint: int = 1
## Which circuits are on ({name: bool}); a circuit never switched is on (LdItems).
var circuits: Dictionary = {}

var _refresh_pending: bool = false
var _name_node: Label3D = null
## The plan's footprint on the floor, plan-local, as the server publishes it ({x0, z0, x1, z1}, {} when
## empty): what the map draws of a plan whose volumes are too far to be replicated.
var area: Dictionary = {}
var _footprint: MeshInstance3D = null
var _footprint_fill: MeshInstance3D = null
var _footprint_size: Label3D = null


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	add_to_group(GROUP)
	collision_layer = 0
	collision_mask = 0
	_refresh_name()


## Replicated data (and the server's own edits): name, owner, lock, visibility.
func apply_prop_data(data: Dictionary) -> void:
	if data.has("label"):
		label = LdRules.clean_label(data["label"])
	if data.has("owner_id"):
		owner_id = str(data["owner_id"])
	if data.has("owner_name"):
		owner_name = LdRules.clean_label(data["owner_name"])
	if data.has("locked"):
		locked = LdRules.flag(data["locked"])
	if data.get("area") is Dictionary:
		area = data["area"]
	if data.get("circuits") is Dictionary:
		circuits = clean_circuits(data["circuits"])
		for volume in volumes():
			volume.refresh_circuit()
	if data.has("tint"):
		tint = plan_tint(data["tint"])
		queue_cut_refresh()  # the footprint takes the colour
		if is_inside_tree():
			_refresh_name()
	if data.has("shown"):
		shown = LdRules.flag(data["shown"], true)
		for volume in volumes():
			volume.set_shown(shown)
		queue_cut_refresh()  # the footprint goes with the plan
	if is_inside_tree():
		_refresh_name()


## What the plan is, as the wire carries it.
func fields() -> Dictionary:
	return {"label": label, "owner_id": owner_id, "owner_name": owner_name, "locked": locked, "shown": shown,
			"tint": tint}


## Whether circuit [param name] is on: a circuit never switched is on.
func circuit_on(name: String) -> bool:
	return circuits.get(name, true) == true


## Circuits from anything sent: names made safe, only true/false kept, a few dozen at most.
static func clean_circuits(raw: Dictionary) -> Dictionary:
	var out := {}
	for key in raw.keys().slice(0, 64):
		if raw[key] is bool:
			out[LdItems.clean_circuit(key)] = raw[key]
	return out


## A plan colour from anything sent: a palette index other than the bare grid (0), which a footprint
## would not show.
static func plan_tint(value: Variant) -> int:
	var index: int = LdPalette.clamp_index(value)
	return index if index > 0 else 1


## The first colour no plan of [param used] (their tints) has yet — so that side by side plans differ —
## or, all taken, the next one round. Pure, for the tests.
static func free_tint(used: Array) -> int:
	for i in range(1, LdPalette.COLOURS.size()):
		if not used.has(i):
			return i
	return 1 + used.size() % (LdPalette.COLOURS.size() - 1)


## The plan's volumes.
func volumes() -> Array[LdVolume]:
	var out: Array[LdVolume] = []
	for child in get_children():
		if child is LdVolume:
			out.append(child as LdVolume)
	return out


## A volume changed (built, moved, resized, gone): decide again, at the end of the frame, which
## percements cut which volumes. Many changes in a frame (a plan loading) make one decision.
func queue_cut_refresh() -> void:
	if _refresh_pending or not is_inside_tree():
		return
	_refresh_pending = true
	_refresh_cuts.call_deferred()


func _refresh_cuts() -> void:
	_refresh_pending = false
	if not is_inside_tree():
		return
	var all: Array[LdVolume] = []
	var entries: Array = []
	for volume in volumes():
		if volume.is_queued_for_deletion():
			continue
		all.append(volume)
		entries.append({
			"id": all.size() - 1,
			"aabb": LdCutters.plan_aabb(volume.position, volume.yaw_deg(), volume.bounds()),
			"cut": volume.cut,
		})
	var cut_by: Dictionary = LdCutters.affected(entries)
	for i in all.size():
		var solid: LdVolume = all[i]
		if solid.cut:
			continue
		var cutters: Array = []
		var signature := ""
		for j in cut_by.get(i, []):
			var cutter: LdVolume = all[j]
			var relative: Transform3D = solid.transform.affine_inverse() * cutter.transform
			cutters.append({"parts": cutter.parts(), "transform": relative})
			signature += "%s|%s|%s|%s|%s;" % [cutter.shape, cutter.size, cutter.steps, cutter.extra(), relative]
		solid.set_cutters(cutters, signature)
	for volume in all:
		volume.set_shown(shown)
	var boxes: Array = entries.map(func(e: Dictionary) -> AABB: return e["aabb"])
	if GameOrchestrator.is_server():
		_publish_area(boxes)
	else:
		_draw_footprint(boxes)


## SERVER: the footprint as data ({x0, z0, x1, z1}, {} when empty), published when it changes.
func _publish_area(boxes: Array) -> void:
	var now: Dictionary = area_of(boxes)
	if now == area:
		return
	area = now
	var sync := PropSync.of(self)
	if sync != null:
		sync.server_prop_update({"area": area})


## The footprint of [param boxes] as the wire carries it, to the decimetre. Pure, for the tests.
static func area_of(boxes: Array) -> Dictionary:
	if boxes.is_empty():
		return {}
	var f: AABB = footprint_of(boxes)
	return {"x0": snappedf(f.position.x, 0.1), "z0": snappedf(f.position.z, 0.1),
			"x1": snappedf(f.end.x, 0.1), "z1": snappedf(f.end.z, 0.1)}


## The rectangle on the floor that holds every box of [param boxes] (plan frame), grown by
## FOOTPRINT_MARGIN_M, or an empty AABB when there are none. Pure, for the tests.
static func footprint_of(boxes: Array) -> AABB:
	if boxes.is_empty():
		return AABB()
	var all: AABB = boxes[0]
	for box: AABB in boxes:
		all = all.merge(box)
	return all.grow(FOOTPRINT_MARGIN_M)


## CLIENT: the footprint on the floor — four thin lines and its size in a corner; nothing for an empty plan.
func _draw_footprint(boxes: Array) -> void:
	var area: AABB = footprint_of(boxes)
	var colour: Color = LdPalette.colour(tint)
	if _footprint == null:
		_footprint = MeshInstance3D.new()
		_footprint.mesh = ImmediateMesh.new()
		_footprint.material_override = _flat_material()
		_footprint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_footprint)
		_footprint_fill = MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2.ONE
		_footprint_fill.mesh = plane
		_footprint_fill.material_override = _flat_material()
		_footprint_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_footprint_fill)
		_footprint_size = Label3D.new()
		_footprint_size.font_size = 40
		_footprint_size.pixel_size = 0.004
		_footprint_size.outline_size = 8
		_footprint_size.outline_modulate = Color(0, 0, 0, 0.6)
		_footprint_size.rotation = Vector3(-PI * 0.5, 0.0, 0.0)  # lying on the floor
		_footprint_size.visibility_range_end = FOOTPRINT_RANGE_M
		add_child(_footprint_size)
	(_footprint.material_override as StandardMaterial3D).albedo_color = Color(colour, FOOTPRINT_LINE_ALPHA)
	(_footprint_fill.material_override as StandardMaterial3D).albedo_color = Color(colour, FOOTPRINT_FILL_ALPHA)
	_footprint_size.modulate = Color(colour, FOOTPRINT_LINE_ALPHA)
	var mesh := _footprint.mesh as ImmediateMesh
	mesh.clear_surfaces()
	var empty: bool = boxes.is_empty() or not shown
	_footprint_size.visible = not empty
	_footprint_fill.visible = not empty
	if empty:
		return
	# The fill a hair under the lines, both over the floor (in it they would flicker).
	_footprint_fill.position = Vector3(area.get_center().x, FOOTPRINT_LIFT_M * 0.5, area.get_center().z)
	_footprint_fill.scale = Vector3(area.size.x, 1.0, area.size.z)
	var y: float = FOOTPRINT_LIFT_M
	var a := Vector3(area.position.x, y, area.position.z)
	var b := Vector3(area.end.x, y, area.position.z)
	var c := Vector3(area.end.x, y, area.end.z)
	var d := Vector3(area.position.x, y, area.end.z)
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for edge in [[a, b], [b, c], [c, d], [d, a]]:
		mesh.surface_add_vertex(edge[0])
		mesh.surface_add_vertex(edge[1])
	mesh.surface_end()
	_footprint_size.text = "%s × %s m" % [LdFormat.number(area.size.x), LdFormat.number(area.size.z)]
	_footprint_size.position = Vector3(area.position.x + 0.3, y, area.end.z - 0.3)
	_footprint_size.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT


func _refresh_name() -> void:
	if GameOrchestrator.is_server():
		return
	if _name_node == null:
		_name_node = Label3D.new()
		_name_node.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_name_node.font_size = 64
		_name_node.pixel_size = 0.006
		_name_node.outline_size = 16
		_name_node.outline_modulate = Color(0, 0, 0, 0.8)
		_name_node.visibility_range_end = NAME_RANGE_M
		_name_node.position = Vector3(0.0, 1.6, 0.0)
		add_child(_name_node)
	_name_node.text = label
	_name_node.modulate = LdPalette.colour(tint).lightened(0.2) if shown else Color(1, 1, 1, 0.35)


static func _flat_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material
