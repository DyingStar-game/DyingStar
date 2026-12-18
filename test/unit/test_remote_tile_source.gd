extends GutTest
## Suite GUT pour [RemoteTileSource] — la moitié CLIENTE du format publié en phase 2.
##
## Un désaccord entre ce que tools/planettech/publish/publish_tiles.py écrit et ce que cette classe lit ne
## lèverait aucune erreur : il rendrait du terrain faux. Les vecteurs de référence
## ci-dessous ont donc été PRODUITS PAR LE PUBLIEUR Python et figés ici — c'est ce qui
## vérifie l'accord entre les deux langages sans avoir besoin d'un serveur.
##
## Le transport est injectable ([member RemoteTileSource.fetcher]), donc toute la logique
## — URL, enveloppe, présence, cache, purge — se teste hors réseau.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd \
##     -gtest=res://test/unit/test_remote_tile_source.gd -gexit

const CACHE := "user://test_rts/"

## Produits par tools/planettech/publish/publish_tiles.py : tile_blob(bytes(range(16)), compress=True).
## Incompressible, donc stockée telle quelle (flags=0).
const GOLDEN_PLAIN := [68, 83, 84, 76, 136, 226, 206, 206, 0, 0, 0, 0,
		0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
## tile_blob(b"\x2a\x00" * 24, compress=True) : deflatée (flags=1), 48 o -> 13 o.
const GOLDEN_DEFLATED := [68, 83, 84, 76, 106, 79, 61, 27, 1, 0, 0, 0,
		120, 156, 211, 98, 208, 34, 9, 2, 0, 98, 160, 3, 241]

var _served: Dictionary = {}
## Nombre d'appels par URL : ce que l'on vérifie ici, c'est souvent qu'une requête N'A PAS
## été émise, ce qu'aucun état de la source ne dit.
var _hits: Dictionary = {}
## Code rendu pour une URL non servie. 404 = définitif, 0 = injoignable ; la source ne
## doit pas traiter les deux pareil.
var _miss_code: int = 404


func _bytes(a: Array) -> PackedByteArray:
	var b := PackedByteArray()
	for v in a:
		b.append(int(v))
	return b


func before_each() -> void:
	_served.clear()
	_hits.clear()
	_miss_code = 404
	RemoteTileSource._remove_tree(CACHE)


func after_all() -> void:
	RemoteTileSource._remove_tree(CACHE)
	RemoteTileSource._remove_tree(FLOOR_DIR)


func _fake_fetch(url: String) -> Array:
	_hits[url] = int(_hits.get(url, 0)) + 1
	if _served.has(url):
		return [200, _served[url]]
	return [_miss_code, PackedByteArray()]


func _source() -> RemoteTileSource:
	var s := RemoteTileSource.new()
	s.cache_root = CACHE
	s.fetcher = _fake_fetch
	return s


# ===================================================================
# 1. Enveloppe — l'accord avec le publieur Python
# ===================================================================

func test_decodes_an_uncompressed_blob_from_the_python_publisher() -> void:
	var out := RemoteTileSource.decode_envelope(_bytes(GOLDEN_PLAIN))
	assert_eq(out.size(), 16, "16 octets de charge utile")
	for i in 16:
		assert_eq(out[i], i, "octet %d" % i)


func test_decodes_a_deflated_blob_from_the_python_publisher() -> void:
	# Le cas qui compte : le deflate de zlib doit être lisible par
	# PackedByteArray.decompress_dynamic(). Deux implémentations différentes.
	var out := RemoteTileSource.decode_envelope(_bytes(GOLDEN_DEFLATED))
	assert_eq(out.size(), 48, "48 octets une fois décompressés")
	for i in 24:
		assert_eq(out[i * 2], 42, "octet pair %d" % i)
		assert_eq(out[i * 2 + 1], 0, "octet impair %d" % i)


func test_crc32_matches_zlib() -> void:
	# Godot n'expose pas de CRC32 : celui de la classe est réimplémenté, et doit rendre
	# exactement ce que zlib.crc32 rend côté publieur, sinon toute tuile est rejetée.
	var payload := _bytes(GOLDEN_PLAIN).slice(RemoteTileSource.TILE_HEADER)
	assert_eq(RemoteTileSource._crc32(payload), 3469664904,
			"CRC de bytes(range(16)) selon zlib")


func test_a_flipped_byte_is_rejected() -> void:
	var blob := _bytes(GOLDEN_PLAIN)
	blob[blob.size() - 1] = blob[blob.size() - 1] ^ 0xFF
	assert_eq(RemoteTileSource.decode_envelope(blob).size(), 0,
			"un octet corrompu doit être rejeté, pas rendu comme du relief")


func test_an_html_error_page_is_rejected() -> void:
	# Le cas réel : une page d'erreur mise en cache à la place d'une tuile.
	assert_eq(RemoteTileSource.decode_envelope(
			"<!DOCTYPE html><html>404</html>".to_utf8_buffer()).size(), 0)


func test_a_truncated_blob_is_rejected() -> void:
	assert_eq(RemoteTileSource.decode_envelope(_bytes([68, 83, 84])).size(), 0)


# ===================================================================
# 2. URL et chemins de cache
# ===================================================================

func test_urls_follow_the_published_layout() -> void:
	var s := _source()
	s.base_url = "http://h/dist"
	s.planet = "tarsis_3"
	s.version = "cafe"
	s.shard_tiles = 4096
	assert_eq(s.shard_url(256, 8195), "http://h/dist/tarsis_3/cafe/n256/f2")
	assert_eq(s.tile_url(256, 8195), "http://h/dist/tarsis_3/cafe/n256/f2/f8195.bin")


func test_cache_path_is_scoped_by_version() -> void:
	# La version dans le chemin est ce qui permet de purger une ancienne d'un simple
	# effacement de répertoire, et empêche deux versions de se mélanger.
	var s := _source()
	s.planet = "p"
	s.version = "v1"
	s.shard_tiles = 4096
	assert_string_contains(s.tile_cache_path(64, 5), "/p/v1/n64/f0/f5.bin")
	s.version = "v2"
	assert_string_contains(s.tile_cache_path(64, 5), "/p/v2/n64/f0/f5.bin")


# ===================================================================
# 3. Pointeur, présence, récupération
# ===================================================================

func _serve_pointer() -> RemoteTileSource:
	var s := _source()
	_served["http://h/dist/p/latest.json"] = JSON.stringify({
		"data_version": "cafe", "nside_min": 1, "nside_max": 64,
		"tile_res": 8, "shard_tiles": 4096}).to_utf8_buffer()
	assert_true(s.open_planet("http://h/dist", "p"), "le pointeur doit s'ouvrir")
	return s


func test_open_planet_reads_the_pointer() -> void:
	var s := _serve_pointer()
	assert_eq(s.version, "cafe")
	assert_eq(s.tile_res, 8)
	assert_eq(s.nside_max, 64)


func test_open_planet_fails_cleanly_when_the_service_is_down() -> void:
	var s := _source()
	assert_false(s.open_planet("http://h/dist", "absent"),
			"un service injoignable doit rendre false, pas laisser un état à moitié fait")


func test_presence_map_drives_has_tile() -> void:
	var s := _serve_pointer()
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0)
	bits[0] = 0b00000101          # tuiles 0 et 2 présentes
	_served["http://h/dist/p/cafe/n64/f0/present.bin"] = bits
	assert_true(s.has_tile(64, 0))
	assert_false(s.has_tile(64, 1))
	assert_true(s.has_tile(64, 2))


