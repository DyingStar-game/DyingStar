extends GutTest
## Who we know: a name is learnt when it is given, and a citizen's is the one the NPC client gives them.

const Acquaintances := preload("res://scenes/player/acquaintances.gd")
const CitizenName := preload("res://scenes/_universe/characters/crowd/citizen_name.gd")


func test_a_citizen_has_the_name_the_npc_client_gives_them() -> void:
	# The same names are held by services/npc (client/citizen.rs, the_names_are_those_the_game_draws).
	assert_eq(CitizenName.of(4242, 17, false), "Luca Moreno")
	assert_eq(CitizenName.of(4242, 17, true), "Sofia Moreno")
	assert_eq(CitizenName.of(-7, 1976, true), "Anya Haddad")
	assert_eq(CitizenName.of(918273645, 14799, false), "Idris Volkov")


func test_a_name_is_given_when_said_as_a_word() -> void:
	assert_true(Acquaintances.gives_name("Moi, c'est Karim. Et toi ?", "Karim Okafor"))
	assert_true(Acquaintances.gives_name("je suis NOÉ", "Noé Park"))
	assert_true(Acquaintances.gives_name("Inesperado... I'm Ines.", "Ines Silva"), "not its first look-alike")
	assert_false(Acquaintances.gives_name("Quelle chenille !", "Chen Zhou"))
	assert_false(Acquaintances.gives_name("Je travaille à la mine.", "Karim Okafor"))
	assert_false(Acquaintances.gives_name("Bonjour.", ""))


func test_a_stranger_is_known_once_met_whoever_stands_for_them() -> void:
	var a: Node = autofree(Node.new())
	a.name = "Parleur A"
	var lent := { "c": 17, "v": "village-x", "s": 4242, "g": "m" }
	var who: String = Acquaintances.id_of(a, lent)
	assert_eq(who, Acquaintances.citizen_id("village-x", 17), "the citizen, not the body")
	assert_eq(Acquaintances.name_of(who), "")
	assert_eq(Acquaintances.real_name(a, lent), CitizenName.of(4242, 17, false), "never « Parleur A »")
	assert_true(Acquaintances.meet(who, "Karim Okafor"))
	assert_false(Acquaintances.meet(who, "Karim Okafor"), "already known")
	assert_eq(Acquaintances.name_of(who), "Karim Okafor")


func test_social_gives_back_who_was_met() -> void:
	Acquaintances._remember({ "ok": true, "data": { "items": [{ "person": "p-1", "name": "Elvis Ledner" }, { "person": "" }] } },
			"person", "name")
	assert_eq(Acquaintances.name_of("p-1"), "Elvis Ledner")
	Acquaintances._remember({ "ok": false, "data": null }, "person", "name")
	assert_eq(Acquaintances.name_of("p-1"), "Elvis Ledner", "no answer forgets nobody")


func test_a_citizen_we_know_who_becomes_an_npc_is_still_known() -> void:
	var npc := Stub.new()
	autofree(npc)
	npc.name = "Rosa Petit"
	npc.client_uuid = "npc-9"
	assert_eq(Acquaintances.name_for(npc, {}), "")
	Acquaintances.meet(Acquaintances.citizen_id("village-x", 88), "Rosa Petit")
	assert_eq(Acquaintances.name_for(npc, {}), "Rosa Petit")
	assert_eq(Acquaintances.name_of("npc-9"), "Rosa Petit")


class Stub:
	extends Node
	var client_uuid := ""
