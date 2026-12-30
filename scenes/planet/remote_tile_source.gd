class_name RemoteTileSource
extends RefCounted
## Récupère des tuiles d'élévation depuis l'arborescence publiée par
## tools/planettech/publish/publish_tiles.py, et les garde dans un cache disque plafonné.
##
## Phase 3 de docs/PLANET_CHUNK_STREAMING.md. C'est la moitié CLIENTE du format publié en
## phase 2 : URL, enveloppe, cartes de présence et cache. Un désaccord avec le publieur ne
## lèverait aucune erreur — il rendrait du terrain faux — d'où le fait que les deux moitiés
## soient testées sur les mêmes conventions.
##
## CE QU'IL NE FAIT PAS
## --------------------
## Il ne bloque jamais. [method request] met en file, [method take] rend ce qui est arrivé.
## Le chemin d'échantillonnage tourne sur WorkerThreadPool et ne doit sous aucun prétexte
## attendre le réseau : c'est l'appelant (PlanetTerrain) qui s'assure qu'une tuile est
## résidente AVANT de soumettre la tâche de mesh, et qui diffère le chunk sinon.
##
## TRANSPORT INJECTABLE
## --------------------
## [member fetcher] est un Callable(url) -> [code, PackedByteArray]. Par défaut il fait du
## HTTP ; les tests en injectent un qui sert une arborescence synthétique, ce qui rend
## toute la logique — construction d'URL, enveloppe, présence, cache, LRU — vérifiable sans
## serveur ni réseau.

const TILE_MAGIC := 0x4C545344   # "DSTL" en little-endian
const TILE_HEADER := 12
const FLAG_DEFLATE := 1

## Réponse de [method presence_of]. UNKNOWN n'est pas une erreur : la carte du shard n'est
## pas encore arrivée, et l'appelant doit différer plutôt que d'attendre.
enum { PRESENCE_UNKNOWN, PRESENCE_YES, PRESENCE_NO }
## Genres de travaux de la file du fil de téléchargement.
const JOB_TILE := 0
const JOB_PRESENCE := 1
const JOB_FLOOR := 2

## En-tête du plancher : magie, version, nombre d'entrées.
const FLOOR_MAGIC := 0x4C465344
const FLOOR_HEADER := 12
## Une entrée d'index : nside, ipix, offset, longueur, en uint32.
const FLOOR_ENTRY := 16
## [member last_http_code] d'un corps absent du canal servi : aucune requête n'a été faite pour lui.
const HTTP_NOT_IN_CHANNEL := -1

## Base servie, sans slash final. Ex. "http://127.0.0.1/dist".
var base_url: String = ""
var planet: String = ""
## Version de données, lue du pointeur. Elle est dans le CHEMIN, donc tout objet sous elle
## est immuable et le cache disque lui est propre.
var version: String = ""
var tile_res: int = 0
var nside_min: int = 0
var nside_max: int = 0
var shard_tiles: int = 4096
## Dernier niveau contenu dans floor.bin, annoncé par le serveur. 0 = pas de plancher
## servi, on retombe alors sur les tuiles isolées.
var floor_nside_max: int = 0
## Ce que porte le corps : "" pour l'altitude (tuiles de tile_res² échantillons), "modifiers"
## pour un pack de modificateurs (corps <planète>.mod, blobs DSMP de taille variable, sans
## tile_res), "lines" pour le bake des lignes découpé par région (corps <planète>.lines, même
## conteneur, voir LineBake), "file" pour un fichier entier (le bake des lignes d'avant, voir
## [method fetch_file]). Lu dans l'entrée de canal, écrit par publish_tiles.py.
var dataset: String = ""
## La version vient-elle du manifeste de canal, ou du pointeur par corps ?
## Le repli n'a aucune garantie de cohérence entre client et serveur : il faut le voir.
var from_channel: bool = false
## Racine du cache disque. Chaque version a son sous-répertoire, donc changer de version
## n'invalide rien : on écrit ailleurs et on supprime les anciennes.
var cache_root: String = "user://tile_cache/"

## Connexion HTTP conservée d'une tuile à l'autre par UN fil de téléchargement.
class Link:
	var http: HTTPClient = null
	var host: String = ""
	var port: int = 0
	var tls: bool = false

## Nombre de fils de téléchargement, chacun avec sa connexion. Lu par [method start].
##
## Une tuile pèse ~1,4 Kio : son coût est l'aller-retour, pas le débit (~27 ms sur le service
## de préprod, 2026-10-01). Un seul fil servait donc ~37 tuiles/s, et un démarrage à froid au
## menu attendait ~45 s. Six connexions par hôte, c'est ce que s'autorisent les navigateurs ;
## mesuré à froid : 38 -> 124 tuiles/s, file du menu vidée en 8 s au lieu de 44.
var download_threads: int = 6
## Identifiant de fil -> Link. Chaque fil de téléchargement s'inscrit en démarrant et n'utilise
## que la sienne : le code le vérifie au lieu de le supposer — voir [method _own_link].
var _links: Dictionary = {}

## Délai maximal d'une requête, en millisecondes.
##
## Les boucles d'attente de HTTPClient sont des boucles serrées sur poll() : sans borne,
## un service injoignable les fait tourner indéfiniment. open_planet est appelé depuis le
## thread principal — dans l'éditeur, cela gèle l'éditeur, et un service en panne ne doit
## jamais empêcher d'ouvrir une scène.
##
## Pour une tuile (~1,4 Kio), c'est une échéance TOTALE. Pour un objet entier (plancher,
## bake des lignes : plusieurs Mio), c'est une échéance d'INACTIVITÉ sur le corps — voir
## [method _request]. En total, 7,9 Mio en 10 s exigeaient 6,3 Mbit/s soutenus : un
## joueur en dessous perdait le bake des lignes sans un mot, et recalculait au démarrage
## 14 000 franchissements en plus de trois minutes (2026-11-28).
var request_timeout_ms: int = 10000

## Code de la dernière requête d'ouverture, gardé pour le message d'indisponibilité.
## 0 veut dire que rien n'est revenu du tout.
var last_http_code: int = 0

## Borne le cache disque. Null = pas d'éviction (le comportement des tests unitaires,
## qui n'écrivent qu'une poignée de tuiles).
var lru: TileCacheLru = null
## Callable(url) -> [code:int, body:PackedByteArray].
var fetcher: Callable = Callable()

