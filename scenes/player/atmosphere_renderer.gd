class_name AtmosphereRenderer
extends Node

## Client-only owner of everything the atmosphere DRAWS: the sky dome and the aerial perspective
## pass. PlayerSunLight used to do the light, the sky and the fog at once; it now keeps only the
## DirectionalLight, and this node takes the two others.
##
## It decides nothing about how the sky looks. It resolves which body the player is in, reads that
## body's AtmosphereProfile, and pushes its constants into the two shaders. Both consume the same
## atmosphere_common.gdshaderinc, so the dome and the limb cannot disagree.
##
## The geometry (star direction, stabilised up) is NOT recomputed here: it is read from
## PlayerSunLight, which already owns the hard-won astronomic-coordinate version of it.

## The owned player body this renderer follows (set by PlayerClient right after instancing).
var player: Node3D = null
## The sun whose star direction we reuse (set by PlayerClient; never recomputed here).
var sun: PlayerSunLight = null

## Size of the transmittance table, texels: the mu axis (star height) gets the resolution, the
## altitude axis much less. Must match TRANSMITTANCE_LUT_SIZE in atmosphere_common.gdshaderinc.
const TRANSMITTANCE_LUT_SIZE := Vector2(256.0, 64.0)
## The game's daylight numbers, shared with the editor's Asset TurnTable (scenes/common/game_look.gd).
const GameLook := preload("res://scenes/common/game_look.gd")
## By path, not by class name: a class added without a re-import is not known by its name yet.
const MediumPassScript := preload("res://scenes/player/medium_pass.gd")
const GroundPassFlagScript := preload("res://scenes/planet/ground_pass_flag.gd")
const StarViewScript := preload("res://scenes/player/star_view.gd")
## The clouds are marched as thick as their soft light needs, but what the star sends straight into the eye has to miss every drop:
## what they let through of it is what they let through of the rest, to this power. Its disc is tens of thousands of times as bright
## as they are: without it, it stays a dot on the darkest cloud.
const DISC_THROUGH := 4.0
## The look of the frame (apply_look): exposure before the AgX tone mapper, then saturation and contrast after
## it (1 = unchanged). Set in GameLook; named here too for the readers that know them by this class.
const LOOK_EXPOSURE := GameLook.LOOK_EXPOSURE
const LOOK_SATURATION := GameLook.LOOK_SATURATION
const LOOK_CONTRAST := GameLook.LOOK_CONTRAST
## The render lab (Alt+G), by path: a class added without a re-import is not known by its name yet.
const RenderLabScript := preload("res://ui/render_lab/render_lab.gd")
## The pushed constants the table depends on. Everything else (the star, the camera, the exposure)
## changes every frame and never requires a refill.
const LUT_KEYS : Array[String] = ["planet_radius", "atmosphere_top", "rayleigh_beta", "rayleigh_scale_height",
	"mie_beta", "haze_top", "haze_bottom", "haze_falloff", "mie_scale_height", "absorption_beta",
	"absorption_center", "absorption_width"]

## Trades quality for cost on the main view. Set from Graphics > Atmosphere quality (see
## _apply_quality); `debug_atmo_view_steps` / `debug_atmo_light_steps` in client.ini still win.
@export var view_steps: int = 32
## Samples marched toward the light at each view sample (cost = view_steps x light_steps per pixel).
## Higher = smoother scattering, slower. Set from the quality setting too.
@export var light_steps: int = 8
## Multiplies the physical-to-engine exposure derived below. 1.0 = the derived value; this is the
## ONE knob that is allowed to be turned by eye, and it may only scale, never tint.
@export var exposure_scale: float = 1.0

@export_group("Dark adaptation")
## Adapt the exposure to the scene. OFF by default, after measurement: this project runs with
## `use_physical_light_units` disabled, which leaves CameraAttributes' ISO sensitivities without the
## meaning that would turn a wide min/max range into a wide gain. The measured gain is a few, against
## the 1e5 a moonlit night needs — so it cannot do the job it was switched on for, and MoonLights'
## explicit gain does it instead.
##
## Worse, the two together fight: a fixed gain is what MAKES the night darker than the day, and an
## auto-exposure's whole purpose is to bring them back to the same brightness. Kept as a switch
## because a mild adaptation is pleasant on its own, but it is no longer load-bearing.
@export var dark_adaptation: bool = false
## Sensitivity bounds, ISO-like. The ceiling is DERIVED, not picked: a ground lit by Korax at 10
## degrees of elevation returns 7.9e-7 in engine units, and bringing that to a dim but readable 0.15
## needs a sensitivity of 1.9e7. An earlier cap of 1e6 was below what Korax needs even at the ZENITH
## (2.4e6), which is why a rising moon seemed to light nothing until it was high: the eye was already
## against the stop and could not open further as the moon sank. Godot's own defaults (0 to 800) span
## a factor of eight, which is a camera's range, not an eye's.
@export var adaptation_min_sensitivity: float = 20.0
## Ceiling of the auto-exposure sensitivity: how far the eye can open in the dark. Higher = dim
## moonlit ground still reads; see the derivation above.
@export var adaptation_max_sensitivity: float = 2.0e7
## How fast it opens and closes. Real dark adaptation takes minutes; this is deliberately quicker,
## because a player who turns around should not wait for the world to appear.
@export var adaptation_speed: float = 0.5
## Brightness of the starfield. Pushed from here so it can be tuned live in the remote inspector,
## because it is the only number in this lot with no physical anchor: dark adaptation normalises the
## frame, and at night the stars ARE the frame. 0.05 restores the look the night had before adaptation
## was switched on, whose eye opened about twenty times less far.
@export var star_brightness: float = 1.0

@export_group("Debug")
## Look at another altitude without going there. OFF in play; a development tool, kept because it is
## the only way to inspect most of the planet at all.
##
## Sandbox's one city stands 5634 m up, above the corundum veil, so neither the storm nor the valleys
## beneath it can be seen from the single place anyone plays — and the acceptance figures written for
## them stayed unverifiable until this existed.
##
## It shifts the haze SLAB by the difference between where you are and `debug_pretend_altitude`,
## leaving its thickness and its coefficients alone, and shifts the observer by the same amount for
## the light. What ends up overhead is then exactly what someone standing at that altitude has.
##
## Since the veil is a slab from 500 m to 4 km, the target altitude decides which world you get:
##   380  — a valley floor, UNDER the veil: a ceiling overhead and 320 km of clear air around you
##   2000 — INSIDE the dust: the milky dome, 7 km of visibility, the star swallowed near the horizon
##   4050 — the altitude Bitogno wants for the capital, just clear of the storms
##
## It fakes the OBSERVER, never the planet: measured from the ground the column is no longer the
## calibrated one. A way to look, and nothing more.
@export var debug_pretend_lowlands: bool = false
## Altitude (m) the observer pretends to stand at when debug_pretend_lowlands is on.
@export var debug_pretend_altitude: float = 380.0

## The buildings the wind's dust stays out of (WeatherMasks), made with the renderer, and the dust
## layer near the ground itself (WeatherSky, drawn by the aerial pass).
var weather_masks: WeatherMasks = null
var _weather_sky: WeatherSky = WeatherSky.new()
## The corundum dust sea (DustSea, drawn by the aerial pass): while it is drawn it replaces the profile's
## slab, dims the star by the dust over the eye and lights the world with its overcast.
var dust_sea: DustSea = DustSea.new()
## The storm's dust over the eye (a dust wall passing over, a storm: DustSea.storm_light_tau), as an optical
## depth, glided toward the last reading (set_storm, DustLight.glide_tau): it dims the star (transmittance_at)
## and its diffuse light becomes the ambient (_push_overcast), like the sea's. Without it a wall swallowed the
## player and the light did not change (2026-11-28).
var storm_tau_above: float = 0.0
var _storm_tau_target: float = 0.0
## The dust walls near the eye, traced through their volumes (DustLight.wall_light: the beam's optical depth as
## a vertical one, the sky's share let through, the beam's share given back diffuse, the covered sky), glided
## toward the last reading (set_walls) like the storm. The storm's column above leaves the walls out: a wall
## hides the sun as soon as it stands in its ray, kilometres before its front is overhead (2026-11-28).
var wall_light: Vector4 = DustLight.NO_WALLS
var _wall_light_target: Vector4 = DustLight.NO_WALLS
## The hue of the light scattered in that dust (WeatherSky.dust_hue): brightest channel 1.
var _storm_hue: Vector3 = Vector3.ONE
## How far the ambient has turned to the sea's or the storm's diffuse light (_push_overcast): 0 the sky dome.
var _overcast_share: float = 0.0
## What the clouds leave of the sun where the eye is (CloudSky, set_clouds): 1 without clouds.
var cloud_beam: float = 1.0
## The lamps that light that dust (DustLights), made with the renderer.
var _dust_lights: DustLights = null

