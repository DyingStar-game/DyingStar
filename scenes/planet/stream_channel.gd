class_name StreamChannel
extends RefCounted
## Quel canal de tuiles ce processus utilise, et quelle version chaque corps y prend.
##
## Un canal est un manifeste `corps → version`, servi en un objet :
## `<base>/channels/<canal>.json`. Les arborescences de tuiles vivent en
## `<base>/<corps>/<version>/` et sont immuables : elles ne portent pas le nom du canal.
## Promouvoir, c'est donc faire monter le manifeste d'un cran sans recopier un octet, et
## la version servie en dev est littéralement la même que celle qui passe en preprod.
##
## [b]C'est là toute la poignée de main de version.[/b] Client et serveur ne négocient
## rien : ils résolvent le même nom de canal, lisent le même manifeste et obtiennent les
## mêmes versions par construction. Il ne reste qu'un risque, qu'ils soient sur des canaux
## différents — et [method fingerprint] est fait pour le rendre visible d'un coup d'œil
## dans deux journaux, sans nouveau message réseau.
##
## Cycle de vie, du moins stable au plus stable :
## [codeblock]
## unstable  →  dev  →  preprod  →  prod
## [/codeblock]

## Du moins stable au plus stable.
const CHANNELS := ["unstable", "dev", "preprod", "prod"]

## Canal retenu quand rien n'est configuré : celui que tous les développeurs partagent.
const DEFAULT_CHANNEL := "dev"

## Fichier estampillé au build. C'est la réponse au cas preprod : client et serveur y sont
## construits ensemble, donc écrire le canal dans le build les lie sans qu'aucun des deux
## n'ait à être configuré au déploiement.
const STAMP_PATH := "res://stream_channel.json"

## Manifeste résolu, partagé par toutes les planètes du processus. Le résoudre une fois
## évite dix-neuf requêtes là où une suffit, et surtout garantit que les dix-neuf corps
## viennent du MÊME manifeste : une promotion en cours de partie ne peut pas livrer
## tarsis_3 dans une version et sa lune dans une autre.
## One manifest per tile service ("base|channel" → body → block): a body with a tile override
## ([constant OVERRIDES_PATH]) reads another service than the rest of the process.
static var _resolved: Dictionary = {}
## The service key each body was resolved on, and the last key resolved (for a caller naming no body).
static var _key_of: Dictionary = {}
static var _last_key: String = ""
## Guards the manifests and the overrides; see [method _lock]. resolve() holds it across the fetch, so a
## second thread resolving the same service waits for the first's manifest instead of asking again (two bodies
## resolved together wrote the manifest while the other read it: signal 11 in fingerprint, 2026-12-15).
static var _mutex: Mutex = Mutex.new()

## This machine's tile services per body, outside the repository: one section per base body name
## (tarsis_4 serves tarsis_4, tarsis_4.mod and tarsis_4.lines), keys tiles_url and channel. Read only
## by the editor and the games it runs, never by a dedicated server or an exported game.
const OVERRIDES_PATH := "user://tile_overrides.cfg"
## [constant OVERRIDES_PATH] parsed (base body name → {tiles_url, channel}), read once.
static var _overrides: Dictionary = {}
static var _overrides_read := false


## Nom du canal, par la cascade habituelle du streaming :
## --tile-channel=, puis DS_TILE_CHANNEL, puis [stream] channel du .ini, puis
## l'estampille de build, puis DEFAULT_CHANNEL.
## With [param planet], the channel of that body's tile override ([method override_for]) comes
## right after the command line and the environment.
static func configured_name(planet: String = "") -> String:
	var args: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	for a: String in args:
		if a.begins_with("--tile-channel="):
			return _valid(a.split("=", true, 1)[1])
	var env := OS.get_environment("DS_TILE_CHANNEL")
	if env != "":
		return _valid(env)
	var own := str(override_for(planet).get("channel", ""))
	if own != "":
		return _valid(own)
	var ini: String = "server.ini" if OS.has_feature("dedicated_server") else "client.ini"
	for a: String in args:
		if a.contains("srvini="):
			ini = a.split("=")[1]
	var cfg := ConfigFile.new()
	if cfg.load(ini) == OK:
		var from_ini := str(cfg.get_value("stream", "channel", ""))
		if from_ini != "":
			return _valid(from_ini)
	return _valid(stamped_name())


