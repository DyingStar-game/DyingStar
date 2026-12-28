extends GutTest
## The Laws page of the tablet: which village the player reads the laws of, and how a law and an offence read.
##
## Run with:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_laws_panel.gd -gexit

const LAWS_PANEL := preload("res://ui/services/laws_panel.gd")

var _locale: String


func before_each() -> void:
	_locale = TranslationServer.get_locale()
	TranslationServer.set_locale("fr")


func after_each() -> void:
	TranslationServer.set_locale(_locale)


func test_the_page_builds_and_reads_the_village_the_player_is_in() -> void:
	var panel: ServicePanel = LAWS_PANEL.new()
	add_child_autofree(panel)
	assert_not_null(panel._laws)
	assert_not_null(panel._offences)
	var village := Node3D.new()
	var script := GDScript.new()
	script.source_code = "extends Node3D\nvar radius_m := 300\n"
	script.reload()
	village.set_script(script)
	var sync := PropSync.new()
	sync.name = "PropSync"
	sync.uuid = "v1"
	village.add_child(sync)
	add_child_autofree(village)
	assert_eq(LAWS_PANEL.village_at([village], Vector3(299, 0, 0)), "v1")
	assert_eq(LAWS_PANEL.village_at([village], Vector3(301, 0, 0)), "")


func test_a_law_says_what_it_costs() -> void:
	var line := ServiceTypes.law_line({"title": "Dépôt encombré", "graceMinutes": 10.0, "authorizations": ["transporteur"],
			"steps": [[{"type": "fine", "amount": 200.0}, {"type": "standing", "domain": "transport", "points": 5.0}],
			[{"type": "fine", "amount": 500.0}]]})
	assert_eq(line, "Dépôt encombré  ·  200 crédits d'amende · -5 de réputation · davantage en cas de récidive · "
			+ "10 min pour y remédier · sauf avec l'autorisation : transporteur")
	assert_string_contains(ServiceTypes.law_line({"title": "Dégâts", "steps": [[{"type": "fine", "amount": 0.0,
			"per": {"attribute": "cost", "rate": 1.0, "above": 0.0}}]]}), "selon la gravité")
	assert_eq(ServiceTypes.law_line({"title": "Dégâts", "power": {"name": "ARES", "level": "federation"}}), "[ARES] Dégâts")
	assert_eq(ServiceTypes.law_line({"title": "Caisses perdues", "act": "return", "steps": [[{"type": "reward", "amount": 50.0},
			{"type": "praise", "domain": "transport", "points": 1.0}], [{"type": "reward", "amount": 5.0}]]}),
			"Caisses perdues  ·  récompense de 50 crédits · +1 de réputation")


func test_an_offence_says_what_became_of_it() -> void:
	var offence := {"title": "Dépôt encombré", "place": "M0001", "occurredAt": "2026-12-27T20:00:00Z", "dueAt": "2026-12-27T20:10:00Z",
			"status": "settled", "fineDebited": 150.0, "standingLost": {"divers": -1.0}}
	assert_string_ends_with(ServiceTypes.offence_line(offence), "M0001  Dépôt encombré  ·  150 crédits d'amende · -1 de réputation")
	offence.merge({"fineDue": 40.0, "fineDebited": 0.0}, true)
	assert_string_ends_with(ServiceTypes.offence_line(offence), "40 crédits d'amende · 40 crédits impayés · -1 de réputation")
	for status: String in {"open": "à régler avant", "dropped": "réglée à temps", "pardoned": "graciée"}:
		offence.status = status
		assert_string_contains(ServiceTypes.offence_line(offence),
				{"open": "à régler avant", "dropped": "réglée à temps", "pardoned": "graciée"}[status])