var _sky_material: ShaderMaterial = null
## The star's disc, corona and dazzle (StarView), made with the sky.
var star_view: StarViewScript = null
var _aerial_material: ShaderMaterial = null
var _aerial_quad: MeshInstance3D = null
## The aerial pass's table (aerial_perspective_lut.gdshader): the march of the air done once per cell of a
## grid on the camera, AERIAL_LUT_TILES across the screen by AERIAL_LUT_SLICES distances out to
## AERIAL_LUT_DISTANCE_M, instead of once per pixel of ground. The pass cost 1.1 ms of GPU at 1080p for
## its march alone (RTX 3090, 32 samples), 2.4 times that at 3440x1440. Filled every frame: the camera
## turns. Off with client.ini `debug_no_aerial_lut` (every pixel marches, the reference).
const AERIAL_LUT_TILES := Vector2i(32, 18)
const AERIAL_LUT_SLICES := 32
const AERIAL_LUT_DISTANCE_M := 50000.0
var _aerial_lut_viewport: SubViewport = null
var _aerial_lut_material: ShaderMaterial = null
## The transmittance table (see atmosphere_common.gdshaderinc): a small half-float render target,
## filled once per atmosphere, read by both shaders. Off with client.ini `debug_atmo_no_lut`.
var _lut_viewport: SubViewport = null
var _lut_material: ShaderMaterial = null
var _use_lut: bool = true
## What the table was last filled for: refilled when any constant it depends on changes (another
## body, the debug haze lift), never otherwise — the star's direction is NOT one of them.
var _lut_key: Dictionary = {}
## What _apply and set_dust_param last gave the materials, by uniform: a value unchanged is not sent
## again. ~22 sky uniforms to three materials and ~30 dust ones, every frame, most of them constants of
## the body's air (2026-11-29: atmosphere ~0.8 ms and dust ~2.2 ms a frame on the road).
var _sent: Dictionary = {}
var _dust_sent: Dictionary = {}
## Which contributor the development switches currently remove. See cycle_light_isolation().
var _isolation: int = 0
## How far underground the camera is (PlayerSunLight.underground), 0..1: the sky's ambient and reflection it takes off.
var _underground: float = 0.0
## The dust's cost probe (client.ini debug_dust_probe=true), null when off.
var _dust_cost: DustCostProbe = DustCostProbe.new() if DustCostProbe.wanted() else null
## The render lab's panel (Alt+G), built on its first opening.
var _render_lab: OverlayPanel = null


func _ready() -> void:
	if OS.has_feature("dedicated_server"):
		set_process(false)  # the sky is a client-side visual; the headless server renders nothing
		return
	# Run AFTER PlayerSunLight (priority 100) so the star direction we read is this frame's, not the
	# previous one — otherwise the sky lags the light by a frame at sunrise and sunset.
	process_priority = 110
	DustSeaProbe.register_action()
	RenderLabScript.register_action()
	if _dust_cost != null:  # the probe reads the frame's GPU time, which Godot measures on demand
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	# Bisection switches, read from client.ini (client_config.gd) because a packaged build takes no
	# command line. One RX 5700 XT spends ~30 ms of GPU per frame on the spawn a RTX 3080 renders in
	# 3 ms, and turning shadows off changed nothing; the two full-screen raymarches owned here
	# (view_steps x light_steps samples per pixel, dynamic loop bounds) are the next suspect, and the
	# player's rgpu line answers in one session once they can be thinned or removed.
	_apply_quality()
	SettingsManager.render.changed.connect(_on_render_changed)
	add_child(GroundPassFlagScript.new())  # the ground's rock worked out once a frame, not twice, under the occlusion options
	if ClientConfig.has_key("debug_atmo_view_steps") or ClientConfig.has_key("debug_atmo_light_steps"):
		print("[Atmosphere] !! debug_atmo_*_steps — atmosphere sampled at %d x %d instead of 32 x 8."
			% [view_steps, light_steps])
	if ClientConfig.get_bool("debug_no_atmosphere", false):
		print("[Atmosphere] !! debug_no_atmosphere=true — plain procedural sky, no atmosphere shader,"
			+ " no aerial perspective. THE SKY IS WRONG on purpose; a measurement mode.")
		_build_plain_environment()
		return
	_build_environment()
	_use_lut = not ClientConfig.get_bool("debug_atmo_no_lut", false)
	if _use_lut:
		_build_transmittance_lut()
	else:
		print("[Atmosphere] !! debug_atmo_no_lut=true — the light's path integrated per sample, as before"
			+ " the transmittance table. Slower; the reference to compare the table against.")
	if ClientConfig.get_bool("debug_no_aerial", false):
		print("[Atmosphere] !! debug_no_aerial=true — sky dome kept, aerial perspective pass removed.")
		return
	_build_aerial_quad()
	# The dust walls and the smoke in one pass after this one, where they overlap on the screen (MediumPass).
	if player.camera != null:
		MediumPassScript.attach(player.camera)
		UnderwaterView.attach(player.camera)
	if ClientConfig.get_bool("debug_no_aerial_lut", false):
		print("[Atmosphere] !! debug_no_aerial_lut=true — the aerial pass marches every pixel, no table.")
	else:
		_build_aerial_lut()


## debug_no_atmosphere: a stock ProceduralSkyMaterial in place of both shaders, so the frame keeps a
## sky, an ambient and a reflection source but not one scattering sample. _process() stays inert
## because _sky_material is never created.
func _build_plain_environment() -> void:
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.glow_enabled = true
	env.volumetric_fog_enabled = false
	apply_look(env)
	_attach(env)


## The Environment lives on the WORLD, not on the player camera, so EVERY camera in this world gets
## the sky — including the vehicle mirror and reverse-cam SubViewports, which share get_world_3d()
## and own no Environment. One shared sky material, so all views stay in step; EYEDIR makes each of
## them render from its own angle.
func _build_environment() -> void:
	_sky_material = ShaderMaterial.new()
	_sent.clear()  # a new material: every uniform sent again
	_sky_material.shader = load("res://scenes/_universe/environment/sky.gdshader")
	star_view = StarViewScript.new(_sky_material)
	var sky := Sky.new()
	sky.sky_material = _sky_material
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.glow_enabled = true
	# No volumetric fog any more: the aerial perspective pass IS the haze, computed from the same
	# coefficients as the sky. Keeping the old 0.002 fog on top would count the air twice, and it is
	# what the "visibility at ground level" figure of the model would be measured against.
	env.volumetric_fog_enabled = false
	apply_look(env)
	_apply_look_measurements(env)
	_attach(env)


## The game's look of the frame, as the team chose it (2026-11-27/28, in the render lab, Alt+G): the AgX tone
## mapper (natural highlights, Blender's default: an asset looks in game as it did in Blender), its own
## contrast and white left at the engine's, lifted by LOOK_EXPOSURE, then a touch more contrast and a touch
## less saturation after it (LOOK_CONTRAST, LOOK_SATURATION). Linear, the engine's default before, clipped every highlight at once.
## The client.ini debug_tonemap* keys still override it, for a measurement. The body lives in GameLook, which
## the Asset TurnTable lights assets with.
static func apply_look(env: Environment) -> void:
	GameLook.apply_look(env)


## client.ini measurement switches for the look of the frame: tone mapper, exposure, white point and
## SDFGI. Absent, the engine defaults stand (Linear, 1.0, no GI), which is what the game ships today.
## Each one present says so in the log, so a capture is never mistaken for the game's own picture.
func _apply_look_measurements(env: Environment) -> void:
	if ClientConfig.has_key("debug_tonemap"):
		var mappers := {
			"linear": Environment.TONE_MAPPER_LINEAR, "reinhard": Environment.TONE_MAPPER_REINHARDT,
			"filmic": Environment.TONE_MAPPER_FILMIC, "aces": Environment.TONE_MAPPER_ACES,
			"agx": Environment.TONE_MAPPER_AGX,
		}
		var mapper := ClientConfig.get_string("debug_tonemap", "linear").strip_edges().to_lower()
		mapper = mapper.trim_prefix("\"").trim_suffix("\"")
		if mappers.has(mapper):
			env.tonemap_mode = mappers[mapper]
			print("[Atmosphere] !! debug_tonemap=%s -- NOT the game's tone mapper; a measurement." % mapper)
		else:
			push_warning("[Atmosphere] debug_tonemap=%s unknown (linear, reinhard, filmic, aces, agx)" % mapper)
	if ClientConfig.has_key("debug_tonemap_exposure"):
		env.tonemap_exposure = ClientConfig.get_float("debug_tonemap_exposure", 1.0)
		print("[Atmosphere] !! debug_tonemap_exposure=%s -- a measurement." % env.tonemap_exposure)
	if ClientConfig.has_key("debug_tonemap_white"):
		env.tonemap_white = ClientConfig.get_float("debug_tonemap_white", 1.0)
		print("[Atmosphere] !! debug_tonemap_white=%s -- a measurement." % env.tonemap_white)
	# SDFGI expects a still world near the origin; ours spins every 4 s at ~3e10 m. This switch exists
	# to SEE how it behaves here, not because it is expected to work.
	if ClientConfig.get_bool("debug_sdfgi", false):
		env.sdfgi_cascades = clampi(ClientConfig.get_int("debug_sdfgi_cascades", 4), 1, 8)
		# debug_sdfgi_delay_s: switch it on that long after the Environment is built, to tell a freeze caused
		# by SDFGI itself from one caused by starting it while the first ground is being built.
		var delay := ClientConfig.get_float("debug_sdfgi_delay_s", 0.0)
		if delay > 0.0:
			get_tree().create_timer(delay).timeout.connect(func() -> void:
				env.sdfgi_enabled = true
				print("[Atmosphere] !! SDFGI switched on now (debug_sdfgi_delay_s=%s)" % delay))
		else:
			env.sdfgi_enabled = true
		print("[Atmosphere] !! debug_sdfgi=true (%d cascades, delay %s s) -- a measurement." % [env.sdfgi_cascades, delay])


