// The rivers' rock (river_crag.gdshader, the cliff a river falls from; river_grotto.gdshader, the cave behind it): the massifs' scans on three axes.

uniform sampler2DArray river_rock : filter_linear_mipmap_anisotropic, repeat_enable;  // normal xy, sqrt(luminance / mean) / 2, occlusion
uniform sampler2D spray_noise : filter_linear_mipmap, repeat_enable;
uniform float spray_time = 0.0;
uniform vec3 rock_color : source_color = vec3(0.60, 0.575, 0.54);
uniform vec3 moss_color : source_color = vec3(0.235, 0.305, 0.095);

// One scan on the three axes: how light it is (1: its mean) and its shade; [bend] gets its relief.
vec2 scan(vec3 p, vec3 w, vec3 dx, vec3 dy, float layer, float tile, float relief, inout vec3 bend) {
	vec4 sum = vec4(0.0);
	float total = 0.0;
	p /= tile;
	dx /= tile;
	dy /= tile;
	if (w.x > 0.12) {
		vec4 t = textureGrad(river_rock, vec3(p.z, -p.y, layer), vec2(dx.z, -dx.y), vec2(dy.z, -dy.y));
		sum += t * w.x;
		total += w.x;
		bend += 2.0 * relief * w.x * vec3(0.0, t.g - 0.5, t.r - 0.5);
	}
	if (w.y > 0.12) {
		vec4 t = textureGrad(river_rock, vec3(p.xz, layer), dx.xz, dy.xz);
		sum += t * w.y;
		total += w.y;
		bend += 2.0 * relief * w.y * vec3(t.r - 0.5, 0.0, t.g - 0.5);
	}
	if (w.z > 0.12) {
		vec4 t = textureGrad(river_rock, vec3(p.x, -p.y, layer), vec2(dx.x, -dx.y), vec2(dy.x, -dy.y));
		sum += t * w.z;
		total += w.z;
		bend += 2.0 * relief * w.z * vec3(t.r - 0.5, t.g - 0.5, 0.0);
	}
	sum /= total;
	return vec2(4.0 * sum.b * sum.b, sum.a);
}

// The slope of the film of water that runs down a wet face, [q] metres across and up it.
float film(vec2 q) {
	q = vec2(q.x / 1.6, q.y / 5.0 + spray_time * 0.42);
	return 3.0 * (texture(spray_noise, q).r - texture(spray_noise, q + vec2(0.012, 0.0)).r + texture(spray_noise, q * 2.7 + 0.4).r - texture(spray_noise, q * 2.7 + vec2(0.412, 0.4)).r);
}