func test_has_tile_fetches_each_shard_map_once() -> void:
	# 512 octets renseignent sur 4096 tuiles : les redemander annulerait tout l'intérêt.
	var s := _serve_pointer()
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	var url := "http://h/dist/p/cafe/n64/f0/present.bin"
	_served[url] = bits
	assert_true(s.has_tile(64, 0))
	_served.erase(url)            # le service ne répond plus : seul le cache peut servir
	assert_true(s.has_tile(64, 7), "la carte doit être mémorisée")


# ===================================================================
# Ce que le service publie pour CE corps
# ===================================================================

func test_a_level_the_service_does_not_publish_is_never_asked_for() -> void:
	# LA régression : le niveau demandé vient du manifeste de chunks LOCAL, que plusieurs
	# corps partagent. Une lune publiée jusqu'à n64 réclamait donc du n1024, jamais
	# exporté — et comme un shard inconnu se remet en file à chaque frame, le journal du
	# service n'était plus qu'un mur de 404 sur `n1024/.../present.bin`.
	var s := _serve_pointer()
	_hits.clear()          # l'ouverture du pointeur, elle, a bien parlé au service
	assert_eq(s.nside_max, 64, "le service ne publie que jusqu'à n64")
	assert_eq(s.presence_of(1024, 2911 * 4096), RemoteTileSource.PRESENCE_NO,
			"un niveau hors du manifeste est NON, pas INCONNU : l'appelant remonte")
	assert_false(s.has_tile(1024, 2911 * 4096))
	assert_eq(_hits.size(), 0, "et rien n'est parti sur le fil")


func test_a_level_below_the_published_range_is_never_asked_for() -> void:
	var s := _serve_pointer()
	_hits.clear()          # l'ouverture du pointeur, elle, a bien parlé au service
	s.nside_min = 4
	assert_eq(s.presence_of(2, 0), RemoteTileSource.PRESENCE_NO)
	assert_eq(_hits.size(), 0)


