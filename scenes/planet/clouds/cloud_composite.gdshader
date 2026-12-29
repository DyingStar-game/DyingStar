shader_type spatial;
render_mode blend_premul_alpha, depth_test_disabled, depth_draw_never, cull_disabled, unshaded, fog_disabled;

// The clouds laid over the frame (CloudSky): a picture of the whole sky, marched without knowing what stands in it. What stands
// before the clouds hides them, what stands behind is hidden by them, what stands inside is hidden by the part before it. The air
// between the eye and them is already in their picture.
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D cloud_light : filter_linear, repeat_disable; // light sent, what is let through
uniform sampler2D cloud_far : filter_linear, repeat_disable;   // where they begin, where most is (km)
uniform float open_sky : hint_range(0.0, 1.0) = 1.0;           // 0 down a mine
uniform vec4 torn = vec4(0.0);                                 // the water a gale tears up round the eye: its light, how much it hides (1/m)
uniform vec3 up_view = vec3(0.0, 1.0, 0.0);
uniform vec4 star_view = vec4(0.0, 0.0, 1.0, 1.0);             // the way to the star, as the camera sees it; its disc's own power
const float TORN_M = 130.0;                                    // how high over the eye and under it that goes (m)
uniform sampler3D cloud_rays : filter_linear, repeat_disable;  // the damp air lit through the clouds, by distance (cloud_rays.glsl)
uniform float rays_far = 0.0;                                  // where it ends (m), 0 when there is none

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

void fragment() {
	// four taps a little apart: the walk's grain goes, a cloud has no edge that thin
	vec2 px = 0.7 / vec2(textureSize(cloud_light, 0));
	vec4 cloud = 0.25 * (textureLod(cloud_light, SCREEN_UV + px, 0.0) + textureLod(cloud_light, SCREEN_UV - px, 0.0)
			+ textureLod(cloud_light, SCREEN_UV + vec2(px.x, -px.y), 0.0) + textureLod(cloud_light, SCREEN_UV + vec2(-px.x, px.y), 0.0));
	vec4 to = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 0.5, 1.0);
	vec3 look = normalize(to.xyz / to.w);
	// the star's own disc is lost sooner than the light the clouds let through (AtmosphereRenderer.DISC_THROUGH)
	cloud.a = pow(cloud.a, mix(1.0, star_view.w, smoothstep(0.99966, 0.99990, dot(look, star_view.xyz))));
	float before = 1.0;
	float gone = 1.0e5;  // how far the eye sees there (m)
	vec2 far = textureLod(cloud_far, SCREEN_UV, 0.0).rg;
	float depth = texture(depth_tex, SCREEN_UV).r;
	if (depth > 0.0) {
		vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
		float d = length(view.xyz / view.w) * 0.001;
		gone = d * 1000.0;
		before = 1.0 - exp(-2.0 * max(d - far.x, 0.0) / max(far.y - far.x, 0.03));
	}
	ALBEDO = cloud.rgb * (before * open_sky);
	ALPHA = (1.0 - cloud.a) * before * open_sky;
	if (rays_far > 0.0) {
		float d = min(min(gone, mix(rays_far, far.y * 1000.0, 1.0 - cloud.a)) / rays_far, 1.0);
		vec4 ray = mix(vec4(0.0, 0.0, 0.0, 1.0), textureLod(cloud_rays, vec3(SCREEN_UV, sqrt(d) - 0.5 / float(textureSize(cloud_rays, 0).z)), 0.0), open_sky);
		ALBEDO = ALBEDO * ray.a + ray.rgb;
		ALPHA = mix(1.0, ALPHA, ray.a);
	}
	if (torn.w > 0.0) {
		float k = max(abs(dot(look, up_view)) / TORN_M, 1e-6);
		float hides = 1.0 - exp(-torn.w * (1.0 - exp(-k * gone)) / k);
		ALBEDO = mix(ALBEDO, torn.rgb, hides);
		ALPHA = mix(ALPHA, 1.0, hides);
	}
}
