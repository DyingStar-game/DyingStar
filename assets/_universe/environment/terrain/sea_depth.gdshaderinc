// What the sea's bed leaves of a wave. Read by the sea's shaders (sea_shore.gdshaderinc) and by the pass that draws its surface once a frame
// (scenes/planet/sea/sea_sheet.glsl): nothing here but functions both languages take.
const float SHORE_G = 9.81;


// TMA's depth function (Kitaigorodskii): the share of its deep-water energy a wave of [param omega] rad/s keeps in
// water [param depth] m deep; its amplitude keeps the square root.
float shore_tma(float omega, float depth) {
	float wh = omega * sqrt(max(depth, 0.0) / SHORE_G);
	float phi = wh <= 1.0 ? 0.5 * wh * wh : (wh < 2.0 ? 1.0 - 0.5 * (2.0 - wh) * (2.0 - wh) : 1.0);
	return sqrt(phi);
}


// 1 where a wave does not feel the bottom (omega sqrt(d / g) over 2.5, deeper than about half its wavelength), 0 where
// it does (under 1.5): breaking holds only the waves that feel it.
float shore_deep_share(float omega, float depth) {
	return smoothstep(1.5, 2.5, omega * sqrt(max(depth, 0.0) / SHORE_G));
}
