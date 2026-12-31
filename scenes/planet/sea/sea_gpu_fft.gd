class_name SeaGpuFft
extends RefCounted
## W3 of the ocean bench (ocean step 3): the FFT cascades simulated on the GPU every frame, by compute shaders on
## the renderer's own RenderingDevice (Forward+ / Mobile only: Compatibility has none, SeaWaveDriver then falls
## back to Gerstner). The spectrum is SeaFftNative's (the same h0 as the baked W2, the same tiles), so W2 and W3
## draw the same sea state; W3 has no loop beyond SeaWaves.LOOP_S and no frames to store.
##
## Per frame, in one compute list: the spectrum at time t (h0, omega -> 4 complex fields a texel), the inverse FFT
## of every row then every column (one workgroup a line, the line in shared memory, radix 2), the copy into the
## two half-float texture arrays the sea's materials sample (sea_fft_disp / sea_fft_deriv, Texture2DArrayRD,
## layer = cascade), and their mip chain. Timestamps around it give the GPU time ([member last_gpu_ms]).

var size := 0
var layers := 4
var error := ""
## The textures the materials sample.
var disp_texture: Texture2DArrayRD
var deriv_texture: Texture2DArrayRD
## Video memory these textures take (bytes), and the last GPU time measured (ms; -1 before the first).
var bytes := 0
var last_gpu_ms := -1.0

var _rd: RenderingDevice
var _shaders: Array[RID] = []
var _pipe_spec: RID
var _pipe_fft: RID
var _pipe_fft_v: RID
var _set_fft_v: RID
var _pipe_pack: RID
var _pipe_mip: RID
var _h0: RID
var _k: RID
var _spec_a: RID
var _spec_b: RID
var _disp: RID
var _deriv: RID
var _views: Array[RID] = []
var _sets: Array[RID] = []
var _set_spec: RID
var _params: RID
var _set_fft: RID
var _set_pack: RID
var _sets_mip: Array[RID] = []
var _mips := 1
var _chop := 0.8
var _frame := 0

