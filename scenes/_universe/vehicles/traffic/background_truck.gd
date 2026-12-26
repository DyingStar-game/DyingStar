class_name BackgroundTruck
extends Resource

## The players' truck as the background knows it: its size and its collision hulls, taken from its model once and saved
## beside this script (tools/traffic/bake_background_truck.tscn), so that neither side has to build a Vehicle to have
## them. What is drawn is a scene of its own (SCENE_PATH), which the server never loads.

const DATA_PATH := "res://scenes/_universe/vehicles/traffic/background_truck.tres"
const SCENE_PATH := "res://scenes/_universe/vehicles/traffic/background_truck.tscn"
const MESH_PATH := "res://scenes/_universe/vehicles/traffic/background_truck_mesh.res"
const TRUCK_PATH := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"

## The convex hulls of its `Col_*` meshes, in the truck's frame (its nose is -Z).
@export var hulls: Array[PackedVector3Array] = []
## What it takes up (m), in the truck's frame.
@export var box: AABB = AABB()
## Its axles along its length (m, truck's frame): the front one is the negative one.
@export var front_axle_z: float = 0.0
## See [member front_axle_z].
@export var rear_axle_z: float = 0.0
## Half the distance between its left and right wheels (m).
@export var half_track_m: float = 0.0
## How far its origin stands above the ground on its wheels (m), as StageOutpost.ground_clearance has it.
@export var clearance_m: float = 0.0
## What it was baked from (signature): a model that changed since is caught by test_traffic_parking.
@export var signature: String = ""

static var _data: BackgroundTruck = null


static func data() -> BackgroundTruck:
	if _data == null:
		_data = load(DATA_PATH) as BackgroundTruck
	return _data


## What the light truck is made from: the models the truck's scene places, and where. Its tuning, sounds and seats are left
## out, they change nothing here.
static func signature_of(scene: PackedScene) -> String:
	var said := PackedStringArray()
	var state := scene.get_state()
	for i in state.get_node_count():
		var model := state.get_node_instance(i)
		if model == null or str(state.get_node_path(i, true)) != "." or not state.get_node_name(i) in [&"Model", &"FlatbedSmallMiniTruck"]:
			continue
		said.append(model.resource_path)
		for dependency: String in ResourceLoader.get_dependencies(model.resource_path):
			var path := dependency.get_slice("::", 2) if "::" in dependency else dependency
			if path.get_extension() == "glb":
				said.append(_of_model(path))
		if model.resource_path.get_extension() == "glb":
			said.append(_of_model(model.resource_path))
		for p in state.get_node_property_count(i):
			if state.get_node_property_name(i, p) == &"transform":
				said.append(var_to_str(state.get_node_property_value(i, p)))
	return "\n".join(said).md5_text()


static func _of_model(path: String) -> String:
	return FileAccess.get_md5(path)


## Where the truck stands (its origin's frame) with its rear axle's middle on the ground at [param rear], heading
## [param way] (flat, unit), on the heights [param ground] gives: func(Vector3) -> float. All in one frame, y up.
func stand(rear: Vector3, way: Vector3, ground: Callable) -> Transform3D:
	var side := Vector3(-way.z, 0.0, way.x) * half_track_m  # to its right
	var front := rear + way * (rear_axle_z - front_axle_z)
	var heights: Array[float] = []
	for at: Vector3 in [rear - side, rear + side, front - side, front + side]:
		heights.append(float(ground.call(at)))
	return stand_on(rear, way, heights)


## [method stand] with the heights under its wheels known: rear left, rear right, front left, front right. Four points are
## rarely one plane: each axle's and each side's middle are, and the truck stands on that one.
func stand_on(rear: Vector3, way: Vector3, heights: Array[float]) -> Transform3D:
	var base := rear_axle_z - front_axle_z
	var back := (heights[0] + heights[1]) * 0.5
	var ahead := (heights[2] + heights[3]) * 0.5
	var lean := ((heights[1] + heights[3]) - (heights[0] + heights[2])) * 0.5
	var forward := (way * base + Vector3(0.0, ahead - back, 0.0)).normalized()
	var right := (Vector3(-way.z, 0.0, way.x) * half_track_m * 2.0 + Vector3(0.0, lean, 0.0)).normalized()
	var up := right.cross(forward).normalized()
	right = forward.cross(up).normalized()
	var axle := Vector3(rear.x, back, rear.z)
	return Transform3D(Basis(right, up, -forward), axle + forward * rear_axle_z + up * clearance_m)
