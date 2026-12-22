extends GutTest
## The server's fine ground of the massifs (dm_collision.gd): a body waits for the tile under it, not for the chunk alone, and a
## massif whose outline was still downloading when the chunk came is asked again.

const DmCollision := preload("res://scenes/planet/volcano/dm_collision.gd")
const TILE := 256.0


## A massif that covers everything, on a plane that lies on the planet's pole.
class Rock:
	extends DmFineField.Relief
	var downloading := false

	func plane_of(d: Vector3) -> Vector2:
		return Vector2(d.x, d.y) / d.z * data.radius

	func touches(_x: float, _y: float, _size: float, _within := false) -> bool:
		unanswered = unanswered or downloading
		return not downloading

	func origin_of(x: float, y: float) -> Vector3:
		return Vector3(x, y, data.radius)


class Ground:
	extends "res://scenes/planet/volcano/dm_collision.gd"
	var rock: Rock
	var here := true
	var built := 0

	func _reliefs_near(_dir: Vector3, _half: float) -> Array:
		return [rock]

	func _data_here(_rel: RefCounted, _at: Vector2i) -> bool:
		return here

	func _build(entry: Dictionary) -> void:
		built += 1
		var out: Array = entry.shape
		entry.step = Step.BUILDS
		entry.task = PerfTasks.add_task("test", func() -> void:
			var shape := ConcavePolygonShape3D.new()
			shape.set_faces(PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP]))
			out[0] = shape)


var _ground: Ground
var _space: RID
var _nside := 8192
var _ipix := 0
var _dir := Vector3.ZERO


func before_each() -> void:
	var data := PlanetData.new()
	data.radius = 6356000.0
	var root := Node3D.new()
	add_child_autofree(root)
	_space = PhysicsServer3D.space_create()
	_ground = Ground.new(root, data)
	_ground.rock = Rock.new()
	_ground.rock.key = "m_test"
	_ground.rock.zone_key = "test"
	_ground.rock.data = data
	_ipix = HEALPix.vec2pix_nest(_nside, Vector3(0.001, 0.001, 1.0).normalized())
	_dir = HEALPix.pix2vec_nest(_nside, _ipix)


func after_each() -> void:
	_ground.join()
	PhysicsServer3D.free_rid(_space)


func _poll_until(done: Callable) -> void:
	var end := Time.get_ticks_msec() + 5000
	while not done.call() and Time.get_ticks_msec() < end:
		_ground.poll(func() -> RID: return _space)
		await get_tree().physics_frame


func test_a_body_waits_for_the_tile_under_it() -> void:
	_ground.acquire("chunk", _nside, _ipix)
	assert_false(_ground.ready_at("chunk", _dir), "no tile stands yet")
	assert_true(_ground.ready_at("elsewhere", _dir), "a chunk without a massif waits for nothing")
	await _poll_until(func() -> bool: return _ground.ready_at("chunk", _dir))
	assert_true(_ground.ready_at("chunk", _dir), "its tile stands")
	assert_lt(_ground.built, _ground._tiles.size(), "the tile a body waits for is built before the others")


func test_nothing_is_built_before_its_data_is_here() -> void:
	_ground.here = false
	_ground.acquire("chunk", _nside, _ipix)
	for k in 10:
		_ground.poll(func() -> RID: return _space)
	assert_eq(_ground.built, 0)
	_ground.here = true
	await _poll_until(func() -> bool: return _ground.ready_at("chunk", _dir))
	assert_true(_ground.ready_at("chunk", _dir), "built once the data has come")


func test_a_massif_still_downloading_is_asked_again() -> void:
	_ground.rock.downloading = true
	_ground.acquire("chunk", _nside, _ipix)
	assert_eq(_ground._tiles.size(), 0)
	assert_false(_ground.ready_at("chunk", _dir), "nobody knows yet whether a massif stands here")
	_ground.rock.downloading = false
	await _poll_until(func() -> bool: return _ground.ready_at("chunk", _dir))
	assert_gt(_ground._tiles.size(), 0, "its tiles came once its outline did")
	assert_true(_ground.ready_at("chunk", _dir))


func test_a_tile_goes_with_the_last_chunk_that_touches_it() -> void:
	_ground.acquire("one", _nside, _ipix)
	_ground.acquire("two", _nside, _ipix)
	await _poll_until(func() -> bool: return _ground.ready_at("one", _dir))
	_ground.release("one")
	assert_true(_ground.ready_at("two", _dir), "the other chunk still stands on it")
	_ground.release("two")
	await _poll_until(func() -> bool: return _ground._tiles.is_empty())
	assert_eq(_ground._tiles.size(), 0)
	assert_eq(_ground._pending.size(), 0)
