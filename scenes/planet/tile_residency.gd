class_name TileResidency
extends RefCounted
## Quelles tuiles d'élévation un chunk exige, et comment les obtenir avant de le construire.
##
## Extrait de [PlanetData] : ces fonctions n'ont pas d'état propre, et le fichier avait
## atteint la limite de lignes du linter.
##
## C'est le point d'accroche de la phase 3 (docs/PLANET_CHUNK_STREAMING.md). Plutôt que de
## propager un état « pending » à travers l'échantillonneur — appelé des milliers de fois
## par chunk depuis WorkerThreadPool — on garantit la résidence AVANT de soumettre la tâche
## de mesh, et on diffère le chunk sinon. La tâche ne rencontre alors jamais de tuile
## manquante, et aucun thread n'attend jamais une socket.

## Tuiles dont la construction d'un chunk a réellement besoin.
##
## Pas seulement la sienne : le noyau bilinéaire de l'échantillonneur déborde d'un texel
## aux extrémités, dans les tuiles voisines (diagonales comprises). Précharger la seule
## tuile centrale laisserait donc des bords se rabattre sur la carte globale.
## La tuile qu'un chunk échantillonne : la sienne quand il est plus grossier que
## nside_max, sinon celle de son ancêtre au niveau d'échantillonnage.
static func chunk_tile(data: PlanetData, hp_nside: int, hp_ipix: int) -> Vector2i:
	var ns := data.sample_nside_for(hp_nside)
	var ip := hp_ipix
	var k := hp_nside
	while k > ns:
		k >>= 1
		ip >>= 2      # parent NESTED
	return Vector2i(ip, ns)


static func chunk_tile_set(data: PlanetData, hp_nside: int, hp_ipix: int) -> Array[Vector2i]:
	return _tile_and_around(chunk_tile(data, hp_nside, hp_ipix)).duplicate()


## Tile [param tile] and those around it. Kept: up to 64 chunks read the same one, and each asked for its
## neighbours again at every look (get_neighbors_nest does the whole face geometry over).
static func _tile_and_around(tile: Vector2i) -> Array[Vector2i]:
	_around_mutex.lock()
	var known: Variant = _around.get(tile)
	_around_mutex.unlock()
	if known != null:
		return known
	var out: Array[Vector2i] = [tile]
	for nb: int in HEALPix.get_neighbors_nest(tile.y, tile.x).values():
		if nb >= 0:
			out.append(Vector2i(nb, tile.y))
	_add_across_faces(out, tile.y, tile.x)
	_around_mutex.lock()
	if _around.size() >= AROUND_KEPT:
		_around.clear()
	_around[tile] = out
	_around_mutex.unlock()
	return out


const AROUND_KEPT := 8192
static var _around: Dictionary = {}
static var _around_mutex := Mutex.new()


## Adds to [param out] the tiles of the other base faces that touch tile ([param ns], [param ip]): the border vertices
## and normals read them (sample_height_boundary resolves by direction), and the neighbour table misses them. Never
## asked for, they were read from a smoother ancestor, and the mesh, provisional for ever, was never cached.
static func _add_across_faces(out: Array[Vector2i], ns: int, ip: int) -> void:
	for nb: int in HEALPix.touching_across_faces(ns, ip):
		var t := Vector2i(nb, ns)
		if not out.has(t):
			out.append(t)


