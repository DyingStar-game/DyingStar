extends GutTest
## Transparent effects lay the air and the storm's dust over themselves (air_between.gdshaderinc): the aerial
## pass hazes only what wrote depth, and in a storm the volcano's smoke, the dust walls and hair stood out crisp
## and bright through a haze that hid the volcano itself (preprod, 2026-12-01).

const PLUME := preload("res://scenes/planet/volcano/volcano_plume.gd")

## The effects that composite the air themselves, and the script that hands their material to share_air.
const USERS := {
	"res://assets/_universe/environment/terrain/volcano/plume.gdshader": "res://scenes/planet/volcano/volcano_plume.gd",
	"res://scenes/planet/weather/dust_wall_volume.gdshader": "res://scenes/planet/weather/weather_phenomena.gd",
	"res://scenes/planet/weather/dust_devil.gdshader": "res://scenes/planet/weather/weather_phenomena.gd",
	"res://scenes/planet/weather/dust_bolt.gdshader": "res://scenes/planet/weather/dust_sparks.gd",
	"res://scenes/_universe/environment/medium.gdshader": "res://scenes/player/medium_pass.gd",
	"res://assets/_universe/characters/human/shaders/human_hair.gdshader":
			"res://scenes/_universe/characters/human/character_materials.gd",
	"res://assets/_universe/characters/human/shaders/human_hair_strands.gdshaderinc":
			"res://scenes/_universe/characters/human/character_materials.gd",
	"res://assets/_universe/characters/human/shaders/human_hair_scalp.gdshader":
			"res://scenes/_universe/characters/human/character_materials.gd",
}


func test_clear_air_leaves_the_smokes_light_alone() -> void:
	var sun := Vector3(1.9, 1.8, 1.65)
	var sky := Vector3(0.6, 0.66, 0.75)
	var lit: Array = PLUME.through_dust(sun, sky, {"beam": 1.0, "overcast": 0.0, "hue": Vector3.ONE})
	assert_eq(lit[0], sun, "the sun as it was")
	assert_eq(lit[1], sky, "the sky as it was")


func test_a_storm_dims_the_sun_and_turns_the_sky_to_the_dusts_glow() -> void:
	var sun := Vector3(1.9, 1.8, 1.65)
	var sky := Vector3(0.6, 0.66, 0.75)
	var hue := Vector3(1.0, 0.8, 0.6)
	var lit: Array = PLUME.through_dust(sun, sky, {"beam": 0.2, "overcast": 1.0, "hue": hue})
	assert_almost_eq((lit[0] as Vector3).x, sun.x * 0.2, 1e-5, "the beam is what the dust lets through")
	var glow: Vector3 = lit[1]
	assert_almost_eq(glow.y / glow.x, hue.y / hue.x, 1e-5, "the sky is in the dust's hue")
	assert_gt(glow.x, (sky.x + sky.y + sky.z) / 3.0, "fed by the sunlight the dust stopped")


func test_a_material_joins_the_air_once() -> void:
	var material := ShaderMaterial.new()
	var before: int = AtmosphereRenderer._air_new.size()
	AtmosphereRenderer.share_air(material)
	AtmosphereRenderer.share_air(material)
	assert_eq(AtmosphereRenderer._air_new.size(), before + 1, "handed twice, listed once")
	AtmosphereRenderer._air_new.resize(before)


func test_every_transparent_effect_lays_the_air_and_shares_it() -> void:
	for shader_path: String in USERS:
		var code: String = FileAccess.get_file_as_string(shader_path)
		assert_string_contains(code, "air_between.gdshaderinc", "%s includes the air" % shader_path.get_file())
		assert_string_contains(code, "air_between(", "%s lays it" % shader_path.get_file())
		var script: String = FileAccess.get_file_as_string(USERS[shader_path])
		assert_string_contains(script, "AtmosphereRenderer.share_air(",
				"%s hands its material to share_air" % USERS[shader_path].get_file())


## A lamp's beam lights the dust a few metres from the eye: the aerial pass lays it over the ground and the sky.
## Laid over a transparent effect as well, the volcano's smoke 40 km away turned grey wherever a torch was lit,
## the sky beside it staying black (2026-12-02). Neither the effects' march nor the table they read takes lamps.
func test_the_effects_air_takes_no_lamps() -> void:
	var code: String = FileAccess.get_file_as_string("res://scenes/_universe/environment/air_between.gdshaderinc")
	assert_string_contains(code, "dust_march_lamps(world_dir, distance, frag_coord, false,", "the march without lamps")
	assert_false(code.contains("dust_march(world_dir"), "never the march that adds them")
	assert_false(code.contains("dust_lamps("), "nor the lamps on their own")
	var renderer: String = FileAccess.get_file_as_string("res://scenes/player/atmosphere_renderer.gd")
	assert_eq(renderer.count("begins_with(\"dust_light\")"), 2, "the table gets no lamps, sent or replayed")