## Fils de téléchargement. Le chemin d'échantillonnage tourne sur WorkerThreadPool ; y
## attendre une socket gèlerait la génération de terrain. Les demandes sont donc mises en
## file et servies ici, pendant que l'appelant diffère le chunk concerné.
var _threads: Array[Thread] = []
## Cartes de présence et plancher : ils débloquent tout le reste, servis d'abord, dans l'ordre
## d'arrivée. (ipix, nside, genre), et quand chacun a été mis en file (Time.get_ticks_msec).
var _urgent: Array[Vector3i] = []
var _urgent_since: Array[int] = []
## Tiles waiting, in service order: Vector2(-priority, -id) sorted ascending, so the next to serve is
## LAST (pop_back), and of two at the same priority the first queued. The engine's own Vector2 order
## sorts it — no script comparator — and this build is double precision, so the key loses nothing
## (a float build would only tie very close tiles).
## Each pop used to scan the whole queue and score every tile, under _mutex, for each of the six
## threads: the main thread's queue() and set_focus() waited on that lock.
var _tiles: Array[Vector2] = []
## id → [job (ipix, nside, genre), centre direction, msec queued].
var _tile_jobs: Dictionary = {}
var _next_tile_id: int = 0
## The focus and view _tiles was last ranked for, and whether set_focus has moved past them.
var _ranked_focus: Vector3 = Vector3.ZERO
var _ranked_view: Vector3 = Vector3.ZERO
var _rerank_due: bool = false
## The focus moves this far (rad) before the tiles are ranked again: ~100 m on a 600 km body.
const RERANK_FOCUS_RAD := 0.0002
## Temps passé dans fetch_now, cumulé (µs) : rapporté au nombre de tuiles, ce qu'une tuile coûte.
var stat_fetch_usec: int = 0
## D'où regarde la caméra (repère de la planète, normé), posé par PlanetTerrain. ZERO = pas de
## caméra : les tuiles sont servies dans l'ordre d'arrivée (_tile_score).
var _focus_dir: Vector3 = Vector3.ZERO
## Where the camera looks, along the ground at _focus_dir (unit tangent; zero: no preference, as
## when looking straight down).
var _focus_view: Vector3 = Vector3.ZERO
var _queued: Dictionary = {}          # "n/p" -> true, pour ne pas redemander
var _mutex: Mutex = Mutex.new()
var _sem: Semaphore = Semaphore.new()
var _quit: bool = false
## Compteurs par source, lus par le profilage : ce qui a été demandé, servi, refusé.
var stat_requested: int = 0
var stat_fetched: int = 0
var stat_failed: int = 0
## Parmi les servies : celles qu'il a fallu télécharger, et celles déjà sur disque à leur tour de
## file. stat_fetched seul les confondait — 34 000 « servies » pour 6 650 téléchargées sur un vol
## EVA, ce qui se lisait comme un re-téléchargement (2026-10-02).
var stat_downloaded: int = 0
var stat_already_cached: int = 0

## Cumuls de TOUT le processus, toutes planètes confondues — c'est le volume réellement
## descendu du réseau que l'on veut voir, pas celui d'une planète en particulier.
## Comptés sur les octets REÇUS, donc enveloppe et compression comprises : c'est ce qui a
## traversé le fil, pas ce que ça pèse une fois décodé.
static var net_tiles: int = 0
static var net_tile_bytes: int = 0
static var net_maps: int = 0
static var net_map_bytes: int = 0
static var net_failed: int = 0

## Allers-retours HTTP réellement émis. Distinct du nombre de tuiles : c'est le coût qui
## domine sur un vrai réseau, et c'est lui que la connexion conservée fait chuter.
static var net_requests: int = 0
## The net_* counters are bumped by every download thread of every source: unguarded, concurrent
## += lose updates (six threads since 2026-10-01).
static var _net_mutex: Mutex = Mutex.new()


## _net_mutex, created on first use. This script is not @tool, so in the editor its static
## initializers never run and _net_mutex stays null: every download then died on .lock() right
## after reading its answer, the source reported the service down, and the editor fell back to
## the coarse equirect heights. open_planet calls this on the main thread before any worker.
static func _net_lock() -> Mutex:
	if _net_mutex == null:
		_net_mutex = Mutex.new()
	return _net_mutex


## Une ligne lisible du volume téléchargé depuis le démarrage, ou "" si rien.
## Add to the process-wide counters under _net_mutex.
static func _net_count(tiles: int, tile_bytes: int, maps: int, map_bytes: int, failed: int) -> void:
	_net_lock().lock()
	net_tiles += tiles
	net_tile_bytes += tile_bytes
	net_maps += maps
	net_map_bytes += map_bytes
	net_failed += failed
	_net_mutex.unlock()


static func net_line() -> String:
	if net_tiles + net_maps + net_failed == 0:
		return ""
	var total := net_tile_bytes + net_map_bytes
	return "réseau: %d tuiles (%s) + %d cartes (%s) = %s en %d requêtes, %d échecs" % [
		net_tiles, human_bytes(net_tile_bytes), net_maps, human_bytes(net_map_bytes),
		human_bytes(total), net_requests, net_failed]


## Octets en unité lisible. Une tuile pèse ~1,4 Kio : afficher « 0.00 Mio » n'apprendrait
## rien, et c'est le volume réel que l'on cherche à voir.
static func human_bytes(n: int) -> String:
	if n < 1024:
		return "%d o" % n
	if n < 1048576:
		return "%.1f Kio" % (n / 1024.0)
	return "%.2f Mio" % (n / 1048576.0)

var _present: Dictionary = {}     # "n<nside>/f<shard>" -> PackedByteArray
var _misses: Dictionary = {}      # URL -> true : un 404, définitif (voir _note_failure)
var _retry: Dictionary = {}       # URL -> [échecs successifs, pas avant (msec)] : échec passager
## Prochain moment où un échec de tuile peut s'écrire au journal, et ceux tus depuis le dernier.
var _fail_log_next: int = 0
var _fail_unlogged: int = 0

## Une ligne au plus par intervalle (ms) pour les échecs de tuiles : voir _note_failure.
const FAIL_LOG_EVERY_MS := 30000

## Attente avant de redemander une tuile en échec passager (ms), par échec successif ; la
## dernière vaut ensuite à chaque nouvel échec. Les tests la mettent à zéro.
var retry_delays_ms: PackedInt32Array = PackedInt32Array([2000, 5000, 15000, 30000])


## URL de base du service de tuiles, ou "" quand le streaming est éteint.
##
## Même idiome que PropNet.prof_on : ligne de commande, puis variable d'environnement,
## puis ini. C'est un réglage de DÉPLOIEMENT — il ne peut pas vivre dans une ressource de
## planète versionnée, puisqu'il diffère entre poste de dev, préprod et production.
##
## Éteint par défaut : sans lui, rien ne change pour les planètes qui lisent leur pack
## local, ce qui est le cas de toutes aujourd'hui.
## With [param planet], that body's tile override (StreamChannel.override_for) comes right after
## the command line and the environment.
static func configured_base_url(planet: String = "") -> String:
	var explicit := explicit_base_url()
	if explicit != "":
		return explicit
	var own := str(StreamChannel.override_for(planet).get("tiles_url", ""))
	if own != "":
		return own
	var args: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	var ini: String = "server.ini" if OS.has_feature("dedicated_server") else "client.ini"
	for a: String in args:
		if a.contains("srvini="):
			ini = a.split("=")[1]
	var cfg := ConfigFile.new()
	if cfg.load(ini) != OK:
		return ""
	return str(cfg.get_value("stream", "tiles_url", ""))


## The tile service set for every body on the command line (--tile-stream=) or in the environment
## (DS_TILE_STREAM), "" when neither sets it.
static func explicit_base_url() -> String:
	for a: String in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if a.begins_with("--tile-stream="):
			return a.split("=", true, 1)[1]
	return OS.get_environment("DS_TILE_STREAM")