## The transmittance table's render target. Half float: a transmittance through the dust storm at the
## horizon is ~1e-12, which 8 bits would round to black long before the physics does. Nothing draws it
## to the screen; the two shaders sample its texture.
func _build_transmittance_lut() -> void:
	_lut_viewport = SubViewport.new()
	_lut_viewport.name = "TransmittanceLut"
	_lut_viewport.size = Vector2i(TRANSMITTANCE_LUT_SIZE)
	_lut_viewport.use_hdr_2d = true
	_lut_viewport.disable_3d = true
	_lut_viewport.transparent_bg = false
	_lut_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_lut_material = ShaderMaterial.new()
	_lut_material.shader = load("res://scenes/_universe/environment/atmosphere_transmittance_lut.gdshader")
	var fill := ColorRect.new()
	fill.size = TRANSMITTANCE_LUT_SIZE
	fill.material = _lut_material
	_lut_viewport.add_child(fill)
	add_child(_lut_viewport)
	_sky_material.set_shader_parameter("transmittance_lut", _lut_viewport.get_texture())


## Refill the table when the air it describes changed. [param values] are the constants pushed to the
## view shaders this frame; only the ones the table depends on are compared.
func _refresh_transmittance_lut(values: Dictionary, profile: AtmosphereProfile) -> void:
	if _lut_viewport == null:
		return
	var lut_values := {}
	for key in LUT_KEYS:
		lut_values[key] = values[key]
	# Compared as values (a Dictionary compares its contents): var_to_str of the table's inputs, every
	# frame, only to find them unchanged.
	if lut_values == _lut_key:
		return
	_lut_key = lut_values
	for param in lut_values:
		_lut_material.set_shader_parameter(param, lut_values[param])
	_lut_material.set_shader_parameter("planet_center", Vector3.ZERO)
	_lut_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	# The CPU twin knows the profile's own slab only, not the thin dust over the sea that replaces it.
	if not debug_pretend_lowlands and not dust_sea.is_on():
		_check_transmittance_lut.call_deferred(profile)


## Compare a few texels of the freshly filled table with AtmosphereProfile.transmittance_to_star, the
## CPU twin of the same integral, and say in the log how far apart they are. A table that disagrees with
## the physics would tint every sunset without a single error anywhere; this is what would show it.
func _check_transmittance_lut(profile: AtmosphereProfile) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if _lut_viewport == null or not is_instance_valid(profile):
		return
	var image := _lut_viewport.get_texture().get_image()
	if image == null:
		return
	var worst := 0.0
	for uv in [Vector2(0.9, 0.05), Vector2(0.5, 0.05), Vector2(0.2, 0.3), Vector2(0.05, 0.5), Vector2(0.6, 0.9)]:
		var r_mu := _lut_r_mu(uv, profile)
		var expected := profile.transmittance_to_star(r_mu.x - profile.planet_radius, r_mu.y)
		var got := image.get_pixelv(Vector2i(uv * TRANSMITTANCE_LUT_SIZE))
		worst = maxf(worst, maxf(absf(got.r - expected.r), maxf(absf(got.g - expected.g), absf(got.b - expected.b))))
	print("[Atmosphere] transmittance table filled for %s: worst gap to the CPU integral %.4f" % [
		current_body().name if current_body() != null else "?", worst])


## GDScript twin of transmittance_lut_r_mu() in atmosphere_common.gdshaderinc, for the check above only.
static func _lut_r_mu(uv: Vector2, profile: AtmosphereProfile) -> Vector2:
	var size := TRANSMITTANCE_LUT_SIZE
	var x_mu := ((floorf(uv.x * size.x) + 0.5) / size.x - 0.5 / size.x) / (1.0 - 1.0 / size.x)
	var x_r := ((floorf(uv.y * size.y) + 0.5) / size.y - 0.5 / size.y) / (1.0 - 1.0 / size.y)
	var radius := profile.planet_radius
	var top := radius + profile.atmosphere_top
	var h := sqrt(maxf(top * top - radius * radius, 0.0))
	var rho := h * x_r
	var r := sqrt(rho * rho + radius * radius)
	var d_min := top - r
	var d := d_min + x_mu * (rho + h - d_min)
	var mu := 1.0 if d == 0.0 else (h * h - rho * rho - d * d) / (2.0 * r * d)
	return Vector2(r, clampf(mu, -1.0, 1.0))


## Hand the new Environment to the world, with the player's effect options (SSAO, SSR, SSIL, glow)
## applied BEFORE it is shown — and kept applied live by RenderApplier from then on.
func _attach(env: Environment) -> void:
	if SettingsManager.render_applier != null:
		SettingsManager.render_applier.attach_environment(env)
	player.get_world_3d().environment = env
	player.get_world_3d().camera_attributes = _build_camera_attributes()


## Graphics > Atmosphere quality -> the two raymarch step counts. The client.ini debug keys, when
## present, keep the last word: they are measurement switches, and a menu must not undo them.
## _push_profile() sends both every frame, so a live change needs nothing more.
func _apply_quality() -> void:
	var steps : Vector2i = GraphicsOptions.ATMOSPHERE_STEPS[SettingsManager.render.effective("atmosphere_quality")]
	view_steps = maxi(1, ClientConfig.get_int("debug_atmo_view_steps", steps.x))
	light_steps = maxi(1, ClientConfig.get_int("debug_atmo_light_steps", steps.y))
	# The wind's dust layer: as many steps as the sky's view march, 8 to 20; 8 and fewer far steps on the
	# Low dust setting.
	var low_dust: bool = wind_dust_level() == 1
	set_dust_param(&"dust_steps", 8 if low_dust else clampi(view_steps, 8, 20))
	set_dust_param(&"dust_far_steps", 5 if low_dust else 10)


func _on_render_changed(keys: PackedStringArray) -> void:
	if "atmosphere_quality" in keys:
		_apply_quality()
	if "wind_dust" in keys:
		_apply_quality()
		if not wind_dust_on():
			_clear_wind_dust()


## The eye. Set on the WORLD alongside the Environment, so every camera in it adapts together —
## a mirror that kept a fixed exposure while the main view adapted would read as a lit screen at night.
func _build_camera_attributes() -> CameraAttributesPractical:
	var attributes := CameraAttributesPractical.new()
	attributes.auto_exposure_enabled = dark_adaptation
	attributes.auto_exposure_min_sensitivity = adaptation_min_sensitivity
	attributes.auto_exposure_max_sensitivity = adaptation_max_sensitivity
	attributes.auto_exposure_speed = adaptation_speed
	return attributes


## Full-screen pass for the air in front of geometry. A shader_type sky cannot draw it: it only
## paints where nothing was rendered, so it gives the dome and never the planet's limb.
##
## The quad rewrites its own vertices in clip space, so its transform is irrelevant — but Godot still
## culls it by its AABB, hence the cull margin. Parented to the camera so it follows the main view.
func _build_aerial_quad() -> void:
	if player.camera == null:
		return
	_aerial_material = ShaderMaterial.new()
	_sent.clear()  # a new material: every uniform sent again
	_dust_sent.clear()
	_aerial_material.shader = load("res://scenes/_universe/environment/aerial_perspective.gdshader")
	_set_aerial(&"open_sky", 1.0 - _underground)  # rebuilt down a mine: still none
	# Composite BEFORE the other transparent objects, not after.
	#
	# This pass rewrites each pixel from a copy of the screen, and that copy is taken when the pass
	# itself draws. Drawn last, it read a screen that did not yet contain the Label3Ds, particles or
	# any other transparent thing, and overwrote them with the opaque surface behind — but only where
	# there WAS an opaque surface, since the `depth <= 0` branch leaves sky pixels alone. Text over a
	# wall vanished while the same text against the sky survived, cut exactly along the wall's
	# silhouette. Drawing first makes the copy hold the opaque frame, which is the only thing this
	# pass is entitled to fog anyway.
	#
	# The trade: transparent objects no longer receive aerial perspective. For labels that is right —
	# they are signage, not scenery. For a future transparent effect at kilometres it would not be,
	# and the fix then is two passes, blend_mul for the transmittance and blend_add for the
	# in-scattering, which composites without reading the screen at all.
	_aerial_material.render_priority = -100
	if _lut_viewport != null:
		_set_aerial(&"transmittance_lut", _lut_viewport.get_texture())
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_aerial_quad = MeshInstance3D.new()
	_aerial_quad.name = "AerialPerspective"
	_aerial_quad.mesh = quad
	_aerial_quad.material_override = _aerial_material
	_aerial_quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_aerial_quad.extra_cull_margin = 16384.0
	_aerial_quad.layers = Globals.RENDER_MASK_LOCAL
	_aerial_quad.position = Vector3(0.0, 0.0, -1.0)
	player.camera.add_child(_aerial_quad)


func _process(delta: float) -> void:
	var perf: int = ClientPerf.scope_begin()
	_update_atmosphere(delta)
	_share_aerial_uniforms()
	_share_air_values()
	ClientPerf.scope_end("atmosphere", perf)  # its parts: dust, atmo:sea, atmo:profile, atmo:overcast


