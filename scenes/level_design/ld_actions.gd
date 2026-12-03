class_name LdActions
extends RefCounted
## SERVER: the builder actions of the level designers' sandbox, once PlayerServer has checked the role and
## that the player stands in the sandbox (LdRules.is_allowed). Every request is an intent: positions are
## bounded to the block and to the player's reach, sizes and colours clamped (LdRules), plans' locks and
## the caps enforced, and only then is anything created, changed or deleted — through the same paths as
## every networked prop (spawn_prop_authoritative, PropSync.server_prop_update, a real free).
##
## Positions travel BLOCK-LOCAL in requests (what the client aims at) and are stored PLAN-LOCAL (the
## volume hangs from its plan, ADR 0005).
##
## A refusal is told to the player (PlayerServer.ld_refuse), with its reason.

const UUID_UTIL = preload("res://addons/uuid/uuid.gd")


## Run builder [param action] for [param player] (its server role: [param role]).
static func run(role: Object, player: Node3D, action: String, data: Dictionary) -> void:
	var sandbox: LdSandbox = LdSandbox.of(player)
	if sandbox == null:
		role.ld_refuse("not_allowed")
		return
	var why: String = ""
	match action:
		"ld_plan_create":
			why = _plan_create(player, sandbox, data)
		"ld_plan_edit":
			why = _plan_edit(player, sandbox, data)
		"ld_plan_delete":
			why = _plan_delete(player, sandbox, data)
		"ld_place":
			why = _place(role, player, sandbox, data)
		"ld_edit":
			why = _edit(role, player, sandbox, data)
		"ld_delete":
			why = _delete(role, player, sandbox, data)
		"ld_edit_many":
			why = _edit_many(role, player, sandbox, data)
		"ld_delete_many":
			why = _delete_many(role, player, sandbox, data)
		"ld_array":
			why = _array(role, player, sandbox, data)
		"ld_undo":
			why = _undo(role, player, sandbox)
		"ld_prefab_save":
			why = _prefab_save(player, sandbox, data)
		"ld_prefab_place":
			why = _prefab_place(role, player, sandbox, data)
		"ld_prefab_delete":
			why = _prefab_delete(player, sandbox, data)
		"ld_prefab_folder":
			why = _prefab_folder(player, sandbox, data)
		"ld_prefab_move":
			why = _prefab_move(sandbox, data)
		"ld_prefab_folder_rename":
			why = _prefab_folder_rename(sandbox, data)
		"ld_prefab_folder_delete":
			why = _prefab_folder_delete(sandbox, data)
		"ld_import":
			why = _import(player, sandbox, data)
		"ld_plan_duplicate":
			why = _plan_duplicate(player, sandbox, data)
		"ld_plan_move":
			why = _plan_move(player, sandbox, data)
		"ld_goto":
			why = _goto(player, sandbox, data)
		"ld_time":
			why = _time(sandbox, data)
		"ld_delete_prop":
			why = _delete_prop(player, sandbox, data)
		"ld_group":
			why = _group(role, player, sandbox, data, true)
		"ld_ungroup":
			why = _group(role, player, sandbox, data, false)
	if why != "":
		print("[LevelDesign] %s: %s refused (%s)" % [player.client_uuid, action, why])
		role.ld_refuse(why)


# ── Plans ────────────────────────────────────────────────────────────────────────────────────────