## Construit une source prête à l'emploi pour cette planète, ou null.
##
## Null couvre les deux cas normaux : aucun service configuré, et service injoignable. Un
## service en panne ne doit pas empêcher de jouer — la planète retombe simplement sur son
## pack local, qui est le comportement d'aujourd'hui.
##
## [param queue_floor] faux laisse le plancher à l'appelant : RemoteModifierPack le récupère
## lui-même, de façon synchrone, et un second téléchargement concurrent serait du gâchis.
static func for_planet(planet_name: String, queue_floor: bool = true) -> RemoteTileSource:
	var url := configured_base_url(planet_name)
	if url == "" or planet_name == "":
		return null
	var src := RemoteTileSource.new()
	if not src.open_planet(url, planet_name):
		# Le code compte : 0 = injoignable (DNS, port, TLS), 3xx = une base mal écrite
		# (http:// pour un service qui redirige), 404 = corps absent du service.
		if src.last_http_code == HTTP_NOT_IN_CHANNEL:
			print("[RemoteTileSource] '%s' absent du canal %s — pack local" % [planet_name, StreamChannel.configured_name()])
		else:
			print("[RemoteTileSource] indisponible pour '%s' (%s, http=%d) — pack local"
					% [planet_name, url, src.last_http_code])
		return null
	# Les objets d'une version sont immuables, donc jamais périmés : le changement de
	# version est le seul moment où l'on jette.
	var dropped := src.purge_other_versions()
	var budget := TileCacheLru.configured_budget_mb()
	if budget > 0:
		src.lru = TileCacheLru.new()
		src.lru.set_budget_mb(budget)
		src.lru.open("%s%s/%s/" % [src.cache_root, src.planet, src.version])
	src.start()
	# À l'approche de la planète, pas au menu : une requête, au moment où cela devient
	# utile. Sur le fil, donc sans jamais retarder l'affichage.
	if src.floor_nside_max > 0 and queue_floor:
		src._enqueue(0, 0, JOB_FLOOR)
	print("[RemoteTileSource] '%s' version=%s tile_res=%d n%d..n%d%s%s"
			% [planet_name, src.version, src.tile_res, src.nside_min, src.nside_max,
			" (%d ancienne(s) version(s) purgée(s))" % dropped if dropped else "",
			"  %s" % src.lru.stat_line() if src.lru != null else "  cache non borné"])
	# Cette ligne est la poignée de main : la même dans le journal du client et dans celui
	# du serveur veut dire mêmes versions pour tous les corps. Différente, c'est un écart
	# de canal, et il faut le voir avant qu'un joueur ne tombe à travers le sol.
	print("[StreamChannel] %s" % StreamChannel.fingerprint(planet_name))
	if not src.from_channel:
		push_warning("[StreamChannel] '%s' résolu par latest.json, hors canal : rien ne "
				% planet_name
				+ "garantit que le serveur serve la même version.")
	return src


## Lit le pointeur de version et s'auto-configure. Rend false si le service est injoignable
## ou répond autre chose que le pointeur attendu.
func open_planet(p_base_url: String, p_planet: String) -> bool:
	_net_lock()
	base_url = p_base_url.rstrip("/")
	planet = p_planet
	# Le canal d'abord : un manifeste unique fixe la version des dix-neuf corps à la fois,
	# donc client et serveur qui partagent le canal partagent les versions sans avoir rien
	# à négocier. Le pointeur par corps reste le repli quand aucun canal n'est servi.
	var planets := StreamChannel.resolve(base_url, _request, planet)
	var d: Dictionary = planets.get(planet, {})
	from_channel = not d.is_empty()
	if not from_channel and not planets.is_empty():
		# Un canal servi fait foi : un corps qui n'y est pas n'est pas publié pour lui. Le demander
		# quand même par latest.json bloquait le thread principal sur des réponses inutiles (404,
		# ou une version hors canal sans floor.bin) : ~400 ms par lune à l'arrivée, 2026-12-05.
		last_http_code = HTTP_NOT_IN_CHANNEL
		return false
	if not from_channel:
		var res: Array = _request("%s/%s/latest.json" % [base_url, planet])
		last_http_code = int(res[0])
		if res[0] != 200:
			return false
		d = StreamChannel.parse_object(
				(res[1] as PackedByteArray).get_string_from_utf8())
		if d.is_empty():
			return false
	version = str(d.get("data_version", ""))
	tile_res = int(d.get("tile_res", 0))
	nside_min = int(d.get("nside_min", 1))
	nside_max = int(d.get("nside_max", 0))
	shard_tiles = int(d.get("shard_tiles", 4096))
	floor_nside_max = int(d.get("floor_nside_max", 0))
	dataset = str(d.get("dataset", ""))
	if dataset == "file":
		return version != ""  # un fichier entier : ni niveaux ni tuiles
	# Un pack de modificateurs n'a pas de tile_res : ses tuiles sont de taille variable.
	# Un pack de lignes (LineBake) non plus : un Dictionary par région.
	return version != "" and (tile_res > 0 or dataset == "modifiers" or dataset == "lines") \
			and nside_max > 0


## Objets d'une version déjà demandés et absents du service : demandés une fois par session.
var _missing_objects: Dictionary = {}


## Un objet entier de la version courante ([param object_name], ex. grade_profiles.pack) : le chemin
## de sa copie dans le cache, téléchargée une fois par version — BLOQUANT, donc à n'appeler qu'au
## démarrage d'une planète, comme on lisait le fichier embarqué. "" quand le service ne l'a pas.
## L'objet est servi dans l'enveloppe DSTL d'une tuile : une page d'erreur mise en cache à sa place
## est rejetée par sa magie, un objet corrompu par son CRC.
func fetch_object(object_name: String) -> String:
	if version == "":
		return ""
	var path := "%s%s/%s/%s" % [cache_root, planet, version, object_name]
	if FileAccess.file_exists(path):
		return path
	if _missing_objects.has(object_name):
		return ""
	var url := "%s/%s/%s/%s" % [base_url, planet, version, object_name]
	var res: Array = _request(url, true)
	var code := int(res[0])
	var payload := decode_envelope(res[1]) if code == 200 else PackedByteArray()
	if payload.is_empty() or not AtomicFile.write_buffer(path, payload):
		_missing_objects[object_name] = true
		# Le corps est publié (open_planet l'a trouvé) : un objet qui n'arrive pas est une
		# panne à voir, pas un cas normal. Une fois par objet et par session.
		var why := "délai d'inactivité de %d ms dépassé, ou connexion coupée" % request_timeout_ms \
				if code == 0 else ("objet invalide (enveloppe ou CRC)" if code == 200
				else "réponse HTTP %d" % code)
		if code == 200 and not payload.is_empty():
			why = "écriture impossible dans %s" % path
		push_warning("[RemoteTileSource] '%s' : %s non reçu — %s ; %s reçus en %d ms (%s)"
				% [planet, object_name, why, human_bytes(int(res[2])), int(res[3]), url])
		return ""
	return path


## Fichier [param object_name] du corps [param body] (ex. "tarsis_3.lines", publié par
## publish_tiles.py en mode fichier) : chemin de sa copie en cache, "" sans service ou sans ce
## corps. Bloquant au premier appel d'une version ; aucun fil de téléchargement n'est démarré, et
## les versions précédentes du corps sont purgées.
static func fetch_file(body: String, object_name: String) -> String:
	var url := configured_base_url(body)
	if url == "" or body == "":
		return ""
	var src := RemoteTileSource.new()
	if not src.open_planet(url, body):
		# Le cas normal d'un corps sans fichier publié (une lune sans ligne) : pas d'alerte.
		return ""
	if src.dataset != "file":
		push_warning("[RemoteTileSource] '%s' est servi comme jeu « %s », pas comme fichier : "
				% [body, src.dataset] + "%s ignoré (client et service de versions différentes ?)"
				% object_name)
		return ""
	src.purge_other_versions()
	return src.fetch_object(object_name)


## Répertoire d'un shard, côté service.
func shard_url(nside: int, ipix: int) -> String:
	@warning_ignore("integer_division")
	var shard := ipix / shard_tiles
	return "%s/%s/%s/n%d/f%d" % [base_url, planet, version, nside, shard]