## This machine's tile service for [param planet] ({tiles_url, channel}, either may be missing), {}
## when it has none, and for every body when the service is set on the command line or in the
## environment: those win over any override.
static func override_for(planet: String) -> Dictionary:
	if planet == "" or RemoteTileSource.explicit_base_url() != "":
		return {}
	return lookup(planet, overrides())


## The entry of [param table] (as [method parse_overrides] gives it) for [param planet], by its base
## body name: tarsis_4.mod and tarsis_4.lines read the entry of tarsis_4.
static func lookup(planet: String, table: Dictionary) -> Dictionary:
	var e: Variant = table.get(planet.get_slice(".", 0), {})
	return e if typeof(e) == TYPE_DICTIONARY else {}


## The sections of [param cfg] as base body name → {tiles_url, channel}, blank keys left out and
## sections with no key at all dropped.
static func parse_overrides(cfg: ConfigFile) -> Dictionary:
	var out := {}
	for section: String in cfg.get_sections():
		var entry := {}
		for key: String in ["tiles_url", "channel"]:
			var value := str(cfg.get_value(section, key, "")).strip_edges()
			if value != "":
				entry[key] = value
		if not entry.is_empty():
			out[section] = entry
	return out


## [constant OVERRIDES_PATH], read on first use by any thread, or {} outside the editor and its
## games (a dedicated server and an exported game never read it).
static func overrides() -> Dictionary:
	_lock().lock()
	if not _overrides_read:
		_overrides_read = true
		var cfg := ConfigFile.new()
		if OS.has_feature("editor") and not OS.has_feature("dedicated_server") \
				and cfg.load(OVERRIDES_PATH) == OK:
			_overrides = parse_overrides(cfg)
			for body: String in _overrides:
				print("[StreamChannel] %s: tiles from %s, channel %s (%s)" % [body,
						_overrides[body].get("tiles_url", "the .ini's service"),
						_overrides[body].get("channel", "of the .ini"), OVERRIDES_PATH])
	var out := _overrides
	_mutex.unlock()
	return out


## [member _mutex], created on first use: this script is not @tool, so in the editor its static
## initializers never run (RemoteTileSource._net_lock). The editor's first caller is the dock, on the
## main thread.
static func _lock() -> Mutex:
	if _mutex == null:
		_mutex = Mutex.new()
	return _mutex


## Canal écrit dans le build, ou "" s'il n'y en a pas.
static func stamped_name() -> String:
	if not FileAccess.file_exists(STAMP_PATH):
		return ""
	return str(parse_object(FileAccess.get_file_as_string(STAMP_PATH)).get("channel", ""))


## Un nom hors de la liste est une faute de frappe, pas un canal : mieux vaut retomber sur
## le défaut bruyamment que servir un manifeste inexistant en silence.
static func _valid(name: String) -> String:
	if name in CHANNELS:
		return name
	if name != "":
		push_warning("[StreamChannel] canal inconnu '%s' — repli sur '%s'"
				% [name, DEFAULT_CHANNEL])
	return DEFAULT_CHANNEL


## Objet JSON, ou {} si le texte n'en est pas un.
##
## JSON.parse_string() POUSSE une erreur moteur sur une entrée invalide. Or ce que l'on
## parse ici vient du réseau : une page d'erreur servie en 200 ferait crier le moteur à
## chaque tentative. L'instance rend un code, elle ne crie pas.
static func parse_object(text: String) -> Dictionary:
	var j := JSON.new()
	if j.parse(text) != OK:
		return {}
	return j.data if typeof(j.data) == TYPE_DICTIONARY else {}


