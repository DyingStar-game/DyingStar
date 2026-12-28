class_name RepairTarget
extends RefCounted

## What a repair mission sends the player to fix, as the client finds it: a broken machine
## (MachineBreakdown) or a damaged body -- a vehicle, a prop (CharpyBody) -- both named by the objective's
## `machineId` (ARES Infra's repairs, services ADR 0022). The star chart frames it (StarMap.focus_mission_targets)
## and marks it in the breakdown's orange while the player holds the mission, or has just located it (mark).
##
## A broken machine carries its own orange marker (MachineBreakdown.chart_marker), mission or not. A damaged
## body had none: the truck of an ARES Infra repair stayed white on the chart (playtest reports 2026-12-10/18).
## Its own pictogram turns orange (a truck stays a truck); a body without one gets the breakdown's marker.

## Name of the marker hung on a damaged body that has no MapMarker of its own.
const MARKER_NAME := &"RepairMarker"
## Meta on a body's own MapMarker turned orange: its colours before, to give them back.
const WAS_META := &"repair_target_was"

## The machine ids of the repairs the player holds (MissionSites.refresh reads them).
static var _held: Dictionary = {}
## The machine id last located from a mission (a terminal's Locate, before accepting): marked as well, until
## another is located.
static var _located: String = ""
## The markers turned orange or hung now, by instance id, weakly: a vehicle may be freed (streamed out) under
## its marker.
static var _marked: Dictionary = {}


## The loaded node [param machine_id] names: a broken machine's host, else a damaged body of that uuid;
## null when neither is loaded here.
static func host_of(tree: SceneTree, machine_id: String) -> Node3D:
	if machine_id == "" or tree == null:
		return null
	for node: Node in tree.get_nodes_in_group(MachineBreakdown.GROUP):
		var breakdown := node as MachineBreakdown
		if breakdown != null and breakdown.machine_id() == machine_id:
			return breakdown.host()
	return damaged_body(tree, machine_id)


## The damaged body (a vehicle, a prop) of uuid [param machine_id], null when it is not loaded here.
static func damaged_body(tree: SceneTree, machine_id: String) -> Node3D:
	for target: Node3D in CharpyBody.all_in(tree):
		if CharpyBody.uuid_of(target) == machine_id:
			return target
	return null


## The machine ids a mission's [param objectives] send the player to repair, the objectives done left out
## (MissionLocate's reading, its repair targets). Pure.
static func ids_of(mission: Variant, objectives: Variant) -> Array[String]:
	var ids: Array[String] = []
	for target: Dictionary in MissionLocate.targets(mission, objectives):
		var machine := str(target.get("machine", ""))
		if target.get("why") == MissionLocate.WHY_REPAIR and machine != "" and not ids.has(machine):
			ids.append(machine)
	return ids


## The repairs the player holds now: [param ids], machine ids.
static func set_held(ids: Array[String]) -> void:
	_held.clear()
	for id: String in ids:
		_held[id] = true


## Whether the player holds the repair of [param machine_id].
static func is_held(machine_id: String) -> bool:
	return _held.has(machine_id)


## The chart located [param machine_id] for a mission (held or not yet): marked until another is located.
static func set_located(machine_id: String) -> void:
	_located = machine_id


## The machine id last located ("" for none).
static func located() -> String:
	return _located


## Whether [param machine_id] is marked: held, or the one last located.
static func is_marked(machine_id: String) -> bool:
	return machine_id != "" and (_held.has(machine_id) or machine_id == _located)


## CLIENT: every damaged body marked (held for repair, or just located) and loaded here in orange, and the
## others back as they were. Called by the chart before it draws.
static func mark(tree: SceneTree) -> void:
	for key: int in _marked.keys():
		var marker := (_marked[key] as WeakRef).get_ref() as MapMarker
		if marker == null:
			_marked.erase(key)
		elif not is_marked(CharpyBody.uuid_of(marker.get_parent())):
			_marked.erase(key)
			if marker.name == MARKER_NAME:
				marker.queue_free()
			else:
				unpaint(marker)
	var ids: Array = _held.keys()
	if _located != "" and not _held.has(_located):
		ids.append(_located)
	for id: String in ids:
		var body := damaged_body(tree, id)
		if body == null:
			continue
		var marker := own_marker(body)
		if marker != null and _marked.has(marker.get_instance_id()):
			continue  # already orange
		if marker == null:
			marker = MachineBreakdown.chart_marker()
			marker.name = MARKER_NAME
			body.add_child(marker)
		else:
			paint(marker)
		_marked[marker.get_instance_id()] = weakref(marker)


## The MapMarker [param body] carries of its own (a truck's, a ship's), null when none.
static func own_marker(body: Node) -> MapMarker:
	for child: Node in body.get_children():
		var marker := child as MapMarker
		if marker != null and marker.name != MARKER_NAME and not String(marker.name).begins_with(
				String(MachineBreakdown.MARKER_NAME)):
			return marker
	return null


## The vehicle [param node] is part of (a truck's dashboard: the truck), or [param node] itself, when that
## vehicle has a MapMarker of its own; null otherwise. A broken part of a vehicle turns the vehicle orange.
static func marked_vehicle_of(node: Node) -> Node3D:
	var at: Node = node
	while at != null:
		if at is Node3D and at.is_in_group(&"vehicle") and own_marker(at) != null:
			return at as Node3D
		at = at.get_parent()
	return null


## Turn [param marker] the breakdown's orange, over the others, its colours kept to give back. Counted:
## a repair mission and a breakdown may both paint one vehicle, and it stays orange until both are over.
static func paint(marker: MapMarker) -> void:
	if marker.has_meta(WAS_META):
		var was: Array = marker.get_meta(WAS_META)
		was[3] = int(was[3]) + 1
		marker.set_meta(WAS_META, was)
		return
	marker.set_meta(WAS_META, [marker.icon_tint, marker.colour, marker.on_top, 1])
	marker.icon_tint = MachineBreakdown.INK
	marker.colour = Color(MachineBreakdown.INK, marker.colour.a)
	marker.on_top = true


## Undo one [method paint] of [param marker]: its own colours back once nothing paints it any more.
static func unpaint(marker: MapMarker) -> void:
	if not marker.has_meta(WAS_META):
		return
	var was: Array = marker.get_meta(WAS_META)
	if int(was[3]) > 1:
		was[3] = int(was[3]) - 1
		marker.set_meta(WAS_META, was)
		return
	marker.icon_tint = was[0]
	marker.colour = was[1]
	marker.on_top = was[2]
	marker.remove_meta(WAS_META)