func tile_url(nside: int, ipix: int) -> String:
	return "%s/f%d.bin" % [shard_url(nside, ipix), ipix]


## Chemin du cache disque. La version en fait partie : purger une ancienne version est un
## simple effacement de répertoire, et deux versions ne peuvent pas se mélanger.
## Objet unique portant les niveaux grossiers. Une requête au lieu de ~1020.
func floor_url() -> String:
	return "%s/%s/%s/floor.bin" % [base_url, planet, version]


## Témoin de plancher déjà éclaté dans le cache. Dans le répertoire de version, donc un
## ré-export le laisse derrière lui avec le reste de l'ancienne version.
func floor_marker_path() -> String:
	return "%s%s/%s/floor.done" % [cache_root, planet, version]


func tile_cache_path(nside: int, ipix: int) -> String:
	@warning_ignore("integer_division")
	var shard := ipix / shard_tiles
	return "%s%s/%s/n%d/f%d/f%d.bin" % [cache_root, planet, version, nside, shard, ipix]


## Décode l'enveloppe de 12 octets posée par publish_tiles.py.
## Rend un tableau vide si la magie ou le CRC ne collent pas — c'est-à-dire si l'objet
## n'est pas une tuile (page d'erreur mise en cache) ou s'il est corrompu. TLS ne couvre
## ni l'un ni l'autre.
static func decode_envelope(blob: PackedByteArray) -> PackedByteArray:
	if blob.size() < TILE_HEADER:
		return PackedByteArray()
	if blob.decode_u32(0) != TILE_MAGIC:
		return PackedByteArray()
	var crc := blob.decode_u32(4)
	var flags := blob.decode_u32(8)
	var payload := blob.slice(TILE_HEADER)
	if _crc32(payload) != crc:
		return PackedByteArray()
	if (flags & FLAG_DEFLATE) != 0:
		# decompress() exige la taille attendue ; decompress_dynamic ne l'exige pas.
		return payload.decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)
	return payload


## Ce niveau fait-il partie de ce que le service publie pour ce corps ?
##
## Le manifeste donne [member nside_min]..[member nside_max] PAR CORPS, et les corps ne
## sont pas exportés à la même finesse : tarsis_3 va jusqu'à n1024, ses lunes s'arrêtent à
## n64. Or le niveau demandé vient du manifeste de chunks LOCAL, que plusieurs corps
## partagent — une lune réclamait donc n1024, que le service n'a jamais publié. Chaque
## chunk en attente redemandait la carte du shard à chaque frame, et chacune repartait en
## 404 : le journal du service n'était plus qu'un mur de 404 sur `n1024/.../present.bin`.
##
## Répondre NON sans requête est la bonne réponse, pas un pis-aller : l'appelant remonte
## alors d'un niveau (n1024 → n512 → … → n64) et retrouve l'ancêtre réellement publié.
func serves(nside: int) -> bool:
	return nside >= nside_min and nside <= nside_max


## Présence SANS BLOQUER, pour le thread principal.
##
## [method has_tile] va chercher la carte du shard en HTTP synchrone si elle manque. Appelé
## depuis le thread principal pour chaque chunk en attente à chaque frame, cela a fait
## tomber le jeu à 0,2 FPS : des dizaines d'allers-retours réseau par image. Cette
## variante ne consulte que ce qui est déjà là, met la carte en file si elle manque, et
## rend UNKNOWN — à charge pour l'appelant de différer le chunk.
func presence_of(nside: int, ipix: int) -> int:
	if not serves(nside):
		return PRESENCE_NO
	@warning_ignore("integer_division")
	var shard := ipix / shard_tiles
	var key := "n%d/f%d" % [nside, shard]
	_mutex.lock()
	var bits: Variant = _present.get(key)
	_mutex.unlock()
	if bits == null:
		_enqueue(nside, shard * shard_tiles, JOB_PRESENCE)
		return PRESENCE_UNKNOWN
	var packed: PackedByteArray = bits
	var i := ipix - shard * shard_tiles
	var byte := i >> 3
	if byte >= packed.size():
		return PRESENCE_NO
	return PRESENCE_YES if ((packed[byte] >> (i & 7)) & 1) == 1 else PRESENCE_NO


## La tuile est-elle publiée ? Va chercher la carte du shard si elle manque, donc
## BLOQUANT : réservé au fil de téléchargement. Le thread principal utilise presence_of().
func has_tile(nside: int, ipix: int) -> bool:
	if not serves(nside):
		return false
	@warning_ignore("integer_division")
	var shard := ipix / shard_tiles
	var key := "n%d/f%d" % [nside, shard]
	_mutex.lock()
	var known: bool = _present.has(key)
	_mutex.unlock()
	if not known:
		var res: Array = _request("%s/present.bin" % shard_url(nside, ipix))
		if res[0] != 200:
			# 404 est définitif : le shard n'a aucune tuile publiée. On retient une carte
			# vide, sans quoi presence_of rend UNKNOWN, remet le travail en file à la
			# frame suivante, et redemande la même carte indéfiniment. Tout autre code —
			# et 0, l'injoignable — est passager : ne rien retenir, pour réessayer.
			if res[0] == 404:
				_mutex.lock()
				_present[key] = PackedByteArray()
				_mutex.unlock()
			return false
		_mutex.lock()
		_present[key] = res[1]
		_net_count(0, 0, 1, (res[1] as PackedByteArray).size(), 0)
		_mutex.unlock()
	_mutex.lock()
	var bits: PackedByteArray = _present[key]
	_mutex.unlock()
	var i := ipix - shard * shard_tiles
	var byte := i >> 3
	if byte >= bits.size():
		return false
	return (bits[byte] >> (i & 7)) & 1 == 1


## Is this tile in the disk cache? Looks for the file, reads nothing. Main thread. A file once seen is not looked
## for again until the cache throws some away.
func on_disk(nside: int, ipix: int) -> bool:
	if not serves(nside):
		return false
	var state := "%s/%d" % [version, lru.stat_evicted if lru != null else 0]
	if state != _seen_state:
		_seen_state = state
		_seen.clear()
	var tile := Vector2i(ipix, nside)
	if _seen.has(tile):
		return true
	if not FileAccess.file_exists(tile_cache_path(nside, ipix)):
		return false
	_seen[tile] = true
	return true


## The tiles on_disk has seen, and the version and evictions they were seen at.
var _seen: Dictionary = {}
var _seen_state := ""


## Tuile depuis le cache disque, ou tableau vide. Ne déclenche AUCUN réseau.
##
## Une lecture ratée (fichier tenu par un autre programme, lecture courte) est refaite une fois. Un fichier abîmé
## s'en va : gardé, il ne serait jamais retéléchargé, et ses chunks resteraient sans biome ni relief à chaque partie.
func take(nside: int, ipix: int) -> PackedByteArray:
	var path := tile_cache_path(nside, ipix)
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var damaged := false
	for attempt in 2:
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var raw := f.get_buffer(f.get_length())
		f.close()
		var tile := decode_envelope(raw)
		if not tile.is_empty():
			if lru != null:
				lru.touch(nside, path)
			return tile
		damaged = attempt == 1
	if damaged:
		_drop_damaged(nside, path)
	return PackedByteArray()


