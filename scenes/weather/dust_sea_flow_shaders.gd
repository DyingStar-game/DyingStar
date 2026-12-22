class_name DustSeaFlowShaders
extends RefCounted
## The compute shaders of the dust sea's flow (DustSeaFlow): the heavy fluid's steps on the relief, and the cliffs' shadow.
## GLSL as text, compiled on the renderer's RenderingDevice (as SeaGpuFft's). #include_pattern is replaced by
## dust_sea_pattern.gdshaderinc, the open sea's pattern the march draws too: one text for both.

## One square plane of the flow, PASS 0 the transport and the forces, PASS 1 the surface from the fluxes, PASS 2 what the
## march reads.
const FLOW_GLSL := """
layout(local_size_x = 8, local_size_y = 8) in;
// State A: the surface (m over the sea's mean top), the velocity x, z (m/s), the streaks (0..1). State B: how stirred the
// dust is, its billows (0..1), the open sea's surface here (m), and the surface carried on under the walls (m): the
// flow's where there is one, its neighbours' mean inside the rock.
#if PASS == 2
layout(SET binding = 0, OUT_FORMAT) uniform writeonly image2D out_a;
layout(SET binding = 9) uniform sampler2D shadow;
#else
layout(SET binding = 0, rgba32f) uniform writeonly image2D out_a;
layout(SET binding = 1, rgba16f) uniform writeonly image2D out_b;
layout(SET binding = 7) uniform sampler2D outer_a;  // the wider plane around this one
layout(SET binding = 8) uniform sampler2D outer_b;
#endif
layout(SET binding = 2) uniform sampler2D state_a;
layout(SET binding = 3) uniform sampler2D state_b;
layout(SET binding = 4) uniform sampler2D relief;  // R over, G under (m, the sea's mean top), B covered
layout(SET binding = 10) uniform sampler2D inland;  // m from the open sea, through what lies under its top
layout(SET binding = 6, std140) uniform Params {
	vec4 grid;     // texels a side, m a texel, the step (s), the border that follows the wider plane (texels)
	vec4 force;    // wind x, z (m/s), the reduced gravity (m/s2), the thickest layer that moves (m)
	vec4 back;     // times (s): the wind's pull, the level's return, the streaks' return, the stir's end
	vec4 place;    // the plane's centre x, z (m), the time (s), 1 = start afresh, 2 = the ground has changed
	vec4 drift;    // sea_pattern's
	vec4 shape;    // the swell (m), the gusts' strength, the drag of the ground, how high over a shoal the sea drapes (m)
	vec4 moved;    // the plane's move since the last step (texels x, z), the billows' and the streaks' relief (m)
	vec4 outer;    // the wider plane: centre x, z (m), span (m), 1 = there is one
	vec4 smooth_;  // the step (s) the smoothing below was set for
	vec4 shore;    // the map of how far inland it is: centre x, z (m), span (m), 1 = there is one
} P;

const ivec2 SIDE[4] = ivec2[4](ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1));
// Over this height (m over the mean top) the ground is a wall or its ledges, never the sea's bed.
const float ROCK_M = 34.0;

// How deep the dust stays over a sill (m), and the texels its back is rounded over.
const float SHOAL_M = 30.0;
const float SILL_M = 96.0;
// Where the land is dry, how far under its ground the sea's surface goes (m).
const float LAND_UNDER_M = 8.0;
// How soon the dust that comes on dry land runs off it (s).
const float DRY_S = 3.0;
// How far under the open sea's level (m) the surface carried under a rock may stay: what lay on dry land is far lower, and
// the sea would come out of it empty.
const float CARRY_M = 30.0;
// The sea stops at the coast: a canal it enters holds it as far as INLET_M from the open sea, then it goes down to the
// canal's bed, INLET_FALL steep, its front INLET_RAGGED_M uneven.
const float INLET_M = 500.0;
const float INLET_FALL = 0.2;
const float INLET_RAGGED_M = 50.0;
// What a texel of the widest plane shows of the open pattern (texels): dust_sea.gdshaderinc's SEA_OPEN_TEXELS, past it.
const float OPEN_TEXELS = 3.0;
const float HOME_FAR = 30.0;
const float SHADE_M = 30.0;
const ivec2 AROUND[12] = ivec2[12](ivec2(3, 0), ivec2(-3, 0), ivec2(0, 3), ivec2(0, -3), ivec2(2, 2), ivec2(-2, 2),
		ivec2(2, -2), ivec2(-2, -2), ivec2(6, 0), ivec2(-6, 0), ivec2(0, 6), ivec2(0, -6));

// max(x, 0) without its corner, rounded over [param r].
float softly(float x, float r) {
	return 0.5 * (x + sqrt(x * x + r * r)) * smoothstep(-3.0 * r, 0.0, x);
}

#include_ground
vec2 plane_at(ivec2 c) {
	return P.place.xy + (vec2(c) + 0.5 - 0.5 * P.grid.x) * P.grid.y;
}

// How far under its top (m, <= 0) the sea stands at [param c] for being inland.
float ebb_at(ivec2 c) {
	if (P.shore.w < 0.5) {
		return 0.0;
	}
	float d = textureLod(inland, (plane_at(c) - P.shore.xy) / P.shore.z + 0.5, 0.0).r;
	return -INLET_FALL * max(d - INLET_M, 0.0);
}

// How much the ground [param g] at [param c] is a sill, or a shoal at the sea's top (0..1): the dust stays over those, and
// leaves dry a plateau that stands ten metres over it, and the land ([param land], 0..1: a terrace, or what is far enough
// from the open sea, [param ebb]). A sill is narrow: the ground falls under the sea on both sides of it within SILL_M, one
// way or another.
float sill_at(ivec2 c, float g, float ebb, out float land) {
	land = max(g > -1.5 && g < 13.0 ? terrace_at(c) : 0.0, 1.0 - smoothstep(-30.0, -5.0, ebb));
	float shoal = (1.0 - smoothstep(8.0, 13.0, g)) * (1.0 - land);
	if (shoal >= 1.0 || g > 60.0 || ebb < -60.0) {
		return shoal;
	}
	int r = max(int(SILL_M / P.grid.y), 2);
	int s = max(int(0.7 * SILL_M / P.grid.y), 1);
	float low = max(ground_at(c + ivec2(r, 0)), ground_at(c - ivec2(r, 0)));
	low = min(low, max(ground_at(c + ivec2(0, r)), ground_at(c - ivec2(0, r))));
	low = min(low, max(ground_at(c + ivec2(s, s)), ground_at(c - ivec2(s, s))));
	low = min(low, max(ground_at(c + ivec2(s, -s)), ground_at(c - ivec2(s, -s))));
	return max(shoal, (1.0 - smoothstep(-25.0, -5.0, low)) * smoothstep(-60.0, -20.0, ebb));
}

// Toward the edge of the widest plane (0..1) the dust goes back to the open sea's pattern much sooner: seen from high up,
// the simulated square lay on the sea like a calm patch.
float far_out(ivec2 c) {
	vec2 u = abs((vec2(c) + 0.5) / P.grid.x - 0.5);
	return P.outer.w > 0.5 ? 0.0 : smoothstep(0.12, 0.40, max(u.x, u.y));
}

#if PASS != 2
// At the border, and where the plane has just come: the wider plane's state.
void take_outer(ivec2 c, float g, inout vec4 a, inout vec4 b) {
	if (P.outer.w < 0.5) {
		return;
	}
	vec2 u = (plane_at(c) - P.outer.xy) / P.outer.z + 0.5;
	vec4 v = textureLod(outer_a, u, 0.0);
	a = vec4(max(v.x, g), v.yzw);
	b.xy = textureLod(outer_b, u, 0.0).xy;
}

float border_share(ivec2 c) {
	vec2 m = min(vec2(c), vec2(P.grid.x - 1.0) - vec2(c));
	return (1.0 - smoothstep(0.0, P.grid.w, min(m.x, m.y))) * min(P.grid.z * 1.5, 1.0);
}
#endif

#if PASS == 0
layout(SET binding = 5) uniform sampler3D noise;
#include_pattern

// The open sea here, were there no obstacle: surface, wind, streaks. It drapes over the shoals, and goes down inland.
vec4 open_sea(ivec2 c, float g, float sill, float ebb, out float billows) {
	vec4 m = sea_pattern(noise, plane_at(c), P.place.z, P.drift, P.grid.y * (P.outer.w > 0.5 ? 1.0 : OPEN_TEXELS));
	billows = m.w;
	ebb = min(ebb + (m.w - 0.5) * INLET_RAGGED_M * (1.0 - smoothstep(-40.0, 0.0, ebb)), 0.0);
	float level = max(ebb, g + P.shape.w * (1.0 - smoothstep(0.35 * P.shape.w, 2.2 * P.shape.w, g)) * sill);
	float swell = min(P.shape.x, 0.45 * max(level - g, 0.0));
	return vec4(level + m.x * swell, P.force.xy * (1.0 + P.shape.y * m.z), m.y);
}

// Catmull-Rom in five reads (the faint corners left out), kept within what it read: the strands stay fine step after step.
void read_cubic(vec2 t, out vec4 a, out vec4 b) {
	vec2 c = floor(t - 0.5) + 0.5;
	vec2 f = t - c;
	vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
	vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
	vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
	vec2 w3 = f * f * (-0.5 + 0.5 * f);
	vec2 w12 = w1 + w2;
	vec2 t12 = c + w2 / w12;
	vec2 t0 = c - 1.0;
	vec2 t3 = c + 2.0;
	vec2 at[5] = vec2[5](t12, vec2(t12.x, t0.y), vec2(t0.x, t12.y), vec2(t3.x, t12.y), vec2(t12.x, t3.y));
	float w[5] = float[5](w12.x * w12.y, w12.x * w0.y, w0.x * w12.y, w3.x * w12.y, w12.x * w3.y);
	a = vec4(0.0);
	b = vec4(0.0);
	float sum = 0.0;
	vec4 a_lo = vec4(1e9), a_hi = vec4(-1e9), b_lo = a_lo, b_hi = a_hi;
	for (int n = 0; n < 5; n++) {
		vec4 va = textureLod(state_a, at[n] / P.grid.x, 0.0);
		vec4 vb = textureLod(state_b, at[n] / P.grid.x, 0.0);
		a += va * w[n];
		b += vb * w[n];
		sum += w[n];
		a_lo = min(a_lo, va);
		a_hi = max(a_hi, va);
		b_lo = min(b_lo, vb);
		b_hi = max(b_hi, vb);
	}
	a = clamp(a / sum, a_lo, a_hi);
	b = clamp(b / sum, b_lo, b_hi);
}

void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int n = int(P.grid.x);
	float g = ground_at(c);
	float billows;
	float ebb = ebb_at(c);
	float land;
	float sill = sill_at(c, g, ebb, land);
	vec4 open_a = open_sea(c, g, sill, ebb, billows);
	vec4 edge_a = open_a;
	vec4 edge_b = vec4(0.0, billows, 0.0, 0.0);
	take_outer(c, g, edge_a, edge_b);
	// On dry land, no more than the open sea's level there.
	edge_a.x = mix(edge_a.x, min(edge_a.x, open_a.x), land);
	float under_rock = g > 60.0 || ((g > 3.0 || land > 0.5) && sill < 0.5) ? ebb : max(edge_a.x, g);
	if (P.place.w > 0.5 && P.place.w < 1.5) {
		imageStore(out_a, c, vec4(max(edge_a.x, g), g > edge_a.x ? vec2(0.0) : edge_a.yz, edge_a.w));
		imageStore(out_b, c, vec4(edge_b.xy, open_a.x, under_rock));
		return;
	}
	ivec2 d = c + ivec2(P.moved.xy);
	bool fresh = any(lessThan(d, ivec2(1))) || any(greaterThanEqual(d, ivec2(n - 1)));
	vec4 s = fresh ? vec4(max(edge_a.x, g), edge_a.yzw) : texelFetch(state_a, d, 0);
	vec4 here_b = fresh ? vec4(edge_b.xy, open_a.x, under_rock) : texelFetch(state_b, d, 0);
	here_b.w = max(here_b.w, ebb - CARRY_M);
	if (P.place.w > 1.5) {
		// The ground has changed (finer terrain, a canal that comes in): the surface goes with the open sea's level there,
		// or what lay on the old ground would hang in the air, then fill the canals.
		// Where there was rock, the surface it carried on under itself (state B) comes out, already on its way.
		bool rock_was = here_b.w < s.x - 2.0;
		s = vec4(g > s.x ? g : max(g, rock_was ? here_b.w : s.x + open_a.x - here_b.z), rock_was ? open_a.yz : s.yz, s.w);
		s.x = mix(s.x, min(s.x, max(open_a.x, g)), land);
		imageStore(out_a, c, s);
		imageStore(out_b, c, vec4(here_b.xy, open_a.x, here_b.w));
		return;
	}
	float dt = P.grid.z;
	s.x = mix(s.x, min(s.x, max(open_a.x, g)), land * (1.0 - exp(-dt / DRY_S)));
	float h = max(s.x - g, 0.0);
	float dx = P.grid.y;
	vec4 a;
	vec4 b;
	read_cubic(vec2(d) + 0.5 - s.yz * dt / dx, a, b);
	if (fresh) {
		a = s;
		b = here_b;
	}
	// The slope of the surface; a wall (its ground over the flow) has none.
	float e[4];
	bool wall[4];
	vec4 v[4];
	vec4 around = vec4(0.0);  // the neighbours' mean: streaks, stir, billows, surface under the walls
	float stir_lap = 0.0;
	for (int k = 0; k < 4; k++) {
		float gk = ground_at(c + SIDE[k]);
		ivec2 at = clamp(d + SIDE[k], ivec2(0), ivec2(n - 1));
		v[k] = texelFetch(state_a, at, 0);
		vec4 vb = texelFetch(state_b, at, 0);
		wall[k] = gk > s.x && v[k].x - gk < 0.5;
		e[k] = wall[k] ? s.x : max(v[k].x, gk);
		stir_lap += wall[k] ? 0.0 : vb.x - here_b.x;
		around += 0.25 * vec4(v[k].w, vb.xyw);
	}
	float layer = clamp(h, 0.0, P.force.w);
	float wet = smoothstep(0.3, 6.0, h);
	vec2 u = a.yz - P.force.z * vec2(e[0] - e[1], e[2] - e[3]) / (2.0 * dx) * dt;
	// The wind drags it along, the ground holds it back.
	u = mix(u, open_a.yz, 1.0 - exp(-dt / P.back.x * wet));
	u /= 1.0 + dt * P.shape.z * length(u) / max(layer, 2.0);
	// Never faster than its own waves: no jump, a trench behind every sill.
	u *= min(1.0, 0.9 * sqrt(P.force.z * max(layer, 4.0)) / max(length(u), 0.01));
	// Nothing goes through a wall.
	u.x = clamp(u.x, wall[1] ? 0.0 : -40.0, wall[0] ? 0.0 : 40.0);
	u.y = clamp(u.y, wall[3] ? 0.0 : -40.0, wall[2] ? 0.0 : 40.0);
	u *= wet;
	float smoothing = min(dt / P.smooth_.x, 1.0);
	vec2 lap = vec2(0.0);
	for (int k = 0; k < 4; k++) {
		lap += wall[k] ? vec2(0.0) : v[k].yz - s.yz;
	}
	u += 0.04 * smoothing * lap;
	// It is stirred where it shears and crowds (walls, corners, mouths), and calms on its way.
	vec2 ux = (v[0].yz * (wall[0] ? 0.0 : 1.0) - v[1].yz * (wall[1] ? 0.0 : 1.0)) / (2.0 * dx);
	vec2 uz = (v[2].yz * (wall[2] ? 0.0 : 1.0) - v[3].yz * (wall[3] ? 0.0 : 1.0)) / (2.0 * dx);
	float crowd = max(-(ux.x + uz.y), 0.0);
	float shear = length(vec2(ux.y + uz.x, ux.x - uz.y));
	float stir = b.x + dt * (1.0 - b.x) * clamp(0.35 * (shear * 0.6 + crowd) - 0.004, 0.0, 0.2);
	stir = stir * exp(-dt / P.back.w) + 0.15 * smoothing * stir_lap;
	float home = 1.0 - exp(-dt / P.back.z * (1.0 + HOME_FAR * far_out(c)));
	float streaks = mix(a.w, open_a.w, home);
	float rolls = mix(b.y, billows, home);
	bool rock = !fresh && (h < 1.0 || g > ROCK_M);
	if (rock) {
		streaks = around.x;
		stir = around.y;
		rolls = around.z;
	}
	float border = border_share(c);
	u = mix(u, edge_a.yz * wet, border);
	streaks = mix(streaks, edge_a.w, border);
	rolls = mix(rolls, edge_b.y, border);
	stir = mix(stir, edge_b.x, border);
	imageStore(out_a, c, vec4(s.x, u, streaks));
	imageStore(out_b, c, vec4(clamp(stir, 0.0, 1.0), rolls, open_a.x, rock ? max(around.w, ebb - CARRY_M) : s.x));
}
#elif PASS == 1
// The surface: what comes in less what goes out, through the four sides.
void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int n = int(P.grid.x);
	vec4 s = texelFetch(state_a, c, 0);
	vec4 b = texelFetch(state_b, c, 0);
	float g = ground_at(c);
	float dt = P.grid.z;
	float dx = P.grid.y;
	float h = clamp(s.x - g, 0.0, P.force.w);
	float flux = 0.0;
	float lap = 0.0;
	float slide = 0.0;
	for (int k = 0; k < 4; k++) {
		ivec2 q = clamp(c + SIDE[k], ivec2(0), ivec2(n - 1));
		vec4 v = texelFetch(state_a, q, 0);
		float gk = ground_at(q);
		float hk = clamp(v.x - gk, 0.0, P.force.w);
		if ((gk > s.x && hk < 0.5) || (g > v.x && h < 0.5)) {
			continue;  // a wall
		}
		// The layer that goes through: the one the flow comes from, over the sill.
		float un = 0.5 * dot(s.yz + v.yz, vec2(SIDE[k]));
		float sill = max(g, gk);
		float through = un > 0.0 ? clamp(s.x - sill, 0.0, h) : clamp(v.x - sill, 0.0, hk);
		flux += clamp(un * through, -0.2 * hk * dx / dt, 0.2 * h * dx / dt);
		if (h > 1.0 && hk > 1.0) {
			// A heap of dust stands no steeper than 0.4: neither trench nor spike.
			float drop = v.x - s.x;
			lap += drop;
			slide += sign(drop) * max(abs(drop) - 0.4 * dx, 0.0);
		}
	}
	float smoothing = min(dt / P.smooth_.x, 1.0);
	float e = s.x - flux * dt / dx + ((0.03 + 0.05 * smoothstep(0.1, 0.5, b.x)) * lap + 0.09 * slide) * smoothing;
	// A deep place the open sea reaches fills again even from its dry bed: the ground it was shown first, coarser, was land.
	float wet = max(smoothstep(0.0, 4.0, e - g), smoothstep(20.0, 40.0, b.z - g));
	// Back to the sea's level, the sooner the deeper the hollow: a mouth is never drained.
	float hollow = max(b.z - e, 0.0) / 14.0;
	float heap = max(e - b.z - 25.0, 0.0) / 14.0;  // nor is a canal filled up
	e += (b.z - e) * (1.0 - exp(-dt / P.back.y * (1.0 + hollow * hollow + heap * heap + HOME_FAR * far_out(c)))) * wet;
	float border = border_share(c);
	if (border > 0.0) {
		vec4 edge_a = vec4(b.z);
		vec4 edge_b = vec4(0.0);
		take_outer(c, g, edge_a, edge_b);
		e += (edge_a.x - e) * border * wet;
	}
	imageStore(out_a, c, vec4(max(e, g), s.yzw));
	imageStore(out_b, c, vec4(b.xyz, e - g < 1.0 || g > ROCK_M ? b.w : e));
}
#else
// What the march reads: the surface with its billows and streaks in relief, the streaks, how stirred it is, and the height
// (m over the mean top) under which the cliffs hide the sun.
void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	vec4 a = texelFetch(state_a, c, 0);
	vec4 b = texelFetch(state_b, c, 0);
	float g = ground_at(c);
	float h = max(a.x - g, 0.0);
	float steep = 0.0;  // the wall this stands at the foot of
	for (int k = 0; k < 4; k++) {
		float gk = ground_at(c + SIDE[k] * 2);
		steep = max(steep, gk > ROCK_M ? (gk - g) / (2.0 * P.grid.y) : 0.0);
	}
	// A shoal, a sill (ground near the sea's top, no wall's foot) stays under a veil: the sea has no holes.
	float ebb = ebb_at(c);
	float land;
	float veil = (1.0 - smoothstep(6.0, ROCK_M, g)) * (1.0 - smoothstep(0.15, 0.4, steep)) * sill_at(c, g, ebb, land);
	float deep = smoothstep(4.0, 60.0, h);
	float z = a.x + ((b.y - 0.5) * P.moved.z + (a.w - 0.5) * P.moved.w + b.x * 7.0) * deep;
	z = max(z, g + 0.6 * min(h, 14.0));
	// Its back is round, and it falls off on both sides: the dust pours over a sill, no step.
	float back = max(g, -60.0) + SHOAL_M;
	float sum = 1.0;
	for (int k = 0; k < 12; k++) {
		ivec2 q = c + AROUND[k];
		float gk = ground_at(q);
		float w = gk > ROCK_M ? 0.0 : 1.0;
		back += w * (max(gk, -60.0) + SHOAL_M);
		sum += w;
	}
	back /= sum;
	veil *= smoothstep(9.0, 12.0, sum) * smoothstep(-28.0, -14.0, g);  // not at a wall's foot, nor deep enough to be hidden
	z = z + softly(mix(back, g + 18.0, smoothstep(0.0, 14.0, g)) - z, 5.0) * veil;
	// A wall carries no flow: the surface at its foot goes on in the rock.
	float sea = max(smoothstep(0.0, 5.0, h) * (1.0 - smoothstep(20.0, ROCK_M, g)), smoothstep(0.1, 0.5, veil));
	// On land the sea does not reach, what is left to run off is not shown: a canal that comes in is dry at once.
	sea *= 1.0 - land * (1.0 - smoothstep(0.5, 4.0, b.z - g));
	// Dust always boils a little at a wall's foot: a veil there, not a line.
	float stir = max(b.x, 0.35 * smoothstep(0.4, 2.0, steep));
	z = mix(mix(b.w, min(min(b.w, g - LAND_UNDER_M), ebb), land), z, sea);
	// The light goes from grain to grain: a cliff's shadow has a soft edge on the dust, averaged around within
	// SHADE_M of the surface (more would only move the edge).
	float shade = clamp(texelFetch(shadow, c, 0).r - z, -SHADE_M, SHADE_M);
	for (int k = 0; k < 12; k++) {
		shade += clamp(texelFetch(shadow, clamp(c + AROUND[k], ivec2(0), ivec2(int(P.grid.x) - 1)), 0).r - z, -SHADE_M, SHADE_M);
	}
	imageStore(out_a, c, vec4(z, a.w, stir, z + shade / 13.0));
}
#endif
"""

