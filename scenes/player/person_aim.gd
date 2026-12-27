extends RefCounted

## CLIENT: the player or NPC under the crosshair, who a line is then said to. They are picked by where they stand
## (CrowdPick, as the crowd's citizens are): nothing is added to the physics. Used by path (no class_name).

## Farthest (m) someone can be spoken to by looking at them: as far as a voice carries.
const REACH_M := SayMessage.RANGE_M
## Where on their body the sight line ends (m above the feet).
const CHEST_M := 1.2


## Every player and NPC this client knows, by uuid.
static func people() -> Dictionary:
	var agent: Node = NetworkOrchestrator.network_agent
	return agent.players_list if agent != null and "players_list" in agent else {}


## Who [param me] looks at through [param camera] among [param people] (players and NPCs), null for nobody or when a
## solid hides them ([param ray]: SightLine.make_ray).
static func aimed(me: Node3D, camera: Camera3D, people: Array, ray: RayCast3D) -> Node3D:
	if camera == null or not camera.is_inside_tree():
		return null
	var bodies: Array[Node3D] = []
	var feet := PackedVector3Array()
	for body: Variant in people:
		if not is_instance_valid(body) or body == me or not (body as Node3D).is_inside_tree():
			continue
		var at: Vector3 = me.to_local((body as Node3D).global_position)
		if at.length() <= REACH_M + 1.0:
			bodies.append(body)
			feet.append(at)
	if bodies.is_empty():
		return null
	var look: Vector3 = (me.global_basis.inverse() * -camera.global_basis.z).normalized()
	var found := CrowdPick.along(me.to_local(camera.global_position), look, REACH_M, feet, PackedByteArray())
	if found < 0:
		return null
	var person := bodies[found]
	var chest: Vector3 = person.global_position + person.global_basis.y * CHEST_M
	return null if SightLine.blocked(ray, camera.global_position, chest, [me, person]) else person
