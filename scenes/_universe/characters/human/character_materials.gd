class_name CharacterMaterials
extends RefCounted

## Realistic materials for the MakeHuman character, replacing the ones its glTF came with.
##
## The glTF exported every surface as an alpha-BLENDed StandardMaterial3D (kept out of the depth
## buffer), the skin as a bare diffuse texture, and the eyes, hair and clothes with a mirror clear coat
## (clearcoat roughness 0) that reads as glazed plastic. Here each surface gets a material for what it
## IS: skin (subsurface scattering, transmittance, pores), wet eyes, alpha-cut anisotropic hair, matte
## cloth, glossy teeth.
##
## Materials are built once and shared by every puppet (cached per source texture), and set as SURFACE
## OVERRIDES on each MeshInstance3D: the imported resources are left untouched, and a mirror double,
## which copies the overrides, shows the same look.

const Subsurface := preload("res://scenes/globals/subsurface.gd")
const SKIN_SHADER := preload("res://assets/_universe/characters/human/shaders/human_skin.gdshader")
const SKIN_FAR_SHADER := preload("res://assets/_universe/characters/human/shaders/human_skin_far.gdshader")
const EYE_SHADER := preload("res://assets/_universe/characters/human/shaders/human_eye.gdshader")
const EYE_WET_SHADER := preload("res://assets/_universe/characters/human/shaders/human_eye_wet.gdshader")
## Where the cornea's rim is on the sclera's mesh, from its centre (0) to its edge (1): the black disc cut out of its map,
## as human_eye.gdshader's cornea_scale draws it in.
const CORNEA_RIM: float = 0.224
const IRIS_SHADER := preload("res://assets/_universe/characters/human/shaders/human_iris.gdshader")
const MOUTH_SHADER := preload("res://assets/_universe/characters/human/shaders/human_mouth.gdshader")
const HAIR_SHADER := preload("res://assets/_universe/characters/human/shaders/human_hair.gdshader")
const HAIR_STRANDS_SHADER := preload("res://assets/_universe/characters/human/shaders/human_hair_strands.gdshader")
const HAIR_SHELL_SHADER := preload("res://assets/_universe/characters/human/shaders/human_hair_shell.gdshader")
const HAIR_SCALP_SHADER := preload("res://assets/_universe/characters/human/shaders/human_hair_scalp.gdshader")
## How much of the skin the roots and their shade hide under a head's hair drawn hair by hair (HairPortrait), 0..1. Its
## hairs do the rest; but the skin between them, in the open light, was specks of orange, and the whorl a bald spot.
const PORTRAIT_SCALP_COVER: float = 0.97

enum Role { SKIN, EYE, HAIR, TEETH, TONGUE, CLOTH, SHOES, HARD, GLASS }

## Mesh name fragments -> role. The first match wins; anything unmatched is cloth. Eyebrows and
## eyelashes come before the generic "eye", which their names also contain.
const ROLE_BY_NAME: Array = [
	["male_muscle", Role.SKIN], ["female_muscle", Role.SKIN], ["body", Role.SKIN],
	["eyebrow", Role.HAIR], ["eyelash", Role.HAIR], ["short0", Role.HAIR], ["bob0", Role.HAIR],
	["long0", Role.HAIR], ["ponytail", Role.HAIR], ["braid", Role.HAIR], ["afro", Role.HAIR], ["hair", Role.HAIR],
	["high-poly", Role.EYE], ["low-poly", Role.EYE], ["eye", Role.EYE],
	["teeth", Role.TEETH], ["tongue", Role.TONGUE], ["shoes", Role.SHOES],
]

