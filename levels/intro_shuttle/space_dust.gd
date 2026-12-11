extends GPUParticles3D
## A few grains of space dust streaking past the shuttle while it is in space: thin pale-blue lines coming from
## ahead and slipping by along the hull, rare (AMOUNT a few seconds), to give the speed a feel the stars alone
## cannot. Born in a ring round the hull (never through the cabin), thinned out with the first air and gone
## in the atmosphere (set_altitude). Played on this machine only, like the rest of the intro.

## How many streaks live at once at most, how long each crosses the view (s), how fast it goes by (m/s: a
## picture of the speed, not the speed itself).
const AMOUNT := 28
const LIFETIME_S := 2.6
const SPEED_M_S := 160.0
## The ring they are born in round the shuttle's axis (m from it: clear of the hull, still seen from a window)
## and how long it is along the axis (m), ahead of the nose.
const RING_INNER_M := 9.0
const RING_OUTER_M := 45.0
const RING_LENGTH_M := 60.0
const BIRTH_Z := -200.0
## A streak: its length along its way and its thickness (m), its colour.
const STREAK_LENGTH_M := 3.0
const STREAK_WIDTH_M := 0.025
const COLOUR := Color(0.72, 0.86, 1.0, 0.9)
## No dust under the first altitude, all of it over the second (m).
const DUST_FROM_M := 9.0e4
const DUST_FULL_M := 2.5e5


func _init() -> void:
	name = "SpaceDust"
	amount = AMOUNT
	lifetime = LIFETIME_S
	local_coords = true  # it streams past the shuttle, which is what stands still
	position = Vector3(0.0, 1.5, BIRTH_Z)
	visibility_aabb = AABB(Vector3(-RING_OUTER_M, -RING_OUTER_M, -RING_LENGTH_M),
			Vector3(RING_OUTER_M * 2.0, RING_OUTER_M * 2.0, -BIRTH_Z * 2.0 + RING_LENGTH_M * 2.0))
	process_material = _motion()
	draw_pass_1 = _streak()
	emitting = false


## How high the shuttle is (m): the dust thins out with the first air.
func set_altitude(altitude: float) -> void:
	var share: float = smoothstep(DUST_FROM_M, DUST_FULL_M, altitude)
	amount_ratio = share
	if emitting != (share > 0.0):
		emitting = share > 0.0


func _motion() -> ParticleProcessMaterial:
	var motion := ParticleProcessMaterial.new()
	motion.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	motion.emission_ring_axis = Vector3.BACK
	motion.emission_ring_radius = RING_OUTER_M
	motion.emission_ring_inner_radius = RING_INNER_M
	motion.emission_ring_height = RING_LENGTH_M
	motion.direction = Vector3.BACK  # from ahead of the nose (-Z) past the tail
	motion.spread = 0.0
	motion.initial_velocity_min = SPEED_M_S * 0.8
	motion.initial_velocity_max = SPEED_M_S * 1.2
	motion.gravity = Vector3.ZERO
	motion.particle_flag_align_y = true  # the streak lies along its way
	var fade := Gradient.new()
	fade.set_color(0, Color(1.0, 1.0, 1.0, 0.0))
	fade.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	fade.add_point(0.2, Color.WHITE)
	fade.add_point(0.8, Color.WHITE)
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	motion.color_ramp = ramp
	return motion


func _streak() -> Mesh:
	var streak := BoxMesh.new()
	streak.size = Vector3(STREAK_WIDTH_M, STREAK_LENGTH_M, STREAK_WIDTH_M)
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	look.vertex_color_use_as_albedo = true
	look.albedo_color = COLOUR
	look.disable_receive_shadows = true
	streak.material = look
	return streak