static func _plan_create(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	if plans_of(sandbox).size() >= LdRules.MAX_PLANS:
		return "too_many"
	var at: Variant = LdRules.block_point(data.get("at"))
	var origin: Vector3 = at if at != null else sandbox.to_local(player.global_position)
	if at == null and LdRules.block_point(origin) == null:
		return "out_of_bounds"
	var label: String = LdRules.clean_label(data.get("label", ""))
	create_plan(player, sandbox, origin, label if label != "" else str(player.name))
	return ""


## Create a plan owned by [param player] at block-local [param origin] (snapped to the metre, on the
## floor), named [param label]; returns its node (built at once on this server).
static func create_plan(player: Node3D, sandbox: LdSandbox, origin: Vector3, label: String) -> LdPlan:
	var uuid: String = UUID_UTIL.v4()
	var at := Vector3(roundf(origin.x), 0.0, roundf(origin.z))
	NetworkOrchestrator.spawn_prop_authoritative({
		"type": LdPlan.TYPE_NAME,
		"uuid": uuid,
		"position": _dict(at),
		"rotation": _dict(Vector3.ZERO),
		"parent_id": sandbox.uuid,
		"scenename": LdPlan.SCENE_PATH,
		"label": label,
		"owner_id": str(player.client_uuid),
		"owner_name": LdRules.clean_label(str(player.name)),
		"locked": false,
		"shown": true,
		"tint": LdPlan.free_tint(plans_of(sandbox).map(func(p: LdPlan) -> int: return p.tint)),
	}, true)
	print("[LevelDesign] %s created plan '%s' (%s) at %s" % [player.client_uuid, label, uuid, at])
	return _find(sandbox, uuid) as LdPlan


static func _plan_edit(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var plan := _find(sandbox, str(data.get("plan", ""))) as LdPlan
	if plan == null:
		return "not_found"
	var me: String = str(player.client_uuid)
	var changes := {}
	if data.has("locked"):
		if not LdRules.may_lock_plan(plan.owner_id, me, player.roles):
			return "locked"
		changes["locked"] = LdRules.flag(data["locked"])
	if data.has("label") or data.has("shown") or data.has("tint"):
		if not LdRules.may_edit_plan(plan.locked, plan.owner_id, me, player.roles):
			return "locked"
		if data.has("label"):
			var label: String = LdRules.clean_label(data["label"])
			if label != "":
				changes["label"] = label
		if data.has("shown"):
			changes["shown"] = LdRules.flag(data["shown"], true)
		if data.has("tint"):
			changes["tint"] = LdPlan.plan_tint(data["tint"])
	if changes.is_empty():
		return ""
	plan.apply_prop_data(changes)
	PropSync.of(plan).server_prop_update(changes)
	return ""


static func _plan_delete(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var plan := _find(sandbox, str(data.get("plan", ""))) as LdPlan
	if plan == null:
		return "not_found"
	if not LdRules.may_edit_plan(plan.locked, plan.owner_id, str(player.client_uuid), player.roles):
		return "locked"
	print("[LevelDesign] %s deleted plan '%s' (%d volumes)" % [player.client_uuid, plan.label, plan.volumes().size()])
	plan.queue_free()  # a real free: the plan and each of its volumes leave Horizon (PropSync)
	return ""


## {plan, offset?}: a copy of the plan beside it (or [param offset] m away, block-local), the caller's,
## with every volume and object, its colour and its circuits.
static func _plan_duplicate(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var plan := _find(sandbox, str(data.get("plan", ""))) as LdPlan
	if plan == null:
		return "not_found"
	if plans_of(sandbox).size() >= LdRules.MAX_PLANS:
		return "too_many"
	var volumes: Array[LdVolume] = plan.volumes()
	if volume_count(sandbox) + volumes.size() > LdRules.MAX_VOLUMES:
		return "too_many"
	var offset: Variant = LdRules._vec(data.get("offset"))
	var shift: Vector3 = Vector3(offset.x, 0.0, offset.z) if offset != null else duplicate_offset(plan.area)
	var origin: Vector3 = plan.position + shift
	if LdRules.block_point(origin) == null:
		return "out_of_bounds"
	var copy: LdPlan = create_plan(player, sandbox, origin, LdRules.clean_label("%s 2" % plan.label))
	if copy == null:
		return "not_found"
	var settings := {"tint": plan.tint, "circuits": plan.circuits.duplicate()}
	copy.apply_prop_data(settings)
	PropSync.of(copy).server_prop_update(settings)
	var groups: Dictionary = {}
	for v in volumes:
		var snap: Dictionary = snapshot(v)
		var at: Vector3 = (snap["pos"] as Vector3) - plan.position + copy.position
		if LdRules.block_point(at) != null:
			spawn_volume(copy, at, regrouped(snap["fields"], groups))
	print("[LevelDesign] %s duplicated plan '%s' (%d volumes)" % [player.client_uuid, plan.label, volumes.size()])
	return ""


## Where a copy of a plan of footprint [param area] (LdPlan.area, plan frame) goes: beside it on +X, its
## width plus 4 m away, to the metre. Pure, for the tests.
static func duplicate_offset(area: Dictionary) -> Vector3:
	var width: float = float(area.get("x1", 5.0)) - float(area.get("x0", -5.0))
	return Vector3(ceilf(maxf(width, 1.0) + 4.0), 0.0, 0.0)


## {plan, to}: the plan and everything in it carried to block-local [param to] (on the floor, to the
## metre) — refused when a volume would leave the block.
static func _plan_move(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var plan := _find(sandbox, str(data.get("plan", ""))) as LdPlan
	if plan == null:
		return "not_found"
	if not LdRules.may_edit_plan(plan.locked, plan.owner_id, str(player.client_uuid), player.roles):
		return "locked"
	var to: Variant = LdRules.block_point(data.get("to"))
	if to == null:
		return "out_of_bounds"
	var origin := Vector3(roundf(to.x), 0.0, roundf(to.z))
	for v in plan.volumes():
		if LdRules.block_point(origin + v.position) == null:
			return "out_of_bounds"
	plan.position = origin
	PropSync.of(plan).server_prop_update({"position": origin})
	return ""


## {batch, label, at?, items: [{pos (from the plan's origin), fields}]}: a scene the level designer read on
## their PC (LdImport) made a plan, in batches — the first one of a batch id creates the plan at [param at]
## (block-local, else where the player stands), the next ones add to it. Each item is clamped as any
## placement; what falls outside the block or the plan is dropped.
static func _import(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var items: Array = LdPrefab.clean_items(data.get("items", []) if data.get("items") is Array else [])
	if items.is_empty():
		return "not_found"
	if volume_count(sandbox) + items.size() > LdRules.MAX_VOLUMES:
		return "too_many"
	var batch: String = "%s:%s" % [player.client_uuid, LdRules.clean_label(data.get("batch", ""))]
	var plan := _find(sandbox, str(_imports.get(batch, ""))) as LdPlan
	if plan == null:
		if plans_of(sandbox).size() >= LdRules.MAX_PLANS:
			return "too_many"
		var at: Variant = LdRules.block_point(data.get("at"))
		var origin: Vector3 = at if at != null else sandbox.to_local(player.global_position)
		if LdRules.block_point(origin) == null:
			return "out_of_bounds"
		var label: String = LdRules.clean_label(data.get("label", ""))
		plan = create_plan(player, sandbox, origin, label if label != "" else str(player.name))
		if plan == null:
			return "not_found"
		_imports[batch] = plan.uuid
	if plan.owner_id != str(player.client_uuid):
		return "locked"
	if plan.volumes().size() + items.size() > LdRules.MAX_VOLUMES_PER_PLAN:
		return "too_many"
	if not _import_groups.has(batch):
		_import_groups[batch] = {}
	for item: Dictionary in items:
		var at: Vector3 = plan.position + (item["pos"] as Vector3)
		if LdRules.block_point(at) != null and LdRules.within_plan(at, plan.position):
			spawn_volume(plan, at, regrouped(item["fields"], _import_groups[batch]))
	return ""


## The plan each import batch fills: "<player>:<batch id>" -> plan uuid.
static var _imports: Dictionary = {}
## The groups each import batch brought in: "<player>:<batch id>" -> {the scene's id: ours} — one scene
## comes in several requests, its groups must stay whole across them.
static var _import_groups: Dictionary = {}


# ── Volumes ──────────────────────────────────────────────────────────────────────────────────────

static func _place(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var at: Variant = LdRules.block_point(data.get("pos"))
	if at == null:
		return "out_of_bounds"
	var pos: Vector3 = at
	if not _within_reach(player, sandbox, pos):
		return "too_far"
	if volume_count(sandbox) >= LdRules.MAX_VOLUMES:
		return "too_many"
	var plan := _plan_for(player, sandbox, str(data.get("plan", "")), pos)
	if plan == null:
		return "not_found"
	var why: String = _can_add_to(player, plan, pos, 1)
	if why != "":
		return why
	var fields: Dictionary = LdRules.volume_fields(data)
	fields.erase("group")  # a group is the server's to give (_group)
	var uuid: String = spawn_volume(plan, pos, fields)
	role.ld_history().push([{"op": "delete", "uuid": uuid}])
	return ""


## Why [param count] volumes cannot be added to [param plan] at block-local [param pos] by [param player],
## or "" when they can: its lock, its radius, its cap.
static func _can_add_to(player: Node3D, plan: LdPlan, pos: Vector3, count: int) -> String:
	if not LdRules.may_edit_plan(plan.locked, plan.owner_id, str(player.client_uuid), player.roles):
		return "locked"
	if not LdRules.within_plan(pos, plan.position):
		return "out_of_plan"
	if plan.volumes().size() + count > LdRules.MAX_VOLUMES_PER_PLAN:
		return "too_many"
	return ""


## Create a volume of [param fields] (LdRules.volume_fields, made safe) in [param plan] at block-local
## [param pos]; returns its uuid ([param uuid] to bring a deleted one back as it was).
static func spawn_volume(plan: LdPlan, pos: Vector3, fields: Dictionary, uuid: String = "") -> String:
	var shape: String = fields.get("shape", LdShapes.BOX)
	var size: Vector3 = fields.get("size", Vector3.ONE)
	var id: String = uuid if uuid != "" else UUID_UTIL.v4()
	var payload := {
		"type": LdVolume.TYPE_NAME,
		"uuid": id,
		"position": _dict(plan.transform.affine_inverse() * pos),
		"rotation": _dict(LdRules.rotation_of(fields)),
		"parent_id": plan.uuid,
		"scenename": LdVolume.SCENE_PATH,
		"shape": shape,
		"size": _dict(size),
		"cut": fields.get("cut", false),
		"tint": fields.get("tint", 0),
		"label": fields.get("label", ""),
		"steps": fields.get("steps", 0),
		"group": fields.get("group", ""),
	}
	if LdShapes.PRESET_SHAPES.has(shape):
		var extra: Dictionary = LdShapes.clamp_extra(shape, size, fields)
		for key in extra:
			payload[key] = extra[key]
	var kind: String = fields.get("kind", "")
	if kind != "":
		payload["kind"] = kind
		payload["item"] = LdItems.clamp_item(kind, fields.get("item", {}))
		if LdItems.SIZES.has(kind) or kind == LdItems.DECOR:
			payload["size"] = _dict(LdItems.size_of(kind, payload["item"], size))
	NetworkOrchestrator.spawn_prop_authoritative(payload, true)
	return id


## Everything that makes [param volume] what it is and where: {uuid, plan (uuid), pos (block-local),
## fields (LdRules.volume_fields' keys, rot_deg included)} — what brings it back, or puts it back as it was.
static func snapshot(volume: LdVolume) -> Dictionary:
	var fields: Dictionary = LdRules.volume_fields(volume.fields())
	fields["shape"] = volume.shape
	fields.erase("yaw_deg")
	fields["rot_deg"] = LdRules.clean_rotation(volume.rotation_degrees)
	return {
		"uuid": volume.uuid, "plan": volume.plan().uuid, "pos": volume.plan().transform * volume.position,
		"fields": fields,
	}


static func _edit(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var undo: Array = []
	var why: String = _edit_one(player, sandbox, data, undo)
	role.ld_history().push(undo)
	return why


## Edit one volume as [param data] asks ({target, pos?, yaw_deg?, size?, tint?, label?...}); what undoes it
## goes to [param undo]. Its group changes only when the server itself asks ([param grouping], _group): a
## client's edit never names one.
static func _edit_one(player: Node3D, sandbox: LdSandbox, data: Dictionary, undo: Array, grouping: bool = false) -> String:
	var volume := _find(sandbox, str(data.get("target", ""))) as LdVolume
	if volume == null or volume.plan() == null:
		return "not_found"
	var plan: LdPlan = volume.plan()
	if not LdRules.may_edit_plan(plan.locked, plan.owner_id, str(player.client_uuid), player.roles):
		return "locked"
	if not _within_reach(player, sandbox, plan.transform * volume.position):
		return "too_far"
	var at: Variant = null
	if data.has("pos"):
		at = LdRules.block_point(data["pos"])
		if at == null:
			return "out_of_bounds"
		if not LdRules.within_plan(at, plan.position):
			return "out_of_plan"
	undo.append({"op": "edit", "uuid": volume.uuid, "before": snapshot(volume)})
	var raw: Dictionary = data.duplicate()
	raw["shape"] = data.get("shape", volume.shape)  # a size alone is clamped for the volume's own shape
	raw["kind"] = volume.kind  # an object stays the kind it is; its settings are clamped for it
	var fields: Dictionary = LdRules.volume_fields(raw)
	if not data.has("shape"):
		fields.erase("shape")
	fields.erase("kind")
	if not data.has("item"):
		fields.erase("item")
	if not grouping:
		fields.erase("group")
	if at != null:
		fields["pos"] = at
	elif fields.has("size"):
		fields["pos"] = keep_foot(plan.transform * volume.position, volume.size, fields["size"])
	apply_to(volume, fields)
	return ""


## A volume resized from [param old_size] to [param new_size] where it stands ([param centre],
## block-local), its foot staying on what it stands on: the height grows upwards, never into the floor.
## Pure, for the tests.
static func keep_foot(centre: Vector3, old_size: Vector3, new_size: Vector3) -> Vector3:
	return centre + Vector3(0.0, (new_size.y - old_size.y) * 0.5, 0.0)


## Put [param fields] (volume_fields' keys, plus "pos": block-local) on [param volume], and tell Horizon.
static func apply_to(volume: LdVolume, fields: Dictionary) -> void:
	var plan: LdPlan = volume.plan()
	var update := {}
	var rest: Dictionary = fields.duplicate()
	if rest.has("pos"):
		volume.position = plan.transform.affine_inverse() * (rest["pos"] as Vector3)
		update["position"] = volume.position
		rest.erase("pos")
	if rest.has("yaw_deg") or rest.has("rot_deg"):
		volume.rotation = LdRules.rotation_of(rest, volume.rotation)
		update["rotation"] = volume.rotation
		rest.erase("yaw_deg")
		rest.erase("rot_deg")
	volume.apply_prop_data(rest)
	for key in rest:
		update[key] = _dict(rest[key]) if rest[key] is Vector3 else rest[key]
	if not update.is_empty():
		PropSync.of(volume).server_prop_update(update)


static func _delete(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var undo: Array = []
	var why: String = _delete_one(player, sandbox, str(data.get("target", "")), undo)
	role.ld_history().push(undo)
	return why


static func _delete_one(player: Node3D, sandbox: LdSandbox, uuid: String, undo: Array) -> String:
	var volume := _find(sandbox, uuid) as LdVolume
	if volume == null or volume.plan() == null:
		return "not_found"
	var plan: LdPlan = volume.plan()
	if not LdRules.may_edit_plan(plan.locked, plan.owner_id, str(player.client_uuid), player.roles):
		return "locked"
	if not _within_reach(player, sandbox, plan.transform * volume.position):
		return "too_far"
	undo.append({"op": "create", "snap": snapshot(volume)})
	volume.queue_free()  # a real free: it leaves Horizon and the persistence (PropSync)
	return ""


# ── Several at once: a selection, a repetition ───────────────────────────────────────────────────

## {targets: [{target, pos?, yaw_deg?, tint?, label?...}]}: every edit of a selection, undone at once.
## A refused one is skipped; the first refusal is told.
static func _edit_many(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var undo: Array = []
	var first_why: String = ""
	for item in _targets(data):
		if item is Dictionary:
			var why: String = _edit_one(player, sandbox, item, undo)
			if first_why == "":
				first_why = why
	role.ld_history().push(undo)
	return first_why


## {targets: [uuid]}: those volumes made one GROUP ([param on]: a new id on each — two at least) or taken
## out of theirs; one undo puts each back in the group it had.
static func _group(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary, on: bool) -> String:
	var targets: Array = _targets(data)
	if on and targets.size() < 2:
		return "not_found"
	var id: String = new_group() if on else ""
	var undo: Array = []
	var first_why: String = ""
	for uuid in targets:
		var why: String = _edit_one(player, sandbox, {"target": str(uuid), "group": id}, undo, true)
		if first_why == "":
			first_why = why
	role.ld_history().push(undo)
	return first_why


## A group id nothing has yet.
static func new_group() -> String:
	return LdRules.clean_group(UUID_UTIL.v4()).substr(0, 10)


## [param fields] with its group, if it has one, replaced by the one [param map] gives it ({old id: new
## id}, filled as it goes): the copies of a group are a group of their own, never one with their originals.
## Pure but for the ids it makes.
static func regrouped(fields: Dictionary, map: Dictionary) -> Dictionary:
	var old: String = str(fields.get("group", ""))
	if old == "":
		return fields
	if not map.has(old):
		map[old] = new_group()
	var out: Dictionary = fields.duplicate()
	out["group"] = map[old]
	return out


## {targets: [uuid]}: a selection deleted, brought back by one undo.
static func _delete_many(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var undo: Array = []
	var first_why: String = ""
	for uuid in _targets(data):
		var why: String = _delete_one(player, sandbox, str(uuid), undo)
		if first_why == "":
			first_why = why
	role.ld_history().push(undo)
	return first_why


## {targets: [uuid], count, step: {x, y, z}}: every target copied [code]count[/code] times, each copy
## [code]step[/code] further (block-local metres) — a row of pillars, a flight of windows. Copies stay in
## their original's plan; the whole repetition is refused when it would pass a cap.
static func _array(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var count: int = clampi(int(data.get("count", 0)) if (data.get("count") is int or data.get("count") is float) else 0,
			0, LdRules.MAX_ARRAY_COUNT)
	var step: Variant = LdRules._vec(data.get("step"))
	if count < 1 or step == null:
		return "out_of_bounds"
	var sources: Array[LdVolume] = []
	for uuid in _targets(data):
		var v := _find(sandbox, str(uuid)) as LdVolume
		if v != null and v.plan() != null:
			sources.append(v)
	if sources.is_empty():
		return "not_found"
	if sources.size() * count > LdRules.MAX_ARRAY_TOTAL or volume_count(sandbox) + sources.size() * count > LdRules.MAX_VOLUMES:
		return "too_many"
	var undo: Array = []
	var groups: Array = []  # per copy, {the originals' group: that copy's}
	for i in count:
		groups.append({})
	for source in sources:
		var snap: Dictionary = snapshot(source)
		var plan: LdPlan = source.plan()
		for i in range(1, count + 1):
			var pos: Vector3 = (snap["pos"] as Vector3) + (step as Vector3) * i
			if LdRules.block_point(pos) == null or _can_add_to(player, plan, pos, 1) != "":
				continue
			undo.append({"op": "delete", "uuid": spawn_volume(plan, pos, regrouped(snap["fields"], groups[i - 1]))})
	role.ld_history().push(undo)
	return "" if not undo.is_empty() else "out_of_plan"


## The player's last request, undone. Operations a plan's lock now forbids are skipped.
static func _undo(role: Object, player: Node3D, sandbox: LdSandbox) -> String:
	var ops: Array = role.ld_history().pop()
	if ops.is_empty():
		return "nothing_to_undo"
	var me: String = str(player.client_uuid)
	ops.reverse()
	for op: Dictionary in ops:
		match str(op.get("op", "")):
			"delete":
				var gone := _find(sandbox, str(op["uuid"])) as LdVolume
				if gone != null and LdRules.may_edit_plan(gone.plan().locked, gone.plan().owner_id, me, player.roles):
					gone.queue_free()
			"create":
				var snap: Dictionary = op["snap"]
				var plan := _find(sandbox, str(snap["plan"])) as LdPlan
				if plan != null and _find(sandbox, str(snap["uuid"])) == null \
						and LdRules.may_edit_plan(plan.locked, plan.owner_id, me, player.roles):
					spawn_volume(plan, snap["pos"], snap["fields"], str(snap["uuid"]))
			"edit":
				var volume := _find(sandbox, str(op["uuid"])) as LdVolume
				if volume != null and LdRules.may_edit_plan(volume.plan().locked, volume.plan().owner_id, me, player.roles):
					var before: Dictionary = op["before"]
					var fields: Dictionary = (before["fields"] as Dictionary).duplicate()
					fields["pos"] = before["pos"]
					apply_to(volume, fields)
	return ""


# ── Prefabs ──────────────────────────────────────────────────────────────────────────────────────

## {targets: [uuid], label}: those volumes saved as a prefab every level designer can put down again.
static func _prefab_save(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	if prefabs_of(sandbox).size() >= LdPrefab.MAX_PREFABS:
		return "too_many"
	var snaps: Array = []
	var boxes: Array = []
	for uuid in _targets(data).slice(0, LdPrefab.MAX_ITEMS):
		var v := _find(sandbox, str(uuid)) as LdVolume
		if v == null or v.plan() == null:
			continue
		snaps.append(snapshot(v))
		boxes.append((v.plan().transform * v.transform) * v.bounds())
	if snaps.is_empty():
		return "not_found"
	var made: Dictionary = LdPrefab.items_from(snaps, boxes)
	var label: String = LdPrefab.clean_path(data.get("label", ""))
	if LdPrefab.leaf_of(label) == "" or label == LdPrefab.folder_of(label):
		label = LdPrefab.join(label, "%s %d" % [str(player.name), prefabs_of(sandbox).size() + 1])
	_spawn_prefab(player, sandbox, label, _json_items(made["items"]))
	print("[LevelDesign] %s saved a prefab of %d volume(s)" % [player.client_uuid, snaps.size()])
	return ""


static func _spawn_prefab(player: Node3D, sandbox: LdSandbox, label: String, items: Array) -> void:
	NetworkOrchestrator.spawn_prop_authoritative({
		"type": LdPrefab.TYPE_NAME,
		"uuid": UUID_UTIL.v4(),
		"position": _dict(Vector3.ZERO),
		"rotation": _dict(Vector3.ZERO),
		"parent_id": sandbox.uuid,
		"scenename": LdPrefab.SCENE_PATH,
		"label": label,
		"owner_id": str(player.client_uuid),
		"owner_name": LdRules.clean_label(str(player.name)),
		"items": items,
	}, true)


# ── The prefab library's folders (shared by every level designer) ────────────────────────────────

## {path}: a folder, kept while empty by its marker (LdPrefab: no items, the path and a final "/").
static func _prefab_folder(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var path: String = LdPrefab.clean_path(data.get("path", ""))
	if path == "" or path.count(LdPrefab.SEP) >= LdPrefab.MAX_DEPTH:
		return "out_of_bounds"
	for p in prefabs_of(sandbox):
		if LdPrefab.is_under(p.label, path):
			return ""  # it is there already (something is filed in it)
	if prefabs_of(sandbox).size() >= LdPrefab.MAX_PREFABS:
		return "too_many"
	_spawn_prefab(player, sandbox, path + LdPrefab.SEP, [])
	return ""


## {prefab, folder}: a prefab filed in another folder ("" = the top), its name kept.
static func _prefab_move(sandbox: LdSandbox, data: Dictionary) -> String:
	var prefab := _find(sandbox, str(data.get("prefab", ""))) as LdPrefab
	if prefab == null or prefab.is_folder():
		return "not_found"
	var folder: String = LdPrefab.clean_path(data.get("folder", ""))
	if folder.count(LdPrefab.SEP) >= LdPrefab.MAX_DEPTH:
		return "out_of_bounds"
	_relabel(prefab, LdPrefab.join(folder, LdPrefab.leaf_of(prefab.label)))
	return ""


## {path, to}: a folder renamed or moved — everything filed in it follows; never into itself.
static func _prefab_folder_rename(sandbox: LdSandbox, data: Dictionary) -> String:
	var from: String = LdPrefab.clean_path(data.get("path", ""))
	var to: String = LdPrefab.clean_path(data.get("to", ""))
	if from == "" or to == "" or to == from or LdPrefab.is_under(to, from):
		return "out_of_bounds"
	for p in prefabs_of(sandbox):
		var label: String = LdPrefab.renamed(p.label, from, to)
		if label != p.label:
			_relabel(p, label)
	return ""


## {path}: an EMPTY folder deleted (its markers); refused while a prefab is still filed in it.
static func _prefab_folder_delete(sandbox: LdSandbox, data: Dictionary) -> String:
	var path: String = LdPrefab.clean_path(data.get("path", ""))
	if path == "":
		return "out_of_bounds"
	var inside: Array[LdPrefab] = prefabs_of(sandbox).filter(func(p: LdPrefab) -> bool: return LdPrefab.is_under(p.label, path))
	if inside.any(func(p: LdPrefab) -> bool: return not p.is_folder()):
		return "not_empty"
	for p in inside:
		p.queue_free()
	return ""


static func _relabel(prefab: LdPrefab, label: String) -> void:
	prefab.apply_prop_data({"label": label})
	PropSync.of(prefab).server_prop_update({"label": prefab.label})


## {prefab, pos, yaw_deg, plan?}: the prefab put down at block-local pos, turned; one undo takes it away.
## What it puts down is ONE GROUP (when it is more than one volume): a prefab is carried and turned whole.
static func _prefab_place(role: Object, player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var prefab := _find(sandbox, str(data.get("prefab", ""))) as LdPrefab
	if prefab == null:
		return "not_found"
	var at: Variant = LdRules.block_point(data.get("pos"))
	if at == null:
		return "out_of_bounds"
	if not _within_reach(player, sandbox, at):
		return "too_far"
	if volume_count(sandbox) + prefab.items.size() > LdRules.MAX_VOLUMES:
		return "too_many"
	var plan := _plan_for(player, sandbox, str(data.get("plan", "")), at)
	if plan == null:
		return "not_found"
	var why: String = _can_add_to(player, plan, at, prefab.items.size())
	if why != "":
		return why
	var yaw: float = float(data["yaw_deg"]) if (data.get("yaw_deg") is float or data.get("yaw_deg") is int) else 0.0
	var undo: Array = []
	var group: String = new_group() if prefab.items.size() > 1 else ""
	for item: Dictionary in LdPrefab.placed(prefab.items, at, yaw):
		if LdRules.block_point(item["pos"]) != null and LdRules.within_plan(item["pos"], plan.position):
			var fields: Dictionary = LdRules.volume_fields(item["fields"])
			fields["group"] = group
			undo.append({"op": "delete", "uuid": spawn_volume(plan, item["pos"], fields)})
	role.ld_history().push(undo)
	return ""


static func _prefab_delete(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var prefab := _find(sandbox, str(data.get("prefab", ""))) as LdPrefab
	if prefab == null:
		return "not_found"
	if not LdRules.may_lock_plan(prefab.owner_id, str(player.client_uuid), player.roles):
		return "locked"  # its author's, or an admin's, to delete
	prefab.queue_free()
	return ""


## The prefabs of [param sandbox].
static func prefabs_of(sandbox: LdSandbox) -> Array[LdPrefab]:
	var out: Array[LdPrefab] = []
	for child in sandbox.get_children():
		if child is LdPrefab and not child.is_queued_for_deletion():
			out.append(child as LdPrefab)
	return out


## Items as JSON carries them (no Vector3).
static func _json_items(items: Array) -> Array:
	var out: Array = []
	for item: Dictionary in items:
		var fields: Dictionary = {}
		for key in item["fields"]:
			var v: Variant = item["fields"][key]
			fields[key] = _dict(v) if v is Vector3 else v
		out.append({"pos": item["pos"], "fields": fields})
	return out


# ── Lights ───────────────────────────────────────────────────────────────────────────────────────

## {target}: anyone presses a wall switch they reach; its circuit goes on or off for the whole plan.
static func switch(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var volume := _find(sandbox, str(data.get("target", ""))) as LdVolume
	if volume == null or volume.kind != LdItems.SWITCH or volume.plan() == null:
		return "not_found"
	var eye: Vector3 = player.interact_ray.global_position if "interact_ray" in player else player.global_position
	if eye.distance_to(volume.global_position) > LdSwitchTarget.USE_RANGE_M + 0.5:
		return "too_far"
	var plan: LdPlan = volume.plan()
	var circuit: String = str(volume.item.get("circuit", "C1"))
	var circuits: Dictionary = plan.circuits.duplicate()
	circuits[circuit] = not plan.circuit_on(circuit)
	plan.apply_prop_data({"circuits": circuits})
	PropSync.of(plan).server_prop_update({"circuits": circuits})
	return ""


## {uuid}: a networked prop of the game (a crate, a truck) standing in the sandbox, deleted — never a
## piece of the sandbox itself (its volumes, plans, prefabs), never one the world protects.
static func _delete_prop(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var node := _find(sandbox, str(data.get("uuid", ""))) as Node3D
	if node == null or node is LdVolume or node is LdPlan or node is LdPrefab or node is LdSandbox or node is Player:
		return "not_found"
	if PropSync.of(node) == null or NetworkOrchestrator.protected_prop_uuids.has(str(data.get("uuid", ""))):
		return "not_found"
	if not _within_reach(player, sandbox, sandbox.to_local(node.global_position)):
		return "too_far"
	node.queue_free()  # a real free: it leaves Horizon and the persistence (PropSync)
	return ""


## {hour}: the sandbox's time of day (0..24), the same for everyone in it.
static func _time(sandbox: LdSandbox, data: Dictionary) -> String:
	var hour: Variant = data.get("hour")
	if not (hour is float or hour is int):
		return "out_of_bounds"
	sandbox.set_hour(float(hour))
	return ""


# ── The map's jump ───────────────────────────────────────────────────────────────────────────────

## {x, z}: the player jumps there in the block — onto the top of what stands there, or the floor.
static func _goto(player: Node3D, sandbox: LdSandbox, data: Dictionary) -> String:
	var x: Variant = data.get("x")
	var z: Variant = data.get("z")
	if not (x is float or x is int) or not (z is float or z is int):
		return "out_of_bounds"
	var at := Vector3(float(x), 0.0, float(z))
	if LdRules.block_point(at) == null:
		return "out_of_bounds"
	at.y = top_at(sandbox, at.x, at.z) + LdSandbox.ARRIVAL.y
	if player.god_mode:
		player.god_mode = false
		player.server_send_properties_to_client({"god_mode": false})
	player.call_deferred("server_teleport_to", sandbox, at)
	return ""


## The height (block-local) of the highest volume top over (x, z), or the floor's 0.
static func top_at(sandbox: LdSandbox, x: float, z: float) -> float:
	var top: float = 0.0
	for plan in plans_of(sandbox):
		if not plan.shown:
			continue
		for v in plan.volumes():
			if v.cut:
				continue
			var box: AABB = (plan.transform * v.transform) * v.bounds()
			if x >= box.position.x and x <= box.end.x and z >= box.position.z and z <= box.end.z:
				top = maxf(top, box.end.y)
	return top


## The list a multi-target request carries, capped.
static func _targets(data: Dictionary) -> Array:
	var raw: Variant = data.get("targets", [])
	return (raw as Array).slice(0, LdRules.MAX_TARGETS) if raw is Array else []


# ── Lookups ──────────────────────────────────────────────────────────────────────────────────────

## The plans of [param sandbox].
static func plans_of(sandbox: LdSandbox) -> Array[LdPlan]:
	var out: Array[LdPlan] = []
	for child in sandbox.get_children():
		if child is LdPlan and not child.is_queued_for_deletion():
			out.append(child as LdPlan)
	return out


## How many volumes [param sandbox] holds, every plan together.
static func volume_count(sandbox: LdSandbox) -> int:
	var n := 0
	for plan in plans_of(sandbox):
		n += plan.volumes().size()
	return n


## The plan a placement goes to: the one the client named; with none named, the player's own plan
## nearest to [param pos] that can hold it — or a new one of theirs, made there.
static func _plan_for(player: Node3D, sandbox: LdSandbox, uuid: String, pos: Vector3) -> LdPlan:
	if uuid != "":
		return _find(sandbox, uuid) as LdPlan
	var me: String = str(player.client_uuid)
	var best: LdPlan = null
	for plan in plans_of(sandbox):
		if plan.owner_id == me and LdRules.within_plan(pos, plan.position) \
				and (best == null or plan.position.distance_to(pos) < best.position.distance_to(pos)):
			best = plan
	if best != null:
		return best
	if plans_of(sandbox).size() >= LdRules.MAX_PLANS:
		return null
	return create_plan(player, sandbox, pos, str(player.name))


## The node of [param uuid], only if it stands in [param sandbox] (a request never reaches elsewhere).
static func _find(sandbox: LdSandbox, uuid: String) -> Node:
	if uuid == "":
		return null
	var server: Node = NetworkOrchestrator.network_agent
	if server == null or not server.has_method("_search_parent_node"):
		return null
	var node: Node = server._search_parent_node(uuid)
	if node == null or node.is_queued_for_deletion() or LdSandbox.of(node) != sandbox:
		return null
	return node


static func _within_reach(player: Node3D, sandbox: LdSandbox, block_pos: Vector3) -> bool:
	return sandbox.to_local(player.global_position).distance_to(block_pos) <= LdRules.REACH_M


static func _dict(v: Vector3) -> Dictionary:
	return {"x": v.x, "y": v.y, "z": v.z}