const SKIN_DIR := "res://assets/_universe/characters/human/skin/"
## The skin shader's mark_hue where the engine does not scatter light in skin. Scattering spreads red further than green and
## blue, so a line drawn neutral comes out bluish and the shader's own hue makes up for it; unscattered, that same hue is a red
## scratch. This one was set for lines to look, option off, as they do with it on.
const MARK_HUE_UNSCATTERED := Vector3(0.95, 1.0, 1.0)
## The skin shader's skin_smoothness where the engine scatters light in skin too (Subsurface.on): 4, the shader's own, was
## set without it. A cheek's finest detail (0.6 to 1.3 mm) gains a quarter, on renders of 184 people measured beside their
## photos.
const SMOOTHNESS_SCATTERED: float = 2.0
## How much darker than the hair the strands of each kind are (human_hair.gdshader darken).
const DARKEN_BY_KIND: Dictionary = {"eyebrows": 0.25, "eyelashes": 0.65}
## Width (m) of a hair of each kind drawn as hairs (human_hair_strands.gdshader); a head of hair's is
## HairStrands.HAIR_WIDTH.
## An eyebrow hair is ~0.1 mm thick at its root; drawn at 0.125 mm, 500 to 1 300 of them make a brow as full as those of
## FFHQ's faces (tools/character/hair_groom; a woman's: FEMALE_WIDTH_BY_KIND, FEMALE_PLUCKED). Under a pixel a hair
## covers its share of it, at any distance (human_hair_strands.gdshader lod_by_point): with a least opacity, a brow
## was a stamp from a metre on. An eyelash is ~0.1 mm thick at its root too: at 0.18 mm and three times over, everyone wore
## false lashes, and from 3 m on the eye was a black hole (the dark line along the lid is a shade, groom.py's LID_*).
## A beard's hair is the thickest of the body, ~0.13 mm (HairPortrait.BEARD_WIDTH), and a beard has several times more of
## them than BeardGroom gives the head's mesh, which is seen from past arm's length: at 0.4 mm they still fill it, over the
## skin's shade.
const HAIR_WIDTH_BY_KIND: Dictionary = {"beard": 0.0004, "eyebrows": 0.000125, "eyelashes": 0.00011}
## Strength of the highlights of each kind of hair (human_hair_strands.gdshader spec_strength, 1 = a real
## hair's), when not the shader's: a head of hair's bands, on lashes a few pixels long, grey them.
const SPEC_BY_KIND: Dictionary = {"eyelashes": 0.0, "eyebrows": 0.3}
## How many hairs' worth of pigment the light through the hairs of each kind crosses (human_hair_strands.gdshader
## through_hairs), when not a lone hair's: a beard is a mat with no volume to shade its hairs from each other, and
## at 1 a black one turned white on the side a lamp grazed, its moustache against the sun. At 3 a black or brown
## beard lets nothing through and a blond or white one keeps a dimmer, deeper glow; at 2 a black beard still greyed.
const THROUGH_HAIRS_BY_KIND: Dictionary = {"beard": 3.0}
## Share of the hair's grey each kind takes (human_hair_strands.gdshader grey_share), when not all of it: eyebrows
## grey after the hair, eyelashes hardly ever.
const GREY_SHARE_BY_KIND: Dictionary = {"eyebrows": 0.55, "eyelashes": 0.15}
## How many real hairs a drawn hair of each kind stands for where the hair greys (human_hair_strands.gdshader
## hairs_per_strand), when not the shader's (a head of hair's): these are seen one by one, each white or coloured.
const HAIRS_PER_STRAND_BY_KIND: Dictionary = {"beard": 1.0, "eyebrows": 1.0, "eyelashes": 1.0}
## Share of its length each kind keeps on a man (human_hair_strands.gdshader male_kept), when not all of it: the
## model's lashes are a made-up woman's.
const MALE_KEPT_BY_KIND: Dictionary = {"eyelashes": 0.75}
## Width of each kind's hairs on a woman over a man's (human_hair_strands.gdshader female_width), when not the same.
const FEMALE_WIDTH_BY_KIND: Dictionary = {"eyebrows": 0.88, "eyelashes": 1.35}
## How far out from the brow's middle a woman's hairs go (human_hair_strands.gdshader female_plucked): FFHQ women's
## brows are as dark as men's, but 0.88 as high at the head, 0.77 at the body and 0.64 at the tail (1 614 brows).
const FEMALE_PLUCKED: float = 0.68
## How much nearer the eye an eyebrow is drawn (m, human_hair_strands.gdshader towards_eye): out of the skin that bulges
## between two points of its hairs.
const BROW_TOWARDS_EYE: float = 0.0012
## How many strips of shade begin the mesh of each kind (human_hair_strands.gdshader shade_strips): both brows' of
## tools/character/hair_groom/groom.py's BROW_SHADES, the four lids' LID_SHADES.
const SHADE_STRIPS_BY_KIND: Dictionary = {"eyebrows": 48, "eyelashes": 48}
## How much darker than the hair that shade is (human_hair_strands.gdshader shade_darken), when not the shader's.
const SHADE_DARKEN_BY_KIND: Dictionary = {"eyelashes": 0.9}
## Share of its root's width each kind keeps at its tip (human_hair_strands.gdshader tip_width), when not the shader's:
## the hairs of a face end in a point.
const TIP_WIDTH_BY_KIND: Dictionary = {"eyebrows": 0.25, "eyelashes": 0.2}
## Tiles of the shell's dot texture across the skin's UV for each kind (human_hair_shell.gdshader tiling, default
## 4): a scalp's stubble is finer than 1.5 mm dots, read as a shadow, not as spots (at a hairline, a dark ragged rim).
const SHELL_TILING_BY_KIND: Dictionary = {"hair": 12.0}
## A shell that says its own share (HumanAssetData.shell_cover: a buzz cut's, by its length) has it rounded to this:
## the shells of a crowd share a handful of materials.
const SHELL_COVER_STEP: float = 0.05

