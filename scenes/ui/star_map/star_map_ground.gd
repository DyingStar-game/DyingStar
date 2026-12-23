class_name StarMapGround
extends Node3D
## The relief tiles of ONE body, and their whole life cycle. Nothing else lives here.
##
## It replaces a single mesh that was rebuilt wholesale every time anything changed. That design could
## not be made to work: a rebuild cost hundreds of milliseconds, the camera guard it produced moved the
## camera, the moved camera changed the level, and the level changed asked for another rebuild. The
## chart spent its life rebuilding and never settled.
##
## The shape of the answer is the game's own, in [PlanetTerrain]: a set of tiles keyed by
## [code](nside, ipix)[/code], a WANTED set recomputed from scratch on a slow clock, and a world that is
## only ever changed BY THE DIFFERENCE. Moving the camera a little then costs the few tiles that came
## into view, not the whole planet.
##
## Deliberately NOT ported from the game: the 2:1 balance pass and the edge-stitch masks. Those exist so
## a player can walk across a seam; a chart is looked at, and skirts are enough.

## How often the wanted set may be recomputed, on the WALL clock.
##
## Two clocks, as [PlanetTerrain] does: the decision is paced in real time, the harvest runs every
## rendered frame. Pacing the decision on frames instead means a slow frame replays the traversal more
## often, which makes the next frame slower still.
const DECIDE_EVERY_MS: int = 250
## How many tiles may be building at once. Three keeps a core free for the frame and bounds the
## worst-case wait when the level changes.
const MAX_IN_FLIGHT: int = 3
## How long one frame may spend turning finished meshes into nodes. A count alone does not bound
## anything — tiles differ by an order of magnitude in cost — so the budget is in milliseconds, and at
## least one tile is always taken so the queue cannot stall.
const ASSEMBLE_BUDGET_MS: float = 4.0
## Subdivisions per tile edge. A tile carries 32 samples a side, so 24 costs a little smoothing and a
## third of the vertices.
const GRID_RES: int = 24
## How many tiles taken off screen are kept, meshes and all, in case the view comes back to them.
##
## Zooming out and back in, or panning away and back, used to rebuild every tile it returned to. A tile
## is some forty kilobytes of mesh, so two full views of [constant StarMapRelief.PATCH_TILES_MAX] cost
## about thirty megabytes, and buy an instant return.
const RETIRED_KEPT: int = 768
## How many tiles whose relief is out of date ([method _retry_outdated]) one decision may queue again. A
## body whose modifiers open while the chart is up has every tile on screen to redo: some fifty a second
## brings a view of a hundred and fifty tiles to its mountains in three seconds, and still leaves the
## builders ([constant MAX_IN_FLIGHT], a tile in 10 to 30 ms) to the tiles that come into view.
const OUTDATED_RETRY_PER_DECISION: int = 12
## How many tiles still flagged as waiting on their modifiers one decision may ask about. Each asks the
## pack for a dozen tile states, and the view can hold a few hundred such tiles.
const OUTDATED_ASKED_PER_DECISION: int = 32

## Which body this ground belongs to. Set once by the chart; everything else about the body — its
## radius, how fine its tiles go — is read from its manifest by [StarMapRelief], so there is one
## description of a body and not two.
var body_key: String = ""
## What the ground here is made of, tile by tile. Set by the chart; nothing is coloured without it.
var zones: StarMapZones = null

