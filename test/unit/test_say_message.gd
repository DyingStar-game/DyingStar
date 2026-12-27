extends GutTest
## SayMessage: the one rule for what a player or an NPC may say.

func test_sanitize_trims_and_cleans() -> void:
	assert_eq(SayMessage.sanitize("  salut  "), "salut")
	assert_eq(SayMessage.sanitize("a\nb\tc"), "a b c")

func test_sanitize_does_not_cut() -> void:
	assert_eq(SayMessage.sanitize("x".repeat(500)).length(), 500)

func test_accepts_a_normal_line() -> void:
	assert_eq(SayMessage.check("salut", 10.0, 0), "")

func test_rejects_empty() -> void:
	assert_eq(SayMessage.check(" \n ", 10.0, 0), SayMessage.ERR_EMPTY)

func test_rejects_too_long_instead_of_cutting() -> void:
	assert_eq(SayMessage.check("x".repeat(SayMessage.MAX_LENGTH), 10.0, 0), "")
	assert_eq(SayMessage.check("x".repeat(SayMessage.MAX_LENGTH + 1), 10.0, 0), SayMessage.ERR_TOO_LONG)

func test_rejects_too_fast_for_a_player() -> void:
	assert_eq(SayMessage.check("a", SayMessage.MIN_INTERVAL - 0.1, 0), SayMessage.ERR_TOO_FAST)

func test_rejects_full_queue_for_a_player() -> void:
	assert_eq(SayMessage.check("a", 10.0, SayMessage.MAX_QUEUED), SayMessage.ERR_QUEUE_FULL)

func test_npc_may_burst_but_obeys_the_same_content_rules() -> void:
	assert_eq(SayMessage.check("a", 0.0, SayMessage.MAX_QUEUED, true), "")
	assert_eq(SayMessage.check("a", 0.0, SayMessage.MAX_QUEUED_NPC, true), SayMessage.ERR_QUEUE_FULL)
	assert_eq(SayMessage.check("x".repeat(SayMessage.MAX_LENGTH + 1), 0.0, 0, true), "", "said in several lines")
	assert_eq(SayMessage.check("", 0.0, 0, true), SayMessage.ERR_EMPTY)

func test_every_error_has_a_message_key() -> void:
	for error in [SayMessage.ERR_EMPTY, SayMessage.ERR_TOO_LONG, SayMessage.ERR_TOO_FAST, SayMessage.ERR_QUEUE_FULL]:
		assert_true(SayMessage.message_key(error).begins_with("%%CHAT_SAY_REJECTED_"))


func test_the_language_of_a_line_is_the_primary_subtag_or_nothing() -> void:
	assert_eq(SayMessage.language_of("fr_FR"), "fr")
	assert_eq(SayMessage.language_of("en-US"), "en")
	assert_eq(SayMessage.language_of(" ES "), "es")
	assert_eq(SayMessage.language_of("fil_PH"), "fil")
	assert_eq(SayMessage.language_of(""), "")
	assert_eq(SayMessage.language_of(null), "")
	assert_eq(SayMessage.language_of(42), "")
	assert_eq(SayMessage.language_of("français"), "")
	assert_eq(SayMessage.language_of("x"), "")
	assert_eq(SayMessage.language_of("<script>"), "")


func test_a_long_line_is_cut_between_sentences_or_words_and_loses_nothing() -> void:
	assert_eq(SayMessage.split("Salut."), PackedStringArray(["Salut."]))
	assert_eq(SayMessage.split("Le garage est loin. Prends la route du nord", 24),
			PackedStringArray(["Le garage est loin.", "Prends la route du nord"]))
	assert_eq(SayMessage.split("un deux trois quatre", 10), PackedStringArray(["un deux", "trois", "quatre"]))
	assert_eq(SayMessage.split("x".repeat(25), 10).size(), 3, "an endless word is cut anyway")
	var long := " ".join(range(200).map(func(i: int) -> String: return "mot%d%s" % [i, "." if i % 9 == 0 else ""]))
	var lines := SayMessage.split(long)
	assert_eq(" ".join(lines), long)
	for line: String in lines:
		assert_lte(line.length(), SayMessage.MAX_LENGTH)


func test_speech_has_a_channel_of_its_own_a_step_past_a_voice() -> void:
	var def: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://items_def/player_def.json"))
	for channel: Dictionary in def["channels"]:
		if "conversation" in channel["properties"]:
			assert_eq(float(channel["distance"]), SayMessage.RANGE_M + 2.0)
			for key: String in ["conversation_lang", "conversation_to", "say_rejected"]:
				assert_has(channel["properties"], key)
			assert_does_not_have(channel["properties"], "position")
		if "shout" in channel["properties"]:
			assert_eq(float(channel["distance"]), SayMessage.SHOUT_RANGE_M + 2.0)
			assert_eq(channel["properties"], ["shout", "shout_lang"])
	assert_eq(def["channels"].filter(func(c: Dictionary) -> bool:
		return "shout" in c["properties"] or "conversation" in c["properties"]).size(), 2)