## An error (m) no level of detail is drawn for: the levels a mesh does not have (_set_face_lod).
const LOD_NEVER: float = 1000.0

static var _cache: Dictionary = {}  # [role, texture id] -> Material
static var _styles: Dictionary = {}  # a head of hair's asset instance id -> its style's strands Material
static var _styles_lock := Mutex.new()
static var _bare: HumanAssetData  # _bare_strands
static var _beard: HumanAssetData  # beard_portrait_material's
static var _pores: NoiseTexture2D


## Give every surface of a character model its realistic material (no-op on a dedicated server).
static func apply(model: Node) -> void:
	if model == null or OS.has_feature("dedicated_server"):
		return
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var inst := node as MeshInstance3D
		if inst.mesh == null:
			continue
		var role: Role = role_of(String(inst.name))
		for i in inst.mesh.get_surface_count():
			var source := inst.mesh.surface_get_material(i) as BaseMaterial3D
			inst.set_surface_override_material(i, material_for(role, source))


## The role a mesh plays, from its (imported) node name.
static func role_of(mesh_name: String) -> Role:
	var lower: String = mesh_name.to_lower()
	for pair in ROLE_BY_NAME:
		if lower.contains(pair[0]):
			return pair[1]
	return Role.CLOTH


## The shared realistic material for a role, built from the imported material's textures.
static func material_for(role: Role, source: BaseMaterial3D) -> Material:
	var albedo: Texture2D = source.albedo_texture if source != null else null
	var key: Array = [role, albedo.get_rid().get_id() if albedo != null else 0]
	if _cache.has(key):
		return _cache[key]
	var made: Material
	match role:
		Role.SKIN, Role.EYE:
			# The imported character is only shown until its baked body is ready: plain, opaque.
			var plain := StandardMaterial3D.new()
			plain.albedo_texture = albedo
			plain.roughness = 0.6 if role == Role.SKIN else 0.25
			plain.subsurf_scatter_enabled = role == Role.SKIN and Subsurface.on
			plain.subsurf_scatter_strength = 0.3
			if role == Role.EYE:
				plain.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			made = plain
		Role.HAIR:
			made = _shader_material(HAIR_SHADER, albedo)
		Role.TEETH, Role.TONGUE:
			made = _mouth_material(role, source)
		_:
			made = _cloth_material(role, source)
	_cache[key] = made
	return made


## The material of one surface of a baked body (HumanBuilder). [param what] is the body zone's name
## (StringName: "Face", "Torso", "Iris"...) or the worn asset (HumanAssetData). Shared between avatars:
## what differs per person is instance uniforms (skin_look, hair_colour), set by HumanAppearance.
static func human_material(what: Variant, _appearance: CharacterAppearance, near: bool = true) -> Material:
	if what is StringName or what is String:
		return _zone_material(String(what), near)
	var asset := what as HumanAssetData
	match String(asset.kind):
		"hair", "eyebrows", "eyelashes", "beard":
			return _hair_material(asset, near)
	var cloth_role: Role = garment_role(asset)
	return _shared(cloth_role, asset.albedo, func() -> Material:
		var source := StandardMaterial3D.new()
		source.albedo_texture = asset.albedo
		if asset.normal != null:
			source.normal_enabled = true
			source.normal_texture = asset.normal
		if asset.ao != null:
			source.ao_enabled = true
			source.ao_texture = asset.ao
		return _cloth_material(cloth_role, source))


## How a garment is lit, from its material (GarmentFormat: cloth, leather, hard, glass); a bank outfit's pieces
## after the first are its shoes.
static func garment_role(asset: HumanAssetData) -> Role:
	if asset.kind != &"garment":
		return Role.SHOES if asset.part > 0 else Role.CLOTH
	match String(asset.material):
		"leather":
			return Role.SHOES
		"hard":
			return Role.HARD
		"glass":
			return Role.GLASS
	return Role.CLOTH