## The renderer of the local player, the one share_air copies from (null on a server, in the menu).
static var _current: AtmosphereRenderer = null
## The materials of the transparent effects that composite the air themselves (air_between.gdshaderinc).
static var _air_users: Array[WeakRef] = []
## Materials just handed to share_air, to be sent every value on the next frame (on the main thread: a hair
## material may be made on a worker).
static var _air_new: Array[WeakRef] = []
static var _air_lock := Mutex.new()
## client.ini `debug_no_air_haze=true`: no effect gets the air (share_air does nothing), to measure what it costs
## (A/B). Left unset, the effects' air_between finds no dust and no table and returns at once.
static var _air_off: bool = ClientConfig.get_bool("debug_no_air_haze", false)
## client.ini `debug_air_haze_ab=<s>`: the effects' air turned on and off every that many seconds, each switch
## printed, to read its cost in the [CPerf] windows on one spot (0: always on). Relaunches move the dust wall.
static var _air_ab_s: float = ClientConfig.get_float("debug_air_haze_ab", 0.0)
var _air_ab_on: bool = true
## Per user shader (instance id): the names of the aerial pass's uniforms it declares too (not AIR_UNREAD), as
## the keys of a dictionary. Per shader, not per material: every head of hair shares four shaders.
static var _air_names: Dictionary = {}
## The aerial pass's uniform values last noted for the effects, to note only what changes (_set_aerial).
var _air_sent: Dictionary = {}
## The aerial pass's uniforms written since the last share, by name: what _share_air_values sends.
var _air_dirty: Dictionary = {}
## Uniforms an effect keeps its own value of instead of the pass's, for the rare effect past the table's reach
## (AERIAL_LUT_DISTANCE_M), which marches the wind's dust itself (nearer, it reads the table's dust bands): fewer
## steps (they draw the fine streaks, and over a soft volume none shows), and no buildings' masks (they keep a
## room clear, and no effect is a room). Marched at every pixel of a wall filling the screen, the dust cost ~4 ms
## of GPU at 3440x1440 (2026-12-01); read from the table, nothing measurable.
const AIR_OWN := {"dust_steps": 6, "dust_far_steps": 4, "dust_mask_count": 0}
## Uniforms of the aerial pass an effect never reads, so never sent: the buildings' masks (an effect's
## dust_mask_count is 0, AIR_OWN) and the lamps' beams (air_between marches the dust with no lamps). The masks
## alone were 16 matrices sent to every effect at every frame.
const AIR_UNREAD := {"dust_mask": true, "dust_light_count": true, "dust_light_pos": true, "dust_light_col": true,
		"dust_light_spot": true}
## Uniforms the effects read and the aerial pass has none of, sent by set_effect_param: the eye's altitude over
## the sphere, which the dust sea's fog of an effect needs (dust_sea_light.gdshaderinc sea_fog) and the pass
## works out per pixel.
const AIR_EFFECT_ONLY := {"sea_eye_alt": true}


## Have [param material] (a transparent effect's, its shader including air_between.gdshaderinc) receive the
## aerial pass's uniforms every frame from now on: the air, the wind's dust, the table. A transparent effect
## writes no depth, so the pass laid its haze over the ground behind it and none over it: the volcano's
## smoke, the dust walls, hair showed crisp and bright through a storm. Once per material is enough (again
## is harmless); a freed material drops out by itself. Safe from a worker thread.
static func share_air(material: ShaderMaterial) -> void:
	if material == null or _air_off:
		return
	_air_lock.lock()
	var known: bool = false
	for ref: WeakRef in _air_users + _air_new:
		if ref.get_ref() == material:
			known = true
			break
	if not known:
		_air_new.append(weakref(material))
	_air_lock.unlock()


## Copy the aerial pass's uniforms that changed this frame to every material in share_air, and all of them
## to the ones that just joined.
func _share_air_values() -> void:
	_current = self
	if _aerial_material == null:
		return
	_air_lock.lock()
	var joined: Array[WeakRef] = _air_new
	_air_new = []
	_air_lock.unlock()
	for ref: WeakRef in joined:
		var material := ref.get_ref() as ShaderMaterial
		if material != null:
			_send_air_to(material, true)
			_air_users.append(ref)
	# What was written on the pass since the last share (_set_aerial): the pass itself is not read back.
	var changed: Dictionary = _air_dirty
	_air_dirty = {}
	if _air_users.is_empty():
		return
	if _air_ab_s > 0.0:
		var on: bool = int(Time.get_ticks_msec() / (_air_ab_s * 1000.0)) % 2 == 0
		if on != _air_ab_on:
			_air_ab_on = on
			changed["air_between_on"] = on
			print("[Atmosphere] air haze A/B: %s" % ("ON" if on else "OFF"))
	var alive: Array[WeakRef] = []
	for ref: WeakRef in _air_users:
		var material := ref.get_ref() as ShaderMaterial
		if material == null:
			continue
		alive.append(ref)
		var theirs: Dictionary = _air_names_of(material)
		for name: String in changed:
			if theirs.has(name):
				material.set_shader_parameter(name, changed[name])
	_air_users = alive


## Send [param material] the aerial pass's values it declares: all of them ([param everything]) when it
## has just joined, the rest of the time only the changed ones (_share_air_values).
func _send_air_to(material: ShaderMaterial, everything: bool) -> void:
	if _aerial_material == null or not everything:
		return
	for name: String in _air_names_of(material):
		var value: Variant = _aerial_material.get_shader_parameter(name)
		if AIR_OWN.has(name):
			value = AIR_OWN[name]
		elif AIR_EFFECT_ONLY.has(name):
			value = _air_sent.get(name)
		if value != null:
			material.set_shader_parameter(name, value)


## Set a uniform of the aerial pass and note it for the effects that share the air (_share_air_values). Every
## write of the pass goes through here, so the pass is never read back to find what changed: that was 131
## get_shader_parameter a frame (2026-12-21). An unchanged value is not noted: a texture by its object (the
## material holds its RID, whose pixels are updated in place), a list by its content.
func _set_aerial(param: StringName, value: Variant) -> void:
	_aerial_material.set_shader_parameter(param, value)
	var key := String(param)
	if value == null or AIR_OWN.has(key) or AIR_UNREAD.has(key):
		return
	if _air_sent.has(key) and typeof(_air_sent[key]) == typeof(value) and _air_sent[key] == value:
		return
	# A list is kept as a copy: its owner refills it in place.
	_air_sent[key] = value.duplicate() if value is Array or typeof(value) >= TYPE_PACKED_BYTE_ARRAY else value
	_air_dirty[key] = value


## Send the effects that share the air a value the aerial pass has no uniform of (AIR_EFFECT_ONLY), from
## the next frame on; unchanged, nothing is sent.
func set_effect_param(param: StringName, value: Variant) -> void:
	var key := String(param)
	if not AIR_EFFECT_ONLY.has(key):
		push_warning("[Atmosphere] %s is not an effect-only uniform (AIR_EFFECT_ONLY)" % key)
		return
	if _air_sent.has(key) and typeof(_air_sent[key]) == typeof(value) and _air_sent[key] == value:
		return
	_air_sent[key] = value
	_air_dirty[key] = value


## The aerial pass's uniforms [param material]'s shader declares too (but AIR_UNREAD), and the effect-only
## ones it declares (AIR_EFFECT_ONLY), worked out once per shader.
func _air_names_of(material: ShaderMaterial) -> Dictionary:
	if material.shader == null:
		return {}
	var key: int = material.shader.get_instance_id()
	if _air_names.has(key):
		return _air_names[key]
	var theirs: Dictionary = {}
	for uniform: Dictionary in material.shader.get_shader_uniform_list():
		theirs[uniform["name"]] = true
	var names: Dictionary = {}
	for uniform: Dictionary in _aerial_material.shader.get_shader_uniform_list():
		if theirs.has(uniform["name"]) and not AIR_UNREAD.has(uniform["name"]):
			names[uniform["name"]] = true
	for name: String in AIR_EFFECT_ONLY:
		if theirs.has(name):
			names[name] = true
	_air_names[key] = names
	return names


## dust_light_here of the local player's renderer, or a clear day's (no renderer: a server, the menu).
static func dust_light_now() -> Dictionary:
	if is_instance_valid(_current):
		return _current.dust_light_here()
	return {"beam": 1.0, "overcast": 0.0, "hue": Vector3.ONE}


## How the sun and the sky reach the eye's surroundings through the storm's and the walls' dust, for an effect
## that lights itself (the volcano's smoke): "beam" the share of the direct sunlight left (1 in clear air),
## "overcast" how far the light has turned to the dust's diffuse glow (0 clear .. 1 all of it) and "hue" its
## colour (brightest channel 1).
func dust_light_here() -> Dictionary:
	var sin_e: float = sun.star_direction.dot(sun.stable_up()) if is_instance_valid(sun) else 1.0
	var tau: float = storm_tau_above + (wall_light.x if wall_light != DustLight.NO_WALLS else 0.0)
	return {"beam": exp(-tau / maxf(sin_e, 0.02)), "overcast": _overcast_share, "hue": _storm_hue}


## Materials drawn AFTER this pass that must add the same air to what they draw (the trade described in
## _build_aerial_quad): the level sea's transparent techniques (sea_refraction, sea_coverage, PlanetTerrain), which
## read the aerial table through aerial_lut.gdshaderinc. Every frame, each gets the uniforms its shader shares
## with the aerial pass — the table, the atmosphere's constants, the wind's dust — so the haze over the sea and
## over the land next to it come from the same numbers. Weak references: a material let go is dropped.
static var _aerial_sharers: Array[WeakRef] = []
## Per shader: the names of the uniforms it shares with the aerial pass's shader.
static var _shared_names: Dictionary = {}
## Per sharing material (instance id): the values last handed to it.
var _aerial_sent: Dictionary = {}