func test_queue_asks_only_for_what_needs_a_download() -> void:
	var s := _serve_pointer()
	s.queue(1024, 0)
	assert_eq(s.stat_requested, 0, "rien à demander : le service ne publie pas ce niveau")
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	_served["http://h/dist/p/cafe/n64/f0/present.bin"] = bits
	_served["http://h/dist/p/cafe/n64/f0/f3.bin"] = _bytes(GOLDEN_PLAIN)
	assert_true(s.fetch_now(64, 3))
	s.queue(64, 3)
	assert_eq(s.stat_requested, 0, "la tuile est sur disque : pas de travail en file")
	s.queue(64, 4)
	assert_eq(s.stat_requested, 1, "une tuile absente, elle, se demande")


func test_a_shard_map_that_404s_is_asked_for_only_once() -> void:
	# Sans mémoire du 404, presence_of rend INCONNU, remet le travail en file à la frame
	# suivante, et redemande la même carte indéfiniment.
	var s := _serve_pointer()
	var url := "http://h/dist/p/cafe/n64/f0/present.bin"
	assert_false(s.has_tile(64, 0))
	assert_false(s.has_tile(64, 1))
	assert_eq(_hits.get(url, 0), 1, "un shard sans tuiles ne se redemande pas")
	assert_eq(s.presence_of(64, 0), RemoteTileSource.PRESENCE_NO,
			"et le thread principal a une réponse ferme, pas un INCONNU perpétuel")


func test_an_unreachable_shard_map_is_retried() -> void:
	# L'inverse : injoignable est passager. Le retenir condamnerait le shard pour toute la
	# session sur une coupure d'une seconde.
	var s := _serve_pointer()
	var url := "http://h/dist/p/cafe/n64/f0/present.bin"
	_miss_code = 0
	assert_false(s.has_tile(64, 0))
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	_served[url] = bits
	assert_true(s.has_tile(64, 0), "le service revenu, la carte doit être reprise")
	assert_eq(_hits.get(url, 0), 2)


func test_fetch_now_caches_and_take_reads_it_back() -> void:
	var s := _serve_pointer()
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	_served["http://h/dist/p/cafe/n64/f0/present.bin"] = bits
	_served["http://h/dist/p/cafe/n64/f0/f3.bin"] = _bytes(GOLDEN_PLAIN)

	assert_eq(s.take(64, 3).size(), 0, "rien en cache au départ")
	assert_true(s.fetch_now(64, 3), "récupération")
	var got := s.take(64, 3)
	assert_eq(got.size(), 16, "relu du cache disque")
	for i in 16:
		assert_eq(got[i], i)


func test_take_never_hits_the_network() -> void:
	# take() est appelé sur le chemin chaud : il doit rendre vide plutôt que d'attendre.
	var s := _serve_pointer()
	_served["http://h/dist/p/cafe/n64/f0/f9.bin"] = _bytes(GOLDEN_PLAIN)
	assert_eq(s.take(64, 9).size(), 0,
			"une tuile disponible côté service mais absente du cache reste vide")


func test_fetch_now_refuses_a_tile_the_presence_map_denies() -> void:
	var s := _serve_pointer()
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0)
	_served["http://h/dist/p/cafe/n64/f0/present.bin"] = bits
	_served["http://h/dist/p/cafe/n64/f0/f1.bin"] = _bytes(GOLDEN_PLAIN)
	assert_false(s.fetch_now(64, 1), "la carte fait autorité : pas de requête inutile")


func test_a_corrupted_tile_is_not_cached() -> void:
	var s := _serve_pointer()
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	_served["http://h/dist/p/cafe/n64/f0/present.bin"] = bits
	var bad := _bytes(GOLDEN_PLAIN)
	bad[bad.size() - 1] = 0
	_served["http://h/dist/p/cafe/n64/f0/f4.bin"] = bad
	assert_false(s.fetch_now(64, 4), "CRC invalide")
	assert_eq(s.take(64, 4).size(), 0, "et rien ne doit rester sur le disque")


# ===================================================================
# 3 bis. Tuile en échec : passager ou définitif
# ===================================================================
const TILE_3 := "http://h/dist/p/cafe/n64/f0/f3.bin"


## Une source dont toutes les tuiles n64 du shard 0 sont annoncées, et qui redemande une tuile
## en échec passager après [param delays] (ms).
func _announced_source(delays: Array) -> RemoteTileSource:
	var s := _serve_pointer()
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	_served["http://h/dist/p/cafe/n64/f0/present.bin"] = bits
	s.retry_delays_ms = PackedInt32Array(delays)
	return s


func test_an_unreachable_tile_is_asked_again() -> void:
	# Le joueur sans sol de la raffinerie (2026-11-28) : une tuile qui avait dépassé son délai
	# une fois n'était plus jamais redemandée, et le chunk qui l'attendait jamais construit.
	var s := _announced_source([0])
	_miss_code = 0
	assert_false(s.fetch_now(64, 3), "injoignable")
	_served[TILE_3] = _bytes(GOLDEN_PLAIN)
	assert_true(s.fetch_now(64, 3), "le service revenu, la tuile doit arriver")
	assert_eq(_hits.get(TILE_3, 0), 2)
	assert_eq(s.take(64, 3).size(), 16)


