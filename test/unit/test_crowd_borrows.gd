extends GutTest

const V := "village-1"
var unseen := func(_v: String, _c: int) -> bool: return true
var seen := func(_v: String, _c: int) -> bool: return false


func _table(parleurs: int = 2) -> CrowdBorrows:
	var t := CrowdBorrows.new()
	for i in parleurs:
		t.add_parleur("npc%d" % i)
	return t


func test_a_free_parleur_is_given_and_the_lowest_id_first() -> void:
	var t := _table()
	var r := t.request("alice", V, 5, 0.0)
	assert_true(r["ok"])
	assert_eq(r["npc"], "npc0")
	assert_false(r["joined"])
	assert_eq(t.free_count(), 1)


func test_two_players_two_citizens_two_parleurs() -> void:
	var t := _table()
	assert_eq(t.request("alice", V, 5, 0.0)["npc"], "npc0")
	assert_eq(t.request("bob", V, 6, 0.0)["npc"], "npc1")


func test_no_parleur_left_refuses() -> void:
	var t := _table(1)
	t.request("alice", V, 5, 0.0)
	var r := t.request("bob", V, 6, 0.0)
	assert_false(r["ok"])
	assert_eq(r["why"], "no_parleur")
	assert_false(_table(0).request("bob", V, 6, 0.0)["ok"])


func test_a_player_talks_to_one_citizen_at_a_time() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	var r := t.request("alice", V, 6, 1.0)
	assert_false(r["ok"])
	assert_eq(r["why"], "player_limit")
	assert_true(t.request("alice", V, 5, 1.0)["ok"], "asking again for the same one is fine")


func test_a_second_player_joins_the_same_citizen_without_a_new_parleur() -> void:
	var t := _table()
	var first := t.request("alice", V, 5, 0.0)
	var second := t.request("bob", V, 5, 1.0)
	assert_true(second["ok"])
	assert_true(second["joined"])
	assert_eq(second["npc"], first["npc"])
	assert_eq(t.free_count(), 1)
	assert_eq(t.borrow_of(V, 5)["players"].size(), 2)


func test_the_same_number_in_two_villages_is_two_citizens() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	assert_false(t.request("bob", "village-2", 5, 0.0)["joined"])


func test_idle_talk_ends_and_frees_the_parleur() -> void:
	var t := _table(1)
	t.request("alice", V, 5, 0.0)
	assert_eq(t.tick(CrowdBorrows.IDLE_S - 1.0, seen)["over"].size(), 0)
	t.spoke(V, 5, CrowdBorrows.IDLE_S - 1.0)
	assert_eq(t.tick(CrowdBorrows.IDLE_S + 10.0, seen)["over"].size(), 0, "a word restarts the clock")
	var out := t.tick(CrowdBorrows.IDLE_S * 2.0 + 5.0, seen)
	assert_eq(out["over"].size(), 1)
	assert_eq(t.free_count(), 0, "it walks back")
	t.tick(CrowdBorrows.IDLE_S * 2.0 + 6.0, unseen)
	assert_eq(t.free_count(), 1)
	assert_true(t.request("bob", V, 9, 500.0)["ok"], "the parleur serves again")


func test_a_word_to_one_who_walks_back_starts_the_talk_again() -> void:
	var t := _table(1)
	t.request("alice", V, 5, 0.0)
	t.leave("alice", 1.0)
	var over := 1.0 + CrowdBorrows.GRACE_S
	assert_eq(t.tick(over, seen)["over"].size(), 1)
	assert_true(t.borrow_of_npc("npc0")["ended"])
	t.spoke(V, 5, over + 1.0)
	assert_false(t.borrow_of_npc("npc0")["ended"])
	assert_eq(t.tick(over + CrowdBorrows.GRACE_S, seen)["over"].size(), 0, "a passer-by keeps it")
	assert_eq(t.tick(over + 1.0 + CrowdBorrows.GRACE_S, seen)["over"].size(), 1)


func test_nobody_left_in_the_talk_ends_it_after_a_grace() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	t.spoke(V, 5, 10.0)
	t.leave("alice", 10.0)
	assert_eq(t.tick(10.0 + CrowdBorrows.GRACE_S - 1.0, seen)["over"].size(), 0)
	assert_eq(t.tick(10.0 + CrowdBorrows.GRACE_S + 1.0, seen)["over"].size(), 1)


func test_coming_back_within_the_grace_keeps_the_talk() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	t.leave("alice", 10.0)
	t.request("alice", V, 5, 12.0)
	assert_eq(t.tick(10.0 + CrowdBorrows.GRACE_S + 1.0, seen)["over"].size(), 0)


func test_one_talk_cannot_last_forever() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	var now := 0.0
	while now + 30.0 < CrowdBorrows.MAX_S:
		now += 30.0
		t.spoke(V, 5, now)
		assert_eq(t.tick(now, seen)["over"].size(), 0, "lively talk at %d s" % int(now))
	t.spoke(V, 5, CrowdBorrows.MAX_S)
	assert_eq(t.tick(CrowdBorrows.MAX_S + 1.0, seen)["over"].size(), 1)


func test_the_citizen_stays_hidden_while_watched_then_returns() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	t.tick(CrowdBorrows.IDLE_S + 1.0, seen)
	assert_eq(t.held(V), PackedInt32Array([5]), "handed back but still hidden")
	assert_eq(t.tick(CrowdBorrows.IDLE_S + 5.0, seen)["returned"].size(), 0)
	assert_eq(t.tick(CrowdBorrows.IDLE_S + 6.0, unseen)["returned"].size(), 1)
	assert_eq(t.held(V).size(), 0)


func test_a_watched_citizen_returns_at_last() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	t.tick(CrowdBorrows.IDLE_S + 1.0, seen)
	assert_eq(t.tick(CrowdBorrows.IDLE_S + 1.0 + CrowdBorrows.RETURN_WAIT_S, seen)["returned"].size(), 1)


func test_a_citizen_being_handed_back_cannot_be_asked_for() -> void:
	var t := _table()
	t.request("alice", V, 5, 0.0)
	t.tick(CrowdBorrows.IDLE_S + 1.0, seen)
	var r := t.request("bob", V, 5, CrowdBorrows.IDLE_S + 2.0)
	assert_false(r["ok"])
	assert_eq(r["why"], "ending")


func test_held_ids_are_per_village_sorted_and_survive_the_wire() -> void:
	var t := _table(3)
	t.request("a", V, 17, 0.0)
	t.request("b", V, 3, 0.0)
	t.request("c", "other", 8, 0.0)
	assert_eq(t.held(V), PackedInt32Array([3, 17]))
	assert_eq(t.held_wire(V), "3,17")
	assert_eq(CrowdBorrows.held_from_wire("3,17"), PackedInt32Array([3, 17]))
	assert_eq(CrowdBorrows.held_from_wire("").size(), 0)
	assert_eq(CrowdBorrows.held_from_wire("3,x,5"), PackedInt32Array([3, 5]))


func test_a_parleur_that_leaves_drops_its_borrow() -> void:
	var t := _table(1)
	t.request("alice", V, 5, 0.0)
	t.remove_parleur("npc0")
	assert_eq(t.held(V).size(), 0)
	assert_eq(t.borrow_of_npc("npc0").size(), 0)