## Tiles on screen, by id. The id packs the level and the pixel into one int — see [method tile_id] —
## which is what makes the diff, the ancestor test and the dictionary lookups all trivial.
var _active: Dictionary = {}
## Tiles being built, id -> {"task": int, "slot": Array}. The slot is a one-element array the worker
## writes into: no shared field, so no race to reason about.
var _in_flight: Dictionary = {}
## Tiles wanted but not yet queued, nearest first.
var _pending: Array[int] = []
## The wanted set of the moment, as a set of ids.
var _desired: Dictionary = {}
## For each tile on screen, the level its heights actually came from. Equal to the tile's own level when
## the data was there, coarser when an ancestor had to stand in for it.
##
## Kept BESIDE _active and pruned with it, rather than as a set of "provisional" ids of its own. That set
## was tried first and it leaked: nothing took an id out of it when the tile left the screen, so it grew
## without bound — measured in game at 775 entries against 3 tiles actually drawn — and every pass spent
## itself walking hundreds of dead ids to find the handful that were still on screen.
var _built_from: Dictionary = {}
## Tiles being built again over one that is already up. The difference matters in exactly one place:
## the pump refuses a tile it has already drawn, and a rebuild is the one case where it must not.
var _redo: Dictionary = {}
## Tiles whose build came back with nothing to draw (null, or NaN points): id -> how many times. Rebuilt once
## from the disk alone (StarMapTiles.on_disk) rather than through the game's sampler, then left alone: a
## failing tile under the view was queued again at every decision, for ever, and the centre of the chart
## stayed a dark square (PREPROD report, 2026-12).
var _failed: Dictionary = {}
## Where in the wanted set [method _retry_outdated] takes up its round at the next decision.
var _outdated_from: int = 0
## The level of the wanted tile under the camera — the finest of a mixed set — and when the next
## decision is allowed.
var _level: int = 0
var _decide_at_ms: int = 0
## Tiles taken off screen but kept: id -> {"mesh": ArrayMesh, "from": int, "at": int}. See
## [constant RETIRED_KEPT].
var _retired: Dictionary = {}
var _retire_seq: int = 0
## When the read counters were last printed, and how many tiles they covered then.
var _reported_at_ms: int = 0
var _reported_tiles: int = 0
var _material: StandardMaterial3D = null


## Print what the ground is doing, to the client log. On while the rewrite is being validated: the
## criterion for the first step is that this goes SILENT when nothing moves. Set to false before the
## branch is committed.
const DEBUG_GROUND: bool = false


func _say(what: String) -> void:
	if DEBUG_GROUND:
		print("[Sol] %s : %s" % [body_key, what])


## Pack a level and a pixel into one integer key.
##
## The whole reason the rest of this file is short. Godot's ints are 64-bit, nside never exceeds 2^13
## and ipix never exceeds 12·nside², so the two fit side by side with room to spare — and then a parent
## is a shift, a child is an add, and "is this the same tile" is an integer compare.
## Print what reading heights has cost against building tiles, every two seconds while tiles are being
## built and not at all once they stop. Cumulative since the chart started, so the line settles.
func _report_reads(now: int) -> void:
	if now < _reported_at_ms + 2000:
		return
	var stats: Dictionary = StarMapTiles.stats()
	var tiles: int = int(stats.get("tiles", 0))
	if tiles == _reported_tiles:
		return
	_reported_at_ms = now
	_reported_tiles = tiles
	_say("lectures : %s" % StarMapTiles.stats_line(stats))


static func tile_id(nside: int, ipix: int) -> int:
	return (nside << 32) | ipix


static func id_nside(id: int) -> int:
	return id >> 32


static func id_ipix(id: int) -> int:
	return id & 0xFFFFFFFF


func _ready() -> void:
	_material = StandardMaterial3D.new()
	# The tiles carry no vertex colours yet, so Godot hands the shader white and the body's own colour
	# comes through. That is what the chart wants until the ground learns its real colour.
	mesh_material()


## The material every tile is drawn with. One instance for all of them: they differ in geometry only.
func mesh_material(colour: Color = Color.WHITE) -> void:
	if _material == null:
		_material = StandardMaterial3D.new()
	_material.albedo_color = colour
	_material.vertex_color_use_as_albedo = true
	_material.roughness = 1.0
	_material.metallic = 0.0
	_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED


## The finest tile on screen drawing [param dir] (a unit direction in the body's frame), or null.
func mesh_at(dir: Vector3) -> MeshInstance3D:
	var best: MeshInstance3D = null
	var best_nside: int = 0
	for id: int in _active:
		var node: MeshInstance3D = _active[id] as MeshInstance3D
		var nside: int = id_nside(id)
		if nside <= best_nside or not is_instance_valid(node) or not node.visible:
			continue
		if HEALPix.vec2pix_nest(nside, dir) == id_ipix(id):
			best = node
			best_nside = nside
	return best


## Is anything drawn yet? The chart hides the smooth sphere only once the ground can replace it.
func has_tiles() -> bool:
	return not _active.is_empty()


## The level of the ground under the camera: the finest in view, the rest being coarser ring by ring.
func level() -> int:
	return _level


## How many of the wanted tiles are drawn, and how many are wanted. The readout shows them filling in,
## which is what separates "still working" from "stuck".
##
## Numbers, not a sentence. A sentence built here would be built in one language and would have to be
## poured into a translated format string somewhere else, which is exactly how this went wrong once: the
## ground handed the readout a string, the string landed in a %d hole, and Godot's formatter failed
## sixty times a second while silently abandoning the rest of the function that called it.
func tiles_up() -> int:
	return _active.size()