## The shared material of generated hair (tools/character/hair_groom): hairs -- a head of hair, a beard,
## eyebrows, eyelashes -- or the shell that is hair seen end-on, or the scalp seen through the strands. One
## per kind; a head of hair's strands, one per style, with the light its hairs stop (HairStrands.volume_of):
## their shadows on each other.
static func _hair_material(asset: HumanAssetData, near: bool) -> Material:
	var made: Material = _hair_material_made(asset, near)
	if made is ShaderMaterial:
		AtmosphereRenderer.share_air(made)  # hair is see-through: the air and the storm's dust are its own to lay
	return made


## The material [param portrait]'s hairs are drawn with: that of its style ([param asset]'s; null: hair too short for
## strands) with its tables. Its own: one per head.
static func portrait_material(asset: HumanAssetData, portrait: HairPortrait) -> ShaderMaterial:
	var style: Material = _hair_material_made(asset if asset != null else _bare_strands(), true)
	var mat: ShaderMaterial = portrait.material(style as ShaderMaterial)
	AtmosphereRenderer.share_air(mat)
	return mat


## The same for the hairs of a beard ([param portrait]: HairPortrait.of_beard).
static func beard_portrait_material(portrait: HairPortrait) -> ShaderMaterial:
	if _beard == null:
		_beard = HumanAssetData.new()
		_beard.kind = &"beard"
		_beard.style = &"hairs"
	var mat: ShaderMaterial = portrait.material(_hair_material_made(_beard, true) as ShaderMaterial)
	mat.set_shader_parameter(&"lod_by_point", 0.0)
	# A stubble's hairs are cut short, not grown to a point.
	var grown: float = smoothstep(0.002, 0.012, portrait.longest)
	mat.set_shader_parameter(&"tip_width", lerpf(0.85, 0.4, grown))
	mat.set_shader_parameter(&"tip_fade", lerpf(0.04, 0.15, grown))
	AtmosphereRenderer.share_air(mat)
	return mat


## What a beard of the head's mesh ([param asset]) is drawn with while its hairs are a HairPortrait's: its shadow alone.
static func beard_shadow(asset: HumanAssetData) -> Material:
	var shown := _hair_material_made(asset, true) as ShaderMaterial
	var key: Array = ["beard_shadow", shown.get_instance_id()]
	if not _cache.has(key):
		var mat := shown.duplicate() as ShaderMaterial
		mat.set_shader_parameter(&"shadow_only", 1.0)
		_cache[key] = mat
	return _cache[key]


## What stands for the scalp's shell or shade ([param asset]) under a head of hair drawn hair by hair: the roots' shade
## alone.
static func portrait_scalp(asset: HumanAssetData) -> Material:
	var key: Array = ["portrait_scalp", asset.albedo.get_rid().get_id() if asset.albedo != null else 0]
	if _cache.has(key):
		return _cache[key]
	var mat := ShaderMaterial.new()
	mat.shader = HAIR_SCALP_SHADER
	mat.render_priority = -1
	mat.set_shader_parameter(&"dot_texture", asset.albedo)
	mat.set_shader_parameter(&"tiling", SHELL_TILING_BY_KIND["hair"])
	mat.set_shader_parameter(&"scalp_cover", PORTRAIT_SCALP_COVER)
	mat.set_shader_parameter(&"shade_alone", 1.0)
	AtmosphereRenderer.share_air(mat)
	_cache[key] = mat
	return mat


## A head of hair's strands asset with no strand: for the material of hair that has none.
static func _bare_strands() -> HumanAssetData:
	if _bare == null:
		_bare = HumanAssetData.new()
		_bare.kind = &"hair"
		_bare.style = &"strands"
	return _bare