func test_a_server_error_and_a_truncated_tile_are_asked_again() -> void:
	var s := _announced_source([0])
	_miss_code = 503
	assert_false(s.fetch_now(64, 3), "5xx")
	var bad := _bytes(GOLDEN_PLAIN)
	bad[bad.size() - 1] = 0
	_served[TILE_3] = bad
	assert_false(s.fetch_now(64, 3), "CRC invalide : un transfert tronqué, pas une tuile absente")
	_served[TILE_3] = _bytes(GOLDEN_PLAIN)
	assert_true(s.fetch_now(64, 3))
	assert_eq(_hits.get(TILE_3, 0), 3)


func test_a_failed_tile_waits_its_delay() -> void:
	var s := _announced_source([60000])
	_miss_code = 0
	assert_false(s.fetch_now(64, 3))
	_served[TILE_3] = _bytes(GOLDEN_PLAIN)
	assert_false(s.fetch_now(64, 3), "pas avant son délai")
	assert_eq(_hits.get(TILE_3, 0), 1, "aucune requête pendant l'attente")
	s.queue(64, 3)
	assert_eq(s.stat_requested, 0,
			"ni de travail en file : le fil la sortirait pour la refuser, en boucle")


func test_the_delay_grows_with_each_failure() -> void:
	var s := _announced_source([0, 60000])
	_miss_code = 0
	assert_false(s.fetch_now(64, 3), "1er échec : redemandée tout de suite")
	assert_false(s.fetch_now(64, 3), "2e échec : attente de 60 s")
	assert_false(s.fetch_now(64, 3))
	assert_eq(_hits.get(TILE_3, 0), 2, "la 3e demande attend")


func test_a_tile_that_404s_is_never_asked_again() -> void:
	# La carte de présence l'annonçait : une incohérence du service, pas une panne. La redemander
	# ne la ferait pas apparaître.
	var s := _announced_source([0])
	assert_false(s.fetch_now(64, 3))
	assert_false(s.fetch_now(64, 3))
	assert_eq(_hits.get(TILE_3, 0), 1)


func test_a_burst_of_failures_writes_one_line() -> void:
	var s := _announced_source([0])
	_miss_code = 0
	for ipix: int in [3, 4, 5]:
		assert_false(s.fetch_now(64, ipix))
	assert_eq(s._fail_unlogged, 2, "un message pour la première, les deux suivantes comptées")


func test_failure_causes_are_told_apart() -> void:
	assert_string_contains(RemoteTileSource.failure_cause(0, 10000), "10000 ms")
	assert_string_contains(RemoteTileSource.failure_cause(200, 10000), "CRC")
	assert_string_contains(RemoteTileSource.failure_cause(503, 10000), "HTTP 503")


# ===================================================================
# 4. Purge de version
# ===================================================================

func test_purge_removes_other_versions_only() -> void:
	var s := _serve_pointer()
	for v in ["old1", "old2", "cafe"]:
		var d := "%sp/%s/n1/f0/" % [CACHE, v]
		DirAccess.make_dir_recursive_absolute(d)
		var f := FileAccess.open(d + "f0.bin", FileAccess.WRITE)
		f.store_8(0)
		f.close()
	assert_eq(s.purge_other_versions(), 2, "les deux anciennes versions")
	assert_true(DirAccess.dir_exists_absolute("%sp/cafe" % CACHE), "la version en cours reste")
	assert_false(DirAccess.dir_exists_absolute("%sp/old1" % CACHE))


# ===================================================================
# Le plancher servi en un objet unique
# ===================================================================

const FLOOR_DIR := "user://test_floor/"


func _floor_src() -> RemoteTileSource:
	var rts := RemoteTileSource.new()
	rts.cache_root = FLOOR_DIR
	rts.planet = "p"
	rts.version = "v"
	rts.base_url = "http://h"
	rts.tile_res = 4
	rts.floor_nside_max = 8
	return rts


## Construit un plancher au format du publieur : en-tête, index, puis les charges utiles.
func _floor_blob(tiles: Array) -> PackedByteArray:
	var head := PackedByteArray()
	head.resize(12)
	head.encode_u32(0, RemoteTileSource.FLOOR_MAGIC)
	head.encode_u32(4, 1)
	head.encode_u32(8, tiles.size())
	var index := PackedByteArray()
	index.resize(16 * tiles.size())
	var payloads := PackedByteArray()
	var base := 12 + index.size()
	for k in tiles.size():
		var t: Dictionary = tiles[k]
		var b: PackedByteArray = t["blob"]
		index.encode_u32(16 * k, t["nside"])
		index.encode_u32(16 * k + 4, t["ipix"])
		index.encode_u32(16 * k + 8, base + payloads.size())
		index.encode_u32(16 * k + 12, b.size())
		payloads.append_array(b)
	return head + index + payloads