## The parent-level tiles a stitched chunk's border rows read (see
## PlanetChunk._stitch_edge_heights): the parent's own tile and its eight
## neighbours at the parent's sample level. Empty when the parent reads the
## same tile level as the chunk (nothing more to fetch).
static func stitch_parent_tile_set(data: PlanetData, hp_nside: int, hp_ipix: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if hp_nside < 2:
		return out
	@warning_ignore("integer_division")
	var p_nside: int = hp_nside / 2
	if data.sample_nside_for(p_nside) == data.sample_nside_for(hp_nside):
		return out
	return chunk_tile_set(data, p_nside, hp_ipix >> 2)


## The terrain-modifier tiles a chunk's build reads, as Vector2i(ipix, nside).
##
## - its export-level ancestor (a coarser chunk reads its own level) and that tile's eight
##   neighbours: the zones, craters and fumaroles of the chunk, and the mountain relief, which the
##   sampler evaluates per direction — the skirt and the normals reach across the edge;
## - the ancestors of those nine: a zone FULL there is written only on the coarsest tile it covers
##   (PlanetData.populate_zones_at). The coarse ones are in the floor, so they cost nothing;
## - the road and lava tiles, which are baked deeper than the export level, and those around: the bed of a line that runs
##   just past the chunk's edge reaches into it (GradeBed.gather_pieces). Not waited for, it was left out of the chunks
##   built first, 0.8 m on a railway of tarsis_3, on some machines only (2026-12-23).
static func modifier_tile_set(data: PlanetData, hp_nside: int, hp_ipix: int) -> Array[Vector2i]:
	var ns := hp_nside
	var ip := hp_ipix
	while ns > data.export_nside:
		ns >>= 1
		ip >>= 2
	var out: Array[Vector2i] = _tile_and_around(Vector2i(ip, ns)).duplicate()
	var a_ns := ns >> 1
	var a_ip := ip >> 2
	while a_ns >= 1:
		out.append(Vector2i(a_ip, a_ns))
		a_ns >>= 1
		a_ip >>= 2
	for beside in _tile_and_around(Vector2i(ip, ns)):
		var up := Vector2i(beside.x >> 2, beside.y >> 1)
		while up.y >= 1 and not out.has(up):  # listed already, so are its own ancestors
			out.append(up)
			up = Vector2i(up.x >> 2, up.y >> 1)
	for kind: int in [ModifierPack.KIND_ROAD, ModifierPack.KIND_LAVA]:
		var cap := data.modifier_max_nside_for(kind)
		if cap <= 0:
			continue
		var l_ns := hp_nside
		var l_ip := hp_ipix
		while l_ns > cap:
			l_ns >>= 1
			l_ip >>= 2
		for t in _tile_and_around(Vector2i(l_ip, l_ns)):
			if not out.has(t):
				out.append(t)
	return out


## Are the modifier tiles of [param tiles] all readable — downloaded, or known to hold nothing?
## Queues the missing ones. Always true without a streamed pack (a local pack has everything).
static func modifiers_ready(data: PlanetData, tiles: Array[Vector2i]) -> bool:
	if data.remote_modifiers == null:
		return true
	var pack = data.get_modifier_pack()
	if pack == null or not pack.is_streamed():
		return true
	var ready := true
	for t in tiles:
		if pack.tile_state(t.y, t.x) == ModifierPack.TILE_PENDING:
			ready = false
	return ready


## Every tile of [param tiles] readable locally (see tile_available)?
static func tiles_available(data: PlanetData, tiles: Array[Vector2i]) -> bool:
	for t in tiles:
		if not tile_available(data, t.x, t.y):
			return false
	return true


## Une hauteur est-elle disponible localement pour cette tuile, directement ou via un
## ancêtre ? Ne déclenche aucun réseau.
static func tile_available(data: PlanetData, ipix: int, nside: int) -> bool:
	# The relief is not the elevation tile alone: the mountains, volcanoes and rock fields of the
	# modifier pack displace it inside the sampler. A streamed one still on its way would give a
	# height without them — the same silent wrong answer as a missing elevation tile.
	if data.modifiers_pending_at(ipix, nside):
		return false
	if not data.load_chunk_floats(ipix, nside).is_empty():
		return true
	# Sans source distante, aucune tuile n'arrivera jamais (le jeu ne lit plus de pack local) :
	# ce qui n'est pas déjà là ne le sera pas, et les appelants retombent sur la carte globale.
	if data.remote_source == null:
		return data._finest_present_ancestor(ipix, nside).y > 0
	# Avec une source distante, « absente ici » ne dit PAS « absente là-haut », et les deux
	# cas n'ont pas la même garantie :
	#   - réellement élaguée      → l'ancêtre est à moins d'un mètre, par construction ;
	#   - publiée mais pas encore téléchargée → l'ancêtre n'est qu'un parent plus lisse, et
	#     l'écart n'est borné par rien. Mesuré sur tarsis_3 : 35,4 m entre n1024 et son
	#     parent n512 sur une arête franche (les deux tuiles présentes, simple différence
	#     de niveau).
	# Les confondre faisait bâtir la collision sur le parent, puis l'écrire dans le cache
	# disque, où plus rien ne pouvait la distinguer d'une forme correcte : le joueur se
	# retrouvait posé des dizaines de mètres au-dessus du sol qu'il voyait.
	#
	# Et « élaguée » ne suffit pas non plus : la garantie du mètre vaut pour le plus fin
	# ancêtre PUBLIÉ, pas pour le plus fin ancêtre PRÉSENT ICI. Une tuile n1024 élaguée
	# dont le parent n512 est publié mais pas téléchargé remontait jusqu'aux niveaux
	# plancher (n128, texels de 1,6 km) : terrasses de plusieurs centaines de mètres dans
	# le maillage, profils de ligne bâtis sur ce relief-là — différents d'une machine à
	# l'autre selon ce que chacune avait sur disque (client 9 viaducs, serveur 8, même
	# session du 2026-09-14), lits de route 350 m au-dessus du sol. On remonte donc la
	# chaîne de présence : le premier niveau PUBLIÉ rencontré doit être là, sinon on
	# attend ; un niveau inconnu, on attend aussi (request_chunk_tiles met la carte en
	# file).
	return finest_published_ancestor_state(data, ipix, nside) == PUBLISHED_PRESENT


## États de [method finest_published_ancestor_state].
const PUBLISHED_PRESENT := 1   # le plus fin niveau publié de la chaîne est sur disque
const PUBLISHED_ABSENT := 0    # il est publié mais pas encore téléchargé
const PUBLISHED_UNKNOWN := -1  # une carte de présence manque encore
const PUBLISHED_NONE := -2     # rien de publié jusqu'à nside_min : sans espoir


## Remonte la chaîne des ancêtres de (ipix, nside) — le niveau demandé compris — jusqu'au
## premier que le service PUBLIE, et dit s'il est sur disque. Ne déclenche aucun réseau ;
## une carte de présence absente est mise en file par presence_of() et rend
## PUBLISHED_UNKNOWN. Avec [param queue] vrai, la tuile publiée absente est demandée.
static func finest_published_ancestor_state(data: PlanetData, ipix: int, nside: int,
		queue: bool = false, on_hand: bool = false) -> int:
	var ns := nside
	var ip := ipix
	while ns >= data.export_nside_min:
		var state: int = data.remote_source.presence_of(ns, ip)
		if state == RemoteTileSource.PRESENCE_UNKNOWN:
			return PUBLISHED_UNKNOWN
		if state == RemoteTileSource.PRESENCE_YES:
			if _held(data, ip, ns, on_hand):
				return PUBLISHED_PRESENT
			if queue:
				data.remote_source.queue(ns, ip)
			return PUBLISHED_ABSENT
		ns >>= 1
		ip >>= 2
	return PUBLISHED_NONE


## Can this tile be read: loaded here and now, or only [param on_hand] (PlanetData.tile_on_hand)?
static func _held(data: PlanetData, ipix: int, nside: int, on_hand: bool) -> bool:
	return data.tile_on_hand(ipix, nside) if on_hand else not data.load_chunk_floats(ipix, nside).is_empty()


## Met en file ce qui manque pour construire ce chunk, et rend true si tout est déjà là.
##
## C'est le point d'accroche qui évite de propager un état « pending » à travers
## l'échantillonneur : PlanetTerrain diffère le chunk tant que ceci rend false, et la
## tâche de mesh ne rencontre jamais de tuile manquante.
## [param with_parent] — the chunk will be STITCHED (PlanetChunk.STITCH_*): its
## border rows read the PARENT pyramid level, so the parent's tile set must be
## resident too. Without it the border fell back to whatever ancestor was on
## disk (the coarse floor levels), hundreds of metres off on a cliff: a wall
## along the chunk edge, 400-1300 m tall, seen from 7-27 km (2026-09-14).
## [param on_hand] — a tile in the disk cache is enough, it is not read here: for a caller whose build
## runs on a worker, which reads it there. Read here, the tiles of the chunks waiting for a build took the
## main thread up to 230 ms a second on a flight over new ground (2026-12-22).
static func request_chunk_tiles(data: PlanetData, hp_nside: int, hp_ipix: int,
		with_parent: bool = false, on_hand: bool = false) -> bool:
	# The modifier tiles first, and all of them: each one is queued as it is looked at. Not even
	# listed with a local pack, which has them all: this runs per waiting chunk and per frame.
	var mods_ready := data.remote_modifiers == null \
			or modifiers_ready(data, modifier_tile_set(data, hp_nside, hp_ipix))
	if data.remote_source == null:
		return mods_ready
	var ready := mods_ready
	var unknown := false
	var climbed: Array[Vector2i] = []
	var tiles := chunk_tile_set(data, hp_nside, hp_ipix)
	if with_parent and hp_nside >= 2:
		tiles.append_array(stitch_parent_tile_set(data, hp_nside, hp_ipix))
	for t in tiles:
		if _held(data, t.x, t.y, on_hand):
			continue
		# Demander la plus fine tuile réellement publiée : sur un pack creux la tuile
		# exacte peut ne pas exister, et c'est son ancêtre qu'il faut rapatrier.
		#
		# presence_of() et NON has_tile() : ce code tourne sur le thread principal, et
		# has_tile va chercher la carte du shard en HTTP synchrone quand elle manque.
		# Appelé pour chaque chunk en attente à chaque frame, cela a fait tomber le jeu
		# à 0,2 FPS. Ici, une carte inconnue met le chunk en attente d'une frame de plus
		# — le fil de téléchargement la rapatrie pendant ce temps.
		var state := finest_published_ancestor_state(data, t.x, t.y, true, on_hand)
		if state == PUBLISHED_PRESENT:
			climbed.append(t)
			continue
		ready = false
		if state == PUBLISHED_UNKNOWN:
			unknown = true
	if ready and not climbed.is_empty():
		ready = _climbed_borders_ready(data, tiles, climbed)
	if PropNet.prof_on:
		if ready:
			PropNet.prof_gate_pass += 1
		else:
			PropNet.prof_gate_defer += 1
			if unknown:
				PropNet.prof_gate_unknown += 1
	return ready


## A tile ([param ipix], [param nside]) with no data here: for now only? The service publishes it, or may (the map that
## tells is not here yet); it is queued. False for one pruned for good. Any thread.
static func on_its_way(data: PlanetData, ipix: int, nside: int) -> bool:
	if data.remote_source == null:
		return false
	var state: int = data.remote_source.presence_of(nside, ipix)
	if state == RemoteTileSource.PRESENCE_YES:
		if data.remote_source.is_lost(nside, ipix):
			return false
		data.remote_source.queue(nside, ipix)
	return state != RemoteTileSource.PRESENCE_NO


## Are the tiles beside the ancestors that the pruned ones of [param tiles] are read from here too? A sample within half
## a texel of an ancestor's border blends the tile across it at the ancestor's own level, which [method chunk_tile_set]
## does not list: every tile of the set, seen from each level climbed to. Queues the missing ones.
static func _climbed_borders_ready(data: PlanetData, tiles: Array[Vector2i], climbed: Array[Vector2i]) -> bool:
	var levels := {}
	for t in climbed:
		var ns := t.y
		var ip := t.x
		while ns > data.export_nside_min and data.remote_source.presence_of(ns, ip) != RemoteTileSource.PRESENCE_YES:
			ns >>= 1
			ip >>= 2
		levels[ns] = true
	var ready := true
	var seen := {}
	for level: int in levels:
		for t in tiles:
			var up := t
			while up.y > level:
				up = Vector2i(up.x >> 2, up.y >> 1)
			if up.y == level and not seen.has(up):
				seen[up] = true
				if not data.tile_on_hand(up.x, up.y) and on_its_way(data, up.x, up.y):
					ready = false
	return ready


## Met en file les tuiles d'un jeu de chunks, sans décider de leur résidence.
##
## Le garde n'examine que les chunks qu'un créneau de tâche laisse passer — quatre à la
## fois côté serveur. À l'arrivée d'une zone, cela demande les tuiles quatre chunks par
## frame, donc la zone entière au compte-gouttes. Ici on demande TOUT d'un coup, dès que
## le jeu désiré est connu, et le garde trouve ensuite les tuiles déjà là.
##
## Ne compte pas dans les compteurs du garde : ce n'est pas une décision de résidence,
## c'est une anticipation. Rend le nombre de chunks examinés.
static func prefetch_chunks(data: PlanetData, keys: Array) -> int:
	if data == null:
		return 0
	if data.remote_modifiers != null:
		for entry in keys:
			modifiers_ready(data, modifier_tile_set(data, entry.x, entry.y))
	if data.remote_source == null:
		return keys.size() if data.remote_modifiers != null else 0
	var seen := {}
	var n := 0
	for entry in keys:
		var nside: int = entry.x
		var ipix: int = entry.y
		n += 1
		for t in chunk_tile_set(data, nside, ipix):
			var k := "%d/%d" % [t.y, t.x]
			if seen.has(k):
				continue
			seen[k] = true
			if tile_available(data, t.x, t.y):
				continue
			# Même remontée que le garde : sur un pack creux la tuile exacte peut ne pas
			# exister, et c'est son ancêtre qu'il faut rapatrier. presence_of() ne bloque
			# jamais.
			var ns: int = t.y
			var ip: int = t.x
			while ns >= data.export_nside_min:
				var state: int = data.remote_source.presence_of(ns, ip)
				if state == RemoteTileSource.PRESENCE_UNKNOWN:
					break
				if state == RemoteTileSource.PRESENCE_YES:
					data.remote_source.queue(ns, ip)
					break
				ns >>= 1
				ip >>= 2
	return n


## How long (ms) the tiles asked for a chunk are given before prefetch_chunks looks at that chunk again.
const PREFETCH_AGAIN_MS := 1000


## The chunks among [param keys] whose tiles prefetch_chunks has to ask for now: those never asked for, or not since
## PREFETCH_AGAIN_MS. [param asked] remembers when (chunk → ms) and forgets the others. A residency sweep comes eight times
## a second with the same chunks as long as their ground is loading, and looking at every tile of a zone again held the
## server 13 to 35 ms each time (Tarsis 4, 2026-12-24).
static func prefetch_due(asked: Dictionary, keys: Array, now_ms: int) -> Array:
	var due: Array = []
	var still := {}
	for key: Vector2i in keys:
		var since: int = asked.get(key, -PREFETCH_AGAIN_MS)
		if now_ms - since >= PREFETCH_AGAIN_MS:
			due.append(key)
			since = now_ms
		still[key] = since
	asked.clear()
	asked.merge(still)
	return due


## Multiplicateur appliqué au déplacement récent pour viser en avant du joueur. 8 fois la
## course des dernières mises à jour de caméra : assez loin pour couvrir un aller-retour
## réseau, assez près pour ne pas précharger une direction qu'il ne prendra pas.
const PREFETCH_LEAD := 8.0

## Dernier passage de prefetch par planète (clé : id d'instance du PlanetData,
## pour ne pas retenir l'objet) :
## le pixel visé à chaque niveau ne change qu'en franchissant une tuile, et
## refaire les anneaux sans bouger coûtait 9-19 ms toutes les 0,25 s dans le
## pas physique (`terrain_prefetch` du relevé du 2026-09-16) — onze niveaux,
## deux directions, neuf tuiles, deux verrous et un réveil du fil de
## téléchargement par tuile déjà en cache. Un niveau est refait quand la
## direction y change de pixel, quand une carte de présence y manquait, ou
## quand il a plus de PREFETCH_REFRESH_MS : un seul par passage dans ce
## dernier cas, tous ensemble prenaient 5 ms d'une image toutes les 5 s
## (jungle de Tarsis 4, 2026-12-26).
static var _prefetch_memo: Dictionary = {}
const PREFETCH_REFRESH_MS := 5000


## Met en file les tuiles autour du joueur, à tous les niveaux de la pyramide.
##
## Sans cela une tuile n'est demandée qu'au moment où un chunk en a besoin : le chunk est
## alors différé d'au moins un aller-retour, et le joueur voit le terrain apparaître avec
## un temps de retard. Ici on demande AVANT, pendant que le terrain déjà résident s'affiche.
##
## Le travail se fait au niveau des TUILES et non des chunks : évaluer la résidence de
## chaque chunk désiré coûterait une passe sur neuf tuiles et une marche d'ancêtres par
## chunk, pour les centaines de chunks visibles. Une direction donne directement son ipix
## à chaque niveau, et l'anneau de ses huit voisins couvre le déplacement.
##
## [param local_cam] est la position caméra en repère planète, [param cam_history] ses
## positions récentes — dès qu'elles décrivent un déplacement on précharge aussi devant le
## joueur, et c'est ce qui fait arriver le terrain avant qu'on y soit.
## Rend le nombre de tuiles mises en file.
static func prefetch(data: PlanetData, local_cam: Vector3, cam_history: PackedVector3Array) -> int:
	if data == null or (data.remote_source == null and data.remote_modifiers == null):
		return 0
	if local_cam.length_squared() <= 0.0:
		return 0
	var src: RemoteTileSource = data.remote_source
	var mods: RemoteModifierPack = data.remote_modifiers
	var dirs: Array[Vector3] = [local_cam.normalized()]
	if cam_history.size() >= 2:
		var ahead := local_cam + (cam_history[-1] - cam_history[0]) * PREFETCH_LEAD
		if ahead.length_squared() > 0.0:
			dirs.append(ahead.normalized())
	var now := Time.get_ticks_msec()
	var memo: Dictionary = _prefetch_memo.get_or_add(data.get_instance_id(), {})
	var aged := false
	var queued := 0
	# export_nside_min vaut 0 tant que le manifeste n'est pas lu, et ns *= 2 y bouclerait
	# indéfiniment.
	var ns: int = maxi(data.export_nside_min, 1)
	while ns <= data.export_nside:
		var stamp := PackedInt64Array()
		for d in dirs:
			stamp.append(HEALPix.vec2pix_nest(ns, d))
		var level: Dictionary = memo.get(ns, {})
		if not level.is_empty() and bool(level["complete"]) and level["stamp"] == stamp:
			if aged or now - int(level["msec"]) < PREFETCH_REFRESH_MS:
				ns *= 2
				continue
			aged = true
		var complete := true
		var seen := {}
		for centre in stamp:
			var ring: Array[int] = [centre]
			for nb: int in HEALPix.get_neighbors_nest(ns, centre).values():
				if nb >= 0:
					ring.append(nb)
			for ip in ring:
				if seen.has(ip):
					continue
				seen[ip] = true
				if mods != null:
					mods.prefetch_tile(ns, ip)
				if src == null:
					continue
				# presence_of ne bloque jamais : un shard inconnu se met en file tout seul
				# et l'anneau sera complété au passage suivant.
				var state := src.presence_of(ns, ip)
				if state == RemoteTileSource.PRESENCE_YES:
					src.queue(ns, ip)
					queued += 1
				elif state == RemoteTileSource.PRESENCE_UNKNOWN:
					complete = false
		memo[ns] = {"stamp": stamp, "complete": complete, "msec": now}
		ns *= 2
	return queued