## The ground of the flow's relief, and what of it is a terrace: read by the flow and by the map of the land.
const GROUND_GLSL := """
// How far around the ground is looked at to tell a terrace of the land from a shoal of the sea (m).
const float TERRACE_M = 500.0;

float ground_at(ivec2 c) {
	vec4 r = texelFetch(relief, clamp(c, ivec2(0), ivec2(int(P.grid.x) - 1)), 0);
	return r.b > 0.5 ? r.r - r.g : -60.0;
}

// Is the ground at [param c] a terrace of the land (0..1)? The map cuts some plateaus flat at the very level of the sea's
// top: within TERRACE_M the ground is there flat, or steps far up (the plateau) or down (a canal), where a beach goes
// gently through that level. A flat place with the sea all around is a shoal.
float terrace_at(ivec2 c) {
	float level = 0.0;
	float gentle = 0.0;
	float deep = 0.0;
	float sum = 0.0;
	for (int k = 0; k < 16; k++) {
		float turn = 0.7854 * float(k) + (k < 8 ? 0.0 : 0.39);
		ivec2 q = c + ivec2(round(vec2(cos(turn), sin(turn)) * (k < 8 ? TERRACE_M : 0.55 * TERRACE_M) / P.grid.y));
		if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, ivec2(int(P.grid.x))))) {
			continue;
		}
		float gk = ground_at(q);
		level += abs(gk) < 1.0 ? 1.0 : 0.0;
		gentle += abs(gk) >= 1.0 && abs(gk) < 13.0 ? 1.0 : 0.0;
		deep += gk <= -13.0 ? 1.0 : 0.0;
		sum += 1.0;
	}
	return smoothstep(0.55, 0.75, level / max(level + gentle, 1.0)) * smoothstep(2.0, 5.0, level)
			* (1.0 - smoothstep(0.55, 0.75, deep / max(sum, 1.0)));
}

"""

