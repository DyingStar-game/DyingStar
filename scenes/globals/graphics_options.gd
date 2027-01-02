class_name GraphicsOptions
extends RefCounted
## Every rendering option the player can change, as DATA: one entry per option.
##
## This table is the single place an option is described. RenderSettings validates and stores from
## it, RenderApplier hands it to the engine, and GraphicsOptionsView builds the same rows from it in
## the Graphics page AND in the in-game overlay. Adding an option is one entry here, its keys in
## localisation.csv and — only if it is not a plain Viewport property — one branch in RenderApplier.
##
## The translation keys are written out in full on purpose: test_localisation_keys.gd proves every
## key is used by finding it LITERALLY in the sources, so a key assembled at runtime would fail it.
##
## Entry fields:
##   key       the [video] key in user://settings.ini
##   section   the heading it is listed under (a SEC_* key)
##   label     translation key of the row
##   help      translation key of what the option does, shown when the row is hovered
##   kind      TOGGLE, CHOICE or SLIDER
##   choices   CHOICE only: [value, text, renderers?] — text is a key or a literal ("4x", "FXAA");
##             renderers, when present, limits THAT value to those rendering methods
##   min/max/step/format   SLIDER only; format picks how the value label reads
##   default   what the game rendered before these options existed: a key missing from an old
##             settings file must not change the picture
##   presets   the value for each of PRESETS, in that order
##   off       the value forced when the option cannot apply (default: first choice / false)
##   renderers the rendering methods the option works on (absent = all)
##   needs     {cap, why}: greyed and off on a machine whose RenderSettings.caps do not have `cap`
##   blocked_by  {key, values, why, force}: greyed while `key` is in `values`; `force` also applies
##             `off` (the stored choice is kept and comes back when the block lifts)
##   client_ini  client.ini debug keys that override this option (they win, the row is greyed)
##   viewport  the root Viewport property it sets as-is (otherwise RenderApplier maps it)
##   environment  true when it lives on the world Environment (applied when one is attached)

const SECTION : String = "video"
## Preset names, cheapest first. Index i of an option's "presets" is the value for PRESETS[i].
const PRESETS : Array[String] = [GpuTier.LOW, GpuTier.MEDIUM, GpuTier.HIGH, GpuTier.ULTRA]
const CUSTOM : String = "custom"
## What each preset name reads as. CUSTOM is shown but never picked: it is where you land.
const PRESET_LABELS : Dictionary = {
	GpuTier.LOW: "%%MENU_GFX_LOW", GpuTier.MEDIUM: "%%MENU_GFX_MEDIUM", GpuTier.HIGH: "%%MENU_GFX_HIGH",
	GpuTier.ULTRA: "%%MENU_GFX_ULTRA", CUSTOM: "%%MENU_GFX_CUSTOM",
}

const TOGGLE : String = "toggle"
const CHOICE : String = "choice"
const SLIDER : String = "slider"

const FORMAT_PERCENT : String = "percent"
const FORMAT_MULTIPLIER : String = "multiplier"
const FORMAT_METERS : String = "meters"

const SEC_AA : String = "%%MENU_GFX_SECTION_AA"
const SEC_SHADOWS : String = "%%MENU_GFX_SECTION_SHADOWS"
const SEC_EFFECTS : String = "%%MENU_GFX_SECTION_EFFECTS"
const SEC_WORLD : String = "%%MENU_GFX_SECTION_WORLD"
const SECTIONS : Array[String] = [SEC_AA, SEC_SHADOWS, SEC_EFFECTS, SEC_WORLD]

const WHY_RENDERER : String = "%%MENU_GFX_WHY_RENDERER"
const WHY_CLIENT_INI : String = "%%MENU_GFX_WHY_CLIENT_INI"

const FORWARD_PLUS : Array[String] = ["forward_plus"]
## RenderingDevice renderers: everything but Compatibility (OpenGL).
const RD_RENDERERS : Array[String] = ["forward_plus", "mobile"]

## atmosphere_quality -> (view steps, light steps) of AtmosphereRenderer's two raymarches. HIGH is
## the 32 x 8 the game always rendered with.
const ATMOSPHERE_STEPS : Array[Vector2i] = [Vector2i(16, 4), Vector2i(24, 6), Vector2i(32, 8), Vector2i(48, 12)]