func tiles_wanted() -> int:
	return _desired.size()


## How many tiles on screen are standing in for ground they did not have.
func provisional_count() -> int:
	var n: int = 0
	for id: int in _desired:
		if _active.has(id) and int(_built_from.get(id, 0)) < id_nside(id):
			n += 1
	return n


## The tiles the ground is asking for, as a set of keys. What anything drawn OVER the ground needs, so
## that it covers the same view and changes when the view does, without a second copy of the arithmetic
## that decided it.
func wanted() -> Dictionary:
	return _desired


## Build again, up to [param budget] of them, the tiles that are standing in for ground they did not
## have. Called when the service has delivered something, and only then.
##
## The chart draws what is on disk, and what arrives afterwards arrives behind its back: nothing asks a
## tile already on screen whether it could now be better, so a tile downloaded a second after it was
## drawn would never be seen. This is that question, asked of the tiles that have a reason to answer
## yes — and a tile that comes back from its own data stops being asked, so this settles.
func retry_provisional(budget: int) -> int:
	var taken: int = 0
	var reader: StarMapTiles = StarMapTiles.for_body(body_key)
	# Over what is WANTED, never over a list of everything that was ever provisional: the wanted set is
	# the few hundred tiles on screen, and it prunes itself.
	for id: int in _desired:
		if taken >= budget:
			break
		if not _active.has(id) or _in_flight.has(id) or _redo.has(id):
			continue
		if int(_built_from.get(id, 0)) >= id_nside(id):
			continue  # built from its own data already; there is nothing better to be had
		# Only once its OWN data is there. Rebuilding on the strength of "something arrived somewhere"
		# rebuilds from the same ancestor, comes back provisional, and is asked again — a loop that
		# never ends for a tile the service does not have, and there are hundreds of those.
		if not reader.has_own(id_nside(id), id_ipix(id)):
			continue
		_redo[id] = true
		_pending.push_front(id)
		taken += 1
	return taken


## Queue again, up to [param budget] of them, the tiles on screen whose RELIEF is out of date: drawn while
## the streamed modifier tiles that shape them were still on their way (their massifs missing), or
## sampled through another planet than the one the body is read through now — the chart's copy of a body
## it then found loaded, or a copy made before the body's modifiers were open, which knew no mountain
## ([method StarMapTiles.offline_data]). Asked at every decision, four times a second.
##
## The provisional tiles' question ([method retry_provisional]) cannot be this one: it is asked when the
## HEIGHT tiles land, and the modifiers come down another stream. Without it a tile built a second before
## its massifs arrived stayed flat for as long as the chart was open (playtest, 2026-11-28: "the
## mountains no longer show on the chart"). A tile still waiting is NOT queued: rebuilt now it would come
## back just as flat, and asking again is what the next decision is for. Queued at the back: a hole in the
## view is worse than a flat stretch, and what is missing goes first.
func _retry_outdated(budget: int) -> int:
	var taken: int = 0
	var asked: int = 0
	var reader: StarMapTiles = null
	var ids: Array = _desired.keys()
	var count: int = ids.size()
	var step: int = 0
	while step < count and taken < budget and asked < OUTDATED_ASKED_PER_DECISION:
		# Round the wanted set from where the last decision stopped: a tile whose modifiers take long to
		# come must not keep the ones after it from ever being asked.
		var id: int = ids[(_outdated_from + step) % count]
		step += 1
		if _in_flight.has(id) or _redo.has(id):
			continue
		var shown: MeshInstance3D = _active.get(id) as MeshInstance3D
		if shown == null or shown.mesh == null or not shown.mesh.has_meta(StarMapRelief.META_READ_THROUGH):
			continue  # not a built tile: nothing to say how it was read
		if reader == null:
			reader = StarMapTiles.for_body(body_key)  # only once a built tile is there to compare
		var outdated: bool = int(shown.mesh.get_meta(StarMapRelief.META_READ_THROUGH)) \
				!= StarMapRelief.reading_id(reader.data)
		# Same planet: the meta was written with a planet, so reader.data is one. Asking reads the pack's
		# tile states — a file test each for those not in — hence the cap on how many are asked.
		if not outdated and bool(shown.mesh.get_meta(StarMapRelief.META_MODIFIERS_PENDING, false)):
			asked += 1
			outdated = not StarMapCanyons.awaits_modifiers(reader.data, id_nside(id), id_ipix(id))
		if not outdated:
			continue
		_redo[id] = true
		_pending.push_back(id)
		taken += 1
	_outdated_from = (_outdated_from + step) % maxi(count, 1)
	return taken


