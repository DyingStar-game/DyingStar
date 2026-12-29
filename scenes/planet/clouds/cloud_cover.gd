extends CompositorEffect
## Tells the clouds how far the eye sees, once a frame is drawn (CloudGpu.look): under the trees, in a cave or before a hill the
## next one does not walk through clouds nobody can see. On the camera's compositor (CloudSky).

## Tangents of half the view, how near and how far the camera draws (m).
var view := Vector4(1.0, 1.0, 0.05, 1.0e6)

var _gpu: CloudGpu = null


func _init(gpu: CloudGpu = null) -> void:
	_gpu = gpu
	effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_depth = true


## On the render thread. A headset's two eyes do not see what the clouds' one picture does: it is walked whole.
func _render_callback(_kind: int, data: RenderData) -> void:
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if _gpu != null and buffers != null and buffers.get_view_count() == 1:
		_gpu.look(buffers.get_depth_layer(0), view)
