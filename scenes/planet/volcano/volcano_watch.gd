extends RefCounted
## CLIENT: ranks the volcanoes by their distance to the camera a few times a second, and wakes the ones to draw
## and hear. The others do nothing at all: a planet's approach holds 50-90 volcanoes, of which VolcanoPlume.MAX_FULL
## are drawn and VolcanoSound.VOICES heard, and each of them measured itself against all the others every frame
## (volcano_plume 8.5 ms + volcano_sound 3 ms a frame of the intro trip, 2026-12-16).
##
## One way only: this wakes a plume ([method VolcanoPlume.wake], which wakes its sound); each puts itself back to
## rest once nothing of it moves any more (a smoke update to join, a sound or a shake that dies away).
##
## No class_name: VolcanoPlume preloads it by path.

## Seconds between two rankings: a volcano that comes nearer than another one starts at most this late.
const SCAN_S := 0.2

static var _tree: SceneTree = null
static var _next_usec: int = 0


## [param plume] enters the tree (VolcanoPlume._alive holds it already): ranked before its first frame.
static func joined(plume: VolcanoPlume) -> void:
	_next_usec = 0
	if _tree == null:
		_tree = plume.get_tree()
		_tree.process_frame.connect(_tick)


## A plume left the tree: the ones behind it move up, the last one stops the ranking.
static func left() -> void:
	_next_usec = 0
	if _tree != null and VolcanoPlume._alive.is_empty():
		_tree.process_frame.disconnect(_tick)
		_tree = null


static func _tick() -> void:
	var now: int = Time.get_ticks_usec()
	if now < _next_usec:
		return
	_next_usec = now + int(SCAN_S * 1e6)
	var tok: int = ClientPerf.scope_begin()
	rank_all()
	ClientPerf.scope_end("volcano:watch", tok)


## Measures and ranks every plume (0 = the nearest), and wakes the ones to draw.
static func rank_all() -> void:
	var distances := PackedFloat64Array()
	for plume: VolcanoPlume in VolcanoPlume._alive:
		var viewport := plume.get_viewport()
		var cam: Camera3D = viewport.get_camera_3d() if viewport != null else null
		plume._dist = plume.global_position.distance_to(cam.global_position) if cam != null else INF
		distances.append(plume._dist)
	distances.sort()
	for plume: VolcanoPlume in VolcanoPlume._alive:
		plume.rank = distances.bsearch(plume._dist)
		var was_drawn: bool = plume.drawn
		plume.drawn = plume.rank < VolcanoPlume.MAX_FULL and plume._dist < VolcanoPlume.MAX_VIEW_M
		if plume.drawn and not was_drawn:
			plume.wake()