## Drive the ground: harvest what is finished, then — at most four times a second — decide again.
##
## [param centre_dir] is where the camera is, as a direction in the BODY's own frame; [param altitude_m]
## how high above its ground. Negative altitude means the body is not being watched, and the ground
## falls back to the whole globe.
func refresh(centre_dir: Vector3, altitude_m: float, view_angle: float = -1.0) -> void:
	_harvest()
	var now: int = Time.get_ticks_msec()
	if now < _decide_at_ms:
		_pump()
		return
	_decide_at_ms = now + DECIDE_EVERY_MS
	_decide(centre_dir, altitude_m, view_angle)
	_pump()
	if DEBUG_GROUND:
		_report_reads(now)


## Throw everything away — the body changed, or the chart closed.
func clear() -> void:
	for id: int in _in_flight:
		PerfTasks.wait(int((_in_flight[id] as Dictionary)["task"]), "star_map_ground")
	_in_flight.clear()
	_pending.clear()
	_desired.clear()
	_active.clear()
	_built_from.clear()
	_redo.clear()
	_failed.clear()
	_retired.clear()
	_level = 0
	for child: Node in get_children():
		child.queue_free()


# ---------------------------------------------------------------------------
# Deciding
# ---------------------------------------------------------------------------

## Recompute the wanted set, then change the world only where it differs.
##
## The wanted set is rebuilt from nothing every time, which is cheap and, more importantly, stateless:
## there is no accumulated notion of what ought to be on screen that could drift out of step with what
## is. Everything expensive is in the diff, and the diff is empty when nothing moved.
func _decide(centre_dir: Vector3, altitude_m: float, view_angle: float = -1.0) -> void:
	# The level and its tiles come back together, from the one place that owns that arithmetic. Deciding
	# the level here and fetching the tiles there is how the ground drawn and the ground measured came
	# apart once, and nothing complains when they do.
	var plan: Dictionary = StarMapRelief.plan_patch(body_key, centre_dir, altitude_m, view_angle)
	var tiles: PackedInt64Array = plan["tiles"]
	if tiles.is_empty():
		return  # no data for this body at all; whatever is on screen stays there
	var level: int = int(plan["level"])
	if DEBUG_GROUND:
		# get_child_count() beside _active.size() is the discriminator: equal and large while the screen
		# shows one tile means the nodes exist and are not being DRAWN, which is a different fault
		# entirely from the bookkeeping being wrong.
		_say("decision: altitude %.0f km, n%d, %d voulues, %d actives, %d noeuds"
				% [altitude_m / 1000.0, level, tiles.size(), _active.size(), get_child_count()])
	_level = level
	_desired.clear()
	for id: int in tiles:
		_desired[id] = true

	# Queue what is missing, nearest the camera first. Only the DIFFERENCE is sorted: sorting the whole
	# wanted set every quarter second is work proportional to the view, not to what changed.
	var fresh: Array[int] = []
	for id: int in _desired:
		if not _active.has(id) and not _in_flight.has(id) and not _pending.has(id) \
				and int(_failed.get(id, 0)) < 2:
			if _reinstate(id):
				continue
			fresh.append(id)
	if not fresh.is_empty():
		var centre: Vector3 = centre_dir.normalized()
		fresh.sort_custom(func(a: int, b: int) -> bool:
			return HEALPix.pix2vec_nest(id_nside(a), id_ipix(a)).dot(centre) \
					> HEALPix.pix2vec_nest(id_nside(b), id_ipix(b)).dot(centre))
		_pending.append_array(fresh)

	# And drop what is no longer wanted — but only once whatever replaces it is actually on screen.
	# Removing eagerly opens a hole for as long as the replacement takes to build, which at a level
	# change is every tile at once.
	var coverage: Array = _coverage()
	for id: int in _active.keys():
		if _desired.has(id) or not _may_drop(id, coverage):
			continue
		var node: Node = _active[id]
		_active.erase(id)
		if is_instance_valid(node):
			var shown: MeshInstance3D = node as MeshInstance3D
			if shown != null:
				_retire(id, shown.mesh)
			node.queue_free()
		_built_from.erase(id)
	# A tile that is neither wanted nor superseded stays; one that was queued and is no longer wanted
	# never gets built.
	var keep: Array[int] = []
	for id: int in _pending:
		if _desired.has(id):
			keep.append(id)
	_pending = keep
	_retry_outdated(OUTDATED_RETRY_PER_DECISION)


