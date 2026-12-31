// How water flies once in the air (water_spray_process.gdshader, sea_spray_process.gdshader). Included in particle shaders.

float hash(uint n) {
	n = (n << 13u) ^ n;
	n = n * (n * n * 15731u + 789221u) + 1376312589u;
	return float(n & 0x7fffffffu) / float(0x7fffffff);
}

// One step of [param dt] s: a ball's flight in a [param wind], slowed by the [param drag] of the air. The piece grows [param growth] times over
// its life, and its Y axis is the way it flies, for the drawing (water_spray.gdshader) to stretch it along: [param stretch] longer a m/s.
// [param own] its CUSTOM.
void fly(inout mat4 at, inout vec3 speed, vec4 own, vec3 wind, float gravity, float drag, float growth, float stretch, float dt) {
	speed.y -= gravity * dt;
	speed = mix(speed, wind, clamp(drag * dt, 0.0, 1.0));
	at[3].xyz += speed * dt;
	float size = own.z * mix(1.0, growth, sqrt(clamp(own.y / own.w, 0.0, 1.0)));
	float fast = length(speed);
	vec3 y = fast > 0.1 ? speed / fast : vec3(0.0, 1.0, 0.0);
	vec3 x = normalize(cross(y, abs(y.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	at[0].xyz = x * size;
	at[1].xyz = y * size * (1.0 + stretch * fast);
	at[2].xyz = cross(x, y) * size;
}