func _floor_tiles() -> Array:
	return [
		{"nside": 1, "ipix": 0, "blob": PackedByteArray([10, 11, 12])},
		{"nside": 1, "ipix": 5, "blob": PackedByteArray([20, 21])},
		{"nside": 8, "ipix": 700, "blob": PackedByteArray([30, 31, 32, 33])},
	]


func test_floor_explodes_into_the_tile_cache() -> void:
	# Les charges utiles sont les octets exactement servis pour une tuile isolée : on les
	# écrit tels quels, sans les décoder. Un plancher et une tuile ne peuvent pas diverger.
	RemoteTileSource._remove_tree(FLOOR_DIR)
	var rts := _floor_src()
	var tiles := _floor_tiles()
	rts.fetcher = func(_url: String) -> Array: return [200, _floor_blob(tiles)]

	assert_eq(rts.fetch_floor(), 3, "les trois tuiles doivent être écrites")
	for t: Dictionary in tiles:
		var path := rts.tile_cache_path(t["nside"], t["ipix"])
		assert_true(FileAccess.file_exists(path), "n%d f%d en cache" % [t["nside"], t["ipix"]])
		assert_eq(FileAccess.get_file_as_bytes(path), t["blob"] as PackedByteArray,
				"octets identiques à ce que servirait la tuile isolée")


func test_floor_is_fetched_once() -> void:
	# Une requête à l'approche, pas une par retour sur la planète.
	RemoteTileSource._remove_tree(FLOOR_DIR)
	var rts := _floor_src()
	var calls := [0]
	rts.fetcher = func(_url: String) -> Array:
		calls[0] += 1
		return [200, _floor_blob(_floor_tiles())]

	rts.fetch_floor()
	assert_eq(calls[0], 1)
	assert_eq(rts.fetch_floor(), 0, "le témoin doit court-circuiter le second appel")
	assert_eq(calls[0], 1, "aucune seconde requête")


func test_a_server_without_a_floor_costs_nothing() -> void:
	# Les 19 autres corps ne sont pas encore republiés : leur manifeste n'annonce pas de
	# plancher, et le client doit alors se taire et s'en tenir aux tuiles isolées.
	RemoteTileSource._remove_tree(FLOOR_DIR)
	var rts := _floor_src()
	rts.floor_nside_max = 0
	var calls := [0]
	rts.fetcher = func(_url: String) -> Array:
		calls[0] += 1
		return [200, PackedByteArray()]
	assert_eq(rts.fetch_floor(), 0)
	assert_eq(calls[0], 0, "aucune requête pour un plancher qui n'existe pas")


func test_a_truncated_floor_writes_nothing() -> void:
	# Un objet coupé en vol ne doit pas se poser à moitié dans le cache : le témoin
	# resterait alors sur un plancher à trous.
	RemoteTileSource._remove_tree(FLOOR_DIR)
	var rts := _floor_src()
	var full := _floor_blob(_floor_tiles())
	rts.fetcher = func(_url: String) -> Array: return [200, full.slice(0, full.size() / 2)]

	assert_eq(rts.fetch_floor(), 0)
	assert_false(FileAccess.file_exists(rts.floor_marker_path()),
			"pas de témoin sur un plancher illisible")
	assert_false(FileAccess.file_exists(rts.tile_cache_path(1, 0)))


func test_a_wrong_magic_is_rejected() -> void:
	# Une page d'erreur servie à la place de l'objet ne doit pas être prise pour un plancher.
	assert_eq(RemoteTileSource.decode_floor("<html>404</html>".to_utf8_buffer()).size(), 0)
	assert_eq(RemoteTileSource.decode_floor(PackedByteArray()).size(), 0)


func test_a_failed_floor_leaves_no_marker() -> void:
	RemoteTileSource._remove_tree(FLOOR_DIR)
	var rts := _floor_src()
	rts.fetcher = func(_url: String) -> Array: return [404, PackedByteArray()]
	assert_eq(rts.fetch_floor(), 0)
	assert_false(FileAccess.file_exists(rts.floor_marker_path()),
			"un échec doit pouvoir être réessayé")


func test_floor_does_not_overwrite_a_fresher_tile() -> void:
	# La tuile isolée a pu arriver avant le plancher : elle porte la même donnée, la
	# réécrire ne serait que du travail perdu.
	RemoteTileSource._remove_tree(FLOOR_DIR)
	var rts := _floor_src()
	var path := rts.tile_cache_path(1, 0)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([99]))
	f.close()
	rts.fetcher = func(_url: String) -> Array: return [200, _floor_blob(_floor_tiles())]

	assert_eq(rts.fetch_floor(), 2, "seules les deux tuiles absentes sont écrites")
	assert_eq(FileAccess.get_file_as_bytes(path), PackedByteArray([99]))


