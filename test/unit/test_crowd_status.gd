extends GutTest

## CrowdStatus: who holds which post, and what each is in ARES's order.

const VILLAGE := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
const SEED := 4242
const COUNT := 6000


func test_a_mining_village_is_peopled_as_the_lore_has_it() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var statuses := {}
	var posts := {}
	for c in COUNT:
		var scene := str(places[CrowdStatus.work_of(SEED, c, places)]["scene"])
		var status := CrowdStatus.of(SEED, c, scene)
		statuses[status] = int(statuses.get(status, 0)) + 1
		posts[scene] = int(posts.get(scene, 0)) + 1
	gut.p("%s\n%s" % [statuses, posts])
	assert_gt(float(statuses[CrowdStatus.ITINERANT]) / COUNT, 0.8, "more than eight in ten")
	assert_between(float(statuses[CrowdStatus.GUARD]) / COUNT, 0.014, 0.026, "one for fifty")
	for scene: String in CrowdStatus.POSTS:
		assert_gt(int(posts.get(scene, 0)), 0, "%s has its people" % scene)


func test_the_same_citizen_is_the_same_everywhere_and_a_village_with_nothing_has_no_work() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	for c in 50:
		assert_eq(CrowdPlan.profile(SEED, c, places).work, CrowdStatus.work_of(SEED, c, places), "their day goes where they work")
	assert_eq(CrowdStatus.work_of(SEED, 1, []), -1)
	assert_eq(CrowdStatus.of(SEED, 1, "guard_post"), CrowdStatus.GUARD)


func test_the_simulator_says_how_many_refugees_there_are_and_they_take_nobodys_place() -> void:
	var many := CrowdStatus.shares_from({ "refugee": 0.4, "worker": 0.03, "foreman": 0.03 })
	var refugees := 0
	for c in 2000:
		var before := CrowdStatus.of(SEED, c, "mine_site")
		var after := CrowdStatus.of(SEED, c, "mine_site", many)
		refugees += int(after == CrowdStatus.REFUGEE)
		if before != after:
			assert_eq([before, after], [CrowdStatus.ITINERANT, CrowdStatus.REFUGEE])
	assert_between(refugees, 700, 900)
	assert_eq(CrowdStatus.shares_from(null), CrowdStatus.AT_PRODUCTION, "a simulator that does not say")
	var facts := { "villageId": "v", "identitySeed": "s", "crowd": 3, "revision": 0, "statuses": { "refugee": 0.4 } }
	assert_eq(CrowdSnapshot.from_facts(facts).statuses, { "refugee": 0.4, "worker": 0.0, "foreman": 0.0 })


func test_the_staff_of_the_mine_are_those_who_work_there() -> void:
	var places := CrowdPlaces.of_scene(VILLAGE)
	var staff := CrowdStatus.staff_of(SEED, 500, places, "mine_")
	assert_gt(staff.size(), 50)
	for c in staff:
		assert_true(str(places[CrowdStatus.work_of(SEED, c, places)]["scene"]).begins_with("mine_"))
	assert_eq(CrowdStatus.staff_of(SEED, 500, [], "mine_").size(), 0)
