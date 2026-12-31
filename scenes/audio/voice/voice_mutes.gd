class_name VoiceMutes
extends RefCounted
## The players whose voice we do not want to hear: those we silenced with the key while looking at them, kept
## on this machine, and those we blocked in the contacts (service-social), who are silent as long as they are
## blocked. Ours alone: they are told nothing, and go on being heard by the others.

const SECTION: String = "audio"
const KEY: String = "muted_voices"
## Whoever is looked at: within this (m), and this far (degrees) from the middle of the view.
const AIM_M: float = 15.0
const AIM_DEG: float = 12.0
## Height (m) of the middle of a body above its feet.
const CHEST_M: float = 1.2
const PAGE: int = 100

static var _blocked: Dictionary = {}


static func is_muted(player_id: String) -> bool:
	return _blocked.has(player_id) or silenced().has(player_id)


## Those silenced with the key.
static func silenced() -> PackedStringArray:
	return PackedStringArray(SettingsManager.config.get_value(SECTION, KEY, PackedStringArray()))


## Silence [param player_id], or hear them again. True when now silent.
static func toggle(player_id: String) -> bool:
	var ids: PackedStringArray = silenced()
	var at: int = ids.find(player_id)
	if at == -1:
		ids.append(player_id)
	else:
		ids.remove_at(at)
	_store(ids)
	return at == -1


## Hear again all those silenced with the key (the blocked stay so: that is the contacts' to undo).
static func clear() -> void:
	_store(PackedStringArray())


static func _store(ids: PackedStringArray) -> void:
	SettingsManager.config.set_value(SECTION, KEY, ids)
	SettingsManager.save_settings()


static func set_blocked(player_ids: Array) -> void:
	_blocked.clear()
	for id: Variant in player_ids:
		_blocked[str(id)] = true


## Read again who we blocked. What was known stays when the service does not answer.
static func refresh_blocked() -> void:
	var ids: Array = []
	var total: int = 1
	while ids.size() < total:
		var answer: Dictionary = await PlayerServices.blocks_list(PAGE, ids.size())
		if not answer.get("ok", false) or not (answer.get("data") is Dictionary):
			return
		var items: Array = (answer.data as Dictionary).get("items", [])
		for profile: Dictionary in items:
			ids.append(str(profile.get("playerId", "")))
		total = int((answer.data as Dictionary).get("total", 0))
		if items.is_empty():
			break
	set_blocked(ids)


## Which of [param bodies] (id -> Node3D) is looked at from [param eye] along [param gaze]: the nearest to the
## middle of the view, "" for none. [param up]: which way their heads are.
static func aimed(bodies: Dictionary, eye: Vector3, gaze: Vector3, up: Vector3) -> String:
	var best: String = ""
	var least: float = deg_to_rad(AIM_DEG)
	for id: String in bodies:
		var body: Variant = bodies[id]
		if not is_instance_valid(body) or not (body is Node3D) or not (body as Node3D).is_inside_tree():
			continue
		if body.get("is_npc") == true:
			continue  # no voice to silence, and it would hide the player beside it
		var to: Vector3 = (body as Node3D).global_position + up * CHEST_M - eye
		if to.length() > AIM_M:
			continue
		var off: float = gaze.angle_to(to)
		if off < least:
			least = off
			best = id
	return best