static func _hair_material_made(asset: HumanAssetData, _near: bool) -> Material:
	var shell: bool = asset.style == &"shell" or asset.style == &"scalp"
	var volume: HairVolume = null if shell or asset.kind != &"hair" else HairStrands.volume_of(asset)
	if volume != null:
		_styles_lock.lock()
		var made: Material = _styles.get(asset.get_instance_id())
		_styles_lock.unlock()
		if made != null:
			return made
	var shader: Shader = _hair_shader(asset)
	var key: Array = [shader.get_rid().get_id(), asset.kind, asset.albedo.get_rid().get_id() if asset.albedo != null else 0,
			snappedf(asset.shell_cover, SHELL_COVER_STEP) if shell else 0.0,
			asset.vertex.size() if _lod_by_point(asset) else 0]
	if volume != null:
		var shared: Material = _hair_material_of(asset, key, shell)
		var mat := shared.duplicate() as ShaderMaterial
		mat.set_shader_parameter(&"density_volume", volume.texture())
		mat.set_shader_parameter(&"volume_origin", volume.origin)
		mat.set_shader_parameter(&"volume_size", volume.size)
		mat.set_shader_parameter(&"volume_cell", volume.cell)
		mat.set_shader_parameter(&"has_volume", 1.0)
		_set_lod(mat, HairStrands.lod_of(asset))
		_set_motion(mat, HairStrands.motion_of(asset), HairStrands.lod_of(asset))
		_styles_lock.lock()
		_styles[asset.get_instance_id()] = mat
		_styles_lock.unlock()
		return mat
	return _hair_material_of(asset, key, shell)


## What the strands shader needs to keep a head of hair's coverage across its levels of detail
## (HairStrands.lod_of, HairStrands.LODS): without it, the shader's min_coverage stands in.
static func _set_lod(mat: ShaderMaterial, lod: Dictionary) -> void:
	if lod.is_empty() or HairStrands.LODS.size() != 4:
		return
	var bounds: AABB = lod["bounds"]
	var errors := Vector4()
	var shares := Vector4()
	for i in 4:
		errors[i] = float(HairStrands.LODS[i][0])
		shares[i] = float(HairStrands.LODS[i][1])
	mat.set_shader_parameter(&"lod_compensate", 1.0)
	mat.set_shader_parameter(&"hair_count", int(lod["hairs"]))
	mat.set_shader_parameter(&"vertices_per_hair", int(lod["vertices_per_hair"]))
	mat.set_shader_parameter(&"lod_box_origin", bounds.position)
	mat.set_shader_parameter(&"lod_box_size", bounds.size)
	mat.set_shader_parameter(&"lod_errors", errors)
	mat.set_shader_parameter(&"lod_shares", shares)
	mat.set_shader_parameter(&"style_length", float(lod.get("longest", 0.0)))


## Whether [param asset] is hairs of a face, whose shader works out each one's level of detail (_set_face_lod).
static func _lod_by_point(asset: HumanAssetData) -> bool:
	return asset.style == &"hairs" and (asset.kind == &"beard" or SHADE_STRIPS_BY_KIND.has(String(asset.kind)))


## The same for the hairs of a face ([param asset]'s: eyebrows, eyelashes, a beard), a surface of the head's mesh drawn with the asset's own
## levels of detail: its hairs are laid out one after the other, any first share of them a fair sample.
static func _set_face_lod(mat: ShaderMaterial, asset: HumanAssetData) -> void:
	var errors := Vector4.ONE * LOD_NEVER
	var shares := Vector4.ONE
	for i in 4:
		var level: int = mini(i, asset.lods.size() / 2 - 1)
		if level >= 0:
			errors[i] = asset.lods[level * 2] if level == i else LOD_NEVER
			shares[i] = asset.lods[level * 2 + 1]
	var points: int = 1
	while points * 2 < asset.uv.size() and asset.uv[points * 2 - 2].y < 0.999:
		points += 1
	mat.set_shader_parameter(&"lod_by_point", 1.0)
	mat.set_shader_parameter(&"vertices_per_hair", points * 2)
	mat.set_shader_parameter(&"hair_count", asset.uv.size() / (points * 2))
	mat.set_shader_parameter(&"lod_errors", errors)
	mat.set_shader_parameter(&"lod_shares", shares)


## What the strands shader needs to move a head of hair's hairs with the strands HairMotion simulates (its
## binding, HairStrands.motion_of); a style none of whose hairs move keeps has_motion 0.
static func _set_motion(mat: ShaderMaterial, motion: HairMotionBinding, lod: Dictionary) -> void:
	if motion == null or lod.is_empty():
		return
	mat.set_shader_parameter(&"motion_binding", motion.texture())
	mat.set_shader_parameter(&"guide_count", int(lod["guides"]))
	mat.set_shader_parameter(&"fixed_length", HairMotionBinding.FIXED_LENGTH)
	mat.set_shader_parameter(&"free_blend", HairMotionBinding.FREE_BLEND)
	mat.set_shader_parameter(&"has_motion", 1.0)


## Let go of the material made for a head of hair's style (HairStrands.forget: its cut is no longer used;
## any thread -- HairGroom's cache lets cuts go on the bakes' workers).
static func forget_style(asset: HumanAssetData) -> void:
	_styles_lock.lock()
	_styles.erase(asset.get_instance_id())
	_styles_lock.unlock()


