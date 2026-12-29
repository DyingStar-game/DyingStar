extends GutTest
## The corporation treasury's payroll, as the DataPad shows it (ServiceTypes, CorporationsPanel).
##
## Playtest report 2026-12-19: "Run payroll" answered "Payroll done." while nobody was paid, and the role
## of a salary was free text the service only takes as leader / treasurer / member.


func test_a_payroll_says_how_many_were_paid_and_how_much() -> void:
	var line: String = ServiceTypes.payroll_summary({"paid": [{"playerId": "a"}, {"playerId": "b"}], "total": 150})
	assert_true(line.contains("2"), "the members paid: %s" % line)
	assert_true(line.contains("150"), "the credits paid out: %s" % line)
	assert_false(line.contains("%d"), "no placeholder left: %s" % line)


func test_an_older_answer_without_figures_keeps_the_plain_line() -> void:
	assert_eq(ServiceTypes.payroll_summary({}), TranslationServer.translate("%%SVC_MSG_PAYROLL_DONE"))


func test_the_roles_offered_are_the_three_the_treasury_takes() -> void:
	assert_eq(ServiceTypes.CORP_ROLE_KEYS.keys(), ["leader", "treasurer", "member"])
	for role: String in ServiceTypes.CORP_ROLE_KEYS:
		assert_false(ServiceTypes.corporation_role_label(role).begins_with("%%"), "%s has a translated name" % role)