## Jette la tuile abîmée [param path] pour qu'elle revienne du service : par la file comme toute tuile absente, ou
## avec le plancher (sans son témoin, fetch_floor réécrit les seules tuiles qui manquent).
func _drop_damaged(nside: int, path: String) -> void:
	push_warning("[RemoteTileSource] tuile abîmée jetée, à retélécharger : %s" % path)
	DirAccess.remove_absolute(path)
	if nside <= floor_nside_max:
		DirAccess.remove_absolute(floor_marker_path())
		_enqueue(0, 0, JOB_FLOOR)


## Récupère la tuile et la met en cache. Bloquant : réservé au préchargement hors du
## chemin critique, jamais depuis une tâche de mesh.
func fetch_now(nside: int, ipix: int) -> bool:
	# Déjà en cache : le prefetch redemande volontiers ce qu'il a déjà, et sans ce test
	# chaque redemande re-téléchargerait la tuile.
	if FileAccess.file_exists(tile_cache_path(nside, ipix)):
		if lru != null:
			lru.touch(nside, tile_cache_path(nside, ipix))
		return true
	if _quit or not has_tile(nside, ipix):
		return false
	var url := tile_url(nside, ipix)
	if not _may_ask(url):
		return false
	var res: Array = _request(url)
	var code := int(res[0])
	if code != 200 or decode_envelope(res[1]).is_empty():
		_note_failure(url, code, res)
		_net_count(0, 0, 0, 0, 1)
		return false
	_net_count(1, (res[1] as PackedByteArray).size(), 0, 0, 0)
	_mutex.lock()
	_retry.erase(url)
	_mutex.unlock()
	var path := tile_cache_path(nside, ipix)
	if not AtomicFile.write_buffer(path, res[1]):
		return false
	if lru != null:
		lru.admit(nside, path)
	return true


## Peut-on demander [param url] maintenant ? Non pour une tuile absente du service (404), ni
## pour une tuile en échec passager tant que son délai d'attente court.
func _may_ask(url: String) -> bool:
	_mutex.lock()
	var ok: bool = not _misses.has(url) \
			and Time.get_ticks_msec() >= int((_retry.get(url, [0, 0]) as Array)[1])
	_mutex.unlock()
	return ok


## Did the service answer that this tile does not exist (404), though its presence map announces it? It never comes.
func is_lost(nside: int, ipix: int) -> bool:
	_mutex.lock()
	var lost: bool = _misses.has(tile_url(nside, ipix))
	_mutex.unlock()
	return lost


## Retient l'échec de la tuile [param url] ([param res] : la réponse de _request).
##
## Seul un 404 est définitif : la tuile n'est pas sur le service, la redemander ne servirait à
## rien (c'est une incohérence, la carte de présence l'annonçait). Tout le reste est passager
## — délai dépassé, connexion coupée, réponse 5xx, transfert tronqué qui ne passe pas le CRC —
## et la tuile se redemande après [member retry_delays_ms]. Toutes étaient abandonnées pour la
## session : le chunk qui l'attendait restait différé sans fin, sans un mot dans le journal, et
## le joueur arrivé en vaisseau à la raffinerie de tarsis_3 n'avait pas de sol — rendu par un
## retour au menu, qui recrée la source (2026-11-28).
##
## Un message au plus toutes les [constant FAIL_LOG_EVERY_MS] : une coupure fait échouer des
## centaines de tuiles d'un coup, et chaque ligne de journal coûte (pont OTel).
func _note_failure(url: String, code: int, res: Array) -> void:
	var now := Time.get_ticks_msec()
	var final := code == 404
	var tries := 0
	var wait := 0
	_mutex.lock()
	if final:
		_misses[url] = true
		_retry.erase(url)
	else:
		tries = int((_retry.get(url, [0, 0]) as Array)[0]) + 1
		if not retry_delays_ms.is_empty():
			wait = retry_delays_ms[mini(tries, retry_delays_ms.size()) - 1]
		_retry[url] = [tries, now + wait]
	var say := now >= _fail_log_next
	var others := _fail_unlogged
	if say:
		_fail_log_next = now + FAIL_LOG_EVERY_MS
		_fail_unlogged = 0
	else:
		_fail_unlogged += 1
	_mutex.unlock()
	if not say:
		return
	var what := "abandonnée : absente du service malgré sa carte de présence" if final \
			else "redemandée dans %.0f s (échec %d)" % [wait / 1000.0, tries]
	push_warning("[RemoteTileSource] '%s' : tuile non reçue — %s ; %s reçus en %d ms ; %s (%s)%s"
			% [planet, failure_cause(code, request_timeout_ms), human_bytes(int(res[2])),
			int(res[3]), what, url,
			" — et %d autre(s) échec(s) depuis le message précédent" % others if others > 0 else ""])


## Pourquoi une requête n'a rien rendu d'utilisable, pour le journal.
static func failure_cause(code: int, timeout_ms: int) -> String:
	if code == 0:
		return "délai de %d ms dépassé, ou connexion coupée" % timeout_ms
	if code == 200:
		return "objet invalide (enveloppe ou CRC)"
	return "réponse HTTP %d" % code


## Récupère le plancher et l'éclate dans le cache. Bloquant : fil de téléchargement seul.
##
## Les niveaux grossiers ne servent pas au sol — mesuré sur une session réelle, 9 % d'entre
## eux sont lus — mais à la planète vue de loin, dont on balaye toute la sphère. Les
## demander une par une coûte ~1020 allers-retours, soit des minutes sur un vrai réseau
## pour 1,9 Mio ; ici c'est une requête, au moment où l'on approche de la planète.
##
## Rend le nombre de tuiles écrites. 0 couvre aussi bien « déjà fait » que « pas de
## plancher servi » : dans les deux cas il n'y a rien à faire et les tuiles isolées
## restent le chemin de repli.
##
## Un seul appelant en pratique — le travail JOB_FLOOR mis en file par for_planet. Deux
## appels concurrents ne corrompent rien, chaque tuile étant écrite seule et sautée si
## elle existe déjà, mais ils téléchargent l'objet deux fois : le témoin ne peut pas les
## départager puisqu'il n'est posé qu'à la fin. Ne l'appelez donc pas à la main pendant
## que le fil tourne.
func fetch_floor() -> int:
	if floor_nside_max <= 0 or FileAccess.file_exists(floor_marker_path()):
		return 0
	var res: Array = _request(floor_url(), true)
	if res[0] != 200:
		_net_count(0, 0, 0, 0, 1)
		return 0
	var blob: PackedByteArray = res[1]
	var entries := decode_floor(blob)
	if entries.is_empty():
		_net_count(0, 0, 0, 0, 1)
		return 0
	_net_count(0, 0, 1, blob.size(), 0)
	var n := 0
	for e: Dictionary in entries:
		var path := tile_cache_path(e["nside"], e["ipix"])
		if FileAccess.file_exists(path):
			continue
		if not AtomicFile.write_buffer(path, e["blob"]):
			continue
		n += 1
	# Le témoin n'est posé qu'une fois tout écrit : un arrêt en cours de route se
	# retraduit par un nouveau téléchargement, pas par un plancher à trous.
	AtomicFile.write_string(floor_marker_path(), "%d" % entries.size())
	return n