## How far inland it is (DustSeaFlowShaders.FLOW_GLSL, inland): from the open sea (no land within SEA_M), the way through
## what lies under the sea's top, so along the canals that cut the land; over open water (no land within OPEN_M) it counts
## for nothing. Stage by stage (push.z): 0 the land, 1 and 2 how near it is, 3 the way step by step (INLAND_STEPS times),
## 4 and 5 carried on a little into the rock.
const INLAND_STEPS: int = 30
const INLAND_GLSL := """
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, r32f) uniform writeonly image2D out_d;
layout(set = 0, binding = 2) uniform sampler2D source;
layout(set = 0, binding = 4) uniform sampler2D relief;
layout(push_constant, std430) uniform Params {
	vec4 grid;   // the relief's texels a side, m a texel; the stage; the relief's texels in one of this map's
} P;

// Narrower than twice this (m) it is a canal or an inlet, not the sea: a canal is 250 m wide, 400 where two meet.
const float OPEN_M = 320.0;
// Wider than twice this (m) it is the sea itself: the pits where several canals meet are up to 1300 m wide.
const float SEA_M = 800.0;
const float FAR_M = 4000.0;

#include_ground
int side;

float read(ivec2 c, float outside) {
	return any(lessThan(c, ivec2(0))) || any(greaterThanEqual(c, ivec2(side))) ? outside : texelFetch(source, c, 0).r;
}

float land_at(ivec2 c) {
	int k = int(P.grid.w);
	float dry = 0.0;
	for (int i = 0; i < 4; i++) {
		ivec2 q = c * k + ivec2(i & 1, i >> 1) * (k - 1);
		float g = ground_at(q);
		dry += g >= 13.0 || (g > -1.5 && terrace_at(q) > 0.5) ? 0.25 : 0.0;
	}
	return step(0.6, dry);
}

void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	side = int(P.grid.x / P.grid.w);
	int stage = int(P.grid.z);
	float texel = P.grid.y * P.grid.w;
	float d;
	if (stage == 0) {
		d = land_at(c);
	} else if (stage < 3) {
		// The nearest land along x, then along z too.
		int reach = int(ceil(SEA_M / texel));
		d = 1e6;
		for (int i = -reach; i <= reach; i++) {
			float v = read(c + (stage == 1 ? ivec2(i, 0) : ivec2(0, i)), stage == 1 ? 1.0 : 0.0);
			float far2 = float(i * i) * texel * texel;
			d = min(d, stage == 1 ? (v > 0.5 ? far2 : 1e6) : v + far2);
		}
		if (stage == 2) {
			// Half a metre more marks the open water.
			d = d == 0.0 ? -1.0 : (d >= SEA_M * SEA_M ? 0.0 : (d >= OPEN_M * OPEN_M ? FAR_M + 0.5 : FAR_M));
		}
	} else {
		d = read(c, -1.0);
		bool rock = d < 0.0;
		float open = fract(d) > 0.25 ? 0.5 : 0.0;
		float sum = 0.0;
		float count = 0.0;
		if (rock == (stage > 3)) {
			for (int i = 0; i < 9; i++) {
				ivec2 off = ivec2(i % 3 - 1, i / 3 - 1);
				float v = read(c + off, -1.0);
				if (v < 0.0) {
					continue;
				}
				sum += v;
				count += 1.0;
				d = rock ? d : min(d, floor(v + (open > 0.0 ? 0.0 : length(vec2(off)) * texel)) + open);
			}
		}
		if (rock && stage > 3) {
			d = count > 0.0 ? sum / count : (stage == 5 ? FAR_M : -1.0);
		}
	}
	imageStore(out_d, c, vec4(d));
}
"""

