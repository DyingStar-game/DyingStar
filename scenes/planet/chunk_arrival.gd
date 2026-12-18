class_name ChunkArrival
extends RefCounted
## Combien de temps un chunk met à arriver à l'écran, et où ce temps passe.
##
## Le constat de départ (2026-12-04) : en survolant un terrain déjà vu, des chunks qui devraient sortir
## du cache disque mettent des dizaines de secondes à apparaître. Les compteurs existants
## (ClientPerf chunk_cache_*, TerrainProf) disent combien de chunks ont pris quel chemin, jamais
## combien de temps un chunk a attendu, ni où. Cette sonde suit chaque chunk de bout en bout :
##
## - [b]voulu[/b] : la mise à jour LOD le demande (absent de l'écran, ou à une autre qualité) ;
## - [b]admis[/b] : [method PlanetTerrain._admit_pending] le confie au pipeline (la file d'admission est
##   bornée par ADMIT_MAX_UNASSEMBLED) ;
## - puis, selon son [b]chemin[/b], lecture du cache disque, ou file d'attente (slots, tuiles, régions de
##   lignes) puis construction sur un worker ;
## - [b]affiché[/b] : assemblé sur le thread principal.
##
## Le chemin d'un chunk dit pourquoi il n'est pas venu du cache : [code]cache[/code], [code]jamais_construit[/code]
## (aucun fichier pour ce chunk), [code]autre_stitch[/code] / [code]autre_lod[/code] (un fichier
## pour ce chunk, mais à un autre masque de couture ou un autre LOD),
## [code]exclu:<raison>[/code] ([method PlanetData.chunk_cache_ineligible_reason]), [code]rejeté[/code]
## (le fichier lu n'a pas passé la vérification), [code]cache:autre_stitch[/code] (lu depuis le fichier d'un autre
## masque de couture en attendant le bon, PlanetTerrain._stand_in_stitch), [code]lignes[/code] (ses régions de lignes n'étaient pas
## fusionnées : construit sans même regarder le cache ; [code]lignes+fichier[/code] quand un fichier existait).
## Un chunk qui n'est pas passé par l'admission (reconstruction sous un pad, une ligne, une grotte) porte
## le préfixe [code]reconstr:[/code].
##
## Une ligne de bilan toutes les REPORT_INTERVAL_MS au plus, une ligne par chunk plus lent que SLOW_MS
## (bornée), et les chunks voulus depuis le plus longtemps avec l'endroit où ils attendent. Jamais une ligne
## par chunk ordinaire : un print coûte des millisecondes (pont OpenTelemetry).
##
## Armée côté client par [code]debug_perf=true[/code] (client.ini) ou [code]--perf[/code] ; éteinte, le
## terrain ne la crée pas et ne paie rien.

## Ce que répond le localisateur pour un chunk voulu déjà à l'écran à la qualité voulue.
const DRAWN := "affiché"
## Intervalle entre deux bilans (ms).
const REPORT_INTERVAL_MS := 10000
## Un chunk plus long que ça (ms, de voulu à affiché) a sa propre ligne.
const SLOW_MS := 5000
## Lignes de chunks lents au plus par bilan (les plus lents d'abord).
const MAX_SLOW_LINES := 8
## Chunks voulus et pas encore affichés listés par bilan (les plus anciens d'abord).
const MAX_OLDEST := 6

var planet: String = ""
## Clé -> ms où la mise à jour LOD l'a voulue pour la première fois (pas encore affichée).
var _wanted_at: Dictionary = {}
## Chemin -> Array des durées totales (ms) des chunks affichés dans la fenêtre. Un Array, pas un
## PackedInt32Array : lu dans un Dictionary, un tableau packé est une copie, et l'append s'y perdait.
var _totals: Dictionary = {}
## Chemin -> {phase: ms cumulées} dans la fenêtre.
var _phases: Dictionary = {}
## Les chunks lents de la fenêtre : [total ms, ligne].
var _slow: Array = []
## Lectures du cache jetées à l'assemblage (plus voulues, ou plus à cette qualité).
var _stale_reads: int = 0
## Clés qui ne sont plus voulues avant d'avoir été affichées (le survol est passé).
var _abandoned: int = 0
var _next_report_ms: int = 0
var _window_start_ms: int = 0
## Admission de la fenêtre : nombre, µs cumulées, et la plus chère [µs, clé, ses étapes].
var _adm_count: int = 0
var _adm_usec: int = 0
var _adm_worst: Array = [0, "", ""]
## Étape -> µs cumulées sur la fenêtre (lignes, cache, tache ; voir step_cost).
var _adm_steps: Dictionary = {}