## The shared wording of a four-step quality ladder, and of "off + that ladder".
const _QUALITY : Array = [[0, "%%MENU_GFX_LOW"], [1, "%%MENU_GFX_MEDIUM"], [2, "%%MENU_GFX_HIGH"], [3, "%%MENU_GFX_ULTRA"]]
const _OFF_QUALITY : Array = [[0, "%%MENU_OFF"], [1, "%%MENU_GFX_LOW"], [2, "%%MENU_GFX_MEDIUM"],
	[3, "%%MENU_GFX_HIGH"], [4, "%%MENU_GFX_ULTRA"]]
const _ATLAS : Array = [[1024, "1024"], [2048, "2048"], [4096, "4096"], [8192, "8192"]]
# Effects that guess from the picture what the rays find.
const _RAYS_DO_IT : Dictionary = {"key": "ray_light", "values": [1, 2], "why": "%%MENU_GFX_WHY_RAY_LIGHT", "force": true}

const OPTIONS : Array[Dictionary] = [
	# ── Anti-aliasing & upscaling ──
	{"key": "upscale_mode", "section": SEC_AA, "label": "%%MENU_GFX_UPSCALER",
		"help": "%%MENU_GFX_HELP_UPSCALE_MODE", "kind": CHOICE,
		"choices": [[Viewport.SCALING_3D_MODE_BILINEAR, "%%MENU_GFX_BILINEAR"],
			[Viewport.SCALING_3D_MODE_FSR, "AMD FSR 1.0", RD_RENDERERS],
			[Viewport.SCALING_3D_MODE_FSR2, "AMD FSR 2.2", FORWARD_PLUS]],
		"default": Viewport.SCALING_3D_MODE_BILINEAR, "viewport": "scaling_3d_mode",
		"presets": [Viewport.SCALING_3D_MODE_FSR, Viewport.SCALING_3D_MODE_BILINEAR,
			Viewport.SCALING_3D_MODE_BILINEAR, Viewport.SCALING_3D_MODE_FSR2]},
	# Capped at 100 %: above it FSR falls back to bilinear, and supersampling is not what it is for.
	{"key": "render_scale", "section": SEC_AA, "label": "%%MENU_GFX_RENDER_SCALE",
		"help": "%%MENU_GFX_HELP_RENDER_SCALE", "kind": SLIDER,
		"min": 0.5, "max": 1.0, "step": 0.05, "format": FORMAT_PERCENT,
		"default": 1.0, "viewport": "scaling_3d_scale", "presets": [0.75, 1.0, 1.0, 1.0]},
	# Stored as sharpness (1 = sharpest) because that is what the slider says; the engine's
	# fsr_sharpness runs the other way, 0 = sharpest .. 2. 0.9 is the engine default 0.2.
	{"key": "fsr_sharpness", "section": SEC_AA, "label": "%%MENU_GFX_FSR_SHARPNESS",
		"help": "%%MENU_GFX_HELP_FSR_SHARPNESS", "kind": SLIDER,
		"min": 0.0, "max": 1.0, "step": 0.05, "format": FORMAT_PERCENT,
		"default": 0.9, "presets": [0.9, 0.9, 0.9, 0.9],
		"blocked_by": {"key": "upscale_mode", "values": [Viewport.SCALING_3D_MODE_BILINEAR],
			"why": "%%MENU_GFX_WHY_NO_FSR", "force": false}},
	# FSR 2.2 anti-aliases on its own: MSAA before it is wasted work, TAA is refused by the engine.
	{"key": "aa_msaa", "section": SEC_AA, "label": "%%MENU_GFX_MSAA",
		"help": "%%MENU_GFX_HELP_AA_MSAA", "kind": CHOICE,
		"choices": [[Viewport.MSAA_DISABLED, "%%MENU_OFF"], [Viewport.MSAA_2X, "2x"], [Viewport.MSAA_4X, "4x"],
			[Viewport.MSAA_8X, "8x"]],
		"default": Viewport.MSAA_DISABLED, "viewport": "msaa_3d", "presets": [0, 0, 0, 0],
		"blocked_by": {"key": "upscale_mode", "values": [Viewport.SCALING_3D_MODE_FSR2],
			"why": "%%MENU_GFX_WHY_FSR2_MSAA", "force": true}},
	{"key": "aa_screen", "section": SEC_AA, "label": "%%MENU_GFX_SCREEN_AA",
		"help": "%%MENU_GFX_HELP_AA_SCREEN", "kind": CHOICE,
		"choices": [[Viewport.SCREEN_SPACE_AA_DISABLED, "%%MENU_OFF"], [Viewport.SCREEN_SPACE_AA_FXAA, "FXAA"],
			[Viewport.SCREEN_SPACE_AA_SMAA, "SMAA", RD_RENDERERS]],
		"default": Viewport.SCREEN_SPACE_AA_DISABLED, "viewport": "screen_space_aa",
		"presets": [Viewport.SCREEN_SPACE_AA_FXAA, Viewport.SCREEN_SPACE_AA_SMAA,
			Viewport.SCREEN_SPACE_AA_DISABLED, Viewport.SCREEN_SPACE_AA_DISABLED]},
	{"key": "aa_taa", "section": SEC_AA, "label": "%%MENU_GFX_TAA",
		"help": "%%MENU_GFX_HELP_AA_TAA", "kind": TOGGLE,
		"default": false, "viewport": "use_taa", "renderers": FORWARD_PLUS, "presets": [false, false, true, false],
		"blocked_by": {"key": "upscale_mode", "values": [Viewport.SCALING_3D_MODE_FSR2],
			"why": "%%MENU_GFX_WHY_FSR2_TAA", "force": true}},
	# ── Shadows ── (the first two predate this table: same keys, same defaults, same signals)
	{"key": "shadows", "section": SEC_SHADOWS, "label": "%%MENU_SHADOWS",
		"help": "%%MENU_GFX_HELP_SHADOWS", "kind": TOGGLE,
		"default": true, "presets": [true, true, true, true]},
	{"key": "shadow_distance", "section": SEC_SHADOWS, "label": "%%MENU_SHADOW_DISTANCE",
		"help": "%%MENU_GFX_HELP_SHADOW_DISTANCE", "kind": SLIDER,
		"min": 50.0, "max": 1000.0, "step": 10.0, "format": FORMAT_METERS,
		"default": 300.0, "presets": [150.0, 250.0, 300.0, 500.0],
		"blocked_by": {"key": "shadows", "values": [false], "why": "%%MENU_GFX_WHY_SHADOWS_OFF", "force": false}},
	{"key": "shadow_sun_res", "section": SEC_SHADOWS, "label": "%%MENU_GFX_SUN_SHADOW_RES",
		"help": "%%MENU_GFX_HELP_SHADOW_SUN_RES", "kind": CHOICE,
		"choices": _ATLAS, "default": 4096, "presets": [2048, 4096, 4096, 8192],
		"blocked_by": {"key": "shadows", "values": [false], "why": "%%MENU_GFX_WHY_SHADOWS_OFF", "force": false}},
	# Lamps and the torch: not gated by the Shadows toggle, which only drives the sun and the moons.
	{"key": "shadow_light_res", "section": SEC_SHADOWS, "label": "%%MENU_GFX_LIGHT_SHADOW_RES",
		"help": "%%MENU_GFX_HELP_SHADOW_LIGHT_RES", "kind": CHOICE,
		"choices": _ATLAS, "default": 4096, "viewport": "positional_shadow_atlas_size",
		"presets": [1024, 2048, 4096, 4096]},
	# One distance for every lamp of the world, whoever placed it (LampShadowBudget reads it): past
	# it a lamp lights and casts nothing. 60 m is what the budget was built with; 0 turns them off.
	{"key": "lamp_shadow_distance", "section": SEC_SHADOWS, "label": "%%MENU_GFX_LAMP_SHADOW_DISTANCE",
		"help": "%%MENU_GFX_HELP_LAMP_SHADOW_DISTANCE", "kind": SLIDER,
		"min": 0.0, "max": 100.0, "step": 5.0, "format": FORMAT_METERS,
		"default": 60.0, "presets": [30.0, 45.0, 60.0, 80.0]},
	{"key": "shadow_filter", "section": SEC_SHADOWS, "label": "%%MENU_GFX_SHADOW_FILTER",
		"help": "%%MENU_GFX_HELP_SHADOW_FILTER", "kind": CHOICE,
		"choices": [[RenderingServer.SHADOW_QUALITY_HARD, "%%MENU_GFX_HARD"],
			[RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, "%%MENU_GFX_VERY_LOW"],
			[RenderingServer.SHADOW_QUALITY_SOFT_LOW, "%%MENU_GFX_LOW"],
			[RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, "%%MENU_GFX_MEDIUM"],
			[RenderingServer.SHADOW_QUALITY_SOFT_HIGH, "%%MENU_GFX_HIGH"],
			[RenderingServer.SHADOW_QUALITY_SOFT_ULTRA, "%%MENU_GFX_ULTRA"]],
		"default": RenderingServer.SHADOW_QUALITY_SOFT_LOW,
		"presets": [RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW,
			RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM, RenderingServer.SHADOW_QUALITY_SOFT_HIGH]},
	# ── Effects ── (no volumetric fog, deliberately: see PlayerSunLight — it flickers black here)
	{"key": "ssao", "section": SEC_EFFECTS, "label": "%%MENU_GFX_SSAO",
		"help": "%%MENU_GFX_HELP_SSAO", "kind": CHOICE, "choices": _OFF_QUALITY,
		"default": 0, "environment": true, "renderers": ["forward_plus", "gl_compatibility"],
		"presets": [0, 0, 2, 3], "blocked_by": _RAYS_DO_IT},
	{"key": "ssil", "section": SEC_EFFECTS, "label": "%%MENU_GFX_SSIL",
		"help": "%%MENU_GFX_HELP_SSIL", "kind": CHOICE, "choices": _OFF_QUALITY,
		"default": 0, "environment": true, "renderers": FORWARD_PLUS, "presets": [0, 0, 0, 2], "blocked_by": _RAYS_DO_IT},
	{"key": "ssr", "section": SEC_EFFECTS, "label": "%%MENU_GFX_SSR",
		"help": "%%MENU_GFX_HELP_SSR", "kind": CHOICE,
		"choices": [[0, "%%MENU_OFF"], [1, "%%MENU_GFX_LOW"], [2, "%%MENU_GFX_MEDIUM"], [3, "%%MENU_GFX_HIGH"]],
		"default": 0, "environment": true, "renderers": FORWARD_PLUS, "presets": [0, 0, 1, 2]},
	# The light that comes from all round found by rays thrown on the graphics card (RayLight). In no preset: it costs milliseconds even
	# on a RTX 3080, and few cards can.
	{"key": "ray_light", "section": SEC_EFFECTS, "label": "%%MENU_GFX_RAY_LIGHT",
		"help": "%%MENU_GFX_HELP_RAY_LIGHT", "kind": CHOICE,
		"choices": [[0, "%%MENU_OFF"], [1, "%%MENU_GFX_LOW"], [2, "%%MENU_GFX_HIGH"]], "default": 0, "renderers": FORWARD_PLUS,
		"needs": {"cap": "ray_query", "why": "%%MENU_GFX_WHY_RAY_QUERY"}, "presets": [0, 0, 0, 0]},
	# Light spreading under the skin. Off in Low and Medium for the RAM it frees, about 3 GiB, not for the frames:
	# see subsurface.gd. What it loses shows in close-ups of a face (creator, mirror), not in the caves. Read once, at
	# boot; the help says a change waits for the next start.
	{"key": "skin_sss", "section": SEC_EFFECTS, "label": "%%MENU_GFX_SKIN_SSS",
		"help": "%%MENU_GFX_HELP_SKIN_SSS", "kind": TOGGLE,
		"default": true, "presets": [false, false, true, true]},
	# The hair of the few nearest heads -- in the character creator, a mirror, someone talked to -- drawn hair by hair
	# (HairPortrait): up to 3 ms of a mid-range GPU for a head that fills the screen, nothing past 3.5 m.
	{"key": "hair_close_up", "section": SEC_EFFECTS, "label": "%%MENU_GFX_HAIR_CLOSE_UP",
		"help": "%%MENU_GFX_HELP_HAIR_CLOSE_UP", "kind": TOGGLE,
		"default": true, "presets": [false, true, true, true]},
	# 2 = bicubic upscale, the engine's desktop default and so what the game always rendered.
	{"key": "glow", "section": SEC_EFFECTS, "label": "%%MENU_GFX_GLOW",
		"help": "%%MENU_GFX_HELP_GLOW", "kind": CHOICE,
		"choices": [[0, "%%MENU_OFF"], [1, "%%MENU_GFX_LOW"], [2, "%%MENU_GFX_HIGH"]],
		"default": 2, "environment": true, "presets": [1, 2, 2, 2]},
	# project.godot sets 4 = 16x on the root viewport; that is the default kept here.
	{"key": "anisotropic", "section": SEC_EFFECTS, "label": "%%MENU_GFX_ANISOTROPIC",
		"help": "%%MENU_GFX_HELP_ANISOTROPIC", "kind": CHOICE,
		"choices": [[Viewport.ANISOTROPY_DISABLED, "%%MENU_OFF"], [Viewport.ANISOTROPY_2X, "2x"],
			[Viewport.ANISOTROPY_4X, "4x"], [Viewport.ANISOTROPY_8X, "8x"], [Viewport.ANISOTROPY_16X, "16x"]],
		"default": Viewport.ANISOTROPY_16X, "viewport": "anisotropic_filtering_level",
		"presets": [Viewport.ANISOTROPY_4X, Viewport.ANISOTROPY_8X, Viewport.ANISOTROPY_16X, Viewport.ANISOTROPY_16X]},
	{"key": "debanding", "section": SEC_EFFECTS, "label": "%%MENU_GFX_DEBANDING",
		"help": "%%MENU_GFX_HELP_DEBANDING", "kind": TOGGLE,
		"default": false, "viewport": "use_debanding", "presets": [false, true, true, true]},
	# The dust the wind blows near the ground, far over the land and in the lamps' beams (WeatherSky,
	# dust_layer.gdshaderinc): a ray march over the whole screen. Low = fewer steps and no lamp beams.
	{"key": "wind_dust", "section": SEC_EFFECTS, "label": "%%MENU_GFX_WIND_DUST",
		"help": "%%MENU_GFX_HELP_WIND_DUST", "kind": CHOICE,
		"choices": [[0, "%%MENU_OFF"], [1, "%%MENU_GFX_LOW"], [2, "%%MENU_GFX_HIGH"]],
		"default": 2, "presets": [0, 1, 2, 2]},
	# ── World quality ──
	{"key": "atmosphere_quality", "section": SEC_WORLD, "label": "%%MENU_GFX_ATMOSPHERE",
		"help": "%%MENU_GFX_HELP_ATMOSPHERE_QUALITY", "kind": CHOICE,
		"choices": _QUALITY, "default": 2, "presets": [0, 1, 2, 3],
		"client_ini": ["debug_atmo_view_steps", "debug_atmo_light_steps"]},
	# planet_surface.gdshader's cost dial: 2 = full hex tiling, 1 = hex albedo and normal without
	# parallax nor tiled roughness (0 = plain). Never 0 here: the hex tiling is what re-orients the
	# ground textures and hides their repetition, so both levels keep it on the colour AND the relief.
	# A 0 stored by an older build cleans to the default.
	{"key": "ground_quality", "section": SEC_WORLD, "label": "%%MENU_GFX_GROUND",
		"help": "%%MENU_GFX_HELP_GROUND_QUALITY", "kind": CHOICE,
		"choices": [[1, "%%MENU_GFX_MEDIUM"], [2, "%%MENU_GFX_HIGH"]],
		"default": 2, "presets": [1, 1, 2, 2], "client_ini": ["debug_hex_quality"]},
	# The camera feeds in a vehicle's cab (RearCamera: the truck's mirrors and reversing camera). Each
	# refresh renders the world again, once per screen, on the CPU as on the GPU: at 20 a second they took a
	# fifth of the frame time, driving through a village on 4 CPU threads (2026-12-22). Half of
	# that in the Low preset; 20 everywhere else.
	{"key": "vehicle_screen_rate", "section": SEC_WORLD, "label": "%%MENU_GFX_VEHICLE_SCREENS",
		"help": "%%MENU_GFX_HELP_VEHICLE_SCREENS", "kind": CHOICE,
		"choices": [[1, "%%MENU_GFX_RATE_1"], [5, "%%MENU_GFX_RATE_5"], [10, "%%MENU_GFX_RATE_10"],
			[20, "%%MENU_GFX_RATE_20"], [30, "%%MENU_GFX_RATE_30"]],
		"default": 20, "presets": [10, 20, 20, 20]},
	# Higher threshold = coarser mesh LODs sooner. 1.0 is the engine default.
	{"key": "mesh_lod", "section": SEC_WORLD, "label": "%%MENU_GFX_MESH_LOD",
		"help": "%%MENU_GFX_HELP_MESH_LOD", "kind": CHOICE,
		"choices": [[4.0, "%%MENU_GFX_LOW"], [2.0, "%%MENU_GFX_MEDIUM"], [1.0, "%%MENU_GFX_HIGH"],
			[0.5, "%%MENU_GFX_ULTRA"]],
		"default": 1.0, "viewport": "mesh_lod_threshold", "presets": [4.0, 2.0, 1.0, 0.5]},
	# The background crowd of a village (VillageCrowd). The most citizens drawn: the nearest ones, so whoever can be
	# bumped into is always seen. 2 draw calls a look however many: what they cost is their triangles and a worker.
	{"key": "crowd_max", "section": SEC_WORLD, "label": "%%MENU_GFX_CROWD_MAX",
		"help": "%%MENU_GFX_HELP_CROWD_MAX", "kind": CHOICE,
		"choices": [[150, "150"], [300, "300"], [600, "600"], [900, "900"], [2000, "2000"], [4000, "4000"], [8000, "8000"],
			[16000, "16000"]],
		"default": 900, "presets": [300, 900, 4000, 16000]},
	# Of those, the nearest ones that are full characters (skeleton, face, strands of hair): the dear ones.
	{"key": "crowd_people", "section": SEC_WORLD, "label": "%%MENU_GFX_CROWD_PEOPLE",
		"help": "%%MENU_GFX_HELP_CROWD_PEOPLE", "kind": CHOICE,
		"choices": [[4, "4"], [8, "8"], [16, "16"], [24, "24"], [40, "40"], [60, "60"]],
		"default": 24, "presets": [8, 16, 24, 40]},
	# Client-side multipliers. They never touch what the server streams or collides with: only how far
	# the client DRAWS what it already has. Terrain: PlanetTerrain's LOD. The other two: DrawRange.
	{"key": "terrain_distance", "section": SEC_WORLD, "label": "%%MENU_GFX_TERRAIN_DISTANCE",
		"help": "%%MENU_GFX_HELP_TERRAIN_DISTANCE", "kind": SLIDER,
		"min": 0.5, "max": 2.0, "step": 0.05, "format": FORMAT_MULTIPLIER,
		"default": 1.0, "presets": [0.6, 0.8, 1.0, 1.5]},
	{"key": "structures_distance", "section": SEC_WORLD, "label": "%%MENU_GFX_STRUCTURES_DISTANCE",
		"help": "%%MENU_GFX_HELP_STRUCTURES_DISTANCE", "kind": SLIDER,
		"min": 0.5, "max": 2.0, "step": 0.05, "format": FORMAT_MULTIPLIER,
		"default": 1.0, "presets": [0.5, 0.75, 1.0, 1.5]},
	{"key": "foliage_distance", "section": SEC_WORLD, "label": "%%MENU_GFX_FOLIAGE_DISTANCE",
		"help": "%%MENU_GFX_HELP_FOLIAGE_DISTANCE", "kind": SLIDER,
		"min": 0.5, "max": 2.0, "step": 0.05, "format": FORMAT_MULTIPLIER,
		"default": 1.0, "presets": [0.5, 0.75, 1.0, 1.5]},
]