## Hand the aerial pass's uniforms to [param material] every frame from now on (see _aerial_sharers).
static func share_aerial(material: ShaderMaterial) -> void:
	for ref: WeakRef in _aerial_sharers:
		if ref.get_ref() == material:
			return
	_aerial_sharers.append(weakref(material))


func _share_aerial_uniforms() -> void:
	if _aerial_material == null or _aerial_sharers.is_empty():
		return
	for k in range(_aerial_sharers.size() - 1, -1, -1):
		var material := _aerial_sharers[k].get_ref() as ShaderMaterial
		if material == null or material.shader == null:
			_aerial_sharers.remove_at(k)
			continue
		# Only what changed: most of these are the atmosphere's constants, and a set costs a RenderingServer call.
		var sent: Dictionary = _aerial_sent.get_or_add(material.get_instance_id(), {})
		for uniform_name: StringName in _shared_uniforms(material.shader):
			var value: Variant = _aerial_material.get_shader_parameter(uniform_name)
			if not sent.has(uniform_name) or typeof(sent[uniform_name]) != typeof(value) or sent[uniform_name] != value:
				material.set_shader_parameter(uniform_name, value)
				sent[uniform_name] = value


## The uniforms [param shader] declares that the aerial pass's shader declares too.
func _shared_uniforms(shader: Shader) -> Array:
	var key := shader.get_rid()
	if _shared_names.has(key):
		return _shared_names[key]
	var ours := {}
	for u: Dictionary in _aerial_material.shader.get_shader_uniform_list(true):
		ours[StringName(u.name)] = true
	var names: Array[StringName] = []
	for u: Dictionary in shader.get_shader_uniform_list(true):
		if ours.has(StringName(u.name)) and int(u.get("type", TYPE_NIL)) != TYPE_NIL:
			names.append(StringName(u.name))
	_shared_names[key] = names
	return names


func _update_atmosphere(_delta: float) -> void:
	if not is_instance_valid(player) or player.camera == null or not is_instance_valid(sun):
		return
	if _sky_material == null:
		return
	var star_direction: Vector3 = sun.star_direction
	if star_direction == Vector3.ZERO:
		return  # the sun has not found the star yet; leave last frame's sky rather than flash black
	# The dust and the dust sea read the ground round the eye: they may lag a dune mask still to build
	# (PlanetData.begin_dune_lag) rather than build it in this frame.
	var under_body: Planet = current_body()
	var lag_data: PlanetData = under_body.planet_data if under_body != null else null
	if lag_data != null:
		lag_data.begin_dune_lag()
	_update_wind_dust(_delta)
	if lag_data != null:
		lag_data.end_dune_lag()
	var profile: AtmosphereProfile = current_profile()
	_show_star_mesh(false)
	storm_tau_above = DustLight.glide_tau(storm_tau_above, _storm_tau_target, _delta)
	for k in 4:
		wall_light[k] = DustLight.glide_tau(wall_light[k], _wall_light_target[k], _delta)
	if wall_light.is_equal_approx(_wall_light_target):
		# Landed: once the walls are gone the light is left exactly as it was without them.
		wall_light = _wall_light_target
	if profile == null:
		# No air, no weather: the last planet's storm must not greet the next one.
		set_storm(0.0, Vector3.ONE)
		storm_tau_above = 0.0
		set_walls(DustLight.NO_WALLS)
		wall_light = DustLight.NO_WALLS
		dust_sea.off(self)
		_push_overcast()
		_push_airless(star_direction)
		_draw_star(star_direction, null, _delta)
		return
	var tok: int = ClientPerf.scope_begin()
	if lag_data != null:
		lag_data.begin_dune_lag()
	dust_sea.animate(self, under_body, player.camera, _delta)
	if lag_data != null:
		lag_data.end_dune_lag()
	ClientPerf.scope_end("atmo:sea", tok)
	tok = ClientPerf.scope_begin()
	_push_profile(profile, star_direction)
	ClientPerf.scope_end("atmo:profile", tok)
	tok = ClientPerf.scope_begin()
	_push_overcast()
	ClientPerf.scope_end("atmo:overcast", tok)
	_draw_star(star_direction, profile, _delta)


## The star itself (StarView), at its true distance, through the air of [param profile] (null: none).
func _draw_star(star_direction: Vector3, profile: AtmosphereProfile, delta: float) -> void:
	var star: Node3D = sun.get_star()
	if star == null or star_view == null:
		return
	var up: Vector3 = sun.stable_up()
	var squash: float = 1.0
	if profile != null:
		var altitude: float = altitude_above_sphere()
		var elevation: float = rad_to_deg(asin(clampf(star_direction.dot(up), -1.0, 1.0)))
		var scale_height: float = maxf(profile.rayleigh_scale_height, 1.0)
		var density: float = profile.surface_pressure_pa / maxf(profile.gravity * scale_height, 1.0) / 1.225 \
				* exp(-maxf(altitude, 0.0) / scale_height)
		squash = StarViewScript.squash_at(elevation, density, sqrt(profile.planet_radius / scale_height))
	var air: Color = sun.air_light
	var color: Color = StarViewScript.PROFILE.color
	var light: Vector3 = Vector3(air.r * color.r, air.g * color.g, air.b * color.b) * (PI * sun.sun_energy * pow(cloud_beam, DISC_THROUGH))
	star_view.update(player.camera, player.get_world_3d().environment, star_direction,
			star.global_position.distance_to(player.camera.global_position), star.global_basis, light, up, squash,
			Globals.RENDER_MASK_LOCAL, delta)


## Under the dust sea the world is lit by its overcast, not by the sky dome: the dome is the profile's
## single scattering (a dark brown sky under the sea), and the sea that hides it from the eye is drawn by
## the aerial pass, which the engine's ambient never sees. The overcast (DustSea.overcast: the light the
## sea lets through, all of it diffuse) takes the ambient over as the dust above the eye thickens. A storm's
## dust over the eye (storm_tau_above: a dust wall passing) is laid over both (DustLight.through_storm).
func _push_overcast() -> void:
	var env: Environment = player.get_world_3d().environment if is_instance_valid(player) else null
	if env == null:
		return
	var share: float = 0.0
	var profile: AtmosphereProfile = current_profile()
	if profile != null and is_instance_valid(sun):
		var altitude: float = altitude_above_sphere()
		var sin_e: float = sun.star_direction.dot(sun.stable_up())
		var air: Color = profile.transmittance_to_star(altitude, sin_e, 0.0)
		var colour: Vector3 = Vector3.ZERO
		if dust_sea.is_on():
			share = dust_sea.under_share(altitude)
			if share > 0.0:
				var sea: Color = dust_sea.overcast(altitude, sin_e,
						DustLight.free_beam(DustSea.light_colour(profile.star_color), sun.sun_energy, air))
				colour = Vector3(sea.r, sea.g, sea.b)
		if storm_tau_above > 0.0:
			# The beam that reaches the storm: the star through the air and the veil (or the sea) over the eye.
			var beam: Vector3 = DustLight.free_beam(profile.star_color, sun.sun_energy, air) \
					* exp(-veil_tau_above() / maxf(sin_e, 0.02)) * _storm_hue
			var lit: Array = DustLight.through_storm(colour, share, beam, sin_e, storm_tau_above)
			colour = lit[0]
			share = lit[1]
		if wall_light != DustLight.NO_WALLS:
			# The walls near the eye: the sky they cover let through as their dust lets diffuse light through, and
			# the sun's light they scattered from the beam that reaches them (through the storm's column too).
			var reaching: Vector3 = DustLight.free_beam(profile.star_color, sun.sun_energy, air) * _storm_hue \
					* exp(-(veil_tau_above() + storm_tau_above) / maxf(sin_e, 0.02))
			var walled: Array = DustLight.dimmed_ambient(colour, share, reaching * (maxf(sin_e, 0.0) * wall_light.z),
					wall_light.y)
			colour = walled[0]
			share = walled[1]
		if share > 0.0:
			# The engine takes an Environment's colours as sRGB: handed back so it gets the linear light
			# the shader lights the sea with.
			env.ambient_light_color = Color(colour.x, colour.y, colour.z).linear_to_srgb()
	env.ambient_light_sky_contribution = 1.0 - share
	# The rippled sand models its slopes under that light, which comes alike from everywhere (terrain_biome).
	RenderingServer.global_shader_parameter_set(&"overcast_share", share)
	_overcast_share = share


## The storm's dust over the eye as the weather reads it now ([param tau], DustSea.storm_light_tau) and the
## hue of its light ([param hue], WeatherSky.dust_hue): glided to every frame (storm_tau_above).
func set_storm(tau: float, hue: Vector3) -> void:
	_storm_tau_target = maxf(tau, 0.0)
	_storm_hue = hue


## The dust walls' light as the weather reads it now ([param light], DustLight.wall_light): glided to every
## frame (wall_light). Their diffuse light takes the storm's hue (set_storm).
func set_walls(light: Vector4) -> void:
	_wall_light_target = light


