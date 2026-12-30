class_name VehicleScraps
extends RefCounted
## CLIENT, Charpy (debris): what a blow tears off a vehicle and nobody can pick up: a door thrown off, the glass of a pane.
## Each player's machine throws them for itself from the replicated damage: they weigh on nothing and are gone after a while.
## What can be carried (a wheel) is a prop of the server: VehicleDebris. Nothing on a dedicated server.

## How long (s) a door lies there.
const LIFE_S := 90.0
## Most doors lying around at once: the oldest goes first.
const MOST := 24
## Mass (kg) of a door, and how fast (m/s) it is thrown out of its frame.
const DOOR_KG := 25.0
const THROW_MS := 2.6
## What a door falls on: the world, the vehicles and the props (it is on no layer itself: nothing hits it).
const FALLS_ON := 13
## Pieces of glass a pane breaks into, and how long (s) they are seen falling.
const SHARDS := 90
const SHARDS_S := 1.1
const SHARD_M := 0.028

static var _lying: PackedInt64Array = []  # the doors thrown, oldest first (instance ids: they may be gone with their world)


## Whether what happens on [param vehicle] is drawn here.
static func drawn(vehicle: Node) -> bool:
	return vehicle.is_inside_tree() and DisplayServer.get_name() != "headless" and not OS.has_feature("dedicated_server")


## [param door] torn off [param vehicle], drawn as it is now, falling with [param hull] (its collision, at [param at] in the
## vehicle's frame). Returns the body.
static func drop_door(vehicle: PhysicsBody3D, door: Node3D, hull: Shape3D, at: Transform3D) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = "TornDoor"
	body.mass = DOOR_KG
	body.collision_layer = 0
	body.collision_mask = FALLS_ON
	body.continuous_cd = true
	var col := CollisionShape3D.new()
	col.shape = hull
	body.add_child(col)
	for mi: MeshInstance3D in [door] + door.find_children("*", "MeshInstance3D", true, false):
		var piece := MeshInstance3D.new()
		piece.mesh = mi.mesh
		for i in mi.get_surface_override_material_count():
			piece.set_surface_override_material(i, mi.get_surface_override_material(i))
		piece.transform = at.affine_inverse() * LocalFrame.of(mi, vehicle)
		body.add_child(piece)
	vehicle.get_parent().add_child(body)
	body.global_transform = vehicle.global_transform * at
	body.add_collision_exception_with(vehicle)
	var out := Vector3(signf(at.origin.x), 0.35, 0.0)
	var turn := vehicle.global_basis.orthonormalized()
	body.linear_velocity = (vehicle as RigidBody3D).linear_velocity + turn * out * THROW_MS
	body.angular_velocity = turn * Vector3(0.8, 1.7 * signf(at.origin.x), -2.2 * signf(at.origin.x))
	_lying.append(body.get_instance_id())
	body.get_tree().create_timer(LIFE_S, false).timeout.connect(_clear.bind(body.get_instance_id()))
	while _lying.size() > MOST:
		_clear(_lying[0])
	return body


static func _clear(id: int) -> void:
	_lying.erase(id)
	if is_instance_id_valid(id):
		(instance_from_id(id) as Node).queue_free()


## The pane filling [param box] (its mesh's frame, [param pane]) broken: its glass falls.
static func shatter(vehicle: PhysicsBody3D, pane: MeshInstance3D, box: AABB) -> void:
	var down := vehicle.global_basis.inverse() * vehicle.get_gravity()
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = box.size * 0.5
	process.direction = Vector3(0.0, 0.2, -1.0)
	process.spread = 80.0
	process.initial_velocity_min = 0.4
	process.initial_velocity_max = 3.2
	process.gravity = pane.basis.inverse() * (down if down.length_squared() > 0.01 else Vector3.DOWN * 9.8)
	process.particle_flag_rotate_y = true
	process.angle_max = 360.0
	process.angular_velocity_min = -720.0
	process.angular_velocity_max = 720.0
	process.scale_min = 0.35
	process.scale_max = 1.3
	var shard := PrismMesh.new()
	shard.size = Vector3(SHARD_M, SHARD_M, SHARD_M * 0.12)
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.72, 0.84, 0.82, 0.55)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.08
	glass.metallic_specular = 0.9
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	shard.material = glass
	var particles := GPUParticles3D.new()
	particles.amount = SHARDS
	particles.lifetime = SHARDS_S
	particles.one_shot = true
	particles.explosiveness = 0.97
	particles.randomness = 0.5
	particles.local_coords = true  # out where the planets are, world coordinates are metres off
	particles.process_material = process
	particles.draw_pass_1 = shard
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pane.get_parent().add_child(particles)
	particles.transform = pane.transform * Transform3D(Basis.IDENTITY, box.get_center())
	particles.finished.connect(particles.queue_free)
	particles.emitting = true
