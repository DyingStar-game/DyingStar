shader_type particles;
// Motion of what a blow throws off a rock (RockSpray): a chip flies, tumbles, bounces on the floor and off a gallery's
// walls, slides and lies there until its time is up. A spark flies the same way, without tumbling. Every particle comes
// from GPUParticles3D.emit_particle(), which hands over its place, size (the lengths of the basis' columns), velocity
// and colour, as for the ground's dust (ground_dust_process.gdshader).
//
// The emitter's frame has +Y as the local up.
//
// CUSTOM: y = age (s), w = this particle's lifetime (s): what rock_chip.gdshader and rock_spark.gdshader read.
// USERDATA1: xyz = size (m), w = how far it has tumbled (rad). USERDATA2: xyz = the axis it tumbles round, w = how fast
// (rad/s).

// Pull (m/s²) of the body's gravity, down the emitter's Y axis.
uniform float gravity = 7.8;
// Air braking (1/s).
uniform float drag = 0.15;
// The floor in the emitter's frame: its normal, and its distance from the origin along it.
uniform vec4 floor_plane = vec4(0.0, 1.0, 0.0, 0.0);
// Walls either side of the emitter (m along its X axis); 0 = none.
uniform float half_width = 0.0;
// Share of its speed a chip keeps when it bounces, and of its sliding speed it loses at each hit.
uniform float bounce = 0.3;
uniform float grip = 0.45;
// Fastest tumble (rad/s); 0 = keeps the way it was thrown.
uniform float tumble = 22.0;
// Lifetime spread (0..1) around LIFETIME, so the chips do not all go at once.
uniform float lifetime_spread = 0.3;
// How long (s) one takes to shrink to nothing at the end of its life.
uniform float shrink_s = 0.8;

// Under this speed (m/s) into the floor a chip no longer bounces: it slides to a stop.
const float SETTLE_SPEED = 0.45;

float hash(uint n) {
	n = (n << 13u) ^ n;
	n = n * (n * n * 15731u + 789221u) + 1376312589u;
	return float(n & 0x7fffffffu) / float(0x7fffffff);
}

mat3 turned(vec3 axis, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	vec3 t = axis * (1.0 - c);
	return mat3(vec3(t.x * axis.x + c, t.x * axis.y + s * axis.z, t.x * axis.z - s * axis.y),
			vec3(t.y * axis.x - s * axis.z, t.y * axis.y + c, t.y * axis.z + s * axis.x),
			vec3(t.z * axis.x + s * axis.y, t.z * axis.y - s * axis.x, t.z * axis.z + c));
}

void start() {
	// emit_particle() placed it before this runs (see ground_dust_process.gdshader).
	uint id = NUMBER * 5u + RANDOM_SEED;
	float around = hash(id) * 6.2831853;
	float up = hash(id + 1u) * 2.0 - 1.0;
	float flat_part = sqrt(max(1.0 - up * up, 0.0));
	USERDATA1 = vec4(length(TRANSFORM[0].xyz), length(TRANSFORM[1].xyz), length(TRANSFORM[2].xyz),
			tumble > 0.0 ? hash(id + 2u) * 6.2831853 : 0.0);
	USERDATA2 = vec4(cos(around) * flat_part, up, sin(around) * flat_part, tumble * mix(0.2, 1.0, hash(id + 3u)));
	CUSTOM = vec4(0.0, 0.0, 0.0, LIFETIME * (1.0 + (hash(id + 4u) * 2.0 - 1.0) * lifetime_spread));
}

void process() {
	CUSTOM.y += DELTA;
	if (CUSTOM.y >= CUSTOM.w) {
		ACTIVE = false;
	}
	VELOCITY.y -= gravity * DELTA;
	VELOCITY *= max(1.0 - drag * DELTA, 0.0);
	vec3 at = TRANSFORM[3].xyz + VELOCITY * DELTA;
	if (half_width > 0.0 && abs(at.x) > half_width) {
		at.x = clamp(at.x, -half_width, half_width);
		VELOCITY.x *= -bounce;
	}
	// It lies on its flat side: its middle stands half its thinnest size over the floor.
	float thin = min(USERDATA1.x, min(USERDATA1.y, USERDATA1.z));
	float under = floor_plane.w + thin * 0.35 - dot(floor_plane.xyz, at);
	if (under > 0.0) {
		at += floor_plane.xyz * under;
		float into = -dot(VELOCITY, floor_plane.xyz);
		vec3 along = VELOCITY + floor_plane.xyz * into;
		if (into > SETTLE_SPEED) {
			VELOCITY = along * (1.0 - grip) + floor_plane.xyz * into * bounce;
			USERDATA2.w *= 0.6;
		} else if (into > 0.0) {
			VELOCITY = along * exp(-9.0 * DELTA);
			USERDATA2.w = min(USERDATA2.w, length(VELOCITY) / max(thin, 0.004)) * step(0.08, length(VELOCITY));
		}
	}
	TRANSFORM[3].xyz = at;
	USERDATA1.w += USERDATA2.w * DELTA;
	mat3 way = turned(USERDATA2.xyz, USERDATA1.w);
	float left = clamp((CUSTOM.w - CUSTOM.y) / shrink_s, 0.0, 1.0);
	TRANSFORM[0].xyz = way[0] * USERDATA1.x * left;
	TRANSFORM[1].xyz = way[1] * USERDATA1.y * left;
	TRANSFORM[2].xyz = way[2] * USERDATA1.z * left;
}
