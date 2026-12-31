shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// The hair of a full character of the crowd past the first few (CrowdNear.STRANDS): the light body's volume of hair, in the
// person's own colour (the instance uniform the strands read too). COLOR.r = the shade.

instance uniform vec4 hair_colour : instance_index(9) = vec4(0.1, 0.07, 0.05, 1.0);

void fragment() {
	ALBEDO = hair_colour.rgb * pow(COLOR.r, 2.2);
	ROUGHNESS = 0.7;
	SPECULAR = 0.3;
}
