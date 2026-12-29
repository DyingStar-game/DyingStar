shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Look of one spark off a steel bit (RockSpray): a thin streak along its flight (the emitter aligns it), white hot at
// its head, going out orange. COLOR: its colour. INSTANCE_CUSTOM: y = age (s), w = lifetime (s).

// Brightness of a fresh spark: over 1 it glows.
uniform float energy : hint_range(0.0, 60.0, 0.1) = 5.0;

varying float left;

void vertex() {
	left = 1.0 - clamp(INSTANCE_CUSTOM.y / max(INSTANCE_CUSTOM.w, 0.001), 0.0, 1.0);
}

void fragment() {
	// UV.y: 0 at the head (the way it flies), 1 at the tail.
	float across = 1.0 - abs(UV.x * 2.0 - 1.0);
	float along = 1.0 - UV.y;
	float heat = left * left * across * along;
	ALBEDO = mix(COLOR.rgb, vec3(1.0, 0.92, 0.75), heat * 0.7) * energy;
	// Mixed, not added: added to a white wall in a torch's beam it would not show.
	ALPHA = clamp(heat * 4.0, 0.0, 1.0);
}
