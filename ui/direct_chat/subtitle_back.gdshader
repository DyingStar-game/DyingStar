shader_type canvas_item;
// The background of a subtitle: nearly solid in front of a bright scene (snow at noon), faint in front of a dark one,
// where white words need little help. One opacity for the whole box, from what is behind it on average.

uniform sampler2D screen : hint_screen_texture, repeat_disable, filter_linear_mipmap;
// The box on the screen: its corner and its size, 0..1 of the screen.
uniform vec4 area = vec4(0.25, 0.8, 0.5, 0.05);
// Opacity in front of the darkest and of the brightest scene.
uniform float faint = 0.3;
uniform float solid = 0.85;
// Brightness (0..1, as displayed) under which it stays faint, and past which it is solid.
uniform float dark = 0.03;
uniform float bright = 0.35;
// How blurred the scene is read (mip level): people walking behind must not make it flicker.
uniform float blur = 6.0;

const int POINTS = 7;

void fragment() {
	float light = 0.0;
	for (int i = 0; i < POINTS; i++) {
		vec2 at = area.xy + area.zw * vec2((float(i) + 0.5) / float(POINTS), 0.5);
		light += dot(textureLod(screen, at, blur).rgb, vec3(0.2126, 0.7152, 0.0722));
	}
	COLOR.a *= mix(faint, solid, smoothstep(dark, bright, light / float(POINTS)));
}
