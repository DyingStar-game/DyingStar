shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
// Look of one chip of broken rock (RockSpray): the colour of the rock it came off (COLOR), in flat, sharp facets.
// One small ball of a mesh for them all: each is cut by its own planes (from INSTANCE_ID), so no two are alike and
// none is a sphere or a cube. Lit like any stone, dull as fresh granular rock is.

// How far from its middle each cut passes (share of the radius): lower = thinner, sharper chips.
uniform float cut_near : hint_range(0.0, 1.0, 0.01) = 0.08;
uniform float cut_far : hint_range(0.0, 1.0, 0.01) = 0.45;
// How much lighter or darker than the rock a chip may be, and its facets among them.
uniform float shade_spread : hint_range(0.0, 1.0, 0.01) = 0.35;

// Share of the chips off the rock's weathered skin, darker than its fresh break.
uniform float stained : hint_range(0.0, 1.0, 0.01) = 0.5;
// How dark a chip's underside is, 0 (black) to 1 (as its top): what shows it before a wall of its own colour.
uniform float under_light : hint_range(0.0, 1.0, 0.01) = 0.3;

const int CUTS = 7;

// Grain of the stone: its size (m), and how much darker it may be.
uniform float grain_m : hint_range(0.001, 0.2, 0.001) = 0.012;
uniform float grain_depth : hint_range(0.0, 1.0, 0.01) = 0.6;
// How deep (m) that grain is: the relief of its broken faces.
uniform float grain_relief_m : hint_range(0.0, 0.02, 0.0005) = 0.004;

varying flat vec3 tone;
varying vec3 spot;

vec4 hash41(float n) {
	vec4 p = fract(vec4(n) * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	p += dot(p, p.wzxy + 33.33);
	return fract((p.xxyz + p.yzzw) * p.zywx);
}

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float grain(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec2 o = vec2(0.0, 1.0);
	vec4 low = vec4(hash31(i), hash31(i + o.yxx), hash31(i + o.xyx), hash31(i + o.yyx));
	vec4 high = vec4(hash31(i + o.xxy), hash31(i + o.yxy), hash31(i + o.xyy), hash31(i + o.yyy));
	vec4 across = mix(low, high, f.z);
	vec2 along = mix(across.xy, across.zw, f.y);
	return mix(along.x, along.y, f.x);
}

void vertex() {
	float id = float(INSTANCE_ID) + 1.0;
	vec3 at = VERTEX;
	for (int i = 0; i < CUTS; i++) {
		vec4 cut = hash41(id * 1.37 + float(i) * 19.19);
		vec3 way = normalize(cut.xyz * 2.0 - 1.0 + 1e-4);
		at -= way * max(dot(at, way) - mix(cut_near, cut_far, cut.w), 0.0);
	}
	VERTEX = at;
	spot = at * length(MODEL_MATRIX[0].xyz) / grain_m + id;
	vec4 look = hash41(id * 2.71 + 7.7);
	// Some show the rock's old, stained face.
	tone = COLOR.rgb * (look.z < stained ? 0.32 : 1.0) * (1.0 + (look.x - 0.5) * 2.0 * shade_spread) * mix(vec3(1.0), vec3(1.04, 1.0, 0.94), look.y);
}

void fragment() {
	// Flat facets: the normal of the very triangle.
	vec3 right = dFdx(VERTEX);
	vec3 down = dFdy(VERTEX);
	vec3 facet = normalize(cross(right, down));
	facet *= -sign(dot(facet, VERTEX));
	float speck = grain(spot) * 0.6 + grain(spot * 2.7) * 0.4;
	// The grain's relief, on that facet (Mikkelsen's surface gradient).
	vec3 side = cross(down, facet);
	float area = dot(right, side);
	vec3 slope = (dFdx(speck) * side + dFdy(speck) * cross(facet, right)) * grain_relief_m * sign(area);
	NORMAL = normalize(abs(area) * facet - slope);
	// The top of the picture for the sky's side: a player's head stands upright.
	ALBEDO = tone * (1.0 - grain_depth * speck) * mix(under_light, 1.0, smoothstep(-0.7, 0.6, NORMAL.y));
	ROUGHNESS = 0.9;
	// The sky's reflection reaches underground (mine_corundum_rock.gdshader).
	SPECULAR = 0.0;
}
