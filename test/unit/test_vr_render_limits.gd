extends GutTest
## RenderApplier._in_vr: the four graphics options VR holds back, and the client.ini keys that give each
## one back on its own (debug_vr_keep_<key>), to try them in the headset one at a time; and the two other VR
## savings, the 2D panel's half size (XRScreen) and foveated rendering (XRManager), with their own keys.

const XR_MANAGER := preload("res://scenes/globals/xr_manager.gd")

var _saved_values: Dictionary
var _saved_loaded: bool


func before_each() -> void:
	_saved_values = ClientConfig._values.duplicate()
	_saved_loaded = ClientConfig._loaded
	ClientConfig._values = {}
	ClientConfig._loaded = true  # no client.ini read: only the keys a test sets


func after_each() -> void:
	ClientConfig._values = _saved_values
	ClientConfig._loaded = _saved_loaded


func test_vr_holds_back_the_four_options() -> void:
	assert_eq(RenderApplier._in_vr("aa_screen", Viewport.SCREEN_SPACE_AA_SMAA), Viewport.SCREEN_SPACE_AA_FXAA)
	assert_eq(RenderApplier._in_vr("render_scale", 0.75), 1.0)
	assert_eq(RenderApplier._in_vr("aa_msaa", Viewport.MSAA_4X), Viewport.MSAA_DISABLED)
	assert_eq(RenderApplier._in_vr("shadow_sun_res", 8192), RenderApplier.VR_SUN_SHADOW_MAX)


func test_what_vr_can_render_goes_through() -> void:
	assert_eq(RenderApplier._in_vr("aa_screen", Viewport.SCREEN_SPACE_AA_FXAA), Viewport.SCREEN_SPACE_AA_FXAA)
	assert_eq(RenderApplier._in_vr("shadow_sun_res", 1024), 1024)
	assert_eq(RenderApplier._in_vr("ssao", 3), 3)


func test_each_key_gives_back_its_option_only() -> void:
	var held := {
		"aa_screen": [Viewport.SCREEN_SPACE_AA_SMAA, Viewport.SCREEN_SPACE_AA_FXAA],
		"render_scale": [0.75, 1.0],
		"aa_msaa": [Viewport.MSAA_4X, Viewport.MSAA_DISABLED],
		"shadow_sun_res": [8192, RenderApplier.VR_SUN_SHADOW_MAX],
	}
	assert_eq_deep(Array(RenderApplier.VR_LIMITED), held.keys())
	for kept: String in held:
		ClientConfig._values = {"debug_vr_keep_" + kept: "true"}
		for key: String in held:
			var chosen: Variant = held[key][0]
			var expected: Variant = chosen if key == kept else held[key][1]
			assert_eq(RenderApplier._in_vr(key, chosen), expected, "debug_vr_keep_%s, option %s" % [kept, key])


func test_the_panel_is_drawn_at_half_size_unless_client_ini_says_full() -> void:
	assert_eq(XRScreen.pixel_share(), XRScreen.PIXEL_SHARE)
	ClientConfig._values = {"debug_vr_panel_full_res": "true"}
	assert_eq(XRScreen.pixel_share(), 1.0)


func test_foveated_unless_client_ini_turns_it_off() -> void:
	assert_eq(XR_MANAGER.vrs_mode(), Viewport.VRS_XR)
	ClientConfig._values = {"debug_vr_no_foveation": "true"}
	assert_eq(XR_MANAGER.vrs_mode(), Viewport.VRS_DISABLED)