func _init(planet_name: String) -> void:
	planet = planet_name
	_window_start_ms = Time.get_ticks_msec()
	_next_report_ms = _window_start_ms + REPORT_INTERVAL_MS


## La mise à jour LOD veut [param keys] (ni à l'écran à cette qualité, ni déjà en route) : chacune est
## horodatée la première fois. Les clés qui ne sont plus dans [param desired] sont oubliées (abandonnées).
func wanted(keys: Array, desired: Dictionary, now_ms: int) -> void:
	for key: String in keys:
		if not _wanted_at.has(key):
			_wanted_at[key] = now_ms
	for key: String in _wanted_at.keys():
		if not desired.has(key):
			_wanted_at.erase(key)
			_abandoned += 1


## Horodate une étape de [param info] (clé "_ca_" + [param step]), la première fois seulement.
static func stamp(info: Dictionary, step: String) -> void:
	var k := "_ca_" + step
	if not info.has(k):
		info[k] = Time.get_ticks_msec()


## Le chemin pris par [param info] (le dernier écrit gagne : un fichier rejeté repasse par le choix).
static func route(info: Dictionary, why: String) -> void:
	info["_ca_route"] = why


## Le temps d'une étape de l'admission de [param info], depuis [param token] (ClientPerf.scope_begin, 0 sans
## ClientPerf : rien n'est noté). Gardé sur l'info pour la ligne de la pire admission.
static func step_cost(info: Dictionary, step: String, token: int) -> void:
	if token == 0:
		return
	var usec := Time.get_ticks_usec() - token
	var steps: Dictionary = info.get("_ca_steps", {})
	steps[step] = int(steps.get(step, 0)) + usec
	info["_ca_steps"] = steps


## [param info] a été admis en [param usec] µs (PlanetTerrain._try_create_or_defer, sur le thread principal,
## sous le budget ADMIT_BUDGET_MS par image) : le débit d'admission en dépend directement.
func admit_cost(usec: int, info: Dictionary) -> void:
	_adm_count += 1
	_adm_usec += usec
	var steps: Dictionary = info.get("_ca_steps", {})
	for step: String in steps:
		_adm_steps[step] = int(_adm_steps.get(step, 0)) + int(steps[step])
	if usec > int(_adm_worst[0]):
		var parts := PackedStringArray()
		for step: String in steps:
			parts.append("%s %.1f" % [step, int(steps[step]) / 1000.0])
		_adm_worst = [usec, "%s n%d lod%d" % [info.key, int(info.get("nside", 0)), int(info.get("lod", -1))],
				", ".join(parts)]
	info.erase("_ca_steps")


## Une lecture du cache jetée à l'assemblage.
func stale_read() -> void:
	_stale_reads += 1


## [param info] vient d'être assemblé : sa durée totale et ses phases vont au bilan.
func assembled(info: Dictionary, now_ms: int) -> void:
	var key: String = info.key
	var admitted := info.has("_ca_admit")
	var t_want: int = int(_wanted_at.get(key, info.get("_ca_admit", now_ms)))
	_wanted_at.erase(key)
	var why: String = str(info.get("_ca_route", "?"))
	if not admitted:
		why = "reconstr:" + why
	var ph := phases_of(info, t_want, now_ms)
	var total := now_ms - t_want
	if not _totals.has(why):
		_totals[why] = []
		_phases[why] = {}
	(_totals[why] as Array).append(total)
	var acc: Dictionary = _phases[why]
	for p: String in ph:
		acc[p] = int(acc.get(p, 0)) + int(ph[p])
	if total >= SLOW_MS:
		_slow.append([total, slow_line(key, int(info.get("lod", -1)), why, total, ph,
				str(info.get("_ca_wait", "")))])
	# The info stays on screen as the active chunk: a copy of it sent down the pipeline again must be
	# timed afresh, not carry this trip's stamps.
	for k: String in ["_ca_admit", "_ca_read0", "_ca_read1", "_ca_task0", "_ca_task1", "_ca_route", "_ca_wait"]:
		info.erase(k)


