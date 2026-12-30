shader_type spatial;
// A length of trunk thrown by a crash: the jungle's bark round it, raw wood at its ends.
uniform sampler2DArray sheet : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float layer = 0.0;

varying vec3 at;
varying float end;

void vertex() {
	at = VERTEX;
	end = abs(NORMAL.y);
}

void fragment() {
	vec3 bark = texture(sheet, vec3(UV.x * 2.0, at.y * 0.3, layer)).rgb * 1.5;
	float ring = 0.85 + 0.15 * sin(length(at.xz) * 90.0);
	ALBEDO = mix(bark, vec3(0.60, 0.42, 0.23) * ring, step(0.7, end));
	ROUGHNESS = 0.9;
	SPECULAR = 0.15;
}
