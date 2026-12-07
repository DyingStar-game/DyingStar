class_name VehicleDebris
extends RefCounted
## Charpy, layer 6b (debris): what a blow tears off a vehicle becomes a prop of its own, lying where it
## fell. A torn-off wheel is a loose wheel (the "box" type, carriable: a spare for the repairs to come).
## Server side: networked, it is handed to Horizon like any prop spawned by the server; off the network
## (the crash bench), it is simply put in the scene.

## The loose wheel a torn-off wheel leaves.
const LOOSE_WHEEL_SCENE := "res://scenes/_universe/props/vehicles/loose_wheel.tscn"
## Its networked type: a generic carriable box (box_def.json), so Horizon needs no new def.
const LOOSE_WHEEL_TYPE := "box"
## How long (s) a piece torn off ignores the vehicle, to get clear of it.
const CLEAR_S := 1.5
const UUID_UTIL = preload("res://addons/uuid/uuid.gd")


## SERVER: [param wheel] of [param vehicle] torn off: a loose wheel at its hub, turned like it, carried on
## by the vehicle's speed, never shoving the vehicle. [param networked] false (the bench) puts it straight in
## the scene. Returns its node, or null when this server does not hold it.
static func drop_wheel(vehicle: VehicleBody3D, wheel: VehicleWheel3D, networked: bool) -> RigidBody3D:
	var at := vehicle.global_transform * Transform3D(wheel.transform.basis, VehicleFailures.wheel_hub(wheel))
	var node: RigidBody3D = null
	if networked:
		var data := spawn_data(vehicle, at, LOOSE_WHEEL_SCENE, LOOSE_WHEEL_TYPE)
		NetworkOrchestrator.spawn_prop_authoritative(data)
		node = _spawned(LOOSE_WHEEL_TYPE, str(data.uuid))
	else:
		node = (load(LOOSE_WHEEL_SCENE) as PackedScene).instantiate() as RigidBody3D
		vehicle.get_parent().add_child(node)
		node.global_transform = at
	if node != null:
		# Born in the wheel well: kept from shoving the body it came off for a moment, or the two would kick
		# each other; then solid again (it can be loaded in the bed like any prop).
		node.add_collision_exception_with(vehicle)
		node.linear_velocity = vehicle.linear_velocity
		node.get_tree().create_timer(CLEAR_S, false).timeout.connect(func() -> void:
			if is_instance_valid(node) and is_instance_valid(vehicle):
				node.remove_collision_exception_with(vehicle))
	return node


## SERVER: the node this server just built for the prop [param uuid] of [param type] (Server.props_list), or
## null when it is not held here (handed to the streaming).
static func _spawned(type: String, uuid: String) -> RigidBody3D:
	var agent: Object = NetworkOrchestrator.network_agent
	if agent == null or not ("props_list" in agent):
		return null
	var node: Variant = (agent.props_list as Dictionary).get(type, {}).get(uuid)
	return node as RigidBody3D if node is RigidBody3D and is_instance_valid(node) else null


## The create message of a prop of [param type] built from [param scene] at [param at] (world): its place
## told in the frame of the networked parent the vehicle stands in, as every prop the server spawns.
static func spawn_data(vehicle: Node3D, at: Transform3D, scene: String, type: String) -> Dictionary:
	var net_parent: Node = PropSpawn.find_net_parent(vehicle)
	var pos := PropSpawn.to_parent_local(net_parent, at.origin)
	var basis := at.basis
	if net_parent is Node3D:
		basis = (net_parent as Node3D).global_basis.inverse() * basis
	var rot := basis.orthonormalized().get_euler()
	return {
		"type": type,
		"uuid": UUID_UTIL.v4(),
		"position": {"x": pos.x, "y": pos.y, "z": pos.z},
		"rotation": {"x": rot.x, "y": rot.y, "z": rot.z},
		"scenename": scene.trim_prefix("res://"),
		"parent_id": PropSpawn.net_parent_uuid(net_parent),
	}
