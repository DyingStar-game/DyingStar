extends GutTest
## A cut face of a mine's rock shows as much gold as the rock holds: MineRock.GOLD_THRESHOLDS, measured again on the
## noise of rock_vein.gdshaderinc (_hash, _vnoise, _fbm, ported below).

const SAMPLES := 12000
const SHADER := "res://assets/_universe/environment/terrain/rocks/rock_vein.gdshaderinc"


func test_the_gold_shown_is_the_gold_held() -> void:
    var rng := RandomNumberGenerator.new()
    rng.seed = 7
    var noise := PackedFloat64Array()
    for i in SAMPLES:
        noise.append(_fbm(rng.randf_range(0.0, 1600.0), rng.randf_range(0.0, 1600.0), rng.randf_range(0.0, 1600.0)))
    for purity: float in [0.02, 0.07, 0.15, 0.3, 0.6]:
        var threshold := MineRock.gold_threshold(purity)
        var shown := 0.0
        for value in noise:
            shown += smoothstep(threshold, threshold + MineRock.GOLD_SOFTNESS, value)
        assert_almost_eq(shown / SAMPLES, purity, 0.005 + purity * 0.08, "gold shown at %.0f %%" % (purity * 100.0))


func test_more_gold_never_shows_less() -> void:
    var last := INF
    for i in 101:
        var threshold := MineRock.gold_threshold(i / 100.0)
        assert_lt(threshold, last, "threshold at %d %%" % i)
        last = threshold


## The port below is worth something only while the shader's noise is the one it copies.
func test_the_shader_noise_is_the_one_measured() -> void:
    var code := FileAccess.get_file_as_string(SHADER)
    for line: String in ["p = fract(p * 0.3183099 + 0.1);", "p *= 17.0;", "return fract(p.x * p.y * p.z * (p.x + p.y + p.z));",
            "for (int i = 0; i < 4; i++) {", "v += a * _vnoise(p);",
            "smoothstep(ore_threshold, ore_threshold + ore_softness, n)"]:
        assert_string_contains(code, line)


func _hash(x: float, y: float, z: float) -> float:
    x = fposmod(x * 0.3183099 + 0.1, 1.0) * 17.0
    y = fposmod(y * 0.3183099 + 0.1, 1.0) * 17.0
    z = fposmod(z * 0.3183099 + 0.1, 1.0) * 17.0
    return fposmod(x * y * z * (x + y + z), 1.0)


func _vnoise(x: float, y: float, z: float) -> float:
    var i := floorf(x)
    var j := floorf(y)
    var k := floorf(z)
    var u := smoothstep(0.0, 1.0, x - i)
    var v := smoothstep(0.0, 1.0, y - j)
    var w := smoothstep(0.0, 1.0, z - k)
    var near := lerpf(lerpf(_hash(i, j, k), _hash(i + 1, j, k), u), lerpf(_hash(i, j + 1, k), _hash(i + 1, j + 1, k), u), v)
    var far := lerpf(lerpf(_hash(i, j, k + 1), _hash(i + 1, j, k + 1), u),
            lerpf(_hash(i, j + 1, k + 1), _hash(i + 1, j + 1, k + 1), u), v)
    return lerpf(near, far, w)


func _fbm(x: float, y: float, z: float) -> float:
    var sum := 0.0
    var share := 0.5
    for octave in 4:
        sum += share * _vnoise(x, y, z)
        x *= 2.0
        y *= 2.0
        z *= 2.0
        share *= 0.5
    return sum