static func url(base_url: String, channel: String) -> String:
	return "%s/channels/%s.json" % [base_url.rstrip("/"), channel]


## Résout le manifeste du canal une fois pour tout le processus.
##
## [param fetch] est un Callable(url) -> [code, PackedByteArray] ; les appelants passent
## celui de RemoteTileSource, et les tests le leur.
## Rend le dictionnaire `corps → bloc`, vide si le canal n'est pas servi — auquel cas
## l'appelant retombe sur le pointeur par corps, qui est le comportement d'avant.
## Once per tile service: [param planet] picks the channel ([method configured_name]) and is
## remembered on that service, for [method entry_for] and [method fingerprint].
static func resolve(base_url: String, fetch: Callable, planet: String = "") -> Dictionary:
	var channel := configured_name(planet)
	var key := "%s|%s" % [base_url.rstrip("/"), channel]
	_lock().lock()
	if _resolved.has(key):
		var known: Dictionary = _resolved[key]
		_remember(key, planet)
		_mutex.unlock()
		return known
	var res: Array = fetch.call(url(base_url, channel))
	var planets := {}
	if res[0] == 200:
		var got: Variant = parse_object(
				(res[1] as PackedByteArray).get_string_from_utf8()).get("planets", {})
		if typeof(got) == TYPE_DICTIONARY:
			planets = got
	_resolved[key] = planets
	_remember(key, planet)
	_mutex.unlock()
	return planets


## Note that [param planet] reads the service [param key] (under the lock).
static func _remember(key: String, planet: String) -> void:
	_last_key = key
	if planet != "":
		_key_of[planet] = key


## The manifest [param planet] was resolved on, else the last one resolved (under the lock).
static func _manifest_of(planet: String) -> Dictionary:
	return _resolved.get(_key_of.get(planet, _last_key), {})


## Bloc d'un corps dans le canal résolu, ou {} s'il n'y figure pas.
## {} est normal : un corps peut n'avoir jamais été promu jusqu'à ce cran.
static func entry_for(planet: String) -> Dictionary:
	_lock().lock()
	var e: Variant = _manifest_of(planet).get(planet, {})
	_mutex.unlock()
	return e if typeof(e) == TYPE_DICTIONARY else {}


## The version of [param planet] this process is served, from the manifests already read: never asks the
## network. "" while none was read, and for a body with a tile service of its own (override_for) not opened yet.
static func version_of(planet: String) -> String:
	_lock().lock()
	var opened := _key_of.has(planet)
	_mutex.unlock()
	if not opened and not override_for(planet).is_empty():
		return ""
	return str(entry_for(planet).get("data_version", ""))


## Empreinte courte de ce que ce processus a résolu : canal, nombre de corps, et un
## condensé des couples corps/version.
##
## Le seul écart que les canaux ne peuvent pas empêcher, c'est un client et un serveur
## sur des canaux DIFFÉRENTS. Cette ligne, dans les deux journaux, le montre sans qu'il
## faille comparer dix-neuf versions à la main ni ajouter un message réseau.
## Of the service [param planet] was resolved on, else of the last one resolved.
static func fingerprint(planet: String = "") -> String:
	_lock().lock()
	var key: String = _key_of.get(planet, _last_key)
	var planets := _manifest_of(planet)
	_mutex.unlock()
	var names: Array = planets.keys()
	names.sort()
	var acc := ""
	for n: String in names:
		var e: Variant = planets[n]
		acc += "%s=%s;" % [n, (e as Dictionary).get("data_version", "?") if e is Dictionary else "?"]
	var digest := "vide" if acc == "" else "%08x" % acc.hash()
	var channel := key.get_slice("|", 1) if key != "" else configured_name(planet)
	return "canal=%s corps=%d empreinte=%s" % [channel, names.size(), digest]


## Oublie le manifeste résolu. Pour les tests, et pour un changement de service en cours
## d'exécution.
static func reset() -> void:
	_lock().lock()
	_resolved = {}
	_key_of = {}
	_last_key = ""
	_mutex.unlock()
