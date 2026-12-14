extends WallScreen
## Sandbox's weather on a screen at the front of the cabin, as ARES shows it to the newcomers: a picture of
## each of its phenomena in turn (the dust walls and their dry lightning, the veil, the dust sea seen from
## above, the whirlwinds), its caption under it, and the company's advice scrolling at the bottom. Played on
## this machine only, like the rest of the intro.

## The face (m), its pixels, the distance it is read from (m).
const SIZE_M := Vector2(1.0, 0.56)
const PX := Vector2i(1200, 672)
const RANGE_M := 14.0
const SUBSIDIARY := AresBrand.Subsidiary.SCIENCE
## [picture, caption key], shown SLIDE_S each in turn.
const SLIDES: Array = [
	["res://assets/_universe/ui/intro_weather/weather_dust_wall_lightning.jpg", "%%INTRO_WEATHER_WALL"],
	["res://assets/_universe/ui/intro_weather/weather_dust_wall_above.jpg", "%%INTRO_WEATHER_WALL_ABOVE"],
	["res://assets/_universe/ui/intro_weather/weather_dust_veil.jpg", "%%INTRO_WEATHER_VEIL"],
	["res://assets/_universe/ui/intro_weather/weather_dust_sea.jpg", "%%INTRO_WEATHER_SEA"],
	["res://assets/_universe/ui/intro_weather/weather_dust_devils.jpg", "%%INTRO_WEATHER_DEVILS"],
]
const SLIDE_S := 9.0
## The advice's scroll (px per second, on the screen's pixels).
const TICKER_SPEED_PX := 90.0
const TICKER_KEY := "%%INTRO_WEATHER_TICKER"

var _picture: TextureRect = null
var _caption: Label = null
var _ticker_clip: Control = null
var _ticker: Label = null
var _slide: int = -1
var _slide_age: float = INF


func _ready() -> void:
	var root := build_screen(SIZE_M, PX, RANGE_M)
	if root == null:
		return
	var top: Array = WallScreen.header(root, SUBSIDIARY, "%%INTRO_WEATHER_TITLE", 24, 52.0, 38)
	var column: VBoxContainer = top[0]
	(top[1] as Label).text = "M0001"
	_picture = TextureRect.new()
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_picture.clip_contents = true
	column.add_child(_picture)
	_caption = AresBrand.screen_label("", 28, WallScreen.TEXT)
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.custom_minimum_size = Vector2(0, 76)
	column.add_child(_caption)
	_ticker_clip = Control.new()
	_ticker_clip.clip_contents = true
	_ticker_clip.custom_minimum_size = Vector2(0, 40)
	column.add_child(_ticker_clip)
	_ticker = AresBrand.screen_label(TICKER_KEY, 28, AresBrand.colour(SUBSIDIARY))
	_ticker.autowrap_mode = TextServer.AUTOWRAP_OFF
	_ticker_clip.add_child(_ticker)


## The slides in turn, the advice scrolling: drawn every frame while near (a scroll drawn once a second
## would jump), as the route's countdown is drawn once a second.
func _process(delta: float) -> void:
	super._process(delta)
	if _picture == null:
		return
	_slide_age += delta
	if _slide_age >= SLIDE_S:
		_slide_age = 0.0
		_slide = (_slide + 1) % SLIDES.size()
		_picture.texture = load(String(SLIDES[_slide][0])) as Texture2D
		_caption.text = String(SLIDES[_slide][1])
	var width: float = _ticker.get_minimum_size().x
	_ticker.position.x -= TICKER_SPEED_PX * delta
	if _ticker.position.x < -width:
		_ticker.position.x = _ticker_clip.size.x
	var camera := get_viewport().get_camera_3d()
	var near: bool = camera != null and camera.global_position.distance_to(global_position) < RANGE_M
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if near else SubViewport.UPDATE_DISABLED