const SPECTRUM_GLSL := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba32f) uniform readonly image2DArray h0_img;
layout(set = 0, binding = 1, rgba32f) uniform readonly image2DArray k_img;
layout(set = 0, binding = 2, rgba32f) uniform writeonly image2DArray spec_a;
layout(set = 0, binding = 3, rgba32f) uniform writeonly image2DArray spec_b;
layout(set = 0, binding = 4, std140) uniform Params { vec4 prm; } pc;
void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	vec4 h0 = imageLoad(h0_img, id);
	vec4 kv = imageLoad(k_img, id);
	float k = kv.z;
	if (k <= 0.0) {
		imageStore(spec_a, id, vec4(0.0));
		imageStore(spec_b, id, vec4(0.0));
		return;
	}
	float w = kv.w * pc.prm.x;
	float c = cos(w);
	float s = sin(w);
	// h~ = h0(k) e^{iwt} + conj(h0(-k)) e^{-iwt}; h0.zw already holds conj(h0(-k)).
	float hr = h0.x * c - h0.y * s + h0.z * c + h0.w * s;
	float hi = h0.x * s + h0.y * c - h0.z * s + h0.w * c;
	float kx = kv.x;
	float kz = kv.y;
	float l = pc.prm.y;
	float ux = kx / k;
	float uz = kz / k;
	// SeaFftNative.Frame's twin: c0 = Dx + i Dz, c1 = h + i Dxz, c2 = hx + i hz, c3 = Dxx + i Dzz.
	float dxr = -ux * hi * l, dxi = ux * hr * l, dzr = -uz * hi * l, dzi = uz * hr * l;
	float cxz = -l * kx * kz / k;
	float hxr = -kx * hi, hxi = kx * hr, hzr = -kz * hi, hzi = kz * hr;
	float cxx = -l * kx * kx / k, czz = -l * kz * kz / k;
	imageStore(spec_a, id, vec4(dxr - dzi, dxi + dzr, hr - cxz * hi, hi + cxz * hr));
	imageStore(spec_b, id, vec4(hxr - hzi, hxi + hzr, cxx * hr - czz * hi, cxx * hi + czz * hr));
}
"""

const FFT_GLSL := """
#version 450
#define N __N__
#define LOGN __LOGN__
#define VERTICAL __VERTICAL__
layout(local_size_x = N / 2, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba32f) uniform image2DArray img_a;
layout(set = 0, binding = 1, rgba32f) uniform image2DArray img_b;
shared vec4 sa[N];
shared vec4 sb[N];
vec4 cmul2(vec4 v, vec2 w) {
	return vec4(v.x * w.x - v.y * w.y, v.x * w.y + v.y * w.x, v.z * w.x - v.w * w.y, v.z * w.y + v.w * w.x);
}
void main() {
	uint i = gl_LocalInvocationID.x;
	int line = int(gl_WorkGroupID.y);
	int layer = int(gl_WorkGroupID.z);
	for (uint e = 0u; e < 2u; e++) {
		uint idx = i + e * uint(N / 2);
		ivec3 pos = VERTICAL == 1 ? ivec3(line, int(idx), layer) : ivec3(int(idx), line, layer);
		uint r = bitfieldReverse(idx) >> uint(32 - LOGN);
		sa[r] = imageLoad(img_a, pos);
		sb[r] = imageLoad(img_b, pos);
	}
	barrier();
	for (int s = 1; s <= LOGN; s++) {
		uint m = 1u << uint(s);
		uint hm = m >> 1u;
		uint j = i % hm;
		uint p = (i / hm) * m + j;
		uint q = p + hm;
		float ang = 6.28318530718 * float(j) / float(m);
		vec2 w = vec2(cos(ang), sin(ang));
		vec4 ta = cmul2(sa[q], w);
		vec4 tb = cmul2(sb[q], w);
		vec4 pa = sa[p];
		vec4 pb = sb[p];
		barrier();
		sa[q] = pa - ta;
		sa[p] = pa + ta;
		sb[q] = pb - tb;
		sb[p] = pb + tb;
		barrier();
	}
	for (uint e = 0u; e < 2u; e++) {
		uint idx = i + e * uint(N / 2);
		ivec3 pos = VERTICAL == 1 ? ivec3(line, int(idx), layer) : ivec3(int(idx), line, layer);
		imageStore(img_a, pos, sa[idx]);
		imageStore(img_b, pos, sb[idx]);
	}
}
"""

const PACK_GLSL := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba32f) uniform readonly image2DArray spec_a;
layout(set = 0, binding = 1, rgba32f) uniform readonly image2DArray spec_b;
layout(set = 0, binding = 2, rgba16f) uniform writeonly image2DArray out_disp;
layout(set = 0, binding = 3, rgba16f) uniform writeonly image2DArray out_deriv;
void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	imageStore(out_disp, id, imageLoad(spec_a, id));
	imageStore(out_deriv, id, imageLoad(spec_b, id));
}
"""

