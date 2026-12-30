// The rain on what it falls on (CloudSky sets the global): the ground soaked, darker and smoother, puddles in the hollows of its
// flats with the rings of the drops that fall in them. Dry (x = 0), nothing here runs.
global uniform vec4 wet_ground;  // x how wet 0..1, y how hard it rains now 0..1, z seconds (wrapped), w -

float wet_hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float wet_noise(vec3 x) {
	vec3 i = floor(x);
	vec3 r = x - i;
	r = r * r * (3.0 - 2.0 * r);
	return mix(mix(mix(wet_hash(i), wet_hash(i + vec3(1, 0, 0)), r.x), mix(wet_hash(i + vec3(0, 1, 0)), wet_hash(i + vec3(1, 1, 0)), r.x), r.y),
			mix(mix(wet_hash(i + vec3(0, 0, 1)), wet_hash(i + vec3(1, 0, 1)), r.x), mix(wet_hash(i + vec3(0, 1, 1)), wet_hash(i + vec3(1, 1, 1)), r.x), r.y), r.z);
}

// The slope a drop's ring gives the water at q (m): one drop a cell, falling again and again.
vec2 wet_rings(vec2 q, float size) {
	vec2 cell = floor(q / size);
	float own = wet_hash(vec3(cell, 7.0));
	float t = wet_ground.z * 1.4 + own * 17.0;
	float turn = floor(t);
	if (wet_hash(vec3(cell, turn + 3.0)) > wet_ground.y) {
		return vec2(0.0);
	}
	vec2 at = vec2(wet_hash(vec3(cell, turn)), wet_hash(vec3(cell.yx, turn + 1.0))) * 0.5 + 0.25;
	vec2 d = q / size - cell - at;
	float r = length(d);
	float age = t - turn;
	float x = (r - age * 0.5) * 26.0;
	return d / max(r, 1e-3) * sin(x) * exp(-x * x * 0.12) * (1.0 - age) * smoothstep(0.5, 0.2, r);
}

// [n] the shaded normal and [up] the planet's, in one frame; [pos] the point in the ground's own steady frame, [up_pos] the
// planet's up there, [across] and [ahead] what a step of that frame's flat axes is in n's; [flatness] 1 on the level.
void lay_rain(inout vec3 albedo, inout float rough, inout float spec, inout vec3 n, vec3 up, vec3 pos, vec3 up_pos, mat3 to_n, float flatness, float dist) {
	float wet = wet_ground.x;
	albedo *= mix(vec3(1.0), 0.60 + 0.28 * albedo, wet);
	rough = mix(rough, min(rough, 0.46), wet * 0.85);
	float level = smoothstep(0.972, 0.996, flatness) * (1.0 - smoothstep(90.0, 400.0, dist));
	if (level <= 0.0) {
		return;
	}
	float low = wet_noise(pos * 0.23) * 0.6 + wet_noise(pos * 0.9 + 17.0) * 0.28 + wet_noise(pos * 3.7) * 0.12;
	float line = 1.0 - 0.45 * wet;
	float damp = smoothstep(line - 0.10, line, low) * level;
	float pool = smoothstep(line, line + 0.035, low) * level;
	albedo *= mix(1.0, 0.72, damp);
	rough = mix(rough, 0.25, damp);
	if (pool > 0.0) {
		vec3 water = up;
		if (dist < 28.0 && wet_ground.y > 0.0) {
			vec3 a = abs(up_pos);
			// the flat pair of axes nearest the level
			vec3 u = a.y >= a.x && a.y >= a.z ? vec3(1, 0, 0) : vec3(0, 1, 0);
			vec3 v = a.z > a.x && a.z > a.y ? vec3(1, 0, 0) : vec3(0, 0, 1);
			vec2 q = vec2(dot(pos, u), dot(pos, v));
			vec2 s = (wet_rings(q, 0.22) + wet_rings(q + 3.1, 0.31) + wet_rings(q + 7.7, 0.17)) * (1.0 - smoothstep(14.0, 28.0, dist));
			water = normalize(up + to_n * (u * s.x + v * s.y) * 0.35);
		}
		n = normalize(mix(n, water, pool));
		albedo *= mix(1.0, 0.62, pool);
		rough = mix(rough, 0.03, pool);
		spec = mix(spec, 0.5, pool);
	}
}