# ===================================================================
# La connexion conservée n'appartient qu'au fil de téléchargement
# ===================================================================

func test_only_a_download_thread_reuses_a_connection() -> void:
	# LA régression : un HTTPClient partagé entre deux fils se corrompt. Deux requêtes
	# entrelacées sur le même flux ont donné un signal 11 dans les entrailles de
	# HTTPClient — le plancher sondé depuis le thread principal pendant que le fil
	# téléchargeait des tuiles. Tout appelant qui n'est pas un fil de téléchargement reçoit
	# donc une connexion jetable, ce qui est le comportement d'origine.
	var rts := RemoteTileSource.new()
	assert_null(rts._own_link(), "fils non démarrés : personne ne réutilise")

	rts._links[OS.get_thread_caller_id() + 1] = RemoteTileSource.Link.new()
	assert_null(rts._own_link(), "la connexion d'un autre fil n'est jamais prêtée")

	rts._links[OS.get_thread_caller_id()] = RemoteTileSource.Link.new()
	assert_not_null(rts._own_link(), "un fil de téléchargement, lui, garde la sienne")


func test_each_worker_claims_its_own_connection_when_it_starts() -> void:
	var rts := RemoteTileSource.new()
	rts.cache_root = FLOOR_DIR
	rts.download_threads = 3
	rts.start()
	# start() lance les fils ; chacun s'inscrit dès sa première instruction.
	var t0 := Time.get_ticks_msec()
	while rts._links.size() < 3 and Time.get_ticks_msec() - t0 < 2000:
		OS.delay_msec(5)
	assert_eq(rts._links.size(), 3, "un lien par fil")
	assert_false(rts._links.has(OS.get_thread_caller_id()), "et aucun au thread principal")
	rts.stop()
	assert_eq(rts._links.size(), 0, "arrêtés, les fils rendent leurs liens")


# ===================================================================
# Plusieurs fils de téléchargement
# ===================================================================

var _par_mutex := Mutex.new()
var _par_in_flight := 0
var _par_peak := 0


## Comme _fake_fetch, mais appelé par plusieurs fils à la fois : compte sous verrou, et
## retient combien de requêtes étaient en vol ensemble.
func _slow_fetch(url: String) -> Array:
	_par_mutex.lock()
	_hits[url] = int(_hits.get(url, 0)) + 1
	_par_in_flight += 1
	_par_peak = maxi(_par_peak, _par_in_flight)
	var body: Variant = _served.get(url)
	_par_mutex.unlock()
	OS.delay_msec(10)            # l'aller-retour, qui est ce que les fils parallélisent
	_par_mutex.lock()
	_par_in_flight -= 1
	_par_mutex.unlock()
	return [200, body] if body != null else [404, PackedByteArray()]


func test_several_threads_fetch_every_tile_once_and_together() -> void:
	var s := _serve_pointer()
	var bits := PackedByteArray()
	bits.resize(512)
	bits.fill(0xFF)
	_served["http://h/dist/p/cafe/n64/f0/present.bin"] = bits
	for i in 24:
		_served["http://h/dist/p/cafe/n64/f0/f%d.bin" % i] = _bytes(GOLDEN_PLAIN)
	assert_true(s.has_tile(64, 0), "carte de présence en main avant de lancer les fils")
	_hits.clear()
	_par_in_flight = 0
	_par_peak = 0
	s.fetcher = _slow_fetch
	s.download_threads = 4
	s.start()
	for i in 24:
		s.queue(64, i)
	var t0 := Time.get_ticks_msec()
	while s.queue_stats()["fetched"] < 24 and Time.get_ticks_msec() - t0 < 5000:
		OS.delay_msec(5)
	s.stop()
	assert_eq(s.queue_stats()["fetched"], 24, "toutes les tuiles servies")
	for i in 24:
		assert_eq(_hits.get("http://h/dist/p/cafe/n64/f0/f%d.bin" % i, 0), 1,
				"tuile %d téléchargée une seule fois" % i)
		assert_eq(s.take(64, i).size(), 16, "tuile %d relue du cache" % i)
	assert_gt(_par_peak, 1, "les requêtes partent ensemble, pas l'une après l'autre")


func test_crc_survives_an_uninitialised_table() -> void:
	# LA régression : l'initialiseur de variable statique n'avait pas tourné quand
	# l'éditeur a commencé à lire des tuiles. La table était vide, chaque octet indexait
	# hors bornes, le CRC était faux — et l'éditeur n'affichait aucun terrain sans que
	# rien ne désigne le CRC. La table doit se reconstruire à la demande.
	var payload := PackedByteArray([0x78, 0x9C, 0x01, 0x02, 0x03])
	var want := RemoteTileSource._crc32(payload)
	RemoteTileSource._crc_table = PackedInt64Array()
	assert_eq(RemoteTileSource._crc32(payload), want, "même CRC après table vidée")
	assert_eq(RemoteTileSource._crc_table.size(), 256, "et la table est reconstruite")