## May this tile, which nothing wants any more, be taken off screen yet?
##
## The wanted set mixes levels — fine under the camera, coarser ring by ring, as the planet cuts its
## own ground — so a tile that has fallen out of it is in one of three cases, told apart by what IS
## wanted around it. Getting any of them wrong is visible: too eager opens a hole in the body, too lazy
## leaves two surfaces stacked on the same ground, shimmering against each other.
##
## - Something FINER is wanted inside it — the view came closer and it was cut. It waits until every
##   wanted tile inside it is up. Parts of it with nothing wanted are out of view and need no cover.
## - Something COARSER is wanted over it — the view drew back. It waits for that one ancestor.
## - Neither: it has simply left the VIEW, nothing is coming to replace it, and it goes at once. (This
##   case once answered "wait", and the ground piled up — 187 tiles on screen for 84 wanted while
##   panning, 332 for 12 after pulling back to the globe.)
##
## [param coverage] is [method _coverage] of the current sets, computed once for a whole pass; left out,
## it is computed here.
func _may_drop(id: int, coverage: Array = []) -> bool:
	if coverage.is_empty():
		coverage = _coverage()
	var below: Dictionary = coverage[0]
	var waiting: Dictionary = coverage[1]
	if below.has(id):
		return not waiting.has(id)
	var nside: int = id_nside(id)
	var ipix: int = id_ipix(id)
	while nside > StarMapRelief.TILE_NSIDE:
		@warning_ignore("integer_division")
		nside /= 2
		ipix = ipix >> 2  # nested order: a pixel's parent is its index with the last two bits dropped
		var ancestor: int = tile_id(nside, ipix)
		if _desired.has(ancestor):
			return _active.has(ancestor)
	return true


## Which tiles have something wanted inside them, and which of those are still waiting on some of it:
## [code][below, waiting][/code], two sets of ids.
##
## Built by walking UP from each wanted tile — eleven steps at most — rather than asking each stale tile
## what lies below it, which would scan the whole wanted set once per tile at every level change.
func _coverage() -> Array:
	var below: Dictionary = {}
	var waiting: Dictionary = {}
	for id: int in _desired:
		var up: bool = _active.has(id)
		var nside: int = id_nside(id)
		var ipix: int = id_ipix(id)
		while nside > StarMapRelief.TILE_NSIDE:
			@warning_ignore("integer_division")
			nside /= 2
			ipix = ipix >> 2
			var ancestor: int = tile_id(nside, ipix)
			below[ancestor] = true
			if not up:
				waiting[ancestor] = true
	return [below, waiting]


# ---------------------------------------------------------------------------
# Building
# ---------------------------------------------------------------------------

## Start as many queued tiles as the budget allows.
func _pump() -> void:
	# Resolved HERE, on the main thread, like the paint: whether the body is loaded is a question for the
	# network registry, which a worker may not walk. A loaded planet lends its own tile cache.
	var reader: StarMapTiles = null
	while _in_flight.size() < MAX_IN_FLIGHT and not _pending.is_empty():
		if reader == null:
			reader = StarMapTiles.for_body(body_key)
		var id: int = _pending.pop_front()
		if (_active.has(id) and not _redo.has(id)) or _in_flight.has(id) or not _desired.has(id):
			continue
		# A one-element array the worker writes into, and nothing else is shared. The old design kept
		# the result in a field of the owner, which meant every build raced against the next request.
		var slot: Array = [null]
		var key: String = body_key
		var nside: int = id_nside(id)
		var ipix: int = id_ipix(id)
		# Resolved HERE, on the main thread: the answer comes from a pack, and a pack is opened and read
		# from one thread at a time. The worker is handed a string.
		# By the tile as PUBLISHED: one cut finer than the data has no entry of its own in the pack, and
		# the outlines of its ancestor cover it.
		var paint_id: int = StarMapRelief.published_id(key, id)
		var paint: Dictionary = zones.tile_of(id_nside(paint_id), id_ipix(paint_id)) \
				if zones != null else {}
		var source: StarMapTiles = StarMapTiles.on_disk(key) if _failed.has(id) else reader
		var task: int = PerfTasks.add_task("starmap:ground", func() -> void:
			slot[0] = StarMapRelief.build_tile(key, nside, ipix, GRID_RES, paint, source, true))
		_in_flight[id] = {"task": task, "slot": slot}