## Index du plancher, ou tableau vide si l'objet n'en est pas un.
##
## Les charges utiles sont les octets EXACTEMENT servis pour une tuile isolée : on les
## écrit tels quels dans le cache, sans les décoder. Un plancher et une tuile ne peuvent
## donc pas diverger, et le CRC de chacune sera vérifié à la lecture comme d'habitude.
static func decode_floor(blob: PackedByteArray) -> Array:
	if blob.size() < FLOOR_HEADER:
		return []
	if blob.decode_u32(0) != FLOOR_MAGIC or blob.decode_u32(4) != 1:
		return []
	var count := blob.decode_u32(8)
	if FLOOR_HEADER + count * FLOOR_ENTRY > blob.size():
		return []
	var out: Array = []
	for k in count:
		var at := FLOOR_HEADER + k * FLOOR_ENTRY
		var off := blob.decode_u32(at + 8)
		var length := blob.decode_u32(at + 12)
		if off + length > blob.size():
			return []
		out.append({
			"nside": blob.decode_u32(at),
			"ipix": blob.decode_u32(at + 4),
			"blob": blob.slice(off, off + length),
		})
	return out


## Supprime du cache toutes les versions de cette planète sauf celle en cours.
## Le changement de version est le seul moment où l'on jette : les objets d'une version
## donnée sont immuables, donc jamais périmés.
func purge_other_versions() -> int:
	var root := "%s%s/" % [cache_root, planet]
	var d := DirAccess.open(root)
	if d == null:
		return 0
	var removed := 0
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if d.current_is_dir() and name != version:
			_remove_tree(root + name)
			removed += 1
		name = d.get_next()
	d.list_dir_end()
	return removed


## Les sources dont les fils tournent, pour [method stop_all]. Une source arrêtée en sort.
static var _running: Array[RemoteTileSource] = []
static var _running_mutex: Mutex = Mutex.new()


## _running_mutex, created on first use: as _net_lock, this script is not @tool, so in the editor its
## static initializers never run: the mutex and the list stay null (start() died on .lock(), 2026-11-20).
static func _running_lock() -> Mutex:
	if _running_mutex == null:
		_running_mutex = Mutex.new()
		_running = []
	return _running_mutex


## Arrête les fils de toutes les sources encore démarrées. Appelé à la sortie (GameOrchestrator._exit_tree) :
## personne n'arrête le pack de modificateurs partagé (RemoteModifierPack.shared_for), ni la source d'une
## PlanetData sans PlanetTerrain (tests, carte stellaire). Leurs fils tournaient encore quand le moteur
## démontait ses singletons ("Cannot call method 'get_ticks_msec' on a null value", puis signal 11).
static func stop_all() -> void:
	_running_lock().lock()
	var running := _running.duplicate()
	_running_lock().unlock()
	for src: RemoteTileSource in running:
		src.stop()


## Démarre les fils de téléchargement. Idempotent.
func start() -> void:
	if not _threads.is_empty():
		return
	_quit = false
	_running_lock().lock()
	_running.append(self)
	_running_lock().unlock()
	for _i in maxi(download_threads, 1):
		var t := Thread.new()
		t.start(_worker)
		_threads.append(t)


## Arrête les fils et les attend. À appeler avant de libérer la source.
func stop() -> void:
	if _threads.is_empty():
		return
	_mutex.lock()
	_quit = true
	_mutex.unlock()
	for _t in _threads:
		_sem.post()
	for t in _threads:
		t.wait_to_finish()
	_threads.clear()
	_running_lock().lock()
	_running.erase(self)
	_running_lock().unlock()
	_mutex.lock()
	_links.clear()
	_mutex.unlock()
	if lru != null:
		lru.save()


## Give up every download in progress and refuse new ones, without waiting: the requests of other
## threads (fetch_now from a chunk task) return at once instead of running to their timeout. For a
## source about to be stopped; start() takes downloads up again.
func abort() -> void:
	_mutex.lock()
	_quit = true
	_mutex.unlock()


## Met une tuile en file. Ne bloque pas et ne redemande jamais deux fois la même.
## Sans effet si la tuile est déjà en cache ou si la carte de présence la nie.
func queue(nside: int, ipix: int) -> void:
	if not serves(nside):
		return
	# Déjà sur disque : rien à télécharger. Le préchargement (TileResidency.prefetch) refait
	# son anneau toutes les 5 s, même à l'arrêt — ~90 tuiles, tous niveaux, déjà en cache pour
	# la plupart — et chacune réveillait un fil de téléchargement pour rien : 10 000 sur un vol
	# EVA de 3 minutes, pour une seule réellement téléchargée (2026-10-02).
	if FileAccess.file_exists(tile_cache_path(nside, ipix)):
		return
	# En échec, pas avant son heure : le terrain redemande la tuile qu'il attend à chaque passe, et
	# le fil la sortirait de la file pour la refuser aussitôt, en boucle.
	if not _may_ask(tile_url(nside, ipix)):
		return
	_enqueue(nside, ipix, JOB_TILE)


func _enqueue(nside: int, ipix: int, kind: int) -> void:
	var key := "%d/%d/%d" % [kind, nside, ipix]
	var job := Vector3i(ipix, nside, kind)
	var dir := HEALPix.pix2vec_nest(nside, ipix) if kind == JOB_TILE else Vector3.ZERO
	var since := Time.get_ticks_msec()
	_mutex.lock()
	var known: bool = _queued.has(key)
	if not known:
		_queued[key] = true
		if kind == JOB_TILE:
			var id := _next_tile_id
			_next_tile_id += 1
			_tile_jobs[id] = [job, dir, since]
			var rank := Vector2(-_tile_score(dir, since), -id)
			_tiles.insert(_tiles.bsearch(rank), rank)
			stat_requested += 1
		else:
			_urgent.append(job)
			_urgent_since.append(since)
	_mutex.unlock()
	if not known:
		_sem.post()


## L'état du téléchargement, pour ClientPerf : la file (taille, attente de la plus ancienne en ms)
## et les cumuls — demandées, servies, refusées, temps passé à télécharger (µs).
func queue_stats() -> Dictionary:
	_mutex.lock()
	var now := Time.get_ticks_msec()
	var first := now
	for t in _urgent_since:
		first = mini(first, t)
	for rec: Array in _tile_jobs.values():
		first = mini(first, int(rec[2]))
	var out := {"queued": _urgent.size() + _tiles.size(), "oldest_ms": now - first,
		"requested": stat_requested,
		"fetched": stat_fetched, "failed": stat_failed, "fetch_usec": stat_fetch_usec,
		"downloaded": stat_downloaded, "already_cached": stat_already_cached}
	_mutex.unlock()
	return out


## D'où regarde la caméra, en direction normée dans le repère de la planète (thread principal).
##
## [param view]: where it looks, in the same frame — the tiles in view go before those behind it
## (PlanetLod.view_weight). Zero for none.
func set_focus(dir: Vector3, view: Vector3 = Vector3.ZERO) -> void:
	var along := view - dir * view.dot(dir)
	var tangent := along.normalized() if along.length_squared() > 1e-6 else Vector3.ZERO
	_mutex.lock()
	_focus_dir = dir
	_focus_view = tangent
	# Ranked again by the next pop (_take_next), once the camera has moved or turned enough to
	# change what comes first — not on every update.
	if (_ranked_focus == Vector3.ZERO) != (dir == Vector3.ZERO) \
			or _ranked_focus.angle_to(dir) > RERANK_FOCUS_RAD \
			or (tangent != Vector3.ZERO and tangent.dot(_ranked_view) < PlanetLod.VIEW_RERANK_DOT):
		_rerank_due = true
	_mutex.unlock()


## A tile's rank in the queue (lower first): [method tile_priority] around the focus, or the time it
## was queued when there is no camera (arrival order). Under _mutex.
func _tile_score(dir: Vector3, since: int) -> float:
	if _focus_dir == Vector3.ZERO:
		return float(since)
	return tile_priority(dir, _focus_dir, _focus_view)


