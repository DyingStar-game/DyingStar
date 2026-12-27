extends GutTest
## What people around us say stays up long enough to be read (SubtitleQueue, Subtitles).


func _texts(q: SubtitleQueue) -> Array:
	return q.entries.map(func(e: SubtitleQueue.Entry) -> String: return e.text())


func test_a_line_stays_the_time_to_read_it() -> void:
	var q := SubtitleQueue.new()
	q.say("a", "Karl", "Oui.", true, 10.0)
	assert_false(q.tick(11.9))
	assert_true(q.tick(12.1), "a word: the shortest time")
	assert_eq(q.entries.size(), 0)
	q.say("a", "Karl", "x".repeat(120), true, 20.0)
	q.tick(29.0)
	assert_eq(q.entries.size(), 1, "a full line is still up nine seconds later")
	q.tick(29.3)
	assert_eq(q.entries.size(), 0)


func test_a_long_answer_cut_in_lines_reads_on() -> void:
	var q := SubtitleQueue.new()
	q.say("a", "Karl", "Le dépôt est derrière la mairie,", true, 0.0)
	q.say("a", "Karl", "juste après la grande antenne.", true, 0.5)
	assert_eq(_texts(q), ["Le dépôt est derrière la mairie, juste après la grande antenne."])
	q.tick(3.5)
	assert_eq(_texts(q), ["juste après la grande antenne."], "the first part goes first")
	q.tick(5.0)
	assert_eq(q.entries.size(), 1, "the second has its own time to be read")
	q.tick(6.0)
	assert_eq(q.entries.size(), 0)


func test_the_same_line_replicated_twice_is_shown_once() -> void:
	var q := SubtitleQueue.new()
	q.say("a", "Karl", "Bonjour.", false, 0.0)
	q.say("a", "Karl", "Bonjour.", false, 0.1)
	assert_eq(_texts(q), ["Bonjour."])


func test_a_passer_by_never_takes_the_place_of_who_talks_to_us() -> void:
	var q := SubtitleQueue.new()
	q.say("a", "A", "un", true, 0.0)
	q.say("b", "B", "deux", false, 0.1)
	q.say("c", "C", "trois", false, 0.2)
	q.say("d", "D", "quatre", false, 0.3)
	assert_eq(_texts(q), ["un", "trois", "quatre"], "the oldest overheard gave way")
	q.say("c", "C", "cinq", true, 0.4)
	q.say("d", "D", "six", true, 0.4)
	q.say("e", "E", "sept", false, 0.5)
	assert_eq(_texts(q), ["un", "cinq", "six"], "all talk to us: no room for a passer-by")


func test_an_arrow_points_to_a_speaker_out_of_view() -> void:
	var eye := Transform3D.IDENTITY  # looking to -Z
	assert_eq(Subtitles.side_of(eye, 75.0, 16.0 / 9.0, Vector3(0.5, 0, -4)), 0)
	assert_eq(Subtitles.side_of(eye, 75.0, 16.0 / 9.0, Vector3(4, 0, 1)), 1)
	assert_eq(Subtitles.side_of(eye, 75.0, 16.0 / 9.0, Vector3(-8, 0, -1)), -1)
	assert_ne(Subtitles.side_of(eye, 75.0, 16.0 / 9.0, Vector3(0.1, 0, 3)), 0, "right behind")


func test_what_is_typed_is_never_markup() -> void:
	assert_eq(Subtitles._plain("[b]oui[/b]"), "[lb]b]oui[lb]/b]")
	var subtitles := Subtitles.new()
	add_child_autofree(subtitles)
	var body := Node3D.new()
	add_child_autofree(body)
	subtitles.say(body, "Karl", "[url=x]clic[/url]", true)
	var label: RichTextLabel = subtitles._rows.values()[0]["label"]
	assert_true(label.get_parsed_text().contains("[url=x]clic[/url]"))
	assert_true(subtitles.is_speaking(body))


func test_an_answer_is_awaited_then_takes_its_place() -> void:
	var q := SubtitleQueue.new()
	q.expect("a", "Karl", 0.0)
	assert_eq(_texts(q), [SubtitleQueue.THINKING])
	q.say("a", "Karl", "Derrière la mairie.", true, 1.0)
	assert_eq(_texts(q), ["Derrière la mairie."])
	q.expect("a", "Karl", 1.5)
	assert_eq(_texts(q), ["Derrière la mairie."], "still being read")
	q.expect("b", "Lena", 5.0)
	q.tick(5.0 + SubtitleQueue.THINKING_S)
	assert_eq(_texts(q), [], "no answer: gone")


func test_the_line_to_somebody_names_them_and_keeps_refused_words() -> void:
	var line := TalkLine.new()
	add_child_autofree(line)
	watch_signals(line)
	line.open("Karl")
	assert_true(line.visible)
	assert_true(line._who.text.contains("Karl"))
	line.field.text_submitted.emit("   ")
	assert_signal_not_emitted(line, "submitted")
	line.field.text = "Bonjour"
	line.field.text_submitted.emit("Bonjour")
	assert_signal_emitted_with_parameters(line, "submitted", ["Bonjour"])
	line.refuse("trop vite")
	assert_eq(line.field.text, "Bonjour")
	assert_eq(line._hint.text, "trop vite")
	line.close()
	assert_false(line.visible)


func test_the_background_hugs_a_short_line_and_evens_a_long_one() -> void:
	var short := Subtitles.fitting_width("", "Denise", "  Bonjour.", 22, 600.0)
	assert_between(short, 100.0, 250.0)
	assert_gt(Subtitles.fitting_width("◀  ", "Denise", "  Bonjour.", 22, 600.0), short, "the arrow takes its room only when shown")
	var words := "  Je crois que le dépôt de marchandises est à 217 m au nord-est."
	var even := Subtitles.fitting_width("", "Christian Magnier", words, 22, 600.0)
	assert_lt(even, 520.0, "two even lines, not a full one and a lone word")
	assert_gt(even, 350.0)


func test_the_label_keeps_a_measured_line_whole() -> void:
	var subs: Subtitles = add_child_autofree(Subtitles.new())
	var body: Node3D = add_child_autofree(Node3D.new())
	subs.say(body, "Denise Cisse", "Je t'accompagne au dépôt.", true)
	await wait_process_frames(3)
	var label: RichTextLabel = subs._rows.values()[0]["label"]
	assert_eq(label.get_line_count(), 1)
	assert_lt(label.size.x - label.get_content_width(), 12.0, "no empty band beside the words")
	var tall := label.size.y
	subs.say(body, "Denise Cisse", "Je crois que le dépôt de marchandises est à 217 m au nord-est, derrière le grand hangar jaune.", true)
	await wait_process_frames(3)
	assert_gt(label.size.y, tall)
	assert_lt(label.get_line_count(), 4)


func test_a_name_just_given_takes_the_strangers_place() -> void:
	var subs: Subtitles = add_child_autofree(Subtitles.new())
	var body: Node3D = add_child_autofree(Node3D.new())
	subs.say(body, "Inconnu", "Je m'appelle Karim.", true)
	subs.reveal(body, "Karim Okafor")
	assert_string_contains(subs._rows.values()[0]["bbcode"], "Inconnu")
	await wait_seconds(Subtitles.REVEAL_AFTER_S + 0.2)
	assert_string_contains(subs._rows.values()[0]["bbcode"], "Karim Okafor")
