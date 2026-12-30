shader_type spatial;
// The earth a wreck pushed aside: two banks along its way (NovaCrash). UV2.x: how far along the way (m); what the wreck has not
// reached yet stays under the ground.
render_mode cull_disabled;

uniform sampler2D soil : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float front = 0.0;  // how far along the wreck is (m)

void vertex() {
	NORMAL *= NORMAL.y < 0.0 ? -1.0 : 1.0;
	VERTEX.y -= 4.0 * (1.0 - smoothstep(0.0, 6.0, front - UV2.x));
}

void fragment() {
	NORMAL *= FRONT_FACING ? 1.0 : -1.0;
	vec3 c = texture(soil, UV).rgb;
	ALBEDO = c * mix(0.5, 0.95, COLOR.r);
	ROUGHNESS = 0.95;
	SPECULAR = 0.1;
}