## Score every waiting tile for the current focus and sort them again. Under _mutex.
func _rerank_tiles() -> void:
	for i in _tiles.size():
		var id := -int(_tiles[i].y)
		var rec: Array = _tile_jobs[id]
		_tiles[i] = Vector2(-_tile_score(rec[1], rec[2]), -id)
	_tiles.sort()
	_ranked_focus = _focus_dir
	_ranked_view = _focus_view
	_rerank_due = false


## Is anything waiting? Under _mutex.
func _has_work() -> bool:
	return not _urgent.is_empty() or not _tiles.is_empty()


## How far down the queue a tile at [param tile_dir] comes for a camera above [param focus]
## looking along [param view] (unit tangent or zero): its angular gap (1 − cos), stretched like a
## distance by [method PlanetLod.view_weight] for lying away from the view. Lower comes first.
static func tile_priority(tile_dir: Vector3, focus: Vector3, view: Vector3) -> float:
	var d := tile_dir.dot(focus)
	var gap := 1.0 - d
	if view == Vector3.ZERO:
		return gap
	var along := tile_dir - focus * d
	var l2 := along.length_squared()
	if l2 <= 1e-12:
		return gap
	return PlanetLod.view_stretched(gap, along.dot(view) / sqrt(l2))


## Le travail à servir maintenant (sous _mutex) : une carte de présence ou le plancher d'abord
## — ils débloquent tout le reste —, puis la tuile la plus proche de la caméra.
##
## La file était servie dans l'ordre d'arrivée. À froid, la première passe de LOD demande les
## tuiles de tout l'horizon d'un coup : les grossières, peu nombreuses, arrivaient vite et les
## chunks lointains se construisaient, tandis que les fines du sol sous les pieds attendaient
## leur tour — le paysage apparaissait de loin vers soi (2026-10-01).
func _take_next() -> Vector3i:
	if not _urgent.is_empty():
		_urgent_since.remove_at(0)
		return _urgent.pop_front()
	if _rerank_due:
		_rerank_tiles()
	var id := -int(_tiles.pop_back().y)
	var job: Vector3i = _tile_jobs[id][0]
	_tile_jobs.erase(id)
	return job


## Oublie qu'un travail était en file, une fois traité.
##
## _queued ne sert qu'à ne pas mettre deux fois le même travail en attente ; le garder
## indéfiniment en ferait un index de toutes les tuiles jamais demandées — plus d'un
## million d'entrées sur tarsis_3. Redemander est sans conséquence : fetch_now sort
## immédiatement quand la tuile est déjà en cache.
func _forget(kind: int, nside: int, ipix: int) -> void:
	_mutex.lock()
	_queued.erase("%d/%d/%d" % [kind, nside, ipix])
	_mutex.unlock()


## La connexion conservée du fil appelant, ou null s'il n'est pas un fil de téléchargement.
##
## Un HTTPClient partagé entre deux fils se corrompt : deux requêtes entrelacées sur le
## même flux ont donné un signal 11 dans les entrailles de HTTPClient, découvert en
## sondant le plancher pendant que le fil téléchargeait des tuiles. Chaque fil de
## téléchargement a donc la sienne, et tout autre appelant reçoit une connexion jetable —
## cela ne concerne que open_planet, une requête par planète.
func _own_link() -> Link:
	_mutex.lock()
	var link: Link = _links.get(OS.get_thread_caller_id())
	_mutex.unlock()
	return link


func _worker() -> void:
	_mutex.lock()
	_links[OS.get_thread_caller_id()] = Link.new()
	_mutex.unlock()
	while true:
		_sem.wait()
		_mutex.lock()
		if _quit:
			_mutex.unlock()
			return
		var item: Vector3i = _take_next() if _has_work() else Vector3i(-1, -1, 0)
		_mutex.unlock()
		if item.x < 0:
			continue
		if item.z == JOB_FLOOR:
			fetch_floor()
			_forget(item.z, item.y, item.x)
			continue
		if item.z == JOB_PRESENCE:
			# Rapatrie la carte du shard. C'est ce qui débloque presence_of() côté
			# thread principal, sans que celui-ci n'ait jamais touché au réseau.
			has_tile(item.y, item.x)
			_forget(item.z, item.y, item.x)
			continue
		var t0 := Time.get_ticks_usec()
		var was_cached := FileAccess.file_exists(tile_cache_path(item.y, item.x))
		var ok := fetch_now(item.y, item.x)
		var spent := Time.get_ticks_usec() - t0
		_mutex.lock()
		stat_fetch_usec += spent
		if ok:
			stat_fetched += 1
			if was_cached:
				stat_already_cached += 1
			else:
				stat_downloaded += 1
		else:
			stat_failed += 1
		_mutex.unlock()
		_forget(item.z, item.y, item.x)


## Une requête : [code, corps, octets reçus, durée en ms]. Le corps est vide sur échec ; les
## octets reçus comptent aussi ceux d'un corps abandonné, pour que l'appelant sache dire
## « 3,1 Mio reçus en 10 s » plutôt que « absent ».
##
## [param whole] : un objet ENTIER (plancher, bake des lignes), de plusieurs Mio. L'échéance
## du corps devient alors une échéance d'inactivité — elle repart à chaque bloc reçu — au lieu
## d'une échéance totale : un réseau lent finit par tout recevoir, un réseau muet échoue
## toujours en [member request_timeout_ms]. Une tuile garde l'échéance totale.
func _request(url: String, whole: bool = false) -> Array:
	var t0 := Time.get_ticks_msec()
	var res: Array
	if fetcher.is_valid():
		res = fetcher.call(url)
	else:
		res = _http_get(url, request_timeout_ms if whole else 0)
	var received: int = int(res[2]) if res.size() > 2 else (res[1] as PackedByteArray).size()
	return [res[0], res[1], received, Time.get_ticks_msec() - t0]


## Chemin par défaut. Synchrone : réservé au fil de téléchargement, jamais au thread
## principal. La connexion est [b]conservée[/b] d'une tuile à l'autre.
##
## Sur loopback le gain est modeste — mesuré sur nginx en local, 200 tuiles en 0,55 ms
## l'une avec une connexion neuve à chaque fois contre 0,43 ms en la conservant, soit
## 1,3×. Une poignée de main TCP y est quasi gratuite. Ce que la connexion conservée
## économise vraiment, c'est un aller-retour complet par tuile dès qu'il y a de la latence
## (davantage encore en TLS, où l'établissement coûte deux à trois RTT). Le prefetch en
## anneau demandant des dizaines de tuiles par déplacement, cela se voit sur un vrai
## réseau et jamais sur la machine de développement — d'où cette note.
func _http_get(url: String, idle_ms: int = 0) -> Array:
	var u := split_url(url)
	var host: String = u["host"]
	var port: int = u["port"]
	var path: String = u["path"]
	var tls: bool = u["tls"]
	var link := _own_link()
	if link == null:
		return _http_fresh(host, port, path, tls, idle_ms)
	# Une seule reprise : le serveur a le droit de fermer une connexion inactive, et cela
	# ne doit pas se traduire par une tuile manquante. Pas de reprise si des octets sont
	# arrivés : la connexion marchait, c'est le transfert qui a calé — le refaire depuis zéro
	# doublerait l'attente pour le même résultat.
	var res := _http_once(link, host, port, path, tls, idle_ms)
	if res[0] == 0 and int(res[2]) == 0:
		link.http = null
		res = _http_once(link, host, port, path, tls, idle_ms)
	return res


