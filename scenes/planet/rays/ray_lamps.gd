extends RefCounted
## The lamps round the eye, as the rays read them where they bounce (ray_trace.glsl): a point lit by one sends its light on.

## Lamps at most, and floats each.
const MOST := 48
const FLOATS := 16
## In place of a cone's cosine: a lamp that shines all round, and a panel.
const ROUND := -2.0
const PANEL := 2.0


## [param lamps] as numbers, the ones that count most at [param eye] first. Everything in [param home], from [param anchor].
static func read(lamps: Array, home: Transform3D, anchor: Vector3, eye: Vector3) -> PackedFloat32Array:
	var lit: Array = []
	for lamp: Variant in lamps:
		if is_instance_valid(lamp) and (lamp as Light3D).is_visible_in_tree():
			var one := _read_one(lamp, home, anchor, eye)
			if not one.is_empty():
				lit.append(one)
	lit.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var out := PackedFloat32Array()
	for one: Array in lit.slice(0, MOST):
		out.append_array(one[1])
	return out


## [how much it counts, its numbers]: where it is and how far it reaches, its light and how that falls, where it looks and the
## cosine of its cone, how its rim softens, its size and a panel's area.
static func _read_one(lamp: Light3D, home: Transform3D, anchor: Vector3, eye: Vector3) -> Array:
	var reach := 0.0
	var falls := 1.0
	var cone := ROUND
	var rim := 1.0
	var area := 0.0
	if lamp is OmniLight3D:
		reach = (lamp as OmniLight3D).omni_range
		falls = (lamp as OmniLight3D).omni_attenuation
	elif lamp is SpotLight3D:
		reach = (lamp as SpotLight3D).spot_range
		falls = (lamp as SpotLight3D).spot_attenuation
		cone = cos(deg_to_rad((lamp as SpotLight3D).spot_angle))
		rim = (lamp as SpotLight3D).spot_angle_attenuation
	elif lamp.is_class("AreaLight3D"):
		reach = lamp.get(&"area_range")
		falls = lamp.get(&"area_attenuation")
		cone = PANEL
		area = (lamp.get(&"area_size") as Vector2).x * (lamp.get(&"area_size") as Vector2).y
	else:
		return []
	var at := home * lamp.global_position
	var away := at.distance_to(eye)
	var light := lamp.light_color.srgb_to_linear() * lamp.light_energy * lamp.light_indirect_energy * (-1.0 if lamp.light_negative else 1.0)
	if cone == PANEL and not lamp.get(&"area_normalize_energy"):
		light *= area
	if lamp.distance_fade_enabled:
		light *= 1.0 - smoothstep(lamp.distance_fade_begin, lamp.distance_fade_begin + lamp.distance_fade_length, away)
	var power := light.get_luminance()
	if power <= 0.0005:
		return []
	var way := (home.basis * -lamp.global_basis.z).normalized()
	var from := at - anchor
	return [power * reach * reach / maxf(away * away, 4.0), [from.x, from.y, from.z, reach, light.r, light.g, light.b, falls,
			way.x, way.y, way.z, cone, rim, lamp.light_size, area, 0.0]]