## The surface where the eye stands, for what the sea's light does there (DustSeaFlow.eye_surface_m).
const EYE_GLSL := """
layout(local_size_x = 1) in;
layout(set = 0, binding = 0, std430) writeonly buffer Eye {
	vec4 surface;
} E;
layout(set = 0, binding = 2) uniform sampler2D shown;
layout(push_constant, std430) uniform Params {
	vec4 at;   // the eye on the map (0..1)
} P;

void main() {
	E.surface = textureLod(shown, P.at.xy, 0.0);
}
"""

## What is shown between two steps: from the step before to the last one, so that the sea glides however fast the frames go.
const BLEND_GLSL := """
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, rgba16f) uniform writeonly image2D shown;
layout(set = 0, binding = 2) uniform sampler2D before;
layout(set = 0, binding = 3) uniform sampler2D last;
layout(push_constant, std430) uniform Params {
	vec2 shift;   // the plane's move since the step before (texels)
	float share;  // of the last step
	float side;   // texels
} P;

void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	ivec2 d = c + ivec2(P.shift);
	vec4 b = texelFetch(last, c, 0);
	if (all(greaterThanEqual(d, ivec2(0))) && all(lessThan(d, ivec2(int(P.side))))) {
		b = mix(texelFetch(before, d, 0), b, P.share);
	}
	imageStore(shown, c, b);
}
"""

