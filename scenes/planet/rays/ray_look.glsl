#[compute]
#version 460
// Tells the rays of one kind of thing (RayScene): where its corners start, and its colour and its shine, times the mean of its pictures.
layout(local_size_x = 1) in;
struct Kind { uvec4 from; vec4 colour; vec4 glow; };
layout(set = 0, binding = 0, std430) writeonly buffer Kinds { Kind kind[]; };
layout(set = 0, binding = 1) uniform sampler2D picture;
layout(set = 0, binding = 2) uniform sampler2D glow_picture;
layout(push_constant) uniform Job { vec4 colour; vec4 glow; uvec4 from; uint at; uint pad0; uint pad1; uint pad2; } j;

const int SIDE = 8;

// Its smallest copy, where it has some; else as many points of it as can be read here.
vec3 mean_of(sampler2D of) {
	vec3 sum = vec3(0.0);
	for (int y = 0; y < SIDE; y++) for (int x = 0; x < SIDE; x++) { sum += textureLod(of, (vec2(x, y) + 0.5) / float(SIDE), 99.0).rgb; }
	return sum / float(SIDE * SIDE);
}

void main() {
	kind[j.at] = Kind(j.from, vec4(j.colour.rgb * mean_of(picture), 1.0), vec4(j.glow.rgb * mean_of(glow_picture), 1.0));
}