## Options TLS d'une connexion chiffrée, ou null pour du clair. Le client par défaut
## valide la chaîne avec le magasin d'autorités du système, ce que l'on veut : les
## tuiles décident du relief sous les pieds du joueur.
static func _tls_options(tls: bool) -> TLSOptions:
	return TLSOptions.client() if tls else null


## Découpe une URL en `{host, port, path, tls}`.
##
## Le schéma décide du chiffrement ET du port par défaut. C'était le trou : le schéma
## était jeté, toute base partait en clair sur le port 80, et un service en https
## répondait 301 vers lui-même. 301 n'est pas 200, donc open_planet rendait false et la
## planète retombait sur son pack local — sans une seule requête dans le journal du
## service, puisque la redirection est servie par un autre bloc que le site.
static func split_url(url: String) -> Dictionary:
	var parts := url.split("://", true, 1)
	var scheme: String = parts[0].to_lower() if parts.size() > 1 else "http"
	var rest: String = parts[1] if parts.size() > 1 else parts[0]
	var slash := rest.find("/")
	var host: String = rest.substr(0, slash) if slash >= 0 else rest
	var path: String = rest.substr(slash) if slash >= 0 else "/"
	var tls := scheme == "https"
	var port := 443 if tls else 80
	if host.contains(":"):
		var hp := host.split(":")
		host = hp[0]
		port = int(hp[1])
	return {"host": host, "port": port, "path": path, "tls": tls}


## Requête sur une connexion jetable, sans toucher à celle du fil de téléchargement.
func _http_fresh(host: String, port: int, path: String, tls: bool = false,
		idle_ms: int = 0) -> Array:
	var deadline := Time.get_ticks_msec() + request_timeout_ms
	var http := HTTPClient.new()
	if http.connect_to_host(host, port, _tls_options(tls)) != OK:
		return [0, PackedByteArray(), 0]
	if not _await(http, deadline, true):
		return [0, PackedByteArray(), 0]
	if http.request(HTTPClient.METHOD_GET, path, []) != OK:
		return [0, PackedByteArray(), 0]
	return _drain(http, deadline, idle_ms)


## Pause entre deux poll() sans nouvelle du réseau, en µs.
##
## Les boucles d'attente tournaient à vide : un fil occupait un cœur entier pendant chaque
## aller-retour (~27 ms). Invisible avec un seul fil ; avec six, six cœurs pris au terrain, à
## la physique et au jeu pendant tout un démarrage à froid.
const POLL_IDLE_USEC := 500


## Un poll(), puis une courte pause : l'attente d'une réponse ne doit pas occuper un cœur.
static func _poll(http: HTTPClient) -> void:
	http.poll()
	OS.delay_usec(POLL_IDLE_USEC)


## Attend que la connexion s'établisse, ou que l'échéance tombe. Rend false sur échéance.
func _await(http: HTTPClient, deadline: int, connecting: bool) -> bool:
	while http.get_status() == HTTPClient.STATUS_CONNECTING \
			or http.get_status() == HTTPClient.STATUS_RESOLVING:
		if _quit or Time.get_ticks_msec() > deadline:
			return false
		_poll(http)
	return http.get_status() == HTTPClient.STATUS_CONNECTED or not connecting


## Envoie la requête au bout et rend [code, corps, octets reçus]. [0, vide, n] sur échéance ou
## rupture, n comptant les octets du corps abandonné.
##
## [param idle_ms] > 0 : l'échéance du CORPS repart à chaque bloc reçu (objet entier, voir
## [method _request]). L'attente des en-têtes garde l'échéance totale [param deadline].
func _drain(http: HTTPClient, deadline: int, idle_ms: int = 0) -> Array:
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		if _quit or Time.get_ticks_msec() > deadline:
			return [0, PackedByteArray(), 0]
		_poll(http)
	var code := http.get_response_code()
	if code == 0:
		return [0, PackedByteArray(), 0]
	var body := PackedByteArray()
	if idle_ms > 0:
		deadline = Time.get_ticks_msec() + idle_ms
	while http.get_status() == HTTPClient.STATUS_BODY:
		if _quit or Time.get_ticks_msec() > deadline:
			return [0, PackedByteArray(), body.size()]
		http.poll()
		var chunk := http.read_response_body_chunk()
		if chunk.is_empty():
			OS.delay_usec(POLL_IDLE_USEC)
		elif idle_ms > 0:
			deadline = Time.get_ticks_msec() + idle_ms
		body.append_array(chunk)
	_net_lock().lock()
	net_requests += 1
	_net_mutex.unlock()
	return [code, body, body.size()]


## Une requête sur la connexion du fil, qu'elle rouvre si besoin. [0, vide] signale une
## connexion inutilisable — à l'appelant de réessayer une fois.
func _http_once(link: Link, host: String, port: int, path: String, tls: bool = false,
		idle_ms: int = 0) -> Array:
	var deadline := Time.get_ticks_msec() + request_timeout_ms
	if link.http == null or link.host != host or link.port != port or link.tls != tls \
			or link.http.get_status() != HTTPClient.STATUS_CONNECTED:
		link.http = HTTPClient.new()
		link.host = host
		link.port = port
		link.tls = tls
		if link.http.connect_to_host(host, port, _tls_options(tls)) != OK:
			link.http = null
			return [0, PackedByteArray(), 0]
		if not _await(link.http, deadline, true):
			link.http = null
			return [0, PackedByteArray(), 0]
	if link.http.request(HTTPClient.METHOD_GET, path, []) != OK:
		return [0, PackedByteArray(), 0]
	var res := _drain(link.http, deadline, idle_ms)
	if res[0] == 0:
		link.http = null
	return res


static func _remove_tree(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if d.current_is_dir():
			_remove_tree(path.path_join(name))
		else:
			d.remove(path.path_join(name))
		name = d.get_next()
	d.list_dir_end()
	DirAccess.remove_absolute(path)


## CRC32 (polynôme IEEE réfléchi), le même que zlib.crc32 côté publieur.
## Godot n'expose pas de CRC32, et l'octet de travers que ce contrôle attrape ne se
## verrait autrement qu'en jeu, sous la forme d'un relief faux.
static var _crc_table: PackedInt64Array = _build_crc_table()


static func _build_crc_table() -> PackedInt64Array:
	var t := PackedInt64Array()
	t.resize(256)
	for i in 256:
		var c := i
		for _k in 8:
			c = (0xEDB88320 ^ (c >> 1)) if (c & 1) != 0 else (c >> 1)
		t[i] = c
	return t


static func _crc32(data: PackedByteArray) -> int:
	# L'initialiseur de variable statique n'a pas toujours tourné quand on arrive ici :
	# depuis l'éditeur, la table était vide et chaque octet indexait hors bornes. Le CRC
	# rendu était alors faux, decode_envelope rejetait la tuile, et l'absence de terrain
	# ne se lisait nulle part comme un problème de CRC. On la construit donc à la demande.
	# Deux fils peuvent la bâtir en même temps sans dommage : ils écrivent la même table,
	# et l'affectation d'un PackedArray est une copie de valeur.
	if _crc_table.size() != 256:
		_crc_table = _build_crc_table()
	var c := 0xFFFFFFFF
	for i in data.size():
		c = _crc_table[(c ^ data[i]) & 0xFF] ^ (c >> 8)
	return c ^ 0xFFFFFFFF