## The effects sharing the air are static lists: other suites leave theirs in them. A stand-in for those, listed
## for the whole file: the tests below must neither serve it from their bare pass (it has no shader to read the
## uniforms of) nor drop it.
var _foreign := ShaderMaterial.new()
var _kept_users: Array[WeakRef] = []
var _kept_new: Array[WeakRef] = []


func before_all() -> void:
	_foreign.shader = Shader.new()
	AtmosphereRenderer._air_users.append(weakref(_foreign))


func after_all() -> void:
	AtmosphereRenderer._air_users = AtmosphereRenderer._air_users.filter(
			func(ref: WeakRef) -> bool: return ref.get_ref() != _foreign)


## A renderer with a bare aerial pass and [param user] alone sharing the air, whose shader declares
## [param names] of the pass's uniforms. Headless there is no uniform list to read: the table is filled by hand.
## The effects listed before are set aside until _forget.
func _renderer_with(user: ShaderMaterial, names: Array) -> AtmosphereRenderer:
	var renderer: AtmosphereRenderer = autofree(AtmosphereRenderer.new())
	renderer._aerial_material = ShaderMaterial.new()
	user.shader = Shader.new()
	var table: Dictionary = {}
	for n: String in names:
		table[n] = true
	AtmosphereRenderer._air_names[user.shader.get_instance_id()] = table
	_kept_users = AtmosphereRenderer._air_users
	_kept_new = AtmosphereRenderer._air_new
	var alone: Array[WeakRef] = [weakref(user)]
	var none: Array[WeakRef] = []
	AtmosphereRenderer._air_users = alone
	AtmosphereRenderer._air_new = none
	return renderer


func _forget(user: ShaderMaterial, current: AtmosphereRenderer) -> void:
	AtmosphereRenderer._air_names.erase(user.shader.get_instance_id())
	AtmosphereRenderer._air_users = _kept_users
	AtmosphereRenderer._air_new = _kept_new
	AtmosphereRenderer._current = current


func test_what_is_written_on_the_pass_reaches_the_effects_once() -> void:
	var current: AtmosphereRenderer = AtmosphereRenderer._current
	var user := ShaderMaterial.new()
	var renderer := _renderer_with(user, ["dust_offset", "dust_density"])
	renderer._set_aerial(&"dust_offset", Vector3(1.0, 2.0, 3.0))
	renderer._set_aerial(&"sun_colour", Vector3.ONE)
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("dust_offset"), Vector3(1.0, 2.0, 3.0), "written on the pass: sent")
	assert_null(user.get_shader_parameter("sun_colour"), "a uniform its shader does not declare: not sent")
	# The same value written again is not sent again: the effect keeps what it holds.
	user.set_shader_parameter("dust_offset", Vector3.ZERO)
	renderer._set_aerial(&"dust_offset", Vector3(1.0, 2.0, 3.0))
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("dust_offset"), Vector3.ZERO, "unchanged on the pass: not sent again")
	renderer._set_aerial(&"dust_offset", Vector3(4.0, 5.0, 6.0))
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("dust_offset"), Vector3(4.0, 5.0, 6.0), "changed: sent")
	# Nothing written since: nothing to send, and the pass is not read back.
	user.set_shader_parameter("dust_offset", Vector3.ZERO)
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("dust_offset"), Vector3.ZERO, "nothing written: nothing sent")
	_forget(user, current)


func test_a_list_refilled_in_place_is_sent_again() -> void:
	var current: AtmosphereRenderer = AtmosphereRenderer._current
	var user := ShaderMaterial.new()
	var renderer := _renderer_with(user, ["sea_rows"])
	var rows: Array = [1.0, 2.0]
	renderer._set_aerial(&"sea_rows", rows)
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("sea_rows"), [1.0, 2.0])
	rows[1] = 5.0  # its owner refills the same array
	renderer._set_aerial(&"sea_rows", rows)
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("sea_rows"), [1.0, 5.0], "compared by content, against a copy")
	_forget(user, current)