## Turn finished meshes into nodes, within a time budget.
func _harvest() -> void:
	if _in_flight.is_empty():
		return
	var started: int = Time.get_ticks_usec()
	var taken: int = 0
	for id: int in _in_flight.keys():
		if taken > 0 and float(Time.get_ticks_usec() - started) / 1000.0 > ASSEMBLE_BUDGET_MS:
			break
		var job: Dictionary = _in_flight[id]
		var task: int = int(job["task"])
		if not WorkerThreadPool.is_task_completed(task):
			continue
		# Waited on although it is finished: that is what publishes the worker's writes to this thread.
		PerfTasks.wait(task, "star_map_ground")
		_in_flight.erase(id)
		taken += 1
		var mesh: ArrayMesh = (job["slot"] as Array)[0] as ArrayMesh
		_redo.erase(id)
		if not _desired.has(id):
			continue  # the view moved on while it was building
		if not drawable(mesh):
			_note_failed(id)
			continue
		# A tile made from a coarser ancestor is remembered as such, and one made from its own data is
		# forgotten: that is how a rebuild settles rather than repeating for ever.
		_built_from[id] = int(mesh.get_meta("source_nside", 0))
		# Replacing one already up, which a rebuild does. Freeing it after the new one is parented would
		# show nothing; freeing it before shows a hole for a frame.
		var old: Node = _active.get(id)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = _material
		node.position = mesh.get_meta("origin", Vector3.ZERO)  # its vertices are around it (build_tile)
		add_child(node)
		_active[id] = node
		if is_instance_valid(old):
			old.queue_free()
		_say("n%d f%d bati (%d/%d, %d en vol)" % [
				id_nside(id), id_ipix(id), _active.size(), _desired.size(), _in_flight.size()])


## Whether [param mesh] has anything to draw: a surface, and no NaN among its points (a NaN corner draws
## nothing at all, and the tile looks missing). Pure.
static func drawable(mesh: ArrayMesh) -> bool:
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	var points: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	if points.is_empty():
		return false
	for point: Vector3 in points:
		if is_nan(point.x) or is_nan(point.y) or is_nan(point.z):
			return false
	return true


## A tile came back with nothing to draw: once, it is rebuilt from the disk alone, at once; twice, it is
## left (said in the log, to find what fails).
func _note_failed(id: int) -> void:
	var times: int = int(_failed.get(id, 0)) + 1
	_failed[id] = times
	if times == 1:
		_pending.push_front(id)
	else:
		push_warning("[StarMap] %s tile n%d f%d has nothing to draw, from the game's sampler nor the disk"
				% [body_key, id_nside(id), id_ipix(id)])


# ---------------------------------------------------------------------------
# Keeping what went off screen
# ---------------------------------------------------------------------------

## Keep a tile's mesh as it leaves the screen.
func _retire(id: int, mesh: Mesh) -> void:
	if mesh == null:
		return
	_retire_seq += 1
	_retired[id] = {"mesh": mesh, "from": int(_built_from.get(id, 0)), "at": _retire_seq}
	if _retired.size() > RETIRED_KEPT:
		# The oldest quarter, in one sort: retiring is per tile, evicting is rare.
		var ids: Array = _retired.keys()
		ids.sort_custom(func(a: int, b: int) -> bool:
			return int(_retired[a]["at"]) < int(_retired[b]["at"]))
		@warning_ignore("integer_division")
		for i: int in range(ids.size() / 4):
			_retired.erase(ids[i])


## Put a kept tile back on screen at once, rather than queueing a build. False when there is none.
##
## A tile that was provisional comes back as it was, and is then asked the same question every
## provisional tile is: if its own data has arrived since, it is rebuilt behind the one on screen.
func _reinstate(id: int) -> bool:
	if not _retired.has(id):
		return false
	var kept: Dictionary = _retired[id]
	_retired.erase(id)
	var node := MeshInstance3D.new()
	node.mesh = kept["mesh"]
	node.material_override = _material
	node.position = (kept["mesh"] as Mesh).get_meta("origin", Vector3.ZERO)
	add_child(node)
	_active[id] = node
	var from: int = int(kept["from"])
	_built_from[id] = from
	if from < id_nside(id) and StarMapTiles.for_body(body_key).has_own(id_nside(id), id_ipix(id)):
		_redo[id] = true
		_pending.append(id)
	return true
