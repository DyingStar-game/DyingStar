extends Node
## What a main-thread weather sample costs on tarsis_3 offline (the intro: no server, the walls drawn here), along a
## descent onto the village M0001: Planet.wind_world_at, which VolcanoPlume._ready calls as a volcano's chunk comes
## in (plume:head, 60 s in one frame in the intro of 2026-12-14), and the walls near (WeatherPhenomena._refresh).
##   <godot> --headless --path . res://test/perf/wind_sample_probe.tscn [-- steps=40]

const BODY := "res://scenes/systems/tarsis/tarsis_3.tscn"
## M0001 (TerrainPad log line of the intro): lon, lat (deg).
const VILLAGE := Vector2(-39.55664, 24.85679)


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var steps := 40
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("steps="):
			steps = int(a.get_slice("=", 1))
	var planet := (load(BODY) as PackedScene).instantiate() as Planet
	add_child(planet)
	for k in 10:
		await get_tree().process_frame
	var weather := planet.current_weather_source()
	print("[WindProbe] source %s local=%s networked=%s" % [weather.get_class(), str(weather.get("local_enabled")),
			str(ClimateWeather.networked())])
	var r: float = planet.planet_data.radius
	var village := 0
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("village="):
			village = int(a.get_slice("=", 1))
	var cold := 0
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("cold="):
			cold = int(a.get_slice("=", 1))
	var masks := 0
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("masks="):
			masks = int(a.get_slice("=", 1))
	if masks > 0:
		# DuneRelief.build_mask on the export tiles within masks km of the village (what devils_near's 12 km read):
		# cold, then warm, with what it reads.
		var pdm := planet.planet_data
		var seen := {}
		for k in 400:
			var ang := TAU * float(k % 20) / 20.0
			var dist_km := float(masks) * float(k / 20) / 19.0
			var ll := VILLAGE + Vector2(cos(ang) / cos(deg_to_rad(VILLAGE.y)), sin(ang)) * dist_km / 111.0
			var ip := HEALPix.vec2pix_nest(pdm.export_nside, HEALPix.lonlat2vec(ll.x, ll.y))
			if seen.has(ip):
				continue
			seen[ip] = true
			var tm := Time.get_ticks_usec()
			var m1 := DuneRelief.build_mask(pdm, ip)
			var c_ms := (Time.get_ticks_usec() - tm) / 1000.0
			tm = Time.get_ticks_usec()
			DuneRelief.build_mask(pdm, ip)
			var w_ms := (Time.get_ticks_usec() - tm) / 1000.0
			var n_roads := 0
			var n_pts := 0
			for nb: Variant in [ip] + HEALPix.get_neighbors_nest(pdm.export_nside, ip).values():
				if int(nb) < 0:
					continue
				for road: Dictionary in pdm.get_chunk_roads(pdm.export_nside, int(nb)):
					n_roads += 1
					n_pts += (road.get("centerline", PackedVector2Array()) as PackedVector2Array).size()
			print("[WindProbe] mask %d: cold %.1f warm %.1f ms, size %d, roads %d (%d points, 9 tiles)" % [ip, c_ms, w_ms,
					m1.size(), n_roads, n_pts])
		get_tree().quit()
		return
	if cold > 0:
		# A first ground reading in new export tiles along the last 60 km before the village: what it costs, and how
		# much of it is the tile's dune mask and canyon set (built by the first reading).
		var pdc := planet.planet_data
		for k in cold:
			var ll := VILLAGE + Vector2(0.6 * (1.0 - float(k) / cold), 0.0)
			var dir := HEALPix.lonlat2vec(ll.x, ll.y)
			var ip := HEALPix.vec2pix_nest(pdc.export_nside, dir)
			var tm := Time.get_ticks_usec()
			pdc.pack_canyon_set(ip, pdc.export_nside)
			var cy_ms := (Time.get_ticks_usec() - tm) / 1000.0
			tm = Time.get_ticks_usec()
			if pdc._dunes_on:
				pdc.dune_mask(ip)
			var du_ms := (Time.get_ticks_usec() - tm) / 1000.0
			tm = Time.get_ticks_usec()
			pdc.get_chunk_modifiers(pdc.export_nside, ip)
			var mod_ms := (Time.get_ticks_usec() - tm) / 1000.0
			tm = Time.get_ticks_usec()
			var h := pdc.sample_height_for_direction(dir)
			var s_ms := (Time.get_ticks_usec() - tm) / 1000.0
			tm = Time.get_ticks_usec()
			pdc.sample_height_for_direction(HEALPix.lonlat2vec(ll.x + 0.001, ll.y))
			var s2_ms := (Time.get_ticks_usec() - tm) / 1000.0
			tm = Time.get_ticks_usec()
			var cw := weather as ClimateWeather
			cw._regional(planet, dir)
			var reg_ms := (Time.get_ticks_usec() - tm) / 1000.0
			print(("[WindProbe] cold %2d tile %d: canyon set %.1f, dune mask %.1f, modifiers %.1f, sample %.1f then %.1f, "
					+ "regional %.1f ms (h %.0f)") % [k, ip, cy_ms, du_ms, mod_ms, s_ms, s2_ms, reg_ms, h])
		get_tree().quit()
		return
	if village > 0:
		var pd := planet.planet_data
		var vip := HEALPix.vec2pix_nest(pd.export_nside, HEALPix.lonlat2vec(VILLAGE.x, VILLAGE.y))
		for k in 3:
			var tm := Time.get_ticks_usec()
			DuneRelief.build_mask(pd, vip)
			print("[WindProbe] dune build_mask export n%d p%d: %.1f ms (dunes on %s, pending %s)" % [pd.export_nside, vip,
					(Time.get_ticks_usec() - tm) / 1000.0, str(pd._dunes_on), str(pd._dune_tiles_pending(vip))])
		# The walls over a day at the village: each hour a new time, cold sources the first time a cell's day comes.
		var cwd := weather as ClimateWeather
		var day_s: float = maxf(cwd.profile.rotation_period_s, 1.0)
		for hstep in 24:
			var tw := ClimateWeather.now() + day_s * hstep / 24.0
			var tm := Time.get_ticks_usec()
			var ws: Array = cwd.computed_walls_at(planet, VILLAGE, tw, 0.0, false)
			var cold_ms := (Time.get_ticks_usec() - tm) / 1000.0
			for f in 90:
				await get_tree().process_frame
			tm = Time.get_ticks_usec()
			var again: Array = cwd.computed_walls_at(planet, VILLAGE, tw, 0.0, false)
			var warm_ms := (Time.get_ticks_usec() - tm) / 1000.0
			var blocking: Array = cwd.computed_walls_at(planet, VILLAGE, tw)
			print("[WindProbe] walls at +%2dh: %d wall(s) at once %.1f ms, %d after 90 frames %.1f ms, %d blocking" % [hstep,
					ws.size(), cold_ms, again.size(), warm_ms, blocking.size()])
		# On the ground at the village, as WeatherPhenomena._refresh asks every REFRESH_S (the intro's walk).
		var cw0 := weather as ClimateWeather
		for k in village:
			var t0 := Time.get_ticks_usec()
			var devils: Array = cw0.devils_near(planet, VILLAGE, WeatherPhenomena.DEVIL_RANGE_M)
			var dev_ms := (Time.get_ticks_usec() - t0) / 1000.0
			t0 = Time.get_ticks_usec()
			var near_walls: Array = cw0.walls_near(planet, VILLAGE)
			var walls_ms := (Time.get_ticks_usec() - t0) / 1000.0
			t0 = Time.get_ticks_usec()
			var shade := ClimateWeather._sea_shade(planet)
			var n_shade := 0
			if shade.is_valid():
				for q in 100:
					shade.call(VILLAGE.x + 0.001 * q, VILLAGE.y)
					n_shade += 1
			var shade_ms := (Time.get_ticks_usec() - t0) / 1000.0
			print("[WindProbe] village %d: devils_near %.1f ms (%d), walls_near %.1f ms (%d), %d sea shades %.1f ms" % [
					k, dev_ms, devils.size(), walls_ms, near_walls.size(), n_shade, shade_ms])
			for f in 30:
				await get_tree().process_frame
		get_tree().quit()
		return
	var worst := 0.0
	for i in steps:
		# From 1 000 km east and 400 km up down to the village, as the shuttle comes in.
		var f := float(i) / float(maxi(steps - 1, 1))
		var lonlat := VILLAGE + Vector2(9.0 * (1.0 - f), 0.0)
		var up := 400000.0 * (1.0 - f) * (1.0 - f) + 300.0
		var dir := HEALPix.lonlat2vec(lonlat.x, lonlat.y)
		var world := planet.global_transform * (dir * (r + 5600.0 + up))
		var t := Time.get_ticks_usec()
		var wind := planet.wind_world_at(world)
		var wind_ms := (Time.get_ticks_usec() - t) / 1000.0
		# Its parts, at a place next to it (the kept samples would answer the same place at once).
		var cw := weather as ClimateWeather
		var d2 := HEALPix.lonlat2vec(lonlat.x + 0.01, lonlat.y)
		t = Time.get_ticks_usec()
		var reg: Dictionary = cw._regional(planet, d2) if cw != null else {}
		var reg_ms := (Time.get_ticks_usec() - t) / 1000.0
		t = Time.get_ticks_usec()
		if cw != null:
			cw.relief_at(planet.planet_data, lonlat.x + 0.02, lonlat.y)
		var relief_ms := (Time.get_ticks_usec() - t) / 1000.0
		t = Time.get_ticks_usec()
		WeatherCanyon.at(planet.planet_data, d2, 0.0)
		var canyon_ms := (Time.get_ticks_usec() - t) / 1000.0
		t = Time.get_ticks_usec()
		var live: Array = cw.systems(planet) if cw != null else []
		var sun: Vector2 = cw.sun_over(planet) if cw != null else Vector2.ZERO
		if cw != null:
			cw._devils(Vector2(lonlat.x + 0.03, lonlat.y), WeatherRelief.DEVIL_CELL_M, ClimateWeather.now(), sun, live,
					cw.fresh_field(planet, ClimateWeather.now()))
		var devils_ms := (Time.get_ticks_usec() - t) / 1000.0
		t = Time.get_ticks_usec()
		if cw != null:
			cw.sample_at(lonlat.x + 0.04, lonlat.y, 0.0, sun.y, sun.x, live, cw.fresh_field(planet, ClimateWeather.now()),
					ClimateWeather.now())
		var at_ms := (Time.get_ticks_usec() - t) / 1000.0
		print("[WindProbe]    parts: regional %.1f relief %.1f canyon %.1f devils %.1f sample_at %.1f ms (%d keys)" % [
				reg_ms, relief_ms, canyon_ms, devils_ms, at_ms, reg.size()])
		t = Time.get_ticks_usec()
		var walls: Array = (weather as ClimateWeather).walls_near(planet, lonlat) if weather is ClimateWeather else []
		var walls_ms := (Time.get_ticks_usec() - t) / 1000.0
		worst = maxf(worst, maxf(wind_ms, walls_ms))
		print("[WindProbe] %2d lon %.2f up %6.0f m: wind %.1f ms (%.1f m/s), walls %.1f ms (%d)" % [i, lonlat.x, up,
				wind_ms, wind.length(), walls_ms, walls.size()])
		await get_tree().process_frame
	print("[WindProbe] worst %.0f ms" % worst)
	get_tree().quit()