## The buildings' masks and the lamps are the aerial pass's own: an effect has no masks (its dust_mask_count is
## 0) and marches with no lamps. 16 matrices were sent to every effect at every frame.
func test_masks_lamps_and_the_effects_own_settings_are_never_shared() -> void:
	var current: AtmosphereRenderer = AtmosphereRenderer._current
	var user := ShaderMaterial.new()
	var unread: Array = AtmosphereRenderer.AIR_UNREAD.keys()
	var renderer := _renderer_with(user, unread + AtmosphereRenderer.AIR_OWN.keys())
	renderer._set_aerial(&"dust_mask", [Transform3D.IDENTITY])
	renderer._set_aerial(&"dust_light_count", 2)
	renderer._set_aerial(&"dust_light_pos", [Vector4.ONE])
	renderer._set_aerial(&"dust_steps", 20)
	renderer._share_air_values()
	for n: String in ["dust_mask", "dust_light_count", "dust_light_pos", "dust_steps"]:
		assert_null(user.get_shader_parameter(n), "%s stays the pass's own" % n)
	assert_eq(renderer._aerial_material.get_shader_parameter("dust_light_count"), 2, "the pass itself has it")
	_forget(user, current)


func test_the_effects_listed_before_keep_sharing_the_air() -> void:
	var current: AtmosphereRenderer = AtmosphereRenderer._current
	var user := ShaderMaterial.new()
	var renderer := _renderer_with(user, ["dust_density"])
	renderer._set_aerial(&"dust_density", 0.4)
	renderer._share_air_values()
	_forget(user, current)
	var listed: Array = AtmosphereRenderer._air_users.filter(
			func(ref: WeakRef) -> bool: return ref.get_ref() == _foreign)
	assert_eq(listed.size(), 1, "an effect of another suite is listed again once the test is over")
	assert_null(_foreign.get_shader_parameter("dust_density"), "and was not served by the test's bare pass")


## The hair that the aerial pass draws no haze over fades with the dust sea as the body under it does: on
## Tarsis 3 a head stayed crisp 1 km away in the sea that hid the body (PROD report, 2026-12).
const SEA_FADED_HAIR: Array[String] = [
	"res://assets/_universe/characters/human/shaders/human_hair.gdshader",
	"res://assets/_universe/characters/human/shaders/human_hair_strands.gdshaderinc",
	"res://assets/_universe/characters/human/shaders/human_hair_scalp.gdshader",
]


func test_see_through_hair_fades_in_the_dust_sea() -> void:
	for shader_path: String in SEA_FADED_HAIR:
		var code: String = FileAccess.get_file_as_string(shader_path)
		assert_string_contains(code, "dust_sea_light.gdshaderinc", "%s includes the sea" % shader_path.get_file())
		assert_string_contains(code, "sea_fog_near_eye(length(VERTEX))", "%s fades its alpha" % shader_path.get_file())


## One file draws the hairs of a head from afar, its eyebrows and lashes, and those of the nearest heads and beards
## (HAIR_PORTRAIT): the fade is all of theirs, under none of its #ifdef.
func test_the_sea_fades_every_kind_of_hair() -> void:
	var under: int = 0
	var fades: Array[int] = []
	for line: String in FileAccess.get_file_as_string(SEA_FADED_HAIR[1]).split("\n"):
		if line.begins_with("#if"):
			under += 1
		elif line.begins_with("#endif"):
			under -= 1
		elif line.contains("sea_fog_near_eye(length(VERTEX))"):
			fades.append(under)
	assert_eq(fades, [0] as Array[int], "once, and whatever is drawn")


## The eye's altitude is the one value the sea's fog of an effect needs that the aerial pass has no uniform of.
func test_the_eye_altitude_reaches_the_effects_but_not_the_pass() -> void:
	var current: AtmosphereRenderer = AtmosphereRenderer._current
	var user := ShaderMaterial.new()
	var renderer := _renderer_with(user, ["sea_eye_alt"])
	renderer.set_effect_param(&"sea_eye_alt", 1200.0)
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("sea_eye_alt"), 1200.0, "sent to the effect")
	assert_null(renderer._aerial_material.get_shader_parameter("sea_eye_alt"), "the pass is not written")
	user.set_shader_parameter("sea_eye_alt", 0.0)
	renderer.set_effect_param(&"sea_eye_alt", 1200.0)
	renderer._share_air_values()
	assert_eq(user.get_shader_parameter("sea_eye_alt"), 0.0, "unchanged: not sent again")
	_forget(user, current)