const MIP_GLSL := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0, rgba16f) uniform readonly image2DArray src_a;
layout(set = 0, binding = 1, rgba16f) uniform writeonly image2DArray dst_a;
layout(set = 0, binding = 2, rgba16f) uniform readonly image2DArray src_b;
layout(set = 0, binding = 3, rgba16f) uniform writeonly image2DArray dst_b;
void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	ivec2 sz = imageSize(dst_a).xy;
	if (id.x >= sz.x || id.y >= sz.y) {
		return;
	}
	ivec3 s = ivec3(id.xy * 2, id.z);
	vec4 a = imageLoad(src_a, s) + imageLoad(src_a, s + ivec3(1, 0, 0)) + imageLoad(src_a, s + ivec3(0, 1, 0))
			+ imageLoad(src_a, s + ivec3(1, 1, 0));
	vec4 b = imageLoad(src_b, s) + imageLoad(src_b, s + ivec3(1, 0, 0)) + imageLoad(src_b, s + ivec3(0, 1, 0))
			+ imageLoad(src_b, s + ivec3(1, 1, 0));
	imageStore(dst_a, id, a * 0.25);
	imageStore(dst_b, id, b * 0.25);
}
"""


## Builds the pipelines and textures for [param p_size]-texel tiles, [param p_layers] cascades. False (and
## [member error]) when the renderer has no RenderingDevice or a shader does not compile.
func setup(p_size: int, p_layers: int) -> bool:
	size = p_size
	layers = p_layers
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		error = "pas de RenderingDevice (rendu Compatibility)"
		return false
	var logn := int(round(log(size) / log(2.0)))
	_pipe_spec = _pipeline(SPECTRUM_GLSL)
	var fft_src := FFT_GLSL.replace("__N__", str(size)).replace("__LOGN__", str(logn))
	_pipe_fft = _pipeline(fft_src.replace("__VERTICAL__", "0"))
	_pipe_fft_v = _pipeline(fft_src.replace("__VERTICAL__", "1"))
	_pipe_pack = _pipeline(PACK_GLSL)
	_pipe_mip = _pipeline(MIP_GLSL)
	if error != "":
		return false
	_mips = logn + 1
	_h0 = _texture(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, 1, false)
	_k = _texture(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, 1, false)
	_spec_a = _texture(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, 1, false)
	_spec_b = _texture(RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, 1, false)
	_disp = _texture(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, _mips, true)
	_deriv = _texture(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, _mips, true)
	bytes = int(size * size * layers * (16 * 4 + 8 * 2 * 4.0 / 3.0))
	_params = _rd.uniform_buffer_create(16)
	_set_spec = _uniform_set(_shaders[0], [_h0, _k, _spec_a, _spec_b], _params)
	_set_fft = _uniform_set(_shaders[1], [_spec_a, _spec_b])
	_set_fft_v = _uniform_set(_shaders[2], [_spec_a, _spec_b])
	var d0 := _slice(_disp, 0)
	var g0 := _slice(_deriv, 0)
	_set_pack = _uniform_set(_shaders[3], [_spec_a, _spec_b, d0, g0])
	for m in range(1, _mips):
		_sets_mip.append(_uniform_set(_shaders[4], [_slice(_disp, m - 1), _slice(_disp, m), _slice(_deriv, m - 1),
				_slice(_deriv, m)]))
	disp_texture = Texture2DArrayRD.new()
	disp_texture.texture_rd_rid = _disp
	deriv_texture = Texture2DArrayRD.new()
	deriv_texture.texture_rd_rid = _deriv
	return true


func _pipeline(code: String) -> RID:
	var src := RDShaderSource.new()
	src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	src.source_compute = code
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		error = "compilation : " + spirv.compile_error_compute
		push_warning("[SeaGpuFft] " + error)
		_shaders.append(RID())
		return RID()
	var shader := _rd.shader_create_from_spirv(spirv)
	_shaders.append(shader)
	return _rd.compute_pipeline_create(shader)


func _texture(format: int, mips: int, sampled: bool) -> RID:
	var f := RDTextureFormat.new()
	f.format = format
	f.width = size
	f.height = size
	f.array_layers = layers
	f.mipmaps = mips
	f.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	if sampled:
		f.usage_bits |= RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _rd.texture_create(f, RDTextureView.new(), [])


func _slice(tex: RID, mip: int) -> RID:
	# Slice type 3 = TEXTURE_SLICE_2D_ARRAY (every layer from 0, one mip): the engine has it, its binding does not
	# name it.
	var v := _rd.texture_create_shared_from_slice(RDTextureView.new(), tex, 0, mip, 1,
			3 as RenderingDevice.TextureSliceType)
	_views.append(v)
	return v


func _uniform_set(shader: RID, images: Array, params := RID()) -> RID:
	var us: Array[RDUniform] = []
	for b in images.size():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u.binding = b
		u.add_id(images[b])
		us.append(u)
	if params.is_valid():
		var ub := RDUniform.new()
		ub.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		ub.binding = images.size()
		ub.add_id(params)
		us.append(ub)
	var s := _rd.uniform_set_create(us, shader, 0)
	_sets.append(s)
	return s


## A new sea state: SeaFftNative.H0's arrays (h0: 4 floats a texel, kvec: kx, kz, k, omega), and the choppiness.
func upload(h0: PackedFloat32Array, kvec: PackedFloat32Array, chop: float) -> void:
	_chop = chop
	var per := size * size * 4
	for l in layers:
		_rd.texture_update(_h0, l, h0.slice(l * per, (l + 1) * per).to_byte_array())
		_rd.texture_update(_k, l, kvec.slice(l * per, (l + 1) * per).to_byte_array())


## One simulation step at [param now] (s, the shared clock): wrapped to SeaWaves.LOOP_S, every omega a multiple
## of 2 pi / LOOP_S.
func step(now: float) -> void:
	if _rd == null or not _pipe_fft.is_valid():
		return
	_read_timestamps()
	var t := SeaWaves.time_of(now)
	_frame += 1
	_rd.capture_timestamp("sea_fft_begin_%d" % _frame)
	@warning_ignore("integer_division")
	var groups: int = size / 8
	_rd.buffer_update(_params, 0, 16, PackedFloat32Array([t, _chop, 0.0, 0.0]).to_byte_array())
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe_spec)
	_rd.compute_list_bind_uniform_set(cl, _set_spec, 0)
	_rd.compute_list_dispatch(cl, groups, groups, layers)
	_rd.compute_list_add_barrier(cl)
	for pass_set: Array in [[_pipe_fft, _set_fft], [_pipe_fft_v, _set_fft_v]]:
		_rd.compute_list_bind_compute_pipeline(cl, pass_set[0])
		_rd.compute_list_bind_uniform_set(cl, pass_set[1], 0)
		_rd.compute_list_dispatch(cl, 1, size, layers)
		_rd.compute_list_add_barrier(cl)
	_rd.compute_list_bind_compute_pipeline(cl, _pipe_pack)
	_rd.compute_list_bind_uniform_set(cl, _set_pack, 0)
	_rd.compute_list_dispatch(cl, groups, groups, layers)
	_rd.compute_list_add_barrier(cl)
	for m in range(1, _mips):
		var s := maxi(size >> m, 1)
		_rd.compute_list_bind_compute_pipeline(cl, _pipe_mip)
		_rd.compute_list_bind_uniform_set(cl, _sets_mip[m - 1], 0)
		_rd.compute_list_dispatch(cl, maxi((s + 7) / 8, 1), maxi((s + 7) / 8, 1), layers)
		_rd.compute_list_add_barrier(cl)
	_rd.compute_list_end()
	_rd.capture_timestamp("sea_fft_end_%d" % _frame)


## The GPU time of a finished step (the device keeps the timestamps of the frame before).
func _read_timestamps() -> void:
	var n := _rd.get_captured_timestamps_count()
	var begin := -1
	var end := -1
	var name_b := ""
	for i in n:
		var nm := _rd.get_captured_timestamp_name(i)
		if nm.begins_with("sea_fft_begin_"):
			begin = i
			name_b = nm.trim_prefix("sea_fft_begin_")
		elif nm == "sea_fft_end_" + name_b and begin >= 0:
			end = i
	if begin >= 0 and end > begin:
		last_gpu_ms = (_rd.get_captured_timestamp_gpu_time(end) - _rd.get_captured_timestamp_gpu_time(begin)) / 1.0e6


func free_resources() -> void:
	if _rd == null:
		return
	disp_texture = null
	deriv_texture = null
	for s: RID in _sets:
		if s.is_valid() and _rd.uniform_set_is_valid(s):
			_rd.free_rid(s)
	_sets.clear()
	for v: RID in _views:
		if v.is_valid():
			_rd.free_rid(v)
	_views.clear()
	for t: RID in [_h0, _k, _spec_a, _spec_b, _disp, _deriv, _params]:
		if t.is_valid():
			_rd.free_rid(t)
	for sh: RID in _shaders:
		if sh.is_valid():
			_rd.free_rid(sh)
	_shaders.clear()
	_rd = null
