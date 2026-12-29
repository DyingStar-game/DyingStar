extends GutTest
## Suite GUT pour [StreamChannel] — la poignée de main de version.
##
## Client et serveur ne négocient rien : ils résolvent le même nom de canal, lisent le
## même manifeste et obtiennent les mêmes versions par construction. Ce qui doit tenir :
##
##   1. Un manifeste fixe la version de TOUS les corps en une fois — une promotion en
##      cours de partie ne peut pas livrer tarsis_3 dans une version et sa lune dans une
##      autre.
##   2. Un canal absent retombe sur le pointeur par corps au lieu de casser.
##   3. Un nom de canal inconnu est une faute de frappe, pas un canal.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd \
##     -gtest=res://test/unit/test_stream_channel.gd -gexit


func before_each() -> void:
	StreamChannel.reset()


func after_all() -> void:
	StreamChannel.reset()


func _manifest(planets: Dictionary) -> Callable:
	var body := JSON.stringify({"channel": "dev", "planets": planets}).to_utf8_buffer()
	return func(url: String) -> Array:
		return [200, body] if url.ends_with(".json") else [404, PackedByteArray()]


func test_the_ladder_goes_from_unstable_to_prod() -> void:
	assert_eq(StreamChannel.CHANNELS, ["unstable", "dev", "preprod", "prod"])


func test_one_manifest_fixes_every_body_at_once() -> void:
	# La propriété qui fait la garantie : les dix-neuf corps viennent du MÊME manifeste,
	# donc une promotion en cours de partie ne peut pas les désynchroniser entre eux.
	var got := StreamChannel.resolve("http://h", _manifest({
		"tarsis_1": {"data_version": "a", "tile_res": 32},
		"tarsis_3": {"data_version": "b", "tile_res": 32},
	}))
	assert_eq(got.size(), 2)
	assert_eq(StreamChannel.entry_for("tarsis_3").get("data_version"), "b")
	assert_eq(StreamChannel.entry_for("tarsis_1").get("data_version"), "a")


func test_the_manifest_is_fetched_once_for_the_whole_process() -> void:
	# Dix-neuf corps, une requête — et surtout une seule lecture, donc une seule version
	# du monde même si le manifeste change pendant la partie.
	var calls := [0]
	var body := JSON.stringify({"planets": {"p": {"data_version": "a"}}}).to_utf8_buffer()
	var fetch := func(_url: String) -> Array:
		calls[0] += 1
		return [200, body]
	for _i in 5:
		StreamChannel.resolve("http://h", fetch)
	assert_eq(calls[0], 1, "une seule requête pour tout le processus")


func test_a_body_absent_from_the_channel_is_not_an_error() -> void:
	# Normal : un corps peut n'avoir jamais été promu jusqu'à ce cran.
	StreamChannel.resolve("http://h", _manifest({"tarsis_1": {"data_version": "a"}}))
	assert_eq(StreamChannel.entry_for("tarsis_3"), {})


func test_no_channel_served_falls_back_instead_of_breaking() -> void:
	# Le repli sur latest.json est le comportement d'avant les canaux : un service qui
	# n'en sert pas doit continuer de fonctionner.
	var got := StreamChannel.resolve("http://h", func(_u: String) -> Array:
		return [404, PackedByteArray()])
	assert_eq(got, {})


func test_a_corrupt_manifest_falls_back_too() -> void:
	# Une page d'erreur servie en 200 ne doit pas passer pour un manifeste.
	assert_eq(StreamChannel.resolve("http://h", func(_u: String) -> Array:
		return [200, "<html>oops</html>".to_utf8_buffer()]), {})


func test_an_unknown_channel_name_is_a_typo_not_a_channel() -> void:
	# Servir un manifeste inexistant en silence priverait la planète de tout terrain sans
	# que rien ne désigne la cause.
	assert_eq(StreamChannel._valid("prod"), "prod")
	assert_eq(StreamChannel._valid("preprd"), StreamChannel.DEFAULT_CHANNEL)
	assert_eq(StreamChannel._valid(""), StreamChannel.DEFAULT_CHANNEL)


func test_the_url_names_the_channel() -> void:
	assert_eq(StreamChannel.url("http://h/dist/", "preprod"),
			"http://h/dist/channels/preprod.json")


func test_the_fingerprint_separates_two_different_worlds() -> void:
	# C'est le seul écart que les canaux ne peuvent pas empêcher — deux processus sur des
	# canaux différents — et la ligne doit le rendre visible dans deux journaux.
	StreamChannel.resolve("http://h", _manifest({"p": {"data_version": "a"}}))
	var a := StreamChannel.fingerprint()
	StreamChannel.reset()
	StreamChannel.resolve("http://h2", _manifest({"p": {"data_version": "b"}}))
	assert_ne(a, StreamChannel.fingerprint(), "une version différente doit se voir")