## Les phases (ms) d'un chunk assemblé à [param now_ms], voulu à [param t_want]. Pure, pour les tests.
## admission : voulu -> confié au pipeline ; lecture : lecture du fichier ; file : en attente d'un worker
## (slots, tuiles ou lignes) ; construction : sur le worker ; assemblage : prêt -> assemblé.
static func phases_of(info: Dictionary, t_want: int, now_ms: int) -> Dictionary:
	var out := {}
	var t_adm: int = int(info.get("_ca_admit", t_want))
	out["admission"] = maxi(t_adm - t_want, 0)
	var ready := t_adm
	if info.has("_ca_read0"):
		var r1: int = int(info.get("_ca_read1", now_ms))
		out["lecture"] = maxi(r1 - int(info["_ca_read0"]), 0)
		ready = r1
	if info.has("_ca_task0"):
		var t0: int = int(info["_ca_task0"])
		var t1: int = int(info.get("_ca_task1", now_ms))
		# Depuis l'admission, ou depuis le rejet du fichier lu quand il y en a eu un.
		var since: int = int(info.get("_ca_read1", t_adm))
		out["file"] = maxi(t0 - since, 0)
		out["construction"] = maxi(t1 - t0, 0)
		ready = t1
	out["assemblage"] = maxi(now_ms - ready, 0)
	return out


## Bilan si l'intervalle est écoulé. [param locate] : clé -> où elle attend (String).
func maybe_report(now_ms: int, locate: Callable) -> void:
	if now_ms < _next_report_ms:
		return
	var lines := report_lines(now_ms, locate)
	for line: String in lines:
		print("[ChunkArrival] %s" % line)
	_totals.clear()
	_phases.clear()
	_slow.clear()
	_stale_reads = 0
	_abandoned = 0
	_adm_count = 0
	_adm_usec = 0
	_adm_worst = [0, "", ""]
	_adm_steps = {}
	_window_start_ms = now_ms
	_next_report_ms = now_ms + REPORT_INTERVAL_MS


## Les lignes du bilan, sans imprimer. Vide quand rien n'est arrivé ni n'attend.
func report_lines(now_ms: int, locate: Callable) -> PackedStringArray:
	var out := PackedStringArray()
	# Voulus, mais déjà à l'écran à la qualité voulue (le localisateur répond DRAWN) : affichés par un chemin
	# qui ne passe pas par assembled(), ils ne sont plus en attente.
	for key: String in _wanted_at.keys():
		if str(locate.call(key)) == DRAWN:
			_wanted_at.erase(key)
	var shown := 0
	for why: String in _totals:
		shown += (_totals[why] as Array).size()
	if shown == 0 and _wanted_at.is_empty() and _stale_reads == 0 and _adm_count == 0:
		return out
	var head := "%s %.0f s : %d affichés, %d voulus en attente, %d abandonnés, %d lectures jetées" % [
			planet, (now_ms - _window_start_ms) / 1000.0, shown, _wanted_at.size(), _abandoned, _stale_reads]
	out.append(head)
	if _adm_count > 0:
		out.append(admit_line(_adm_count, _adm_usec, _adm_steps, _adm_worst))
	# Chemins du plus fréquent au moins fréquent.
	var routes: Array = _totals.keys()
	routes.sort_custom(func(a: Variant, b: Variant) -> bool:
		return (_totals[a] as Array).size() > (_totals[b] as Array).size())
	for why: String in routes:
		out.append(route_line(why, PackedInt32Array(_totals[why]), _phases[why]))
	# Où attendent les chunks voulus, et les plus anciens.
	if not _wanted_at.is_empty():
		var where_count := {}
		var ages: Array = []
		for key: String in _wanted_at:
			var where: String = str(locate.call(key))
			where_count[where] = int(where_count.get(where, 0)) + 1
			ages.append([now_ms - int(_wanted_at[key]), key, where])
		out.append("en attente : %s" % count_text(where_count))
		ages.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
		var old := PackedStringArray()
		for i in mini(MAX_OLDEST, ages.size()):
			old.append("%s %.1f s (%s)" % [ages[i][1], int(ages[i][0]) / 1000.0, ages[i][2]])
		out.append("plus anciens : %s" % ", ".join(old))
	_slow.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	for i in mini(MAX_SLOW_LINES, _slow.size()):
		out.append(str(_slow[i][1]))
	if _slow.size() > MAX_SLOW_LINES:
		out.append("… et %d autre(s) chunk(s) lent(s)" % (_slow.size() - MAX_SLOW_LINES))
	return out


