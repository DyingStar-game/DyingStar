extends RefCounted
## Who holds which stretch of a long buffer: meshes come and go as one walks, the buffer stays.

var _gaps: Array[Vector2i] = []  # from, length; in order, never touching


func _init(room: int) -> void:
	_gaps.append(Vector2i(0, room))


## Where a stretch of [param length] now lies, -1: no gap is long enough.
func take(length: int) -> int:
	for i in _gaps.size():
		var gap := _gaps[i]
		if gap.y < length:
			continue
		if gap.y == length:
			_gaps.remove_at(i)
		else:
			_gaps[i] = Vector2i(gap.x + length, gap.y - length)
		return gap.x
	return -1


func give(from: int, length: int) -> void:
	var i := 0
	while i < _gaps.size() and _gaps[i].x < from:
		i += 1
	_gaps.insert(i, Vector2i(from, length))
	if i + 1 < _gaps.size() and from + length == _gaps[i + 1].x:
		_gaps[i].y += _gaps[i + 1].y
		_gaps.remove_at(i + 1)
	if i > 0 and _gaps[i - 1].x + _gaps[i - 1].y == from:
		_gaps[i - 1].y += _gaps[i].y
		_gaps.remove_at(i)