## The entry for `key`, or {} for a key this table does not know.
static func find(key: String) -> Dictionary:
	for option in OPTIONS:
		if option["key"] == key:
			return option
	return {}


## The entries listed under one heading, in table order.
static func in_section(section: String) -> Array[Dictionary]:
	var out : Array[Dictionary] = []
	for option in OPTIONS:
		if option["section"] == section:
			out.append(option)
	return out


## The value an option falls back to when it cannot apply.
static func off_value(option: Dictionary) -> Variant:
	if option.has("off"):
		return option["off"]
	match option["kind"]:
		TOGGLE:
			return false
		CHOICE:
			return option["choices"][0][0]
	return option["default"]


## Two option values are the same setting. Floats compare approximately: a value that went through
## a slider and a ConfigFile round trip is not bit-identical to the table's literal.
static func same(a: Variant, b: Variant) -> bool:
	if typeof(a) == TYPE_FLOAT or typeof(b) == TYPE_FLOAT:
		if not (typeof(a) in [TYPE_FLOAT, TYPE_INT] and typeof(b) in [TYPE_FLOAT, TYPE_INT]):
			return false
		return is_equal_approx(float(a), float(b))
	if typeof(a) != typeof(b):
		return false
	return a == b


## How a value of `option` reads: a translation key or a literal ("4x", "x1.50", "500 m"), for the
## caller to pass through tr(). The Graphics page shows the slider numbers with it, the benchmark
## names each step with it.
static func value_text(option: Dictionary, value: Variant) -> String:
	match option["kind"]:
		TOGGLE:
			return "%%MENU_ON" if bool(value) else "%%MENU_OFF"
		CHOICE:
			for choice in option["choices"]:
				if same(choice[0], value):
					return str(choice[1])
			return str(value)
	match option.get("format", ""):
		FORMAT_PERCENT:
			return "%d %%" % roundi(float(value) * 100.0)
		FORMAT_MULTIPLIER:
			return "x%.2f" % float(value)
		FORMAT_METERS:
			return "%d m" % roundi(float(value))
	return str(value)
