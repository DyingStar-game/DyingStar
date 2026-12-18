extends Node
## What building a coarse chunk of tarsis_3 costs, phase by phase, headless and alone on its thread: the chunks
## seen from orbit (n1, n2, n4 at LOD3), which a cold chunk cache builds first and which took 144 s in the
## intro of 2026-12-14 (hp_n1_p2) while the planet stayed white.
##   <godot> --headless --path . res://test/perf/far_chunk_probe.tscn [-- chunks=1:2,2:13,4:49 lod=3 reps=1 fine gdnova]
## Prints, per chunk, the total and its phases (PlanetChunk.generate_mesh_healpix's prof), the largest first.

const HeadlessPlanet := preload("res://tools/planettech/headless_planet.gd")


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := {}
	for a: String in OS.get_cmdline_user_args():
		var kv := a.split("=")
		args[kv[0]] = kv[1] if kv.size() > 1 else ""
	var planet := str(args.get("planet", "tarsis_3"))
	var lod := int(args.get("lod", "3"))
	var reps := int(args.get("reps", "1"))
	# fine: the profiling rig's v_* timers too (it also turns the C# vertex loop off: everything in GDScript).
	PropNet.prof_on = args.has("fine")
	# gdnova: Nova's shares by the GDScript reference, to compare the two meshes' fingerprints.
	PlanetChunk.use_native_nova_shares = not args.has("gdnova")
	var data := HeadlessPlanet.planet_data(planet)
	data.apply_chunk_manifest()
	data.remote_source = RemoteTileSource.for_planet(planet)
	data.attach_remote_modifiers()
	HeadlessPlanet.prepare_ground(data, planet)
	data.warm_mountains()
	data.warm_fumaroles()
	var body := NovaBody.open_body(planet)
	data.nova = body
	data.nova_relief = body
	for spec: String in str(args.get("chunks", "1:2,2:13,4:49")).split(","):
		var nside := int(spec.get_slice(":", 0))
		var ipix := int(spec.get_slice(":", 1))
		var res := data.get_resolution_for_lod(lod, nside)
		for r in reps:
			var prof := {"hp": true}
			var t := Time.get_ticks_usec()
			var center := HEALPix.pix2vec_nest(nside, ipix) * data.radius
			var mesh := PlanetChunk.generate_mesh_healpix(data, nside, ipix, res, center, prof)
			var ms := (Time.get_ticks_usec() - t) / 1000.0
			var parts: Array = []
			for k: String in prof:
				if prof[k] is int and int(prof[k]) >= 1000 and k != "total":
					parts.append([int(prof[k]), k])
			parts.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
			var text := PackedStringArray()
			for p: Array in parts.slice(0, 24):
				text.append("%s=%.0f" % [p[1], int(p[0]) / 1000.0])
			print("[FarChunk] hp_n%d_p%d res %d: %.0f ms%s | %s | gd=%s | mesh %s" % [nside, ipix, res, ms,
					"" if mesh != null else " (no mesh)", " ".join(text), str(prof.get("gd_reason", "-")),
					_fingerprint(mesh)])
	get_tree().quit()


## A hash of every array of every surface and of the mesh's metas: two builds of a chunk drew the same ground
## when theirs match (a change meant to cost less, not to look different).
static func _fingerprint(mesh: ArrayMesh) -> String:
	if mesh == null:
		return "-"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	for si in mesh.get_surface_count():
		for a: Variant in mesh.surface_get_arrays(si):
			ctx.update(var_to_bytes(a))
	for m: StringName in mesh.get_meta_list():
		ctx.update(var_to_bytes([m, mesh.get_meta(m)]))
	return ctx.finish().hex_encode().substr(0, 12)
