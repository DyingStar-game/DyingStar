extends "res://tools/crowd/crowd_bench.gd"
## A citizen of the crowd turning into the NPC that stands for them (CrowdBorrowServer), seen up close, with no server:
## how long the wrong body shows, and how much of the picture changes. Pictures: before, then the frames after.
##
##   DS_CROWD_TALK=1 godot res://tools/crowd/swap_bench.tscn -- --shots=/some/dir [--count=300] [--citizens=3]

const PLAYER := preload("res://scenes/player/player.tscn")
const UUID := "bench-village"
var _citizens := 3


func _run() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--citizens="):
			_citizens = int(a.get_slice("=", 1))
	_stage()
	var camera := Camera3D.new()
	camera.fov = 45.0
	add_child(camera)
	camera.make_current()
	var village := Node3D.new()
	village.name = "Bench"
	village.add_to_group(CrowdBorrowServer.POI_VILLAGES.GROUP)
	var sync := PropSync.new()
	sync.name = "PropSync"
	sync.uuid = UUID
	village.add_child(sync)
	add_child(village)
	var crowd := VillageCrowd.new()
	crowd.name = "VillageCrowd"
	crowd.log_every_s = 0.0
	village.add_child(crowd)
	var snapshot := CrowdSnapshot.new()
	snapshot.identity_seed = "bench-M0001"
	snapshot.size = _count
	snapshot.draw_cap = _count
	snapshot.day_s = _day_for(12.0)
	crowd.show_crowd(snapshot, CrowdPlaces.of_scene(VILLAGE), CrowdPlaces.routes_of_scene(VILLAGE), "bench", 600.0)
	var waited := 0.0
	while (not crowd._far.all_ready() or crowd._last.is_empty()) and waited < 60.0:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	print("[Swap] bodies ready after %.1f s" % waited)
	var avatar: Node3D = PLAYER.instantiate()
	avatar.name = "Parleur A"
	avatar.set("remote_player", true)
	avatar.set("spawn_position", Vector3(0, 0, 300))
	village.add_child(avatar)
	avatar.set_physics_process(false)
	var done := 0
	for c: int in crowd._last.size():
		if done == _citizens:
			break
		if crowd._hidden_now[c] == 0 and crowd._yaw[c] != 0.0:
			await _swap(crowd, avatar, camera, snapshot, c, done)
			done += 1
	get_tree().quit()


func _swap(crowd: VillageCrowd, avatar: Node3D, camera: Camera3D, snapshot: CrowdSnapshot, c: int, n: int) -> void:
	for k in 2:  # they may walk: looked at again from where they are
		var feet: Vector3 = crowd._last[c]
		camera.position = feet + Basis(Vector3.UP, crowd._yaw[c] + 0.4) * Vector3(0, 1.4, 2.6)
		camera.look_at(feet + Vector3.UP)
		await get_tree().create_timer(2.0 if k == 0 else 0.4).timeout
	var slot: Variant = crowd._near._by_citizen.get(c)
	if slot == null or not slot.shown:
		print("[Swap] citizen %d has no body close up, skipped" % c)
		return
	var before := _picture("swap%d_0_citizen" % n)
	var pose: Array = crowd._near.pose_of(c)
	# What the server's words do, in the order it sends them.
	avatar.position = slot.puppet.position
	avatar.rotation = Vector3(0, slot.puppet.rotation.y + PI, 0)
	avatar.client_channel_data_update({ "lent": { "c": c, "v": UUID, "s": snapshot.village_seed(), "g": "f", "k": "" } })
	crowd.set_held(PackedInt32Array([c]))
	var started := Time.get_ticks_msec()
	var looks: HumanAppearance = avatar.get_node("Puppet/HumanAppearance")
	var right := -1
	var gone := -1
	var shots := 0
	while Time.get_ticks_msec() - started < 1500:
		await get_tree().process_frame
		var ms := Time.get_ticks_msec() - started
		if right < 0 and looks.shows_wanted():
			right = ms
		if gone < 0 and crowd._near.pose_of(c).is_empty():
			gone = ms
		if shots < 3 and ms >= [0, 150, 1200][shots]:
			shots += 1
			var img := _picture("swap%d_%d_npc" % [n, shots])
			print("[Swap] citizen %d, %4d ms: %.1f %% of the picture changed" % [c, ms, 100.0 * _changed(before, img)])
	print("[Swap] citizen %d in %s: the NPC has their body after %d ms, the citizen is gone after %d ms, size %s against %s" % [
			c, pose, right, gone, (avatar.get("puppet") as Node3D).scale, slot.puppet.scale])
	avatar.client_channel_data_update({ "lent": null })
	crowd.set_held(PackedInt32Array())


func _picture(title: String) -> Image:
	RenderingServer.force_draw()
	var img := get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	if _shots != "":
		img.save_png(_shots.path_join(title + ".png"))
	return img


## The share of the pixels that are clearly another colour.
func _changed(a: Image, b: Image) -> float:
	var x := a.duplicate() as Image
	var y := b.duplicate() as Image
	x.resize(160, 90)
	y.resize(160, 90)
	var n := 0
	for j in 90:
		for i in 160:
			var p := x.get_pixel(i, j)
			var q := y.get_pixel(i, j)
			if absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b) > 0.15:
				n += 1
	return n / 14400.0
