class_name ScreenStandIn
extends RefCounted
## What a machine's screen shows until its interface is built (Gui3D.defer_build): its screen saver
## (ScreenAttract), drawn ONCE per brand, title and screen size into a SubViewport kept for the session,
## whose texture every waiting screen of that look shares. Without it the screens far off showed the
## empty grey of an unbuilt viewport (playtest 2026-11-29). A still frame: the facets of a screen saver
## only move up close (ScreenAttract.ANIMATE_RANGE_M), where the real interface is built anyway.

## How long (s) a stand-in is drawn before it is kept still.
const SETTLE_S := 0.5

## (subsidiary, title key, size) -> the SubViewport drawing that saver.
static var _drawn: Dictionary = {}


## The screen saver of [param subsidiary] under [param title_key], [param size] px, as a texture.
static func texture(subsidiary: AresBrand.Subsidiary, title_key: String, size: Vector2i) -> Texture2D:
	var key := "%d|%s|%s" % [subsidiary, title_key, size]
	var held = _drawn.get(key)
	if is_instance_valid(held):
		return (held as SubViewport).get_texture()
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var vp := SubViewport.new()
	vp.name = "ScreenStandIn"
	vp.size = size
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var saver := ScreenAttract.new().setup(subsidiary, title_key)
	vp.add_child(saver)
	tree.root.add_child.call_deferred(vp)  # the root may be busy adding the machine's building
	# Drawn for SETTLE_S (its containers laid out, its fonts in), then still for good.
	tree.create_timer(SETTLE_S).timeout.connect(func() -> void:
		if is_instance_valid(vp):
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			saver.process_mode = Node.PROCESS_MODE_DISABLED)
	_drawn[key] = vp
	return vp.get_texture()