func test_the_fingerprint_is_stable_for_the_same_world() -> void:
	StreamChannel.resolve("http://h", _manifest({"a": {"data_version": "1"},
			"b": {"data_version": "2"}}))
	var first := StreamChannel.fingerprint()
	StreamChannel.reset()
	# Même contenu, ordre d'insertion inverse : l'empreinte ne doit pas en dépendre.
	StreamChannel.resolve("http://h", _manifest({"b": {"data_version": "2"},
			"a": {"data_version": "1"}}))
	assert_eq(first, StreamChannel.fingerprint())


func test_an_empty_world_says_so_rather_than_hashing_nothing() -> void:
	StreamChannel.resolve("http://h", func(_u: String) -> Array:
		return [404, PackedByteArray()])
	assert_string_contains(StreamChannel.fingerprint(), "vide")


## Two bodies opened at once (the main thread's tarsis_3, a worker's tarsis_3.lines) resolved
## together, each writing the manifest while the other read it: the client died (2026-12-15).
## The second must wait for the first's manifest, not fetch and write its own.
func test_two_threads_resolving_at_once_fetch_the_manifest_once() -> void:
	var calls := [0]
	var body := JSON.stringify({"planets": {"tarsis_3": {"data_version": "a"},
			"tarsis_3.lines": {"data_version": "b"}}}).to_utf8_buffer()
	var fetch := func(_url: String) -> Array:
		calls[0] += 1
		OS.delay_msec(50)
		return [200, body]
	var got: Array = [{}, {}]
	var threads: Array[Thread] = []
	for i in 2:
		var t := Thread.new()
		t.start(func() -> void:
			got[i] = StreamChannel.resolve("http://h", fetch)
			StreamChannel.fingerprint())
		threads.append(t)
	for t in threads:
		t.wait_to_finish()
	assert_eq(calls[0], 1, "the second caller must take the first's manifest")
	assert_eq(got[0].get("tarsis_3.lines", {}).get("data_version"), "b")
	assert_eq(got[1].get("tarsis_3.lines", {}).get("data_version"), "b")


func test_two_tile_services_live_side_by_side() -> void:
	# A body with a tile override reads another service than the rest of the process: each service
	# keeps its manifest, and a body is described by the one it was resolved on.
	var calls := {}
	var serve := func(base: String, planets: Dictionary) -> Callable:
		var body := JSON.stringify({"planets": planets}).to_utf8_buffer()
		return func(u: String) -> Array:
			calls[base] = int(calls.get(base, 0)) + 1
			return [200, body] if u.begins_with(base) else [404, PackedByteArray()]
	var local: Callable = serve.call("http://local", {"alpha": {"data_version": "L"}})
	var team: Callable = serve.call("http://team", {"alpha": {"data_version": "T"},
			"beta": {"data_version": "B"}})
	assert_eq(StreamChannel.resolve("http://local", local, "alpha").size(), 1)
	assert_eq(StreamChannel.resolve("http://team", team, "beta").size(), 2)
	for _i in 3:
		StreamChannel.resolve("http://local", local, "alpha")
		StreamChannel.resolve("http://team", team, "beta")
	assert_eq(calls, {"http://local": 1, "http://team": 1}, "one request per service")
	assert_eq(StreamChannel.entry_for("alpha").get("data_version"), "L")
	assert_eq(StreamChannel.entry_for("beta").get("data_version"), "B")
	assert_ne(StreamChannel.fingerprint("alpha"), StreamChannel.fingerprint("beta"))
	assert_string_contains(StreamChannel.fingerprint("beta"), "corps=2")


func test_the_version_served_is_known_once_a_manifest_was_read() -> void:
	assert_eq(StreamChannel.version_of("beta"), "", "nothing read, and nothing asked")
	StreamChannel.resolve("http://h", _manifest({"alpha": {"data_version": "a"}, "beta": {"data_version": "b"}}), "alpha")
	assert_eq(StreamChannel.version_of("beta"), "b", "one manifest tells every body's")
	assert_eq(StreamChannel.version_of("gamma"), "", "not published on this channel")


func test_an_override_is_looked_up_by_the_base_body_name() -> void:
	var cfg := ConfigFile.new()
	assert_eq(cfg.parse('[tarsis_4]\ntiles_url="http://127.0.0.1:8085"\nchannel="unstable"\n'
			+ '[tarsis_5]\nchannel=" "\n[tarsis_6]\nchannel="prod"\n'), OK)
	var table := StreamChannel.parse_overrides(cfg)
	assert_eq(table.keys(), ["tarsis_4", "tarsis_6"], "a section with blank keys only is dropped")
	var want := {"tiles_url": "http://127.0.0.1:8085", "channel": "unstable"}
	for body: String in ["tarsis_4", "tarsis_4.mod", "tarsis_4.lines"]:
		assert_eq(StreamChannel.lookup(body, table), want, body)
	assert_eq(StreamChannel.lookup("tarsis_6", table), {"channel": "prod"})
	assert_eq(StreamChannel.lookup("tarsis_3", table), {})
	assert_eq(StreamChannel.lookup("tarsis_3", {}), {})


func test_no_body_has_no_override() -> void:
	assert_eq(StreamChannel.override_for(""), {})