static func _hair_shader(asset: HumanAssetData) -> Shader:
	match asset.style:
		&"shell":
			return HAIR_SHELL_SHADER
		&"scalp":
			return HAIR_SCALP_SHADER
	return HAIR_STRANDS_SHADER


static func _hair_material_of(asset: HumanAssetData, key: Array, shell: bool) -> Material:
	if _cache.has(key):
		return _cache[key]
	var mat := ShaderMaterial.new()
	mat.shader = _hair_shader(asset)
	if asset.style == &"scalp":
		mat.render_priority = -1  # under the strands: drawn before them, which blend over it
	if shell:
		mat.set_shader_parameter(&"dot_texture", asset.albedo)
		if SHELL_TILING_BY_KIND.has(String(asset.kind)):
			mat.set_shader_parameter(&"tiling", SHELL_TILING_BY_KIND[String(asset.kind)])
		if asset.style == &"shell" and asset.shell_cover > 0.0:
			mat.set_shader_parameter(&"cap_share", snappedf(asset.shell_cover, SHELL_COVER_STEP))
	else:
		mat.set_shader_parameter(&"hair_width", HAIR_WIDTH_BY_KIND.get(String(asset.kind), HairStrands.HAIR_WIDTH))
	mat.set_shader_parameter(&"darken", DARKEN_BY_KIND.get(String(asset.kind), 0.0))
	if not shell and TIP_WIDTH_BY_KIND.has(String(asset.kind)):
		mat.set_shader_parameter(&"tip_width", TIP_WIDTH_BY_KIND[String(asset.kind)])
	if SPEC_BY_KIND.has(String(asset.kind)):
		mat.set_shader_parameter(&"spec_strength", SPEC_BY_KIND[String(asset.kind)])
	if not shell and asset.kind == &"beard":
		mat.set_shader_parameter(&"is_beard", 1.0)
	if not shell and asset.kind == &"eyebrows":
		mat.set_shader_parameter(&"is_brow", 1.0)
		mat.set_shader_parameter(&"towards_eye", BROW_TOWARDS_EYE)
		mat.set_shader_parameter(&"female_plucked", FEMALE_PLUCKED)
	if not shell and SHADE_STRIPS_BY_KIND.has(String(asset.kind)):
		mat.set_shader_parameter(&"shade_strips", SHADE_STRIPS_BY_KIND[String(asset.kind)])
		if SHADE_DARKEN_BY_KIND.has(String(asset.kind)):
			mat.set_shader_parameter(&"shade_darken", SHADE_DARKEN_BY_KIND[String(asset.kind)])
	if _lod_by_point(asset):
		_set_face_lod(mat, asset)
	if not shell:
		mat.set_shader_parameter(&"grey_share", GREY_SHARE_BY_KIND.get(String(asset.kind), 1.0))
		mat.set_shader_parameter(&"male_kept", MALE_KEPT_BY_KIND.get(String(asset.kind), 1.0))
		mat.set_shader_parameter(&"female_width", FEMALE_WIDTH_BY_KIND.get(String(asset.kind), 1.0))
		mat.set_shader_parameter(&"through_hairs", THROUGH_HAIRS_BY_KIND.get(String(asset.kind), 1.0))
		if HAIRS_PER_STRAND_BY_KIND.has(String(asset.kind)):
			mat.set_shader_parameter(&"hairs_per_strand", HAIRS_PER_STRAND_BY_KIND[String(asset.kind)])
	_cache[key] = mat
	return mat


static var _zones: Dictionary = {}  # zone name -> Material
static var _warm: Array[Resource] = []  # the zones' textures, held so the cache keeps them


## Load every body zone's textures (a 4K face among them: ~0.7 s) and keep them cached. Called on the
## worker that loads the bank, so the first avatar does not stall the main thread on them.
static func warm_textures() -> void:
	if not _warm.is_empty() or OS.has_feature("dedicated_server"):
		return
	var dir := DirAccess.open(SKIN_DIR)
	if dir == null:
		return
	for file in dir.get_files():
		# Exported builds list the .import (or .remap) beside each texture, not always the source file.
		var path: String = SKIN_DIR + file.trim_suffix(".import").trim_suffix(".remap")
		if path.ends_with(".webp") and ResourceLoader.exists(path):
			var texture: Resource = load(path)
			if texture != null and not _warm.has(texture):
				_warm.append(texture)


