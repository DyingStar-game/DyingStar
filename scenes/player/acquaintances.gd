extends RefCounted
## CLIENT: whose name we know. Nobody wears their name over their head: one learns it when they say it. Kept by the social
## service, for the next sessions; without it, for this one. Used by path (no class_name).

const CitizenName := preload("res://scenes/_universe/characters/crowd/citizen_name.gd")

## Person ([method id_of], [method citizen_id]) -> name.
static var _known: Dictionary = {}
## The names of the citizens we know (name -> true): one who has become somebody of their own keeps their name.
static var _citizens: Dictionary = {}
static var _asked := false


## Who [param body] is, whatever body they have today: a citizen of a crowd is the same through every NPC that stands for
## them ([param lent], the `lent` property).
static func id_of(body: Node, lent: Dictionary) -> String:
	return str(body.get("client_uuid")) if lent.is_empty() else citizen_id(str(lent.get("v", "")), int(lent.get("c", -1)))


static func citizen_id(village: String, citizen: int) -> String:
	return "citizen:%s:%d" % [village, citizen]


## The name [param body] would give.
static func real_name(body: Node, lent: Dictionary) -> String:
	if lent.is_empty():
		return str(body.name)
	return CitizenName.of(int(lent.get("s", 0)), int(lent.get("c", 0)), str(lent.get("g", "")) == "f")


## What we call [param person]: their name once we know it, else "".
static func name_of(person: String) -> String:
	return str(_known.get(person, ""))


## What we call [param body]. A citizen we met may have become an NPC since (services/npc, settlers.rs): another person to the
## services, the same one to us, by their name.
static func name_for(body: Node, lent: Dictionary) -> String:
	var person := id_of(body, lent)
	if lent.is_empty() and not _known.has(person) and _citizens.has(str(body.name)):
		meet(person, str(body.name))
	return name_of(person)


static func _keep(person: String, name: String) -> void:
	_known[person] = name
	if person.begins_with("citizen:"):
		_citizens[name] = true


## Whether somebody named [param name] gives their name in [param line]: their first name, a word of its own.
static func gives_name(line: String, name: String) -> bool:
	var first := name.get_slice(" ", 0).to_lower()
	if first.length() < 2:
		return false
	var said := line.to_lower()
	var at := said.find(first)
	while at >= 0:
		if not _is_letter(said, at - 1) and not _is_letter(said, at + first.length()):
			return true
		at = said.find(first, at + 1)
	return false


static func _is_letter(text: String, at: int) -> bool:
	return at >= 0 and at < text.length() and (text[at].to_upper() != text[at].to_lower() or text[at].is_valid_int())


## We have just heard who [param person] is. False when we knew.
static func meet(person: String, name: String) -> bool:
	if person == "" or name == "" or _known.get(person, "") == name:
		return false
	_keep(person, name)
	PlayerServices.acquaintance_add(person, name)
	return true


## Ask social, once, for those met in earlier sessions, and for our friends: they need no introduction.
static func recall() -> void:
	if _asked:
		return
	_asked = true
	_remember(await PlayerServices.acquaintances_list(), "person", "name")
	_remember(await PlayerServices.friends_list(100), "playerId", "displayName")


static func _remember(answer: Dictionary, id_key: String, name_key: String) -> void:
	var data: Variant = answer.get("data")
	var items: Variant = data.get("items") if data is Dictionary else data
	if not items is Array:
		return
	for item: Variant in items:
		if item is Dictionary and str(item.get(id_key, "")) != "" and str(item.get(name_key, "")) != "":
			_keep(str(item[id_key]), str(item[name_key]))