## The clouds of a planet with water, drawn by CloudSky: their light for the sky's ambient, their shadow on the land and what they
## leave of the haze's light. [param values]: the uniforms of cloud_shade.gdshaderinc and the sky's cloud_dome.
func set_clouds(on: bool, values: Dictionary, beam: float = 1.0) -> void:
	cloud_beam = beam if on else 1.0
	if _sky_material != null:
		_sky_material.set_shader_parameter("clouds_on", on)
		if values.has("cloud_dome"):
			_sky_material.set_shader_parameter("cloud_dome", values["cloud_dome"])
	if _aerial_material == null:
		return
	_set_aerial(&"clouds_on", on)
	for key: String in values:
		if key != "cloud_dome":
			_set_aerial(StringName(key), values[key])
	# CloudSky runs after this frame's _share_aerial_uniforms: a map just moved would be read for a frame with the axes it had before.
	for ref: WeakRef in _aerial_sharers:
		var material := ref.get_ref() as ShaderMaterial
		if material == null or material.shader == null or not _shared_uniforms(material.shader).has(&"cloud_shades"):
			continue
		var sent: Dictionary = _aerial_sent.get_or_add(material.get_instance_id(), {})
		for key: StringName in values:  # the picture of the clouds too: the sea mirrors them (sea_common.gdshaderinc)
			if (typeof(sent.get(key)) != typeof(values[key]) or sent[key] != values[key]):
				material.set_shader_parameter(key, values[key])
				sent[key] = values[key]


## Hand the star's disc to whichever of the two things that draw it is right here.
##
## scenes/_universe/environment/space/star.tscn is an additive quad with `fog_disabled` that writes no
## depth, so the aerial perspective pass skips its pixels as empty sky and it shone through Sandbox's
## dust storm at full strength — where the real transmittance is 6e-12. The sky shader draws the star
## everywhere, at its real size and dimmed by the transmittance it has just integrated (StarView), so the
## mesh stays hidden while this node lives.
##
## Only visibility is touched. Everything else reads the node's POSITION — PlayerSunLight for the star
## direction, PlanetBody and PlanetTerrain for their own lighting — and that is untouched.
func _show_star_mesh(shown: bool) -> void:
	if not is_instance_valid(sun):
		return
	var star := sun.get_star()
	if star == null or star.visible == shown:
		return
	star.visible = shown


## Leave the star as we found it. Without this, quitting to the menu from a planet would leave the
## mesh hidden for whatever comes next.
func _exit_tree() -> void:
	_show_star_mesh(true)
	if RenderingServer.frame_pre_draw.is_connected(_aim_aerial_lut):
		RenderingServer.frame_pre_draw.disconnect(_aim_aerial_lut)


## Back in the tree: the table follows the camera again.
##
## This node hangs on the player, and the player is taken out of the tree and put back each time it
## changes frame -- into a vehicle, out of it, onto another body. _exit_tree lets go of the table's
## aim, and nothing took it back: from the first ride on, the table stayed aimed where the camera
## looked at that moment. Level, it was about right (the air only depends on a ray's height over the
## horizon); looking up, the cells at the bottom of the view still held rays diving into Sandbox's veil,
## and the far relief there went black (reported 2026-11-14; measured: the same table, to the third
## decimal, at 42 degrees over the horizon and at 3).
func _enter_tree() -> void:
	_follow_camera()


## Aim the table before each frame is drawn, once it exists (_build_aerial_lut) and while in the tree.
func _follow_camera() -> void:
	if _aerial_lut_material != null and not RenderingServer.frame_pre_draw.is_connected(_aim_aerial_lut):
		RenderingServer.frame_pre_draw.connect(_aim_aerial_lut)


## The aerial pass's table (see AERIAL_LUT_TILES), filled every frame just before it is drawn.
func _build_aerial_lut() -> void:
	if _aerial_material == null:
		return
	# Four bands: the air (light, transmittance), then the air with the wind's dust (aerial_perspective_lut).
	var size := Vector2i(AERIAL_LUT_TILES.x * AERIAL_LUT_SLICES, AERIAL_LUT_TILES.y * 4)
	_aerial_lut_viewport = SubViewport.new()
	_aerial_lut_viewport.name = "AerialLut"
	_aerial_lut_viewport.size = size
	_aerial_lut_viewport.use_hdr_2d = true
	_aerial_lut_viewport.disable_3d = true
	_aerial_lut_viewport.transparent_bg = false
	# Every frame: the grid is the camera's, and the camera turns. 36 864 marches, a few hundredths of the
	# two million the pass made per pixel.
	_aerial_lut_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_aerial_lut_material = ShaderMaterial.new()
	_aerial_lut_material.shader = load("res://scenes/_universe/environment/aerial_perspective_lut.gdshader")
	var fill := ColorRect.new()
	fill.size = size
	fill.material = _aerial_lut_material
	_aerial_lut_viewport.add_child(fill)
	add_child(_aerial_lut_viewport)
	var shape: Dictionary = {&"lut_tiles": AERIAL_LUT_TILES, &"lut_slices": AERIAL_LUT_SLICES,
			&"aerial_lut_distance": AERIAL_LUT_DISTANCE_M}
	for param: StringName in shape:
		_aerial_lut_material.set_shader_parameter(param, shape[param])
		_set_aerial(param, shape[param])
	if _lut_viewport != null:
		_aerial_lut_material.set_shader_parameter("transmittance_lut", _lut_viewport.get_texture())
	_set_aerial(&"aerial_lut", _aerial_lut_viewport.get_texture())
	# The wind's dust sent before the table was made: replayed to its dust bands (set_dust_param: masks and lamps
	# left out; lamps replayed here stayed in the table where they were, frozen, never sent again).
	for param: StringName in _dust_sent:
		if not String(param).begins_with("dust_mask") and not String(param).begins_with("dust_light"):
			_aerial_lut_material.set_shader_parameter(param, _dust_sent[param])
	_follow_camera()


## The table on the camera as it is drawn this frame: after everything that moved it.
func _aim_aerial_lut() -> void:
	if _aerial_lut_material == null or not is_instance_valid(player) or player.camera == null:
		return
	if XRMode.is_active():
		_aim_aerial_lut_for_both_eyes()
		return
	var projection: Projection = player.camera.get_camera_projection()
	_aerial_lut_material.set_shader_parameter("lut_tan", Vector2(1.0 / projection.x.x, 1.0 / projection.y.y))
	_aerial_lut_material.set_shader_parameter("lut_view_basis", player.camera.global_basis)


## VR: the table on the head, wide enough for both eyes' frustums (each is off-centre, the outer side the
## wider), and the aerial pass told to read it by direction (aerial_perspective.gdshader).
func _aim_aerial_lut_for_both_eyes() -> void:
	var xr: XRInterface = XRMode.interface()
	var size: Vector2 = xr.get_render_target_size()
	var aspect: float = size.x / maxf(size.y, 1.0)
	var cam: Camera3D = player.camera
	var tan_half := Vector2.ZERO
	for view in xr.get_view_count():
		var eye: Projection = xr.get_projection_for_view(view, aspect, cam.near, cam.far)
		# NDC x = x.x * slope - z.x: the slopes the eye sees run from (-1 + z.x) / x.x to (1 + z.x) / x.x.
		tan_half.x = maxf(tan_half.x, (1.0 + absf(eye.z.x)) / eye.x.x)
		tan_half.y = maxf(tan_half.y, (1.0 + absf(eye.z.y)) / eye.y.y)
	_aerial_lut_material.set_shader_parameter("lut_tan", tan_half)
	_aerial_lut_material.set_shader_parameter("lut_view_basis", cam.global_basis)
	_set_aerial(&"lut_tan", tan_half)
	_set_aerial(&"lut_view_basis", cam.global_basis)
	_set_aerial(&"lut_by_direction", true)


## The aerial pass reads its table (true), or marches every pixel (false: the reference, the bench's A/B).
func set_aerial_lut_enabled(on: bool) -> void:
	if _aerial_material != null and _aerial_lut_material != null:
		_set_aerial(&"aerial_lut_distance", AERIAL_LUT_DISTANCE_M if on else 0.0)


## The body whose sky the player sees, or null in open space: the body they BELONG to (Planet.of),
## resolved HERE ONLY — PlayerSunLight used to walk the same chain for its own purposes, and two
## resolvers can disagree about which planet you are on. Everything atmospheric asks this node.
##
## Not through the gravity area any more. Its grandparent was the planet only because PlanetGravity
## happens to sit two levels under it; aboard a station the gravity is the station's own, and in an EVA
## there is none at all, and the atmosphere vanished from the view of a planet 400 km below.
func current_body() -> Planet:
	return Planet.of(player)


## The atmosphere of that body, or null when it is open space or an airless body.
func current_profile() -> AtmosphereProfile:
	var body := current_body()
	if body == null or body.planet_data == null:
		return null
	var profile: AtmosphereProfile = body.planet_data.atmosphere_profile
	if profile == null or not profile.has_atmosphere():
		return null
	return profile