## The cliffs' shadow on the sea: at each point the height (m over the mean top) under which the relief hides the sun. Each
## pass doubles its reach L: max(Z(p), Z(p + L) - L tan(sun)).
const SHADOW_GLSL := """
layout(local_size_x = 8, local_size_y = 8) in;
layout(SET binding = 0, r32f) uniform writeonly image2D out_z;
layout(SET binding = 2) uniform sampler2D source;
layout(SET binding = 3) uniform sampler2D outer;  // the wider plane's shadow, for the cliffs outside this one
layout(PARAMS) uniform Params {
	vec4 grid;    // texels a side, m a texel, this pass's reach (m), 1 = the first pass (source is the relief)
	vec4 sun;     // toward the sun x, z (unit), the tangent of its height, 1 = the last pass, the wider plane joined
	vec4 place;   // the plane's centre x, z (m), the wider plane's
	vec4 wide;    // the wider plane's span (m)
} P;

float height_at(vec2 t) {
	vec4 r = textureLod(source, t / P.grid.x, 0.0);
	return P.grid.w > 0.5 ? (r.b > 0.5 ? r.r - r.g : -400.0) : r.r;
}

void main() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	vec2 t = vec2(c) + 0.5;
	vec2 ahead = t + P.sun.xy * P.grid.z / P.grid.y;
	float z = P.grid.w > 0.5 ? -1000.0 : height_at(t);
	if (all(greaterThan(ahead, vec2(0.0))) && all(lessThan(ahead, vec2(P.grid.x)))) {
		z = max(z, height_at(ahead) - P.grid.z * P.sun.z);
	}
	if (P.sun.w > 0.5) {
		vec2 w = P.place.xy + (t - 0.5 * P.grid.x) * P.grid.y;
		z = max(z, textureLod(outer, (w - P.place.zw) / P.wide.x + 0.5, 0.0).r - 25.0);
	}
	imageStore(out_z, c, vec4(max(z, -1000.0)));
}
"""