## Le coût de l'admission sur la fenêtre : par chunk, par étape, et la pire. Pure, pour les tests.
static func admit_line(count: int, usec: int, steps: Dictionary, worst: Array) -> String:
	var parts := PackedStringArray()
	for step: String in steps:
		parts.append("%s %.2f" % [step, float(steps[step]) / float(count) / 1000.0])
	return "admission : %d chunks, %.2f ms/chunk (%s) | pire %.1f ms : %s (%s)" % [count,
			float(usec) / float(count) / 1000.0, ", ".join(parts), int(worst[0]) / 1000.0, worst[1], worst[2]]


## Un chemin : nombre, p50/p90/max du total, puis les phases moyennes. Pure, pour les tests.
static func route_line(why: String, totals: PackedInt32Array, phases: Dictionary) -> String:
	var sorted := totals.duplicate()
	sorted.sort()
	var n := sorted.size()
	var parts := PackedStringArray()
	for p: String in ["admission", "lecture", "file", "construction", "assemblage"]:
		if phases.has(p):
			parts.append("%s %.2f" % [p, float(phases[p]) / maxf(float(n), 1.0) / 1000.0])
	return "%s ×%d : p50 %.2f s, p90 %.2f s, max %.2f s | moy. %s s" % [why, n,
			percentile(sorted, 0.5) / 1000.0, percentile(sorted, 0.9) / 1000.0,
			(sorted[n - 1] if n > 0 else 0) / 1000.0, ", ".join(parts)]


## La ligne d'un chunk lent. Pure, pour les tests.
static func slow_line(key: String, lod: int, why: String, total_ms: int, ph: Dictionary,
		wait: String) -> String:
	var parts := PackedStringArray()
	for p: String in ["admission", "lecture", "file", "construction", "assemblage"]:
		if ph.has(p):
			var txt := "%s %.1f" % [p, int(ph[p]) / 1000.0]
			if p == "file" and wait != "":
				txt += " (%s)" % wait
			parts.append(txt)
	return "lent %s lod%d : %.1f s via %s | %s s" % [key, lod, total_ms / 1000.0, why, ", ".join(parts)]


## Valeur au rang [param q] (0..1) d'un tableau TRIÉ, en ms ; 0 s'il est vide.
static func percentile(sorted: PackedInt32Array, q: float) -> float:
	if sorted.is_empty():
		return 0.0
	return float(sorted[clampi(int(ceil(q * sorted.size())) - 1, 0, sorted.size() - 1)])


## "a 3, b 1" du plus grand au plus petit. Pure, pour les tests.
static func count_text(counts: Dictionary) -> String:
	var keys: Array = counts.keys()
	keys.sort_custom(func(a: Variant, b: Variant) -> bool: return int(counts[a]) > int(counts[b]))
	var parts := PackedStringArray()
	for k: Variant in keys:
		parts.append("%s %d" % [k, int(counts[k])])
	return ", ".join(parts)
