extends RefCounted
## What the cliffs the rivers fall from (RiverFallShape) are cut in, for who draws them (RiverWater) and for who walks on them
## (RiverCragBodies): the relief without the rivers, and the mouths of the caves open behind the water. A worker's.

## The relief is asked for so far apart (m).
const ASK_M := 5.0
## How much of a cave's own opening the rock leaves (its width, its height): the edge of the ground stays behind it.
const MOUTH_SHARE := Vector2(0.90, 0.92)


## PlanetData.relief_sampler, the rivers left out: func(dir) -> metres over the reference sphere. One a worker.
static func bare_relief(data: PlanetData) -> Callable:
	var frames := {}
	return func(dir: Vector3) -> float:
		var ipix := HEALPix.vec2pix_nest(data.export_nside, dir)
		var frame: Variant = frames.get(ipix)
		if frame == null:
			frame = data.make_tile_frame()
			data.prepare_mountain_frame(frame, data.export_nside, ipix)
			if frame.native != null:
				frame.native.SetRivers(null)
			frames[ipix] = frame
		var h := NAN
		if frame.native_ok:
			h = frame.native.Sample(dir, ipix, data.export_nside, 0.0, CrackCarve.NONE)
			if is_nan(h):
				# A tile the C# does not hold yet: this path adds it to the frame.
				data.sample_height_for_direction(dir, ipix, -1, Vector2i(-1, -1), null, -1, frame, 0.0, CrackCarve.NONE)
				h = frame.native.Sample(dir, ipix, data.export_nside, 0.0, CrackCarve.NONE)
		return h if not is_nan(h) else data.sample_height_for_direction(dir, ipix, -1, Vector2i(-1, -1), null, -1, frame, 0.0,
				CrackCarve.NONE)


## The cliffs of stretch [param id] that are not known yet, with the mouths of [param caves] in them (RiverNetNative.Cliff).
static func ask(data: PlanetData, id: int, caves: Array) -> void:
	var asked: PackedFloat64Array = data._river_native.CliffsToAsk(id)
	if asked.is_empty():
		return
	var land := bare_relief(data)
	for q in range(0, asked.size(), 6):
		var dir := Vector3(asked[q + 1], asked[q + 2], asked[q + 3])
		var side := 2.0 * asked[q + 4]
		var e1 := (Vector3.UP.cross(dir) if absf(dir.y) < 0.99 else Vector3.RIGHT.cross(dir)).normalized()
		var e2 := dir.cross(e1)
		var n := ceili(side / ASK_M) + 1
		var bare := PackedFloat32Array()
		for j in n:
			for i in n:
				bare.append(land.call((dir + (e1 * (float(i) / (n - 1) - 0.5) + e2 * (float(j) / (n - 1) - 0.5)) * side / data.radius).normalized()))
		var way := PackedFloat64Array()
		for cave: CavePlacement in caves:
			var mouth := HEALPix.lonlat2vec(cave.longitude_deg, cave.latitude_deg)
			if mouth.distance_to(dir) * data.radius < asked[q + 4]:
				way = PackedFloat64Array([mouth.x, mouth.y, mouth.z, 0.5 * MOUTH_SHARE.x * cave.profile.entrance_width_m,
						MOUTH_SHARE.y * cave.profile.entrance_height_m, cave.surface_height_m])
		data._river_native.Cliff(id, int(asked[q]), dir, e1, e2, side, bare, n, way)