func test_an_envelope_decodes_after_the_table_was_emptied() -> void:
	# La conséquence réelle : une enveloppe valide doit se décoder, pas être rejetée.
	var payload := PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8])
	var blob := PackedByteArray()
	blob.resize(RemoteTileSource.TILE_HEADER)
	blob.encode_u32(0, RemoteTileSource.TILE_MAGIC)
	blob.encode_u32(4, RemoteTileSource._crc32(payload))
	blob.encode_u32(8, 0)
	blob.append_array(payload)
	RemoteTileSource._crc_table = PackedInt64Array()
	assert_eq(RemoteTileSource.decode_envelope(blob), payload)


# ===================================================================
# Le schéma de l'URL de base
# ===================================================================

func test_https_connects_encrypted_on_443() -> void:
	# LA régression : le schéma était jeté au découpage et tout partait en clair sur le
	# port 80. Un service publié en https y répond 301 vers lui-même ; ce n'est pas 200,
	# donc open_planet rendait false et la planète retombait sur son pack local — le
	# joueur traversait le sol, et le journal du service ne montrait rien.
	var u := RemoteTileSource.split_url("https://planettech.example/channels/dev.json")
	assert_eq(u["host"], "planettech.example")
	assert_eq(u["port"], 443, "https sans port explicite, c'est 443")
	assert_true(u["tls"], "et c'est chiffré")
	assert_eq(u["path"], "/channels/dev.json")


func test_http_stays_clear_on_80() -> void:
	var u := RemoteTileSource.split_url("http://127.0.0.1/tarsis_3/latest.json")
	assert_eq(u["host"], "127.0.0.1")
	assert_eq(u["port"], 80)
	assert_false(u["tls"])
	assert_eq(u["path"], "/tarsis_3/latest.json")


func test_an_explicit_port_wins_over_the_scheme_default() -> void:
	# Le nginx de développement écoute ailleurs qu'en 80 ; le port écrit doit primer,
	# dans les deux schémas, sans changer le chiffrement.
	var clear := RemoteTileSource.split_url("http://127.0.0.1:8080/a")
	assert_eq(clear["port"], 8080)
	assert_false(clear["tls"])
	var secure := RemoteTileSource.split_url("https://tiles.example:8443/a")
	assert_eq(secure["port"], 8443)
	assert_true(secure["tls"], "un port hors norme reste du TLS si le schéma le dit")


func test_a_base_without_a_path_asks_for_the_root() -> void:
	var u := RemoteTileSource.split_url("https://tiles.example")
	assert_eq(u["host"], "tiles.example")
	assert_eq(u["path"], "/")
	assert_true(u["tls"])


func test_an_unreachable_service_returns_instead_of_spinning() -> void:
	# Les boucles d'attente de HTTPClient sont des boucles serrées sur poll(). Sans
	# échéance, un service injoignable les fait tourner indéfiniment — et comme
	# open_planet part du thread principal, cela gèle l'éditeur à l'ouverture d'une scène.
	# Le cas « accepte puis se tait » a été vérifié par sonde : rendu en 2001 ms pour une
	# échéance de 2000. Ici on couvre le cas testable partout, un port fermé.
	var rts := RemoteTileSource.new()
	rts.request_timeout_ms = 1000
	var t0 := Time.get_ticks_msec()
	var res: Array = rts._http_get("http://127.0.0.1:9/nothing")
	assert_eq(res[0], 0, "un service injoignable rend un code nul, pas une exception")
	assert_true((res[1] as PackedByteArray).is_empty())
	assert_lt(Time.get_ticks_msec() - t0, 5000, "et rend la main")


func test_the_timeout_has_a_sane_default() -> void:
	assert_between(RemoteTileSource.new().request_timeout_ms, 1000, 60000)


# ===================================================================
# Objets entiers : échéance d'inactivité, pas échéance totale
# ===================================================================

