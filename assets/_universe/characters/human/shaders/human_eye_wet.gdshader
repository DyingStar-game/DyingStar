// The wet shine of an eye: the tear film over the cornea and the sclera, and the tear line along the lower
// lid. Black and additive -- it adds its highlight and its reflections to what is behind, nothing else --
// so the cornea can stay a hole in the sclera with the iris seen through it.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, specular_schlick_ggx, shadows_disabled;

// Roughness of the tear film for what it mirrors of the sky and the room: lower = sharper.
uniform float film_roughness : hint_range(0.0, 1.0) = 0.04;
// Strength of the film's reflection, 0..1: 0.35 is water's (2 % head-on; the engine's F0 = 0.16 x this squared).
uniform float film_specular : hint_range(0.0, 1.0) = 0.35;
// Roughness the film has for a lamp or the sun, 0..1: their catch-light. On a film as smooth as it is, a light
// with no size shines on less than a pixel of an eye seen at arm's length, and the eye looks dead; a camera's
// lens spreads that point into the dot a photo shows. 0.2 draws it about a tenth of the iris wide.
uniform float glint_roughness : hint_range(0.0, 1.0) = 0.2;
// The cornea's bulge: where its rim is on the map (0..1 from the centre to the edge; 0 = no cornea on this
// mesh, the tear line), and how much more than the eyeball its surface leans out there (rad; a cornea is a
// cap of 7.8 mm radius on a ball of 12: 0.35). Only the film's normal bulges: the catch-light sits and moves
// as on a dome, and stays on the cornea further round the eye.
uniform float cornea_rim : hint_range(0.0, 1.0) = 0.0;
uniform float cornea_bulge : hint_range(0.0, 1.0) = 0.35;
// The most a light shines with on the film off the cornea, against the light itself: on the tear line and at the eye's corner, whose
// folds are narrower than a pixel, a point of light as bright as the cornea's was a white speck.
uniform float glint_most : hint_range(0.0, 4.0) = 0.025;

// How much of the cornea is here, 0 (none) .. 1.
varying float dome;

void fragment() {
	ALBEDO = vec3(0.0);
	ROUGHNESS = film_roughness;
	SPECULAR = film_specular;
	dome = 0.0;
	if (cornea_rim > 0.0) {
		float r = length(UV - vec2(0.5)) * 2.0;
		dome = 1.0 - smoothstep(cornea_rim, 1.2 * cornea_rim, r);
		// Which way the map's radius grows on the surface, in view space (no tangents needed).
		vec3 dpdx = dFdx(VERTEX);
		vec3 dpdy = dFdy(VERTEX);
		vec3 across = cross(dpdy, NORMAL);
		vec3 along = cross(NORMAL, dpdx);
		float det = dot(dpdx, across);
		vec3 outward = (dFdx(r) * across + dFdy(r) * along) * sign(det);
		float lean = cornea_bulge * (r / cornea_rim) * (1.0 - smoothstep(0.9 * cornea_rim, 1.2 * cornea_rim, r));
		if (dot(outward, outward) > 1e-16) {
			NORMAL = normalize(NORMAL + normalize(outward) * tan(lean));
		}
	}
}

void light() {
	vec3 half_way = normalize(VIEW + LIGHT);
	float n_l = max(dot(NORMAL, LIGHT), 0.0);
	float n_v = max(dot(NORMAL, VIEW), 0.05);
	float n_h = max(dot(NORMAL, half_way), 0.0);
	float rough = max(film_roughness, glint_roughness);
	float a2 = rough * rough * rough * rough;
	float lobe = n_h * n_h * (a2 - 1.0) + 1.0;
	float spread = a2 / (PI * lobe * lobe);
	float f0 = 0.16 * film_specular * film_specular;
	float fresnel = f0 + (1.0 - f0) * pow(1.0 - clamp(dot(VIEW, half_way), 0.0, 1.0), 5.0);
	float shine = n_l * spread * fresnel * 0.25 / max(n_l * n_v, 0.05);
	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * SPECULAR_AMOUNT * mix(min(shine, glint_most), shine, dome);
}
