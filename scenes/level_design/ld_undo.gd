class_name LdUndo
extends RefCounted
## SERVER: one level designer's undo history (Ctrl+Z) — their own actions only, in memory, the last
## CAPACITY of them. Each entry is the list of operations that undo one request (a batch — a repetition, a
## multi-deletion — is one entry, undone at once):
##   {op: "delete", uuid}            undoes a placement
##   {op: "create", snap}            undoes a deletion: the volume back, same uuid (LdActions.snapshot)
##   {op: "edit", uuid, before}      undoes an edit: the fields and pose it had (LdActions.snapshot)
## Pure bookkeeping, for the tests; LdActions applies the operations.

const CAPACITY := 50

var _entries: Array = []


## Remember what undoes one request ([param ops]; nothing when empty).
func push(ops: Array) -> void:
	if ops.is_empty():
		return
	_entries.append(ops)
	while _entries.size() > CAPACITY:
		_entries.pop_front()


## The operations that undo the last request, taken off the history; [] when there is none.
func pop() -> Array:
	return _entries.pop_back() if not _entries.is_empty() else []


func size() -> int:
	return _entries.size()
