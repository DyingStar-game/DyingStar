extends ItemDispenser
## The game's ration dispenser (food_dispenser.tscn), played on this machine only for the intro: its own
## screen and catalogue, worked with the crosshair as in the game, but the delivery is played here instead of
## asked of the server (there is none): the countdown and the fan (screen_event), then the rations in the
## hatch. A ration handed out is a look-alike: the prop's meshes on a body the hatch's check sees (its flap
## opens), taken with "action" (take_ration) — the intro has no inventory.
##
## Put on the dispenser's node by adopt(), before it enters the tree: the scene's own values kept.

## The collision layer the hatch's check looks at (ItemDispenser.tray_mask's default).
const RATION_LAYER := Globals.MASK_OBSTACLE
## A ration's name, written on it for the "Take ..." prompt (IntroCabinPointer).
const META_DISPLAY_NAME := &"display_name"

var _rations: Array[StaticBody3D] = []


## [param machine] (an instantiated dispenser, outside the tree) run by this script, its values kept.
static func adopt(machine: Node, script: Script) -> void:
	var kept: Dictionary = {}
	for property: Dictionary in machine.get_property_list():
		if int(property["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			kept[property["name"]] = machine.get(property["name"])
	machine.set_script(script)
	for key: String in kept:
		machine.set(key, kept[key])


## The rations lying in the hatch.
func rations() -> Array[StaticBody3D]:
	_rations = _rations.filter(func(r: StaticBody3D) -> bool: return is_instance_valid(r))
	return _rations


## [param ration] taken from the hatch.
func take_ration(ration: StaticBody3D) -> void:
	_rations.erase(ration)
	ration.queue_free()


## The screen's request, answered here: refused while the hatch holds something, else delivered.
func _on_dispense_requested(spec_path: String) -> void:
	var item: Resource = find_item(spec_path)
	if item == null:
		return
	if not rations().is_empty():
		screen_event({"state": REFUSED, "reason": tray_full_key, "at": Globals.reference_time()})
		return
	screen_event({"state": DELIVERING, "seconds": delivery_s, "at": Globals.reference_time()})
	get_tree().create_timer(delivery_s).timeout.connect(_hand_out.bind(item))


func _hand_out(item: Resource) -> void:
	if not is_inside_tree() or tray_marker == null:
		return
	var scene := load(String(item.get("scene_path"))) as PackedScene
	if scene == null:
		return
	var count: int = DispenserCatalog.count_of(item)
	for i in count:
		var ration := _look_alike(scene)
		var at: Vector3 = Vector3(batch_offset(i, count, batch_spacing_m), 0.0, 0.0)
		if "spawn_offset" in item:
			at += item.get("spawn_offset")
		ration.set_meta(META_DISPLAY_NAME, str(item.get("display_name")))
		# Beside the machine, not under it: the hatch's check leaves the machine's own bodies out
		# (MarkerSpawn.blocker), and its flap would stay shut on a ration of its own.
		get_parent().add_child(ration)
		ration.global_transform = tray_marker.global_transform * Transform3D(Basis.IDENTITY, at)
		_rations.append(ration)
	print("[IntroShuttle] the dispenser handed out %d x %s" % [count, item.resource_path])


## The meshes of [param scene] on a static body of their size, on the layer the hatch's check sees.
func _look_alike(scene: PackedScene) -> StaticBody3D:
	var prop: Node = scene.instantiate()
	var body := StaticBody3D.new()
	body.name = "Ration"
	body.collision_layer = RATION_LAYER
	body.collision_mask = 0
	var bounds := AABB()
	var first: bool = true
	for node: Node in prop.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null or not mesh.visible:
			continue
		var copy := MeshInstance3D.new()
		copy.mesh = mesh.mesh
		copy.material_override = mesh.material_override
		copy.transform = _in(prop, mesh)
		body.add_child(copy)
		var box: AABB = copy.transform * mesh.mesh.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
	prop.free()
	var shape := CollisionShape3D.new()
	var size := BoxShape3D.new()
	size.size = bounds.size.max(Vector3(0.02, 0.02, 0.02))
	shape.shape = size
	shape.position = bounds.get_center()
	body.add_child(shape)
	return body


## [param node]'s transform in [param root]'s frame.
static func _in(root: Node, node: Node3D) -> Transform3D:
	var xform: Transform3D = Transform3D.IDENTITY
	var walk: Node = node
	while walk != null and walk != root:
		if walk is Node3D:
			xform = (walk as Node3D).transform * xform
		walk = walk.get_parent()
	return xform