## Serveur HTTP d'un seul coup, sur un fil : il sert [member pieces] blocs de
## [member piece_bytes] octets, espacés de [member gap_ms], et peut se taire avant le
## bloc [member stall_at]. C'est le réseau lent (ou muet) d'un joueur, sur loopback.
class SlowServer:
	var pieces: int = 5
	var piece_bytes: int = 1000
	var gap_ms: int = 250
	var stall_at: int = -1
	var stall_ms: int = 3000
	var port: int = 0
	var _tcp := TCPServer.new()
	var _thread := Thread.new()

	func start() -> bool:
		if _tcp.listen(0, "127.0.0.1") != OK:
			return false
		port = _tcp.get_local_port()
		_thread.start(_serve)
		return true

	func url() -> String:
		return "http://127.0.0.1:%d/obj.bin" % port

	func finish() -> void:
		_thread.wait_to_finish()
		_tcp.stop()

	func _serve() -> void:
		var t0 := Time.get_ticks_msec()
		while not _tcp.is_connection_available():
			if Time.get_ticks_msec() - t0 > 5000:
				return
			OS.delay_msec(5)
		var peer := _tcp.take_connection()
		var req := ""
		while not req.contains("\r\n\r\n") and Time.get_ticks_msec() - t0 < 5000:
			peer.poll()
			var n := peer.get_available_bytes()
			if n > 0:
				req += (peer.get_data(n)[1] as PackedByteArray).get_string_from_ascii()
			else:
				OS.delay_msec(5)
		var head := "HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" \
				% (pieces * piece_bytes)
		peer.put_data(head.to_ascii_buffer())
		var piece := PackedByteArray()
		piece.resize(piece_bytes)
		piece.fill(65)
		for i in pieces:
			if i == stall_at:
				OS.delay_msec(stall_ms)
				break
			peer.put_data(piece)
			OS.delay_msec(gap_ms)
		peer.disconnect_from_host()


func _slow(timeout_ms: int) -> RemoteTileSource:
	var s := RemoteTileSource.new()
	s.cache_root = CACHE
	s.request_timeout_ms = timeout_ms
	return s


func test_a_whole_object_arrives_on_a_slow_but_steady_link() -> void:
	# 5 blocs à 250 ms d'écart : 1,25 s en tout pour une échéance de 500 ms. Chaque bloc
	# arrive avant l'échéance d'inactivité : l'objet doit arriver entier. C'est le bake des
	# lignes (7,9 Mio) chez un joueur sous 6 Mbit/s, qui le perdait sans un mot.
	var srv := SlowServer.new()
	assert_true(srv.start(), "un port local")
	var res: Array = _slow(500)._request(srv.url(), true)
	srv.finish()
	assert_eq(int(res[0]), 200)
	assert_eq((res[1] as PackedByteArray).size(), 5000, "le corps entier")
	assert_eq(int(res[2]), 5000)
	assert_gt(int(res[3]), 500, "plus long que l'échéance : elle a bien été repoussée")


func test_a_tile_keeps_the_total_deadline() -> void:
	# Le même transfert, demandé comme une tuile : l'échéance reste totale. Les octets reçus
	# avant l'abandon sont comptés, pour que l'échec puisse les dire.
	var srv := SlowServer.new()
	assert_true(srv.start(), "un port local")
	var res: Array = _slow(500)._request(srv.url())
	srv.finish()
	assert_eq(int(res[0]), 0, "abandon à l'échéance totale")
	assert_true((res[1] as PackedByteArray).is_empty(), "pas de corps partiel rendu")
	assert_between(int(res[2]), 1000, 4000, "mais les octets reçus sont comptés")


func test_a_silent_link_still_fails_after_the_idle_deadline() -> void:
	# Un bloc, puis plus rien pendant 3 s : l'objet entier abandonne au bout de l'échéance
	# d'inactivité, pas au bout des 3 s — un réseau muet ne gèle pas le démarrage.
	var srv := SlowServer.new()
	srv.stall_at = 1
	assert_true(srv.start(), "un port local")
	var res: Array = _slow(500)._request(srv.url(), true)
	var ms := int(res[3])
	srv.finish()
	assert_eq(int(res[0]), 0)
	assert_eq(int(res[2]), 1000, "le bloc reçu avant le silence")
	assert_lt(ms, 2000, "rendu à l'échéance d'inactivité, pas à la fin du silence")


func test_an_injected_fetcher_result_gets_the_counts() -> void:
	# Le transport injecté des tests rend [code, corps] : _request complète toujours avec les
	# octets reçus et la durée, que lisent les messages d'échec.
	_served["https://tiles.example/x"] = _bytes([1, 2, 3])
	var res: Array = _source()._request("https://tiles.example/x", true)
	assert_eq(res.size(), 4)
	assert_eq(int(res[2]), 3)


func test_a_whole_object_that_fails_is_asked_for_once() -> void:
	# Objet absent alors que le corps est publié : "" et un avertissement, puis plus de
	# requête de la session (la panne est dite une fois, pas à chaque appel).
	var s := _source()
	s.base_url = "https://tiles.example"
	s.planet = "tarsis_3.lines"
	s.version = "v1"
	_miss_code = 0
	assert_eq(s.fetch_object("grade_profiles.pack"), "")
	assert_eq(s.fetch_object("grade_profiles.pack"), "")
	assert_eq(int(_hits.get("https://tiles.example/tarsis_3.lines/v1/grade_profiles.pack", 0)), 1)