## The shared material of a body zone, made on first use from the zone's maps (SKIN_DIR). [param near]:
## the close-up skin (its own lighting, micro relief) or the light one for avatars seen from afar.
static func _zone_material(zone: String, near: bool) -> Material:
	var key: String = zone if near else zone + ":far"
	if _zones.has(key):
		return _zones[key]
	var made: Material
	var name: String = zone.to_lower()
	match zone:
		"Face", "Torso", "Arms", "Legs":
			var mat := ShaderMaterial.new()
			mat.shader = SKIN_SHADER if near else SKIN_FAR_SHADER
			mat.set_shader_parameter(&"albedo_light", load(SKIN_DIR + "vitruvian_%s_light.webp" % name))
			mat.set_shader_parameter(&"albedo_dark", load(SKIN_DIR + "vitruvian_%s_dark.webp" % name))
			mat.set_shader_parameter(&"normal_texture", load(SKIN_DIR + "vitruvian_%s_normal.webp" % name))
			if zone != "Face" or not near:  # a face seen from near has its own lines
				mat.set_shader_parameter(&"age_normal_texture", load(SKIN_DIR + "vitruvian_%s_age_normal.webp" % name))
			mat.set_shader_parameter(&"roughness_texture", load(SKIN_DIR + "vitruvian_%s_roughness.webp" % name))
			mat.set_shader_parameter(&"region_texture", load(SKIN_DIR + "skin_detail_%s_regions.webp" % name))
			if zone == "Face":
				mat.set_shader_parameter(&"complexion_maps", ComplexionMaps.texture())
				mat.set_shader_parameter(&"line_maps", load(SKIN_DIR + "skin_detail_face_lines.webp"))
				mat.set_shader_parameter(&"line_zone_texture", load(SKIN_DIR + "skin_detail_face_line_zones.webp"))
				mat.set_shader_parameter(&"smile_texture", load(SKIN_DIR + "skin_detail_face_smile.webp"))
				mat.set_shader_parameter(&"beard_texture", load(SKIN_DIR + "skin_detail_face_beard.webp"))
				mat.set_shader_parameter(&"stubble_texture", load(SKIN_DIR + "skin_detail_stubble.png"))
				mat.set_shader_parameter(&"smile_map", 1.0)
				if near:
					mat.set_shader_parameter(&"occlusion_texture", load(SKIN_DIR + "skin_detail_face_ao.webp"))
					mat.set_shader_parameter(&"pore_texture", load(SKIN_DIR + "skin_detail_face_pores.webp"))
			else:  # a face's square is a head, a limb's a whole limb: same freckle and mole size everywhere
				mat.set_shader_parameter(&"freckle_scale", 360.0)
				mat.set_shader_parameter(&"mole_scale", 48.0)
			if near:
				mat.set_shader_parameter(&"micro_detail_texture", load(SKIN_DIR + "humanshaders_micro_detail.png"))
				# The face's map covers a head, the others a whole limb or trunk: same pore size on all.
				mat.set_shader_parameter(&"micro_scale", 100.0 if zone == "Face" else 240.0)
				mat.set_shader_parameter(&"grain_texture", load(SKIN_DIR + "skin_detail_grain.png"))
				mat.set_shader_parameter(&"grain_scale", 6.0 if zone == "Face" else 15.0)
				if not Subsurface.on:
					mat.set_shader_parameter(&"mark_hue", MARK_HUE_UNSCATTERED)
				else:  # the engine's pass blurs the skin's light already: with both, a face was of wax
					mat.set_shader_parameter(&"skin_smoothness", SMOOTHNESS_SCATTERED)
			made = mat
		"Iris", "Pupil":  # one map across both: the pupil opens and closes on it (human_iris.gdshader)
			var iris := ShaderMaterial.new()
			iris.shader = IRIS_SHADER
			iris.set_shader_parameter(&"albedo_texture", load(SKIN_DIR + "vitruvian_iris_colour.webp"))
			iris.set_shader_parameter(&"normal_texture", load(SKIN_DIR + "vitruvian_iris_normal.webp"))
			made = iris
		"Sclera_Cornea":
			var sclera := ShaderMaterial.new()
			sclera.shader = EYE_SHADER
			sclera.set_shader_parameter(&"albedo_texture", load(SKIN_DIR + "vitruvian_sclera_colour.webp"))
			sclera.set_shader_parameter(&"normal_texture", load(SKIN_DIR + "vitruvian_sclera_normal.webp"))
			sclera.next_pass = _wet_film(true) if near else null
			made = sclera
		"Mouth":
			var mouth := ShaderMaterial.new()
			mouth.shader = MOUTH_SHADER
			mouth.set_shader_parameter(&"albedo_texture", load(SKIN_DIR + "vitruvian_mouth_colour.webp"))
			mouth.set_shader_parameter(&"normal_texture", load(SKIN_DIR + "vitruvian_mouth_normal.webp"))
			mouth.set_shader_parameter(&"shade_texture", load(SKIN_DIR + "skin_detail_mouth_shade.webp"))
			made = mouth
		"Tearline":
			made = _wet_film()
		_:
			var hidden := StandardMaterial3D.new()
			hidden.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			hidden.albedo_color = Color(1.0, 1.0, 1.0, 0.0)
			made = hidden
	_zones[key] = made
	return made