## The wind's dust near the ground (WeatherSky), before the profile: an airless body has no weather,
## and the layer then goes out instead of keeping the last planet's.
func _update_wind_dust(delta: float) -> void:
	if not wind_dust_on():
		# The layer is neither laid nor drawn, but the storm's dust over the eye still dims the light: the
		# weather is read (set_storm), nothing more.
		var under: Planet = current_body()
		if under != null:
			_weather_sky.update(self, under, player.global_position)
		return
	if weather_masks == null:
		weather_masks = WeatherMasks.new(player)
		add_child(weather_masks)
		_dust_lights = DustLights.new(self)
		add_child(_dust_lights)
	var body: Planet = current_body()
	if body == null:
		# Straight from the ground to open space: the last planet's dust would stay across half the sky.
		if _dust_sent.get(&"dust_density", 0.0) != 0.0 or _dust_sent.get(&"dust_far_density", 0.0) != 0.0:
			_clear_wind_dust()
		return
	var perf: int = ClientPerf.scope_begin()
	var t0: int = Time.get_ticks_usec()
	var tu: int = ClientPerf.scope_begin()
	_weather_sky.update(self, body, player.global_position)
	ClientPerf.scope_end("dust:update", tu)
	var t1: int = Time.get_ticks_usec()
	_weather_sky.animate_dust(self, body, player.camera, delta)
	ClientPerf.scope_end("dust", perf)
	if _dust_cost != null:
		_probe_dust_cost(t1 - t0, Time.get_ticks_usec() - t1, delta)


## The dust's cost to the log (client.ini debug_dust_probe, DustCostProbe).
func _probe_dust_cost(update_us: int, frame_us: int, delta: float) -> void:
	var param := func(key: String) -> Variant:
		return _aerial_material.get_shader_parameter(key) if _aerial_material != null else null
	var layer: Dictionary = {"near": param.call("dust_density"), "near_steps": param.call("dust_steps"),
		"far": param.call("dust_far_density"), "far_steps": param.call("dust_far_steps"),
		"lamps": param.call("dust_light_count"), "setting": wind_dust_level()}
	var gpu_ms: float = RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
	var line: String = _dust_cost.frame(update_us, frame_us, _weather_sky.grids(), gpu_ms, delta, layer)
	if not line.is_empty():
		print(line)
		print(hair_air_line())


## The values that decide how much the wind's dust veils hair, as the pass holds them and as the hair materials
## sharing the air hold them (their first, and how many differ from the pass): a head stayed crisp in the dust
## that hid the body (PROD report, 2026-12), with the hair's air_between in prod since 2026-12-01.
func hair_air_line() -> String:
	const KEYS := ["dust_density", "dust_far_density", "aerial_lut_distance", "air_between_on", "open_sky"]
	var hair: Array[ShaderMaterial] = []
	for ref: WeakRef in _air_users:
		var material := ref.get_ref() as ShaderMaterial
		if material != null and material.shader != null and material.shader.resource_path.contains("human_hair"):
			hair.append(material)
	var line := "[HairAir] %d hair material(s) sharing the air (%d waiting)" % [hair.size(), _air_new.size()]
	for key: String in KEYS:
		var pass_value: Variant = _aerial_material.get_shader_parameter(key) if _aerial_material != null else null
		var differ := 0
		for material: ShaderMaterial in hair:
			if material.get_shader_parameter(key) != pass_value:
				differ += 1
		line += " | %s pass=%s hair=%s (%d differ)" % [key, pass_value,
				hair[0].get_shader_parameter(key) if not hair.is_empty() else "-", differ]
	return line


## Graphics > Wind-blown dust: 0 off (the layer neither read, laid nor drawn), 1 low, 2 high.
func wind_dust_level() -> int:
	var value: Variant = SettingsManager.render.effective("wind_dust")
	return int(value) if value != null else 2


func wind_dust_on() -> bool:
	return wind_dust_level() > 0


## The dust layer gone at once (switched off in the Graphics page): no density, no lamp, near or far.
func _clear_wind_dust() -> void:
	set_dust_param(&"dust_density", 0.0)
	set_dust_param(&"dust_far_density", 0.0)
	set_dust_param(&"dust_light_count", 0)
	_weather_sky = WeatherSky.new()


## The render lab (RenderLab, Alt+G) and the dust sea's probe (DustSeaProbe, Alt+J).
func _unhandled_input(event: InputEvent) -> void:
	if RenderLabScript.enabled() and InputMap.has_action(RenderLabScript.ACTION) \
			and event.is_action_pressed(RenderLabScript.ACTION, false, true):
		get_viewport().set_input_as_handled()
		_toggle_render_lab()
		return
	if _aerial_material == null or not DustSeaProbe.enabled() or not InputMap.has_action(DustSeaProbe.ACTION):
		return
	if event.is_action_pressed(DustSeaProbe.ACTION, false, true):
		get_viewport().set_input_as_handled()
		DustSeaProbe.run(self)


## Open or close the render lab; built on its first opening, so it reads the Environment as it is then.
func _toggle_render_lab() -> void:
	if _render_lab == null:
		_render_lab = RenderLabScript.create(self, sun)
		add_child(_render_lab)
	RenderLabScript.open = not RenderLabScript.open
	print("[RenderLab] %s" % ("open: hold AltGr to use the mouse" if RenderLabScript.open else "closed"))


## A uniform of the aerial pass as it holds it now (null without the pass), for the probe.
func aerial_param(param: String) -> Variant:
	return _aerial_material.get_shader_parameter(param) if _aerial_material != null else null


## Set a uniform of the wind's dust layer (aerial_perspective.gdshader: dust_*), WeatherSky's hand.
func set_dust_param(param: StringName, value: Variant) -> void:
	if _aerial_material == null:
		return
	# Unchanged since it was last sent: not sent again (a texture or an array is always sent: compared by
	# reference it would look the same while the grid it describes was refilled).
	if not (value is Object or value is Array) and _dust_sent.has(param) \
			and typeof(_dust_sent[param]) == typeof(value) and _dust_sent[param] == value:
		return
	_dust_sent[param] = value
	_set_aerial(param, value)
	# The table's dust bands too (what the transparent effects read), but not the buildings' masks: they keep a
	# room clear, and no effect is a room (the table's dust_mask_count stays 0). Nor the lamps: a beam a few
	# metres from the eye is far finer than the table's cells, and a cell over the horizon lit the volcano's
	# smoke 40 km away with it. The effects take no beams at all (air_between, dust_march_lamps).
	if _aerial_lut_material != null and not String(param).begins_with("dust_mask") \
			and not String(param).begins_with("dust_light"):
		_aerial_lut_material.set_shader_parameter(param, value)


## The profile's veil over the eye as a vertical optical depth (0 without a slab, or over it): what dims
## the star's beam before the wind's dust is lit by it (DustLight).
func veil_tau_above() -> float:
	if dust_sea.is_on():
		return dust_sea.tau_above(altitude_above_sphere())
	var profile := current_profile()
	if profile == null or profile.haze_top <= profile.haze_bottom:
		return 0.0
	var beta: float = profile.mie_beta.length() / sqrt(3.0)
	var h: float = altitude_above_sphere() - _haze_lift()
	return beta * clampf(profile.haze_top - h, 0.0, profile.haze_top - profile.haze_bottom)


## Height of the player above the body's REFERENCE SPHERE, which is the altitude the density profiles
## are written against — not the height above the terrain, which on a plateau differs by kilometres.
func altitude_above_sphere() -> float:
	var body := current_body()
	if body == null:
		return 0.0
	return body.elevation_of(player.global_position)  # one formula, shared with the debug readout


## How far to raise the haze ceiling, in metres. See debug_pretend_lowlands.
func _haze_lift() -> float:
	if not debug_pretend_lowlands:
		return 0.0
	return altitude_above_sphere() - debug_pretend_altitude


## Fraction of the light arriving from [param sin_elevation] above the local horizon, per channel,
## that survives the air. White in open space, black when the body itself is in the way.
##
## Serves the star and the moons alike — it is the same air — and it is what makes a source lose most
## of its glare near the horizon instead of switching off across an arbitrary softness band.
func transmittance_at(sin_elevation: float) -> Color:
	var profile := current_profile()
	if profile == null:
		return Color.WHITE
	# A storm's dust over the eye (a dust wall passing over): Beer's law along the slant, grey (grains far
	# larger than the wavelength); what it scatters comes back as the ambient (_push_overcast). The dust walls'
	# part is traced along the sun's ray (wall_light.x, as a vertical depth: exact for the sun; a moon, at night
	# when no wall runs, is dimmed as if it stood where the sun is).
	var storm_tau: float = storm_tau_above + wall_light.x
	var storm: float = exp(-storm_tau / maxf(sin_elevation, 0.02)) if storm_tau > 0.0 else 1.0
	# Under the dust sea: the air alone, then the sea and the thin dust over the eye (DustSea): a basin
	# gets none of the beam straight, its light is the overcast's.
	if dust_sea.is_on():
		var altitude: float = altitude_above_sphere()
		var dust: float = exp(-dust_sea.tau_above(altitude) / maxf(sin_elevation, 0.02)) * storm
		return profile.transmittance_to_star(altitude, sin_elevation, 0.0) * Color(dust, dust, dust, 1.0)
	# The debug lift has to reach the LIGHT too, or the veil rises over your head while the star keeps
	# shining at full plateau strength. Raising the ceiling for the shader and lowering the observer
	# for the integral both mean the same thing: 3500 m of corundum overhead.
	return profile.transmittance_to_star(altitude_above_sphere() - _haze_lift(), sin_elevation) \
			* Color(storm, storm, storm, 1.0)


## Vector from the camera to the centre of the body the profile describes, or ZERO when it cannot be
## resolved. Subtracted HERE, in float64: world positions reach ~3e10 and the shader works in 32-bit
## floats, where that magnitude quantises to hundreds of metres. The shader therefore never sees an
## absolute position, only this small offset.
func _planet_center_relative() -> Vector3:
	var body := current_body()
	if body == null:
		return Vector3.ZERO
	return body.global_position - player.camera.global_position


