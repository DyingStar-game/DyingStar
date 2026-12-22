// The open dust sea's pattern in the plane of the flow (DustSeaFlow): x the swell (-1..1), y the streaks (0..1), z the
// gusts (-1..1), w the billows (0..1), rolls across the wind. It rides the wind ([drift]: its direction x, z, and where the
// pattern's own origin stands across and along it, m) and its third dimension is time, so it boils in place. The flow's
// compute shader pulls the dust toward this pattern away from any obstacle and the march draws it past the flow's maps:
// one text for both, or a seam would show between them.
// [noise]: the sea's smooth noise (three octaves, 14 features a period). [blur]: what a pixel or a texel spans (m).

// How much longer than wide the streaks are.
const float SEA_STRETCH = 5.0;


float sea_pattern_octave(sampler3D noise, vec3 p, float feature_m, float blur) {
	float fade = 1.0 - smoothstep(0.25, 0.9, blur / feature_m);
	return fade > 0.0 ? (textureLod(noise, p, 0.0).r * 2.0 - 1.0) * fade : 0.0;
}


vec4 sea_pattern(sampler3D noise, vec2 w, float t, vec4 drift, float blur) {
	vec2 l = vec2(dot(w, drift.xy) - drift.w, dot(w, vec2(-drift.y, drift.x)) - drift.z);
	// Slowly warped, so nothing runs straight.
	vec2 bend = vec2(sea_pattern_octave(noise, vec3(l / 26000.0, 0.13 + t / 9000.0), 1900.0, 0.0),
			sea_pattern_octave(noise, vec3(l / 26000.0, 0.57 + t / 9000.0), 1900.0, 0.0));
	vec2 a = l + bend * 420.0;
	float b1 = sea_pattern_octave(noise, vec3(a.x / 42000.0, a.y / 60000.0, 0.31 + t / 4000.0), 3000.0, blur);
	float b2 = sea_pattern_octave(noise, vec3(a.x / 11000.0, a.y / 17000.0, 0.77 + t / 1700.0), 800.0, blur);
	float swell = clamp(b1 * 1.5 + b2 * 0.8, -1.0, 1.0);
	// Silk: long threads along the wind, from banks of 200 m down to strands of 10.
	float f1 = sea_pattern_octave(noise, vec3(a.x / (2600.0 * SEA_STRETCH), a.y / 2600.0, 0.21 + t / 1500.0), 190.0, blur);
	float f2 = sea_pattern_octave(noise, vec3(a.x / (900.0 * SEA_STRETCH), a.y / 900.0, 0.66 + t / 700.0), 65.0, blur);
	float f3 = sea_pattern_octave(noise, vec3(a.x / (330.0 * SEA_STRETCH), a.y / 330.0, 0.42 + t / 350.0), 24.0, blur);
	float f4 = sea_pattern_octave(noise, vec3(a.x / (150.0 * SEA_STRETCH), a.y / 150.0, 0.11 + t / 180.0), 11.0, blur);
	float streaks = clamp(0.5 + 0.55 * f1 + 0.55 * f2 + 0.45 * f3 + 0.3 * f4, 0.0, 1.0);
	// Rolls across the wind, broken: the surface of a heavy fluid under a faster one.
	float r1 = sea_pattern_octave(noise, vec3(a.x / 3100.0, a.y / 7400.0, 0.36 + t / 600.0), 230.0, blur);
	float r2 = sea_pattern_octave(noise, vec3(a.x / 1150.0, a.y / 2300.0, 0.83 + t / 300.0), 85.0, blur);
	float billows = clamp(0.5 + 0.9 * r1 + 0.6 * r2, 0.0, 1.0);
	float gust = sea_pattern_octave(noise, vec3(a / 7000.0, 0.91 + t / 1300.0), 500.0, blur);
	return vec4(swell, streaks, gust, billows);
}