## The eyes' tear film (additive shine), one for every eye: the tear line's, or with [param cornea] the eyeball's,
## whose shine bulges over the cornea.
static func _wet_film(cornea: bool = false) -> ShaderMaterial:
	var key: String = "wet_cornea" if cornea else "wet"
	if not _zones.has(key):
		var wet := ShaderMaterial.new()
		wet.shader = EYE_WET_SHADER
		if cornea:
			wet.set_shader_parameter(&"cornea_rim", CORNEA_RIM)
		else:
			# The tear line is a thin ridge: with the cornea's wide catch-light the sun drew it as a white bar, and with
			# all of water's shine a lamp drew a row of white dots along the lower lid.
			wet.set_shader_parameter(&"glint_roughness", 0.1)
			wet.set_shader_parameter(&"film_specular", 0.14)
		_zones[key] = wet
	return _zones[key]


static func _plain(albedo: Texture2D, normal: Texture2D, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = albedo
	mat.normal_enabled = normal != null
	mat.normal_texture = normal
	mat.roughness = roughness
	mat.metallic_specular = 0.5
	return mat


static func _shared(role: Role, texture: Texture2D, make: Callable) -> Material:
	var key: Array = [role, texture.get_rid().get_id() if texture != null else 0]
	if not _cache.has(key):
		_cache[key] = make.call()
	return _cache[key]


## A tileable micro-normal for skin pores, generated in-engine (no texture file to ship or credit).
static func pore_texture() -> NoiseTexture2D:
	if _pores != null:
		return _pores
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	noise.frequency = 0.06
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 2
	_pores = NoiseTexture2D.new()
	_pores.width = 256
	_pores.height = 256
	_pores.seamless = true
	_pores.as_normal_map = true
	_pores.bump_strength = 6.0
	_pores.generate_mipmaps = true
	_pores.noise = noise
	return _pores


static func _shader_material(shader: Shader, albedo: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	if albedo != null:
		mat.set_shader_parameter(&"albedo_texture", albedo)
	return mat


## Teeth and tongue: wet, slightly translucent, opaque.
static func _mouth_material(role: Role, source: BaseMaterial3D) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	if source != null:
		mat.albedo_texture = source.albedo_texture
		mat.albedo_color = source.albedo_color
	mat.roughness = 0.25 if role == Role.TEETH else 0.4
	mat.metallic_specular = 0.5
	mat.subsurf_scatter_enabled = Subsurface.on
	mat.subsurf_scatter_strength = 0.2 if role == Role.TEETH else 0.4
	return mat


## Clothes, shoes, a helmet's shell, a visor: the imported textures on an opaque (a visor: see-through), coat-free
## material -- matte cloth, leather a little shinier, hard shells shinier still, glass smooth.
static func _cloth_material(role: Role, source: BaseMaterial3D) -> StandardMaterial3D:
	var mat: StandardMaterial3D = (source.duplicate() as StandardMaterial3D) if source is StandardMaterial3D else StandardMaterial3D.new()
	var has_alpha: bool = mat.albedo_texture != null and mat.albedo_texture.has_alpha()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR if has_alpha else BaseMaterial3D.TRANSPARENCY_DISABLED
	mat.alpha_scissor_threshold = 0.5
	mat.clearcoat_enabled = false
	mat.metallic = 0.0
	mat.roughness = {Role.SHOES: 0.6, Role.HARD: 0.35, Role.GLASS: 0.05}.get(role, 0.88)
	mat.metallic_specular = 0.5 if role == Role.HARD or role == Role.GLASS else 0.3
	if role == Role.GLASS:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(1.0, 1.0, 1.0, 0.35)
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	return mat