## Push one body's constants into both shaders. Every value comes from the profile; nothing is
## invented here.
func _push_profile(profile: AtmosphereProfile, star_direction: Vector3) -> void:
	# The air's own constants come from GameLook (shared with the Asset TurnTable); what depends on the eye,
	# the star and the settings is added here.
	var values := GameLook.sky_uniforms(profile)
	values.merge({
		"planet_center": _planet_center_relative(),
		"to_star": star_direction,
		"view_steps": view_steps,
		"light_steps": light_steps,
		"sky_exposure": _sky_exposure(profile),
		"use_transmittance_lut": _use_lut,
	}, true)
	values.merge(_haze_values(profile), true)
	_refresh_transmittance_lut(values, profile)
	values["sky_bounce"] = sky_bounce(profile)  # after the LUT: it changes every frame, the LUT does not need it
	_apply(values)
	_sky_material.set_shader_parameter("star_brightness", star_brightness)
	_sky_material.set_shader_parameter("star_disc_dust", star_disc_dust())


## The light the ground under the air sends back up, as a share of the star's irradiance per channel
## (atmosphere_common.gdshaderinc sky_bounce): over the dust sea, its albedo (DustSea.ALBEDO) x the sun's
## height x the air's transmittance down to the sea's top. None elsewhere (the other bodies' skies are tuned
## without it) nor under the sea (the sea hides the sky there).
func sky_bounce(profile: AtmosphereProfile) -> Vector3:
	if profile == null or not dust_sea.is_on() or not is_instance_valid(sun):
		return Vector3.ZERO
	var sin_e: float = sun.star_direction.dot(sun.stable_up())
	if sin_e <= 0.0:
		return Vector3.ZERO
	var over: float = 1.0 - dust_sea.under_share(altitude_above_sphere())
	var air: Color = profile.transmittance_to_star(DustSea.SEA_TOP_M, sin_e, 0.0)
	return Vector3(air.r, air.g, air.b) * (DustSea.ALBEDO * sin_e * over)


## What the dust sea over the eye leaves of the star's disc (0..1): the sky draws the disc through the air
## alone, and the aerial pass dimming it by the sea's 1e-8 left a bright dot through 12 optical depths of
## sea, the disc's radiance being ~1e4 times its irradiance (2026-11-26). The same column as the light's,
## a storm's dust over the eye included (storm_tau_above: the near dust layer holds its storm share within
## its first tens of metres, and the disc shone through a dust wall).
func star_disc_dust() -> float:
	if not is_instance_valid(sun):
		return 1.0
	var tau: float = storm_tau_above + wall_light.x + (dust_sea.tau_above(altitude_above_sphere()) if dust_sea.is_on() else 0.0)
	if tau <= 0.0:
		return 1.0
	var sin_e: float = sun.star_direction.dot(sun.stable_up())
	return exp(-tau / maxf(sin_e, 0.02))


## The profile's slab as the shaders get it: its own (raised by debug_pretend_lowlands), or, while the dust
## sea is drawn, the thin dust over the sea alone (DustSea.THIN_*): the sea itself is the aerial pass's
## volume, and keeping the slab too would count the dust twice. The slab's integral is its thickness, so
## the extinction is the thin dust's optical depth over it, in the profile's own colour.
func _haze_values(profile: AtmosphereProfile) -> Dictionary:
	if not dust_sea.is_on():
		return GameLook.haze_uniforms(profile, _haze_lift())
	var mean: float = maxf(profile.mie_beta.length() / sqrt(3.0), 1e-12)
	return {"mie_beta": profile.mie_beta / mean * (DustSea.THIN_TAU / DustSea.THIN_M), "mie_g": DustSea.THIN_G,
		"haze_top": DustSea.SEA_TOP_M + DustSea.THIN_M, "haze_bottom": DustSea.SEA_TOP_M,
		"haze_falloff": DustSea.THIN_FALLOFF_M}


## Open space, or an airless body: zero the coefficients so scatter() returns nothing (the star, drawn at the
## strength its distance gives, is all the light there is) and its
## transmittance stays 1. The stars then burn at full strength on black, which is exactly right —
## no altitude fudge factor is involved, unlike the shader this replaces.
func _push_airless(star_direction: Vector3) -> void:
	_apply({
		"planet_center": Vector3.ZERO,
		"planet_radius": 0.0,
		"atmosphere_top": 0.0,
		"rayleigh_beta": Vector3.ZERO,
		"mie_beta": Vector3.ZERO,
		"absorption_beta": Vector3.ZERO,
		"to_star": star_direction,
		"star_irradiance": 1.0,
		"star_color": Vector3(StarViewScript.PROFILE.color.r, StarViewScript.PROFILE.color.g, StarViewScript.PROFILE.color.b),
		"sky_exposure": PI * sun.sun_energy,
		"sky_bounce": Vector3.ZERO,
	})
	# Near the star, or behind the solar filter, the eye has closed down on it: the others are too faint for it.
	_sky_material.set_shader_parameter("star_brightness", star_brightness * (star_view.faint_share() if star_view != null else 1.0))
	_sky_material.set_shader_parameter("star_disc_dust", 1.0)


func _apply(values: Dictionary) -> void:
	for key in values:
		var value: Variant = values[key]
		if _sent.has(key) and typeof(_sent[key]) == typeof(value) and _sent[key] == value:
			continue  # unchanged since the last frame: the three materials hold it already
		_sent[key] = value
		_sky_material.set_shader_parameter(key, value)
		if _aerial_material != null:
			_set_aerial(key, value)
		if _aerial_lut_material != null:
			_aerial_lut_material.set_shader_parameter(key, value)


## Bridge between physical radiance (W/m2/sr) and the engine's arbitrary light units.
##
## The engine's own sun delivers `sun_energy` for this body's `star_irradiance`, and Godot's Lambert
## term carries no 1/PI, so a scattered radiance L lands consistently at L * PI * sun_energy /
## star_irradiance. Deriving it rather than picking a number is what keeps the sky and the sunlit
## ground in the same relationship on every body, whatever its star.
func _sky_exposure(profile: AtmosphereProfile) -> float:
	return GameLook.sky_exposure(profile, sun.sun_energy, exposure_scale)


## Development switches that remove ONE contributor at a time, so whatever stays lit names its own
## source. Attributing light by eye is guesswork: a slope lit by the sky's diffuse ambient, by the
## air in front of it, or by a reflection of the horizon all look alike, and the three need opposite
## repairs.
##
## They earned their place at once. A slope that looked lit FROM BEHIND -- blamed on terrain having
## no shadows past 300 m -- turned out to receive no direct light at all: switching the ambient off
## took it from luminance 78 to 2, while switching the aerial pass off barely moved it. Two hours of
## shadow work could never have changed it.


## Hides the aerial-perspective pass: the air between the eye and the surface.
func set_aerial_enabled(on: bool) -> void:
	if is_instance_valid(_aerial_quad):
		_aerial_quad.visible = on


## Whether the aerial-perspective pass draws right now (Alt+I and client.ini can turn it off).
func is_aerial_enabled() -> bool:
	return is_instance_valid(_aerial_quad) and _aerial_quad.visible


## Switches the sky's SPECULAR reflection off. Separate from the ambient on purpose: they are two
## lights of two colours. The ambient is the whole dome averaged, so it carries the sky's MEAN
## colour; the reflection is directional and returns a narrow band of it.
func set_sky_reflection_enabled(on: bool) -> void:
	var env := player.get_world_3d().environment
	if env != null:
		env.reflected_light_source = (Environment.REFLECTION_SOURCE_SKY if on and _underground <= 0.5
				else Environment.REFLECTION_SOURCE_DISABLED)


## Switches the sky's diffuse ambient off, leaving the reflection and the direct lights.
func set_sky_ambient_enabled(on: bool) -> void:
	var env := player.get_world_3d().environment
	if env != null:
		env.ambient_light_source = (Environment.AMBIENT_SOURCE_SKY if on
				else Environment.AMBIENT_SOURCE_DISABLED)


## Down a mine ([param amount] 0 open air .. 1 deep, PlayerSunLight): the sky's ambient and the light the air
## scatters in (aerial perspective: it lit the far end of a deep shaft like daylight) fade out with it, and its
## reflection goes past halfway (the trucks' and the lift's metal would mirror a blue sky 500 m under the ground).
func set_underground(amount: float) -> void:
	var was_deep := _underground > 0.5
	_underground = clampf(amount, 0.0, 1.0)
	var env := player.get_world_3d().environment if is_instance_valid(player) else null
	if env == null:
		return
	env.ambient_light_energy = 1.0 - _underground
	if _aerial_material != null:
		_set_aerial(&"open_sky", 1.0 - _underground)
	if was_deep != (_underground > 0.5):
		set_sky_reflection_enabled(_isolation != 2)


## Cycles which single contributor is removed: 0 none, 1 aerial, 2 reflection, 3 ambient.
func cycle_light_isolation() -> int:
	_isolation = (_isolation + 1) % 4
	set_aerial_enabled(_isolation != 1)
	set_sky_reflection_enabled(_isolation != 2)
	set_sky_ambient_enabled(_isolation != 3)
	return _isolation
