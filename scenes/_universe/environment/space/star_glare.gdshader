shader_type spatial;
render_mode unshaded, blend_add, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

// The dazzle of the star: the light its image throws over the rest of the eye. The disc is some 50 000 times brighter
// than a white wall in the sun, so what an observer sees of it is mostly this.
//
// The spread is the measured one of the human eye (CIE 146:2002, the general glare equation), not a drawn halo:
//     veil / illuminance = 10 / a^3 + 5 (1 + (age / 62.5)^4) / a^2      a the angle to the source, degrees.
// It falls over what stands in front of the star's surroundings too (a ridge, a cockpit frame): it is in the eye.
//
// One quad facing the star, which any camera draws from its own place. How much of the disc is not hidden is read from
// the depth buffer, a few points of the disc, once per corner and not per pixel; hidden, the quad is thrown away.

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// Unit vector to the star, world.
uniform vec3 to_star = vec3(0.0, 1.0, 0.0);
// Sine of the disc's angular radius.
uniform float star_sin_radius = 0.0059;
// The starlight that reaches the eye (illuminance, engine units, per channel): after the air, the dust and the clouds.
uniform vec3 star_light = vec3(0.0);
// 1 = the eye. Lower = a camera's lens, a visor.
uniform float strength = 1.0;
// The veil is drawn out to this angle from the edge of the disc, degrees.
uniform float reach = 60.0;

varying flat vec3 light;
varying flat vec3 centre;
varying flat vec3 side;
varying flat vec3 over;
varying vec3 ray;
// How much larger than to the bare eye the view shows things: through a zoom the dazzle is still in the eye, it keeps its size
// on the screen while the disc grows.
varying flat float zoom;

const int TAPS = 16;


// Noise round a circle: [param turn] 0..1, [param count] bumps, closing on itself.
float ray_noise(float turn, float count) {
	float x = turn * count;
	float i = floor(x);
	float f = x - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(fract(sin(mod(i, count) * 127.1 + count) * 43758.5453), fract(sin(mod(i + 1.0, count) * 127.1 + count) * 43758.5453), f);
}


void vertex() {
	centre = normalize((VIEW_MATRIX * vec4(to_star, 0.0)).xyz);
	zoom = max(abs(PROJECTION_MATRIX[1][1]) * 0.767, 1.0);  // 1 at 75 degrees of field and wider
	vec3 pole = abs(centre.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	side = normalize(cross(pole, centre));
	over = cross(centre, side);

	float seen = 0.0;
	if (star_light.r + star_light.g + star_light.b > 0.0) {
		float cos_radius = sqrt(1.0 - star_sin_radius * star_sin_radius);
		for (int i = 0; i < TAPS; i++) {
			// Points spread evenly over the disc (golden angle).
			float r = star_sin_radius / cos_radius * sqrt((float(i) + 0.5) / float(TAPS)) * 0.97;
			float a = float(i) * 2.399963;
			vec4 clip = PROJECTION_MATRIX * vec4(centre + side * r * cos(a) + over * r * sin(a), 1.0);
			if (clip.w <= 0.0) {
				seen += 1.0;  // behind the camera: nothing on the screen says it is hidden
				continue;
			}
			// Off the screen, the nearest edge answers for it: a roof over the view still hides the star.
			vec2 uv = clamp(clip.xy / clip.w * 0.5 + 0.5, vec2(0.001), vec2(0.999));
			seen += textureLod(depth_texture, uv, 0.0).r <= 0.0 ? 1.0 : 0.0;
		}
		seen /= float(TAPS);
	}
	light = star_light * strength * seen;
	if (seen > 0.0) {
		float wide = tan(min(asin(star_sin_radius) + radians(reach) / zoom, 1.45));
		ray = centre + (side * VERTEX.x + over * VERTEX.y) * 2.0 * wide;
		POSITION = PROJECTION_MATRIX * vec4(ray, 1.0);
	} else {
		ray = centre;
		POSITION = vec4(2.0, 2.0, 0.5, 1.0);
	}
}


void fragment() {
	vec3 d = normalize(ray);
	float a = degrees(atan(length(cross(d, centre)), dot(d, centre))) * zoom;
	float radius = degrees(asin(star_sin_radius)) * zoom;
	// Averaged over the disc instead of from its middle: exact for the wide term, so a star seen from close by
	// dazzles from its edge and not from its centre.
	float a2 = a * a;
	float r2 = radius * radius;
	float gap = max(a2 - r2, 0.09 + 0.25 * r2);
	float veil = 10.0 / (sqrt(gap) * gap) + 5.13 * log(1.0 + r2 / gap) / r2;
	// The fine needles of light round a dazzling point: the eye's own fibres. They redistribute the veil.
	float turn = atan(dot(d, over), dot(d, side)) / TAU + 0.5;
	float needles = ray_noise(turn, 90.0) * 0.5 + ray_noise(turn, 233.0) * 0.3 + ray_noise(turn, 37.0) * 0.2;
	needles = 0.45 + 2.4 * needles * needles * needles * 1.9;
	float past = a - radius;
	veil *= mix(1.0, needles, 0.45 * smoothstep(0.3, 1.5, past) * (1.0 - smoothstep(5.0, 16.0, past)));
	float end = clamp(1.0 - past * past / (reach * reach), 0.0, 1.0);
	veil *= end * end;
	ALBEDO = min(light * veil, vec3(4.0e3));
}
