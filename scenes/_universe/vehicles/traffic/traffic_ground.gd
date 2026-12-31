class_name TrafficGround
extends RefCounted

## The height under a wheel, in the village's frame: the ground the crowd stands on (CrowdGround: the planet's heights and the
## roads' thickness, the same on the server and the clients), eased between its spots, a metre apart. Any thread.

var _ground: CrowdGround = null


## [param ground]: null for a village laid flat (a bench).
static func over(ground: CrowdGround) -> TrafficGround:
	var out := TrafficGround.new()
	out._ground = ground
	return out


func height_at(at: Vector3) -> float:
	if _ground == null:
		return 0.0
	var x := at.x / CrowdGround.CELL_M - 0.5
	var z := at.z / CrowdGround.CELL_M - 0.5
	var spots := PackedVector3Array()
	for dz in 2:
		for dx in 2:
			spots.append(Vector3(floorf(x) + dx + 0.5, 0.0, floorf(z) + dz + 0.5) * CrowdGround.CELL_M)
	spots = _ground.stand(spots, PackedByteArray([0, 0, 0, 0]))
	var fx := x - floorf(x)
	return lerpf(lerpf(spots[0].y, spots[1].y, fx), lerpf(spots[2].y, spots[3].y, fx), z - floorf(z))
