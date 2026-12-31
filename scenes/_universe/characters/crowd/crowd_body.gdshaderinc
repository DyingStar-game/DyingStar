// How the light bodies of the crowd move (crowd_body.gdshader, crowd_skin.gdshader, crowd_cloth.gdshader).
// Three texels a bone (the rows of its matrix), one line a frame, the clips one under the other.
uniform sampler2D poses : filter_nearest, repeat_disable;
// Per clip (CrowdBody.CLIPS): first line, number of frames, frames a second.
uniform vec4 clips[16];
uniform float progress = 1.0;

// The colours of a citizen of this look (CrowdLooks.colours_of): INSTANCE_CUSTOM.w = dye + 16 * hair + 256 * skin.
uniform vec3 dyes[9];
uniform vec3 hairs[6] : source_color;
uniform float tones[4];

mat4 bone_at(int bone, int line) {
	vec4 x = texelFetch(poses, ivec2(bone * 3, line), 0);
	vec4 y = texelFetch(poses, ivec2(bone * 3 + 1, line), 0);
	vec4 z = texelFetch(poses, ivec2(bone * 3 + 2, line), 0);
	return transpose(mat4(x, y, z, vec4(0.0, 0.0, 0.0, 1.0)));
}

// Moves [point] where its bones and the citizen's way put it; returns how its directions turn.
mat3 crowd_pose(inout vec3 point, vec4 way, vec4 custom, vec4 bone, vec4 weight, float time) {
	mat3 turn;
	vec4 clip = clips[int(custom.y + 0.5)];
	// Made once (a fall: custom.z negative), it goes on with the way, from custom.x by -custom.z; else round and round.
	bool once = custom.z < 0.0;
	float frame = once ? clamp(custom.x - custom.z * progress, 0.0, 1.0) * (clip.y - 1.0) : fract(custom.x + time * clip.z * custom.z / clip.y) * clip.y;
	int now = int(frame) % int(clip.y);
	int next = once ? min(now + 1, int(clip.y) - 1) : (now + 1) % int(clip.y);
	float between = fract(frame);
	ivec4 bones = ivec4(bone * 255.0 + 0.5);
	mat4 pose = mat4(0.0);
	float sum = 0.0;
	for (int i = 0; i < 4; i++) {
		float w = weight[i];
		if (w > 0.04) {
			pose += (bone_at(bones[i], int(clip.x) + now) * (1.0 - between) + bone_at(bones[i], int(clip.x) + next) * between) * w;
			sum += w;
		}
	}
	pose /= max(sum, 0.001);
	point = (pose * vec4(point, 1.0)).xyz + way.xyz * progress;
	turn = mat3(pose);
	return turn;
}
