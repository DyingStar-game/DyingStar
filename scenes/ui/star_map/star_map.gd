class_name StarMap
extends CanvasLayer

## The chart named a place for a point of interest being created (see [method begin_poi_place]):
## `place` carries `system`, `scene` and `position` in game units — the shape PlayerLocation
## answers with, and the shape the inventory service stores. The mode stays on until cancelled, so
## a player who missed their click simply clicks again.
signal poi_placed(place: Dictionary)
## The chart's face shows ([param open]) or goes: on every [method open] and [method close]. The layer
## itself never hides — hosted in the DataPad only the face comes and goes — so visibility_changed
## says nothing of it.
signal open_changed(open: bool)

## Chart of the system: every celestial body as a plain coloured sphere, its orbit as a ring, and its
## current spin shown by a tilted axis with a meridian marker. Drawn on its own face (a Control): the
## whole screen on this layer by itself, or the DataPad's NAVIGATION tab once hosted ([method host_in]).
##
## It renders its OWN world (the SubViewport owns a World3D), so none of the real terrain, chunks or
## atmospheres are drawn here — a body is a sphere and nothing else.
##
## ⚠️ It does NOT read the scene tree to know what exists. A celestial body is replicated like any
## other object, so only those in GORC range are in the tree — the first version of this chart showed
## four bodies out of nineteen, all of them SandBox's neighbourhood. The system is therefore read from
## the SCENE FILES, whose orbital elements are enough: an orbit is a pure function of time, so a
## planet's position can be drawn without the planet existing anywhere. The tree is consulted only for
## bodies that have no elements of their own — the moons, which keep a network offset — and those do
## need to be loaded to be placed.

## The system this chart draws. Every body scene in it whose root carries orbit_* elements is one the
## chart can place on its own; [SystemScenes] does the reading.
const SYSTEM: String = "tarsis"

## One unit = one million km. The system is ~16 AU across (2400 units), a planet ~6000 km (0.006).
const UNITS_PER_METRE: float = 1.0e-9
## A body is drawn at its REAL radius times a boost that grows with the camera distance, so the
## relative sizes are always honest — a gas giant really does read as eleven times SandBox — while
## still being visible on a chart 2400 units wide where a planet is 0.006.
## The boost falls back to 1 as you approach, so up close a body is at true scale.
## This replaced a plain floor, which made every body the same size: SandBox, its moons and Tarsis 5
## were all drawn at the floor, so the chart carried no size information at all.
const SIZE_BOOST: float = 0.6
## No body may be drawn wider than this fraction of the SMALLEST orbit in the chart. The cap used to be
## a fraction of the VIEW, which grows without bound as you zoom out: the star reached 296 units while
## Tarsis 1's whole orbit is 8, so it simply swallowed the inner system.
## Tying it to the system instead makes that impossible by construction — bodies are boosted, orbits
## are not, so the only sane bound is the one the orbits set.
## Consequence, and it is the honest one: at system scale several bodies sit AT the cap and look the
## same size. True relative sizes appear as you approach, where the boost falls back to 1 — which is
## how real system charts behave too.
const MAX_BODY_FRACTION: float = 0.35
## Last-resort floor so nothing disappears entirely at extreme zoom-out.
const BODY_MIN_SIZE: float = 0.0005
## Constant gap between a body and its name, as a fraction of the view — the labels are fixed-size on
## screen, so their clearance must be too, or a big body prints its name inside itself.
const LABEL_GAP: float = 0.025
## The star, 0.8213 solar radii (tarsis.json, stars[0].radius_Sun). It has no PlanetData to read.
const STAR_RADIUS_M: float = 5.7141e8
## Points sampled along one revolution when tracing an orbit.
##
## Generous on purpose. A ring is a POLYLINE approximating an ellipse: between two samples the chord
## cuts the corner while the true curve bulges outside it, and the body — which sits on the true curve
## — then appears beside its own orbit. The gap is the sagitta, r·(1−cos(π/N)): at 192 segments that
## is 13 000 km for SandBox, plainly visible once you approach. Now that bodies are drawn at their
## REAL radii, a click frames a gas giant from a few tens of thousands of km and the gap showed
## again at 1024 — hence 4096, which puts it at 29 km, under a pixel at any zoom the chart allows.
## Cost is nothing: the rings are built once when the chart opens, never per frame.
const ORBIT_SEGMENTS: int = 4096
## Points along the meridian arc that marks a body's axis and spin phase.
const MERIDIAN_SEGMENTS: int = 24
## Click tolerance, as a fraction of the distance to the body: at system scale a planet is a couple
## of pixels wide, and a chart you cannot click is not a chart.
const PICK_TOLERANCE: float = 0.012
## How far a body is framed from when the thing you asked for is one of its TOWNS, in multiples of its
## radius.
##
## Deliberately NOT the floor, even though the floor now goes down to a kilometre. Arriving at a village
## from a kilometre up shows the village and nothing else, while where a place sits on its world is half
## of what you came to see. A twentieth of a radius out — three hundred km over a planet — fills the
## screen with ground and still keeps a horizon in it.
const POI_FOCUS_ZOOM: float = 1.05
## How much wider than the screen the ground is drawn, so that turning or framing a town does not
## expose an edge. A quarter, which costs about half a level of detail and buys the whole margin of
## error on a cone cut against the body's centre rather than against what the camera is aimed at.
const VIEW_ANGLE_MARGIN: float = 1.25
## How many tiles standing in for finer ground are built again each time the service delivers.
##
## Small on purpose: a delivery is a handful of tiles, and rebuilding the whole patch for each of them
## would spend the frame budget redoing ground that has not changed. The ones missed come round again
## on the next delivery, and a tile built from its own data stops asking.
const GROUND_RETRY_PER_DELIVERY: int = 6
## What a body's ground is made of where its scene does not say and no zone names one.
##
## The same value PlanetData carries as its own export default. Written out rather than reached for,
## because reaching for it would mean loading a planet's script to read a constant off it, and this
## chart exists to answer questions about planets WITHOUT building any.
const DEFAULT_GROUND_ROCK: String = "corundum_milky"
## Samples along one side of a height tile, from the manifest's tile_res. Used only to say, in the
## readout, how much ground one sample covers — which is the number that means something, where a
## HEALPix level on its own means nothing to anybody.
const RELIEF_TILE_SAMPLES: int = 32
## How much of the ambient survives when a body fills the view, and the apparent size at which it has
## fully stepped back — an apparent radius of this many screen-heights.
##
## A quarter, not nothing: the ambient is still what keeps the night side from being a hole cut in the
## screen, and the chart has no atmosphere or bounce light to take over from it.
const AMBIENT_CLOSE: float = 0.25
const AMBIENT_CLOSE_RATIO: float = 0.35
## How far past [constant StarMapPoiLayer.VISIBLE_RATIO] a body must shrink before it stops being the
## one the chart is looking at.
##
## Without this the election flips frame by frame for a body sitting on the threshold, and every label
## on the screen flickers with it — the body's own name, which is hidden against the elected body, and
## all of its towns, which only exist while it is elected. Measured by the user: it starts at a zoom of
## 0.07 and not before, and 0.085 is exactly where the threshold sits.
const POI_BODY_KEEP: float = 0.75
## How high above a PLACE (a station, a town's extent) the chart settles when it frames one, in metres.
##
## An absolute height, where a town gets a proportional one. Seven km, not the five hundred metres this
## began at (it framed YOU too, then: see PLAYER_FOCUS_ALTITUDE_M). The screen holds about 1.53 times
## the height, so five hundred metres framed 765 m of ground — NARROWER THAN THE VILLAGE it was meant to be showing,
## whose own extent the chart reports as a kilometre. Seven km holds some eleven, which puts a
## settlement in its surroundings, and it is also where the ground is drawn at the finest level Tarsis
## III publishes: 198 m per sample, so the extra height costs no detail at all.
const PLACE_FOCUS_ALTITUDE_M: float = 7000.0
## The height (m) a single MACHINE is shown from (a repair's, focus_machine): close enough to tell it
## from the machine beside it -- some 140 m of ground across the screen.
const MACHINE_FOCUS_ALTITUDE_M: float = 90.0
## How high above YOUR feet "Moi" (and opening the chart) frames you: 150 m, the village's buildings and
## dispensers read one by one (playtest 2026-10-19) -- the chart now goes down to the metre.
const PLAYER_FOCUS_ALTITUDE_M: float = 150.0
## The right stick pushed all the way turns the view like a drag of this many pixels a second.
const STICK_ORBIT_PX_PER_S: float = 600.0
## Two presses of A this close together are the pad's double click (travel to what is selected).
const DOUBLE_PRESS_MS: int = 400
## The chart's CanvasLayer: over the game's panels (OverlayPanel.LAYER) and the settings page.
const LAYER: int = 10
## The info panel's place from the right edge, before any inset (set_right_inset).
const INFO_PANEL_X: float = -360.0
## The Moi / Reset buttons under the search box: their height (px) and their text's size.
const BUTTON_HEIGHT: float = 40.0
const BUTTON_FONT_SIZE: int = 22
## How nearly on a station's vertical the camera must stand to turn about it, as the cosine of the
## angle at the world's centre: two degrees. Going to a station puts the camera on that vertical and
## following keeps it there; this only tells that apart from a station selected from elsewhere.
const STATION_ON_AXIS: float = 0.99939
## How much of the screen's height a group of towns is spread over once opened (_open_poi_cluster).
## Two thirds: wide enough to come apart, with their surroundings still around them.
const CLUSTER_OPEN_FILL: float = 0.66

## SphereMesh is 0.5 in radius, so everything drawn on a body is sized against THAT, not against 1.0.
## Getting this wrong is what turned the spin axes into the long stray lines of the first version.
const MESH_RADIUS: float = 0.5

const STAR_COLOR: Color = Color(1.0, 0.85, 0.4)
const PLANET_COLOR: Color = Color(0.45, 0.72, 1.0)
const MOON_COLOR: Color = Color(0.45, 0.9, 0.5)
## An orbit is drawn in ITS BODY's colour, faded to this alpha — so a green ring is a moon's and a
## blue one a planet's, readable at a glance instead of nineteen identical blue curves.
const ORBIT_ALPHA: float = 0.65
## Floor on a ring's brightest channel. A ring takes its body's HUE — that is what identifies it — but
## not its luminosity: Tarsis I's ember and Tarsis II's dark ochre gave rings so dark that at 40 %
## alpha they simply were not there. Lifting to a common floor keeps every orbit equally legible while
## each stays recognisably its own colour.
const ORBIT_MIN_VALUE: float = 0.85
const AXIS_COLOR: Color = Color(1.0, 1.0, 1.0, 0.55)
const PLAYER_COLOR: Color = Color(1.0, 0.35, 0.35)  # you, deliberately unlike any body
## The POI kind a station is drawn as: its icon and tint come from the same table as the towns'
## (poi_icons.tres, rule orbital_by_type), so a station reads alike on the ground list and in orbit.
const STATION_POI_KIND: String = "orbital station"
## A station, its orbit and its name only appear once the camera is within this many radii of the body
## it orbits: from further out, a 400 km orbit is a halo hugging the planet and the icon sits on it.
const STATION_VISIBLE_RADII: float = 16.0
## Radius of the marker on the ground, as a fraction of the view — about eight tenths of a percent of
## the screen height, ten pixels or so.
##
## It needs its own size because it has no radius: falling back on BODY_MIN_SIZE, which is a floor meant
## to stop a DISTANT body vanishing, drew it a single pixel across as soon as you came close. The stem
## was visible and the marker at its foot was not.
const PLAYER_MARKER: float = 0.0045
## The marker's true size (m): close to the ground it is drawn as big as you are, no smaller -- at two
## metres up, the share of the distance alone drew it nine millimetres across.
const PLAYER_TRUE_SPAN_M: float = 0.6
## Length of the "you" stem, as a fraction of the distance from the camera to the MARKER — so it stays the
## same size on screen whatever the zoom, exactly like the labels. Once a fraction of the view (the
## distance to the body's CENTRE): 376 km of stem over a station 87 km from the camera, which put its tip,
## and your name on it, behind the camera.
const PLAYER_STEM: float = 0.055
## How close to your marker's centre a click or the cursor counts as on it, in pixels. The dot itself is a
## few pixels wide; its name is the other, bigger target (see _player_under).
const PLAYER_PICK_PX: float = 12.0
## How far you must have gone since the chart was closed, as a share of the ground its view spanned, for it
## to reopen on you rather than where it was (see _moved_since_closed).
const MOVED_FRACTION: float = 0.25
## Under this height over the ground (metres) the view turns with the body even with nothing selected,
## as it does for a selected place: from there down, the planet's spin slid the ground out from under you.
const GROUND_FOLLOW_M: float = 6.5e6
## Your marker is drawn after everything else on the chart (see _rebuild): the highest priority there is.
const PLAYER_RENDER_PRIORITY: int = Material.RENDER_PRIORITY_MAX
## Where orbit rings fade out, in view units.
##
## Only ONCE YOU ARE ON A PLANET do the unrelated rings stop being information and start being noise:
## an orbit is tens of units across while the camera sits hundredths of a unit away, so every ring
## crosses the whole screen at a random angle, and each of the 4096 segments being far longer than the
## distance to the subject, the near plane chops them into dashes.
##
## A first pass faded them from 50 units down to 5 and that was far too eager — five to fifty units is
## the range you spend most of your time in, looking at a planet and its neighbours, and the rings went
## out while they were still the whole point of the picture.
## How high the roads and canyons float over the ground once close to it: a share of the gap, and a floor
## in metres (see _refresh_ground).
const LINE_LIFT_PER_GAP: float = 0.02
const LINE_LIFT_MIN_M: float = 0.05
const ORBIT_FADE_FULL: float = 2.0
const ORBIT_FADE_NONE: float = 0.15
## Where the star is DRAWN once it would otherwise fall outside the frustum, as a multiple of the view.
##
## The star is the one thing that must never leave the chart: it is what the whole system is arranged
## around, and losing it while standing on a planet takes away the only fixed reference there is. Since
## it neither moves nor takes light, drawing it nearer and proportionally smaller is exact — the angular
## size, which is all the eye has, is preserved to the pixel.
const STAR_PROXY_VIEWS: float = 8.0
## Smallest the star may ever be drawn, as a RADIUS in fractions of the distance it is drawn at.
##
## 0.0153 of the distance is about 2 % of the screen height, and it exists because the star was changing
## size constantly. Two rules were stacking: every body is inflated with distance (SIZE_BOOST, so the
## system stays visible when it is 2 400 units wide) and falls back to true scale on approach, while the
## proxy above preserves the star's TRUE angular size. Between them it swung from 0.15 % of the screen
## out at system scale to 37 % in the middle range and back to 0.5 % beside a planet.
##
## The star is now simply drawn at its real size, with this as a floor: physical when you are near it,
## a steady mark of the same size everywhere else. It takes no part in the boost, which exists to keep
## bodies findable — and the star never needed help being found.
const STAR_APPARENT: float = 0.0153
## Radius of the ring drawn around the body under the cursor, and around the selected one, as a multiple
## of that body's drawn radius.
const HALO_RADIUS: float = 1.45
const HALO_SEGMENTS: int = 48
## Apparent radius, as a fraction of its own distance, past which a body no longer gets a ring.
##
## The ring exists to point out WHICH of nineteen near-identical specks is meant. A body already
## filling a fifth of the screen is not a speck, and a ring around it is a circle wider than the view —
## which is what it drew: an arc sweeping off all four edges, reading as a stray line rather than as a
## selection.
const HALO_MAX_SHARE: float = 0.12
## Opacity of a body's stalk down to the orbital plane, and the arms of the cross at its foot, as a
## fraction of the view.
##
## The cross marks WHERE on the plane a body stands; it is a tick, not a symbol, and it competes with
## the lattice of crossings already drawn there. Small enough to read as a mark on the floor rather
## than as another object sitting on it.
const STALK_ALPHA: float = 0.40
const STALK_FOOT: float = 0.002
## How far apart two body names must be on screen, in pixels, for both to be printed. Wider than the
## towns' spacing because these names are longer: "SandBox - Tarsis III" beside "Korax - Tarsis III.M1"
## is a single illegible smear at any zoom where both are on screen.
const NAME_CLEAR_X: float = 175.0
const NAME_CLEAR_Y: float = 24.0
## How far above a body its name floats, as a multiple of the body's own drawn radius. 1.25 puts it a
## quarter of a radius clear of the limb, which is enough to read it against space rather than against
## the ground and the towns printed on it.
const NAME_LIFT: float = 1.25
## Keys for the two entries that come from no scene file. Prefixed so they can never collide with a body
## key, which is always a scene basename.
const STAR_KEY: String = "__star__"
const PLAYER_KEY: String = "__player__"
## SandBox's journey since its orbit was set going (StarMapVoyage): the covered stretch of its ring, in
## the brand yellow so it reads over every other curve, and how often the stretch is drawn again (it
## grows 35 km a second, nothing a chart can show frame by frame).
const VOYAGE_COLOR := Color(1.0, 0.729, 0.031)
const VOYAGE_REBUILD_S: float = 10.0
## The departure caption: above its dot, and a little smaller than a body's name.
const VOYAGE_LABEL_PIXEL: float = 0.0004
const VOYAGE_DOT_PIXEL: float = 0.001
const VOYAGE_LABEL_OFFSET := Vector2(0.0, 70.0)
## The starry sky, generated rather than painted. The menu artwork it replaces had to be dimmed to 18%
## before the orbit rings could be read over its nebulae, and it still sat flat behind the view — it was
## a wallpaper. This is the SAME generator the game's own sky uses
## (scenes/_universe/environment/sky.gdshader), so a constellation learnt here is the one overhead, and being a
## function of view DIRECTION the stars stay fixed in space while the chart orbits past them.
const BACKDROP_SHADER := preload("res://assets/shaders/starfield_sky.gdshader")
## The weather over the ground (isobars, wind, highs and lows), while the weather debug option is on.
const WEATHER_LAYER := preload("res://scenes/ui/star_map/star_map_weather.gd")
## Overall star brightness. The sky has to read as deep space without ever reaching the value of an
## orbit ring (see ORBIT_MIN_VALUE), which is what the artwork could not do.
const BACKDROP_BRIGHTNESS: float = 0.85
## What a hovered body's orbit gains: alpha, and a lift toward white.
const HOVER_ALPHA: float = 0.95
const HOVER_LIFT: float = 0.35
## How much of a body's colour survives on its NIGHT side, and how hard the star lights the DAY one.
## These two set the whole balance, and they are the knobs to turn if it reads wrong.
##
## A chart is not a render: identifying a body by its colour matters as much as seeing which way it
## faces. Too dark a night side and the sphere looks bitten into rather than shaded; too weak a day
## side and every body turns to mud, which is what a first pass at 0.13 / 1.6 did — the blue of
## SandBox stopped being blue. Night keeps a good quarter of the colour, day is pushed past 1 so the
## sunward face reads at full saturation instead of only at the single point facing the star.
const NIGHT_LEVEL: float = 0.28
const DAY_ENERGY: float = 1.35

var _viewport: SubViewport
## The chart's face: the 3D view and every panel over it. Hosted, it lives in the DataPad's tab.
## Where the chart's face is built when it enters the tree (null: under the chart itself). The player's chart
## is built in the DataPad's NAVIGATION slot, out of the tree until the tablet first opens: built under the
## chart, then moved there (host_in), it entered and left the tree -- 145 ms of the frame the player appeared
## in (2026-11-28). Set before the chart enters the tree.
var build_in: Control = null
## The flat materials the warm-up compiled (warm_surfaces), kept so their shaders stay.
static var _warm_materials: Array = []
var _surface: Control = null
## The mouse is on the face. Hosted in the DataPad, the face is drawn on the wrist's screen and only
## hears the mouse while the cursor is on that screen: off it, its mouse stays where it last was, and
## the readout went on writing that longitude with the cursor off the chart (playtest 2026-10-15).
var _mouse_on_face: bool = false
var _hosted: bool = false
## The chart reads its keys and the pad (zoom keys, stick, triggers, Tab, key gestures). Off while it is
## shown on a screen in the world -- the truck's (RearCamera.switchable): those are the driver's then,
## and only the mouse events the crosshair pushes into its face reach it.
var keys_live: bool = true
var _world_root: Node3D
var _camera: Camera3D
## The star's light. Held because _rebuild() empties the world and would otherwise destroy it: it is
## built once with the camera, not per rebuild.
var _sunlight: OmniLight3D = null
## The chart's own environment, kept because its ambient is DIMMED on approach — see
## [method _refresh_lighting].
var _env: Environment = null
## How to drive the chart: the play hints of the "star_map" context, on the left, in the chart's own
## layer (the player's panel would be under it). Each line goes once learnt, like everywhere else.
var _hints: PlayHintsPanel
## One entry per body: {sphere, orbit, live, radius_m, spin_hours, tilt_deg}. `orbit` places it when
## it has elements; `live` when it does not (a moon, positioned by the network).
var _bodies: Array[Dictionary] = []
## SandBox's journey (_add_voyage): the measure, the body it follows, and what draws it. Null / -1 when
## the body is not on the chart. The nodes live under _world_root and go with each rebuild.
var _voyage: StarMapVoyage = null
var _voyage_body: int = -1
var _voyage_arc: MeshInstance3D = null
var _voyage_dot: Label3D = null
var _voyage_label: Label3D = null
var _voyage_arc_at: float = -INF
## Where the camera is, what it follows, and how close it may get — plus the rules for all three.
## Split out so those rules can be exercised without a viewport; see [StarMapCamera].
var _cam: StarMapCamera = StarMapCamera.new()
## The distance the camera is DRAWN at this frame, read once at the top of _process.
##
## Distinct from _cam.zoom, which is where it is heading: the two differ while a travel is in flight,
## and every on-screen size here — label clearance, marker stems, the size floor — has to follow what
## is drawn, or it would pop at the end of the move instead of growing with it.
var _view: float = StarMapCamera.DEFAULT_ZOOM
## Where the chart's world origin is put this frame: on whatever the camera is looking at.
##
## The chart spans 2 400 units and you look at 0.007 of one, so a body drawn at its true place sits
## twelve thousand times further from the origin than the thing you are inspecting is wide. Coordinates
## that large are quantised by the time they reach the GPU — and every vertex of an [ImmediateMesh] is
## float32 outright, whatever the engine is built with — so a surface that is slowly turning has its
## markers snapping from one representable position to the next. That reads as a shimmer, and it is the
## same failure the project already names for physics: nothing should sit far from its own origin.
##
## So the whole scene is drawn OFFSET. Everything the eye is on then lives within a hundredth of a unit
## of zero, where float32 resolves to a ten-billionth, and the shimmer has nowhere to come from.
## Positions used for reasoning stay absolute, in "true_pos"; only what is drawn is moved.
var _shift: Vector3 = Vector3.ZERO
var _dragging: bool = false
## Body under the cursor, or -1. Drives the orbit highlight; distinct from _cam.focus, which the camera
## follows and the info panel describes.
var _hover: int = -1
## When A was last pressed on the chart (Time.get_ticks_msec), for the pad's double click.
var _select_at: int = -DOUBLE_PRESS_MS
## B or Escape went down over the chart; it closes when the key comes back up (see _input).
var _close_armed: bool = false
var _info_panel: PanelContainer = null
var _info_text: RichTextLabel = null
## The towns of whichever body is close enough to read. One layer, reused: only ever one body is being
## looked at, and loading nineteen sets of markers to draw one of them would be waste.
var _poi_layer: StarMapPoiLayer = null
## The points of interest of the SERVICE, as the cache holds them. Pushed to the layer, which draws
## them, and read by the search index, which names them — the two must see the same list, so the
## chart owns it rather than each asking the service on its own.
var _service_pois: Array = []
## Index into _poi_layer.entries of the selected point of interest, or -1. Independent of the body
## focus: selecting a town does NOT move the camera, it only changes what the info panel describes.
var _poi_focus: int = -1
## Key of the body whose towns are currently loaded, so that drifting onto another one clears the
## selection that belonged to the previous.
var _poi_key: String = ""
## Placement mode for a point of interest: the next click names a place instead of selecting
## whatever it lands on. Stays on until [method end_poi_place], so a missed click is just a click.
var _placing_poi: bool = false
## The MISSION MARKER the player lays on the ground: {"body", "local"}, the shape a pin takes
## (StarMapPins), empty until the right click's menu has laid one. It is the only thing that answers
## the placement — the click does not, it only confirms what stands.
var _mission_repere: Dictionary = {}
## Its width in metres, 0 = a point. Starts at what the asking form said ([method begin_poi_place])
## and the wheel is what moves it after that; it survives re-laying the marker, since the width is
## about the place being made, not about one spot of it.
var _mission_radius_m: float = 0.0
## The circle drawn under the marker when it has a width. Built lazily, freed with the world on a
## rebuild ([method _rebuild]) and built again with the next marker.
var _mission_ring: MeshInstance3D = null
## The marker's own line over the bottom of the chart: its width, and what the wheel and the click
## do about it. Visible exactly while a marker stands.
var _mission_notice: Label = null
## When a message with a deadline stops being true, in ticks. Zero when the chart has nothing to say.
var _notice_until_ms: int = 0
## The relief of the body being looked at — its tiles, their levels, their life cycle. ONE object,
## where there were seventeen fields and ten functions here.
##
## That dispersal is what produced the feedback loop the sondes caught: three independent counters, a
## drift test and a staleness test, none of which owned the question "what should be on screen". The
## ground owns it now, and this file only tells it where the camera is.
var _ground: StarMapGround = null
## The METRES frame: a child of the body's sphere scaled from metres to its MESH_RADIUS units, where what
## is placed in metres on the planet (the MapMarkers) is hung. And the one reading of the ground the
## camera stops on: the chart's tiles as DRAWN, so a two-metre floor never stands below a facet.
var _metres: Node3D = null
var _marker_hover: int = -1  # the MapMarker the pointer is on (StarMapMarkers.pick), -1 for none
var _markers: StarMapMarkers = null  # under _metres: what carries a MapMarker (buildings, dispensers, vehicles)
var _drawn: DrawnGround = null
## The guard measured this frame, for the direction it was measured in: asked a dozen times a frame, and
## each answer is a ray cast on the drawn ground.
var _guard_memo: Array = [-1, Vector3.ZERO, 0.0, -1]  # frame, direction, guard, body
## The ways drawn over that ground. Its own node, with its own file handle, so the ground knows nothing
## about roads and the roads know nothing about how a tile is built.
var _roads: StarMapRoads = null
## The canyons, drawn the same way from the heights where the ground is too coarse to carry them.
var _canyons: StarMapCanyons = null
## The weather over that ground (star_map_weather.gd), drawn only while the weather debug option is on.
var _weather: WEATHER_LAYER = null
## And what asks the service for the ground neither of them has yet. Not a node: it owns a worker
## thread and a queue, nothing in the scene.
var _stream: StarMapStream = StarMapStream.new()
## What the ground of that body is made of, tile by tile. Also not a node.
var _zones: StarMapZones = null
## Which body the ground currently belongs to, so its sphere can be given its mesh back when it stops.
## An index into _bodies, and so only good until the next [method _rebuild]: _ground_key is what the
## ground really belongs to, and this is resolved again from it after every rebuild.
var _ground_body: int = -1
## The body the ground was built for, by key. What survives closing the chart: the index does not.
var _ground_key: String = ""

## Point of interest under the cursor, or -1 — the same relationship to _poi_focus that _hover has to
## the body focus.
var _poi_hover: int = -1
## Group of points of interest under the cursor, named by its first member, or -1. A group is not a
## place: it cannot be selected, only opened (see _open_poi_cluster).
var _poi_cluster_hover: int = -1
## The ring drawn around the hovered and the selected body. One mesh for both: it is rebuilt every
## frame anyway, and a chart with two nodes for two circles is two nodes too many.
var _halo: MeshInstance3D = null
var _scale: StarMapScale = null
## The body big enough on screen to hide things behind it, or -1. One body at a time: you are only ever
## close to one, and only that one can occlude anything.
var _blocker: int = -1
## Where the followed place pointed last frame, in the drawn frame; ZERO when nothing is followed.
## Kept so the camera can be carried by the DIFFERENCE rather than aimed afresh — see
## [method StarMapCamera.turn_by].
var _follow_dir: Vector3 = Vector3.ZERO
## WHICH place that was. Without it the difference is taken between two different towns, and the
## camera swings by the angle between them.
var _follow_id: String = ""
## The watched body's turn last frame, while the view rides the ground under it (see
## [method _follow_ground]); [member _spin_body] is -1 while it does not.
var _ground_spin: Basis = Basis.IDENTITY
var _spin_body: int = -1
## The orbital plane, drawn as a grid, and the stalks that tie each body down to it.
var _grid: EclipticGrid = null
var _stalks: MeshInstance3D = null
var _search: LineEdit = null
## The mouse's press, drag and click, and the context menu (StarMapGestures). Built with the face.
var _gestures: StarMapGestures = null
var _pins: StarMapPins = null
var _results: VBoxContainer = null
## Everything that can be reached by typing: the bodies, and every point of interest in the system.
## Built once per open — all nineteen point files together weigh eight kilobytes, so there is nothing
## to gain by loading them lazily and a body's towns would otherwise be unfindable until you were
## already looking at it, which is precisely when you no longer need to search.
var _search_index: Array[Dictionary] = []
## The body whose position is drawn as "you". Set by PlayerClient at build time; null on a chart
## opened without a player (none today, but the chart does not depend on one).
var _player: Node3D = null
## Index of the "you" entry in _bodies, and the line drawn from it down to the centre of whatever
## body you are standing on. -1 / null when there is no player.
var _player_index: int = -1
var _player_ray: MeshInstance3D = null
## Which way you look in the game, drawn from your marker (see StarMapViewCone).
var _view_cone: StarMapViewCone = null
## Longitude, latitude and height of the ground under the cursor, beside it, close to a body.
var _cursor_readout: StarMapCursorReadout = null
## False until the chart is first opened: that first opening lands on you (see _open_on_player).
var _opened_before: bool = false
## Whether the bodies have been placed and turned (_dress_bodies) since they were last built (_rebuild):
## until then each sphere stands at the origin, unturned, and a place framed through it is framed wrong.
var _dressed: bool = false
## Where you were when the chart was last closed: the body you belonged to (null in open space) and your
## place in its own frame, in metres. Reopening after you have travelled comes back to you (see open).
var _left_body: Planet = null
var _left_at: Vector3 = Vector3.ZERO
## ...and how much ground the view then spanned: the camera's height above it, in units (see
## _moved_since_closed). The distance to the body's CENTRE would have made a 1 600 km walk look like nothing.
var _left_span: float = 0.0
## Live planets by key, for this frame only (see _live_planet). Cleared at the top of _process.
var _live_cache: Dictionary = {}
## How far the outermost orbit reaches, in units. The far plane must clear it whatever the zoom, or
## approaching one body hides every other — the chart is 2400 units wide and the camera may sit one
## unit from its target.
var _system_radius: float = 100.0
## Absolute ceiling on a drawn radius, in units: MAX_BODY_FRACTION of the smallest orbit found at
## rebuild. Computed once because the orbits do not change while the chart is open.
var _max_body_units: float = 1.0


func _ready() -> void:
	layer = LAYER
	if _surface == null:
		_build_ui(build_in)
	_offer_play_hints()


## The chart's keys, for its own hints panel (_hints) while it is open. Select carries "twice: go
## there"; the zoom lists the wheel's steps and the held keys or triggers, whichever the device has.
func _offer_play_hints() -> void:
	PlayHints.provide(self, &"star_map", [
		PlayHints.row(&"star_map_select", "%%HINT_MAP_SELECT"),
		PlayHints.row([&"star_map_zoom_step_in", &"star_map_zoom_step_out", &"star_map_zoom_in",
				&"star_map_zoom_out"], "%%HINT_MAP_ZOOM"),
		PlayHints.row([&"star_map_orbit", &"star_map_orbit_left", &"star_map_orbit_right",
				&"star_map_orbit_up", &"star_map_orbit_down"], "%%HINT_MAP_TURN"),
		PlayHints.row(&"star_map_menu", "%%HINT_MAP_MENU"),
		PlayHints.row(&"star_map_tilt", "%%HINT_MAP_TILT"),
		PlayHints.row(&"star_map_search", "%%HINT_MAP_SEARCH"),
		PlayHints.row(&"star_map_reset", "%%HINT_MAP_RESET"),
		PlayHints.row(&"star_map", "%%HINT_MAP_CLOSE"),
	], func() -> bool: return is_open() and keys_live, 50)  # on the cab screen its keys are not live: no help


## Tell the chart which body is the local player, so it can show where you are.
func setup(player: Node3D) -> void:
	_player = player


func open() -> void:
	_rebuild()
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_surface.show()
	if not _opened_before or _moved_since_closed():
		_opened_before = true
		_open_on_player()
	open_changed.emit(true)


## Have you travelled since the chart was closed — to another body, or further than a quarter of the ground
## the view then spanned (_left_span, the camera's height above it)? Measured in your body's OWN frame: in
## the system's, standing still still covers 33 km a second with the planet. A walk leaves the view alone; a
## teleport, a flight, a station's orbit bring it back to you.
func _moved_since_closed() -> bool:
	if not is_instance_valid(_player):
		return false
	var body: Planet = Planet.of(_player)
	var same_body: bool = (body == null and _left_body == null) \
			or (body != null and is_instance_valid(_left_body) and body == _left_body)
	if not same_body:
		return true
	var moved_units: float = _place_in(body).distance_to(_left_at) * UNITS_PER_METRE
	return moved_units > _left_span * MOVED_FRACTION


## Your place in [param body]'s own frame, in metres; in the world when there is no body (open space).
func _place_in(body: Planet) -> Vector3:
	if body == null:
		return _player.global_position
	return body.to_local(_player.global_position)


## The FIRST opening lands on you, as if Moi had been pressed, and so does any opening after you have
## TRAVELLED (_moved_since_closed); otherwise the chart is found where it was left, which is worth keeping.
## A first look at the whole system says nothing about where you are in it, and Moi was not an obvious
## thing to click (DDurieux); a view of where you USED to be is no better.
##
## Flown to from wherever the chart stood — the whole system, the first time — with its usual short travel:
## the move itself shows where you are. One refresh first, because framing reads where the bodies ARE and how they are
## turned, and right after a rebuild nothing has been tracked yet — framing then aims at the origin, inside
## the star.
func _open_on_player() -> void:
	if _player_index < 0:
		return
	_process(0.0)
	_on_me_pressed()


func close() -> void:
	_dragging = false
	if _gestures != null:
		_gestures.reset()
	_marker_hover = -1
	if _pins != null:
		_pins.clear_pin()
	# The marker goes with the chart, like the pin it borrows: its index into _bodies means nothing
	# after the rebuild the next open() runs. The mode stays armed — the form is still waiting — and
	# the marker is laid again if the player means to.
	_clear_mission_repere()
	_close_armed = false  # closed by F2 with B half down: the next opening must not close on its release
	_clear_search()
	if is_instance_valid(_player):
		_left_body = Planet.of(_player)
		_left_at = _place_in(_left_body)
		_left_span = _gap()
	# The ground is KEPT. Dropping it here threw away every tile, both pack handles and the tile service
	# with its queue, so each F2 paid for the whole view again — a few hundred tiles rebuilt, a network
	# round trip for a version that had not changed — to redraw exactly what was on screen a second ago.
	# It is parked at the next rebuild and picked up again by key; see [method _park_ground]. Builds
	# still in flight are harmless: a worker writes into its own slot and nothing else.
	_surface.hide()
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	open_changed.emit(false)


## The chart's copies of the bodies that are not loaded read their streamed modifiers — their mountains —
## for as long as the chart is in the tree, and only then (StarMapTiles.stream_modifiers).
func _enter_tree() -> void:
	StarMapTiles.stream_modifiers = true


func _exit_tree() -> void:
	# The one place the ground's life really ends with the chart: its tile service owns a thread.
	_drop_ground()
	StarMapTiles.stream_modifiers = false


func is_open() -> bool:
	return _surface != null and _surface.is_visible_in_tree()


## The canvas layer the chart's face is drawn on: its host's (the DataPad's) once hosted, else its own.
## What goes over the open chart goes over THAT one.
func drawn_layer() -> int:
	var on: CanvasLayer = _surface.get_canvas_layer_node() \
			if _surface != null and _surface.is_inside_tree() else null
	return on.layer if on != null else layer


## Put the chart's face in [param slot] — the DataPad's NAVIGATION tab: the chart then draws in that
## rectangle, under the tab, and leaves Escape to its host (the tab is the host's to leave). Without a
## host the face fills this layer, the whole screen. The face is hidden until [method open].
func host_in(slot: Control) -> void:
	if _surface == null:
		_build_ui(slot)
	elif _surface.get_parent() != slot:
		_surface.get_parent().remove_child(_surface)
		slot.add_child(_surface)
	_surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hosted = true
	# The service's POIs belong to the player, so they arrive AFTER the chart is built: on open, and
	# again whenever a POI is created, edited or deleted. Answering `changed` rather than polling is
	# the same contract the services terminal keeps.
	# Once: the chart is hosted again each time the DataPad shows its tab, and a second connect logs an error.
	if not open_changed.is_connected(_on_open_changed):
		open_changed.connect(_on_open_changed)
	if not PlayerServices.changed.is_connected(_on_services_changed):
		PlayerServices.changed.connect(_on_services_changed)


## Something the player owns changed in a service: its points of interest, or its missions (which name points).
func _on_services_changed(area: String) -> void:
	if area == "missions":
		# A mission was taken, turned in, given up: which points are live contracts changed, and the
		# zone of an inspection that is over goes (it stayed on the chart, playtest 2026-11-11).
		MissionSites.refresh()  # not awaited: the zones are drawn again when the answer comes
		await MissionPoiCache.refresh_accepted()
		if is_instance_valid(self) and is_open():
			_push_service_pois()
		return
	if area != "pois":
		return
	# A mutation happened, so the cache is REBUILT rather than re-read: ensure_loaded answers
	# "already loaded" and would keep the list the mutation just made wrong. It is refreshed even
	# while the chart is closed, or the next opening would show what the player used to own.
	await MissionPoiCache.refresh()
	if is_instance_valid(self) and is_open():
		_push_service_pois()


## The chart is up: it now needs the player's points of interest, which is an await. The layer marks
## itself dirty from the answer, so the list is drawn on the next frame and nothing about the open
## waits on a round trip.
func _on_open_changed(open: bool) -> void:
	if open:
		MissionSites.refresh()  # not awaited: the zones are drawn when the answer comes
		var ok: bool = await MissionPoiCache.ensure_loaded()
		if ok and is_instance_valid(self):
			_push_service_pois()


## Hand the cache's list to the layer, which draws it, and to the search index, which names it.
##
## The cache is the picker's own list, so the chart shows exactly what the mission builder can point
## at — that is the point of the merge. An unanswered fetch leaves whatever the chart already had:
## "the service is down" must not empty a chart that was already showing the player's POIs.
func _push_service_pois() -> void:
	_service_pois = MissionPoiCache.entries().duplicate()
	if _poi_layer != null:
		_poi_layer.set_service_pois(_service_pois)
	_build_search_index()


## The view as data, for another viewer to see the same (the cab screen shared by everyone aboard,
## VehicleChartView): the camera (StarMapCamera.snapshot), and what is watched and selected by KEY --
## two charts list the same bodies, but nothing promises the same order.
func view_state() -> Dictionary:
	var view: Dictionary = _cam.snapshot()
	view["watch"] = _key_at(_cam.anchor_body)
	view["select"] = _cam.focus_key
	view["poi"] = _poi_focus
	return view


## Show [param view] (view_state of another chart) as it is: watched and selected bodies found by key,
## the camera put there at once. What this chart does not know (another body list) is left alone.
func show_view(view: Dictionary) -> void:
	var watched: int = _index_of_key(str(view.get("watch", "")))
	if watched >= 0:
		_cam.anchor_body = watched
	var selected: String = str(view.get("select", ""))
	if selected != _cam.focus_key:
		_select(_index_of_key(selected) if selected != "" else -1)
	_poi_focus = int(view.get("poi", _poi_focus))
	_cam.restore(view)


func _key_at(index: int) -> String:
	return str(_bodies[index]["key"]) if index >= 0 and index < _bodies.size() else ""


func _index_of_key(key: String) -> int:
	if key == "":
		return -1
	for i: int in _bodies.size():
		if str(_bodies[i]["key"]) == key:
			return i
	return -1


## Is the player typing into the chart's search box?
##
## Public because it is a CONTRACT, not a detail: anything reading the keyboard by polling rather than
## by consuming events has to ask first. Inside this screen that is the zoom keys; the same question is
## what the in-world consoles answer for the game's own polled inputs.
func is_typing() -> bool:
	return is_instance_valid(_search) and _search.has_focus()


## The mission marker's wheel: how much wider or narrower one notch makes it, the zoom's own ratio so
## the wheel feels like the wheel it is.
const MISSION_RADIUS_STEP: float = 1.15
## What the first notch asks for when the marker is still a point — a metre is a dot on a planet, ten
## is the doorstep you can see. Also the held keys' first notch, for the same reason.
const MISSION_RADIUS_START_M: float = 10.0
## What the service accepts either side of a zone (see MissionPlacePicker): a radius out of these
## bounds is refused on arrival, so it is refused on the map too, where refusing is cheaper.
const MISSION_RADIUS_MIN_M: float = 1.0
const MISSION_RADIUS_MAX_M: float = 1000000.0
## The circle's segments, and its colour: a LINE, so it says how wide without painting the ground it
## is measuring. Half-see-through on purpose — it marks a width, not a wall.
const MISSION_RING_SEGMENTS: int = 96
const MISSION_RING_TINT: Color = Color(1.0, 0.85, 0.45, 0.6)
## The marker's line: clear of the bottom edge (the scale lives bottom left, this is centred), and
## big enough to read without looking for it.
const MISSION_NOTICE_OFFSET_Y: float = 96.0
const MISSION_NOTICE_FONT: int = 17
const MISSION_NOTICE_TINT: Color = Color(1.0, 0.87, 0.6, 1.0)
## How long a message the chart says of its own accord stays on the line. Long enough to be read at
## a glance, short enough that the chart is quiet again before the player looks away.
const NOTICE_SECONDS: float = 3.2


## The chart now answers "where" with a MISSION MARKER the player lays on the ground: the right
## click's menu offers it, the wheel gives it its width ([param radius_m] metres, 0 = a point), and
## [signal poi_placed] fires on the click that confirms it. The mode stays on until
## [method end_poi_place]. A player placing a point of interest misses the first time; making them
## re-arm for every attempt would be the interface asking them to be perfect.
func begin_poi_place(radius_m: float = 0.0) -> void:
	_placing_poi = true
	_mission_radius_m = clampf(radius_m, 0.0, MISSION_RADIUS_MAX_M)
	_clear_mission_repere()


func end_poi_place() -> void:
	_placing_poi = false
	_clear_mission_repere()


func is_placing_poi() -> bool:
	return _placing_poi


## Lay the mission marker at [param point] ({"body", "local"}, the shape _point_under answers with).
## Asked by the context menu only: a marker means nothing unless the chart is armed for a place, and
## laying one twice simply moves it — the wheel's width stays, since it belongs to the place being
## made rather than to the first spot pointed at.
func _set_mission_repere(point: Dictionary) -> void:
	if not _placing_poi or point.is_empty():
		return
	_mission_repere = point.duplicate()
	_mission_notice_refresh()


## The marker is gone: no marker, no circle, no line about it. What it does NOT do is take back the
## chart's cross — the marker borrowed the pin's cross while it stood (_refresh_mission_repere), and a
## confirmed marker leaves the cross behind on the very spot the answer names.
func _clear_mission_repere() -> void:
	_mission_repere = {}
	_set_mission_ring_shown(false)
	_mission_notice_refresh()


func _has_mission_repere() -> bool:
	return not _mission_repere.is_empty()


## One moment of the wheel, or one frame of a held key, towards a wider zone: [param up] says which
## way, [param factor] how far (>1; the shrink passes its inverse). Answers whether the gesture was
## taken by the MARKER — while a marker stands the wheel has one answer, and it is its width; while
## it does not, the wheel keeps the answer it always had (the view).
func _mission_radius_step(up: bool, factor: float) -> bool:
	if _mission_repere.is_empty():
		return false
	_mission_radius_m = mission_radius_after(_mission_radius_m, up, factor)
	_mission_notice_refresh()
	return true


## The radius one step leaves behind. Static and pure: the marker's size rule is exercised without a
## chart, a viewport or a planet (test_star_map_mission_repere).
##
## A point (0) GROWS to [constant MISSION_RADIUS_START_M] rather than to a metre — the first notch
## must land on something the eye can see — and shrinks back to a point rather than to a fraction of
## one. Everywhere in between, one ratio at every size: the wheel means the same thing over a doorstep
## and over a province, which is the same reasoning as the camera's own zoom.
static func mission_radius_after(radius_m: float, up: bool, factor: float) -> float:
	if radius_m <= 0.0:
		return MISSION_RADIUS_START_M if up else 0.0
	var next: float = radius_m * (factor if up else 1.0 / factor)
	if next < MISSION_RADIUS_MIN_M:
		return 0.0  # under a metre reads as the point it came from
	return minf(next, MISSION_RADIUS_MAX_M)


## The mission marker, as the services store a place (see [PlayerLocation]): the body it stands on,
## and the offset that reaches its surface, in game units, measured FROM THAT BODY.
##
## From the marker, not from a ray: the ray's answer was taken when the menu opened, and the chart's
## own positions are rewritten from the Kepler elements every tick — an absolute triple would record
## a point the body has already left. Every POI in the game answers in this frame (the form's « Here »,
## the server's own place), so one rule covers them all.
##
## `radiusM` rides along: the width the wheel gave the marker, rounded to the metre the service
## counts in. 0 is a point, and it is sent as 0 — the marker was made with a width, and saying so is
## the honest answer even when the width is none.
func _mission_place() -> Dictionary:
	if _mission_repere.is_empty():
		return {}
	var body := int(_mission_repere["body"])
	if body < 0 or body >= _bodies.size() or not is_instance_valid(_bodies[body]["sphere"]):
		return {}  # the body it stood on is gone: no index survives a rebuild (close clears first)
	var entry: Dictionary = _bodies[body]
	var sphere: MeshInstance3D = entry["sphere"]
	var basis := sphere.basis.orthonormalized()
	var up: Vector3 = basis * (_mission_repere["local"] as Vector3)
	var centre: Vector3 = entry["true_pos"]
	# On the GROUND, not on the reference sphere: the relief is exaggerated, and a marker pinned to the
	# mean sphere would stand where the mountains are a hundred km below it.
	var surface: Vector3 = centre + up * (sphere.scale.x * MESH_RADIUS * _surface_at(body, up))
	return {
		"system": SystemScenes.system_of(str(entry["key"])),
		"scene": str(entry["key"]),
		"position": body_local_offset(basis, surface - centre) / UNITS_PER_METRE,
		"radiusM": roundi(_mission_radius_m),
	}


## The offset from a body's centre, in the BODY's own frame.
##
## The chart draws a body turned on its axis and tipped over (see [method _spin_basis]), so the
## direction it draws is the body's own direction turned into the universe. Every place in the game,
## on the other hand, is the body's own: the client's [method PlayerLocation.presence_of] and the
## server's [method GameServer.mission_place_of] both answer `planet.to_local(...)`, and the service
## compares a POI with a player state in that frame.
##
## So the offset has to be turned back before it is handed over. Without it, the two frames differ by
## the body's own rotation — up to the whole radius, thousands of kilometres — and a POI laid on the
## chart was that far from the player who laid it: no radius ever matched it, and every mission
## pointed at a place nobody could stand on.
##
## Pure and static so the rule can be pinned without a chart, a planet or a viewport.
static func body_local_offset(basis: Basis, offset: Vector3) -> Vector3:
	return basis.orthonormalized().inverse() * offset


## The marker on the ground: the cross standing on it (the chart's own pin, borrowed while the marker
## is the question) and the circle that says how wide it is. Runs once a frame, after the bodies are
## dressed — their bases are final only then — and before the pins are drawn, which is what it hands
## the point to.
func _refresh_mission_repere() -> void:
	if _mission_repere.is_empty():
		_set_mission_ring_shown(false)
		return
	var body := int(_mission_repere["body"])
	if body < 0 or body >= _bodies.size() or not is_instance_valid(_bodies[body]["sphere"]):
		_clear_mission_repere()  # a rebuild took the body from under it: an index is not a place
		return
	_pins.pin = _mission_repere  # a drag clears the pin; the marker is what the chart is asking about
	var units: float = _mission_radius_m * UNITS_PER_METRE
	if units <= 0.0:
		_set_mission_ring_shown(false)  # a point is the cross the pin already draws
		return
	_ensure_mission_ring()
	var sphere: MeshInstance3D = _bodies[body]["sphere"]
	var up: Vector3 = sphere.basis.orthonormalized() * (_mission_repere["local"] as Vector3)
	var ground: Vector3 = sphere.position + up * (sphere.scale.x * MESH_RADIUS * _surface_at(body, up))
	# Laid on the tangent plane at the spot, scaled to metres: the circle of ground the zone covers,
	# drawn where the marker is rather than where the body's centre is — they part company by the
	# whole radius the moment the marker leaves the equator of the drawn sphere.
	_mission_ring.transform = Transform3D(
			Basis(Quaternion(Vector3.UP, up)).scaled(Vector3.ONE * units), ground)
	_mission_ring.visible = true


## The circle, built the first time the marker has a width and kept until the world is rebuilt. A
## LINE, not a disc: the circle answers "how wide", and a filled disc would paint over the ground it
## is measuring.
func _ensure_mission_ring() -> void:
	if _mission_ring != null and is_instance_valid(_mission_ring):
		return
	_mission_ring = MeshInstance3D.new()
	var circle := PackedVector3Array()
	for i: int in range(MISSION_RING_SEGMENTS + 1):
		var angle: float = TAU * float(i) / float(MISSION_RING_SEGMENTS)
		circle.append(Vector3(cos(angle), 0.0, sin(angle)))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = circle
	var ring := ArrayMesh.new()
	ring.add_surface_from_arrays(Mesh.PRIMITIVE_LINE_STRIP, arrays)
	_mission_ring.mesh = ring
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = MISSION_RING_TINT
	# No depth test, as every badge on this chart: the chart has no depth buffer worth the name at
	# these distances (near and far sit seven orders of magnitude apart), and a circle lying on a
	# sphere would z-fight with it at every zoom.
	material.no_depth_test = true
	_mission_ring.material_override = material
	_mission_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world_root.add_child(_mission_ring)


func _set_mission_ring_shown(shown: bool) -> void:
	if _mission_ring != null and is_instance_valid(_mission_ring):
		_mission_ring.visible = shown


## The marker's own line: what its width is, and what the wheel and the click do about it. Built the
## first time there is something to say, hidden the moment there is not — a sentence that never goes
## away stops being an answer and becomes furniture.
##
## A message with a DEADLINE (see [method notice]) speaks first and is not interrupted: the marker
## is gone by the time the news of its creation arrives, and the news is the more useful of the two.
func _mission_notice_refresh() -> void:
	if _notice_until_ms > Time.get_ticks_msec():
		return
	var wanted: bool = not _mission_repere.is_empty() and _placing_poi
	if not wanted:
		if _mission_notice != null:
			_mission_notice.visible = false
		return
	_mission_notice_show(_mission_notice_text())


## Say [param text] at the bottom of the chart, for [param seconds].
##
## The chart's way of answering something that happened away from it: a point created, a service that
## said no. It has a deadline, because a chart that keeps talking is a chart that never answers.
func notice(text: String, seconds: float = NOTICE_SECONDS) -> void:
	_notice_until_ms = Time.get_ticks_msec() + int(seconds * 1000.0)
	_mission_notice_show(text)


## Put [param text] on the chart's line, making the label the first time it is needed.
func _mission_notice_show(text: String) -> void:
	if _mission_notice == null:
		_mission_notice = Label.new()
		_mission_notice.anchor_left = 0.5
		_mission_notice.anchor_right = 0.5
		_mission_notice.anchor_top = 1.0
		_mission_notice.anchor_bottom = 1.0
		_mission_notice.offset_left = -420.0
		_mission_notice.offset_right = 420.0
		_mission_notice.offset_top = -MISSION_NOTICE_OFFSET_Y
		_mission_notice.offset_bottom = -MISSION_NOTICE_OFFSET_Y + MISSION_NOTICE_FONT * 2.0
		_mission_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_mission_notice.add_theme_font_size_override("font_size", MISSION_NOTICE_FONT)
		_mission_notice.add_theme_color_override("font_color", MISSION_NOTICE_TINT)
		_mission_notice.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
		_mission_notice.add_theme_constant_override("outline_size", 8)
		_mission_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_surface.add_child(_mission_notice)
	_mission_notice.text = text
	_mission_notice.visible = true


func _mission_notice_text() -> String:
	var width: String = tr("%%HUD_MAP_MISSION_POINT") if _mission_radius_m <= 0.0 \
			else tr("%%HUD_MAP_MISSION_RADIUS") % Globals.format_thousands(_mission_radius_m)
	return tr("%%HUD_MAP_MISSION_HINT") % width


## Builds the chart's face under [param host] (the chart itself when null).
func _build_ui(host: Node = null) -> void:
	# sm:* (debug_perf): the parts of the face's build, 66 ms as the player appeared (2026-11-28).
	var tok: int = ClientPerf.scope_begin()
	# The face STOPS the mouse: hosted in the DataPad, a click or a drag that fell through would be the
	# tablet's panel's, never reaching the chart. What it stops it turns into the chart's gestures
	# (_on_surface_input), in its own pixels, which are the pixels its camera unprojects into.
	_surface = Control.new()
	_surface.set_anchors_preset(Control.PRESET_FULL_RECT)
	_surface.mouse_filter = Control.MOUSE_FILTER_STOP
	_surface.gui_input.connect(_on_surface_input)
	_surface.mouse_entered.connect(func() -> void: _mouse_on_face = true)
	_surface.mouse_exited.connect(func() -> void: _mouse_on_face = false)
	_surface.visible = false
	(host if host != null else self).add_child(_surface)

	var container := SubViewportContainer.new()
	container.stretch = true
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Must not eat the mouse, or the SubViewport swallows the events the face turns into gestures.
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_surface.add_child(container)

	_viewport = SubViewport.new()
	# Its OWN world: the real planets, chunks and atmospheres are not in it.
	_viewport.own_world_3d = true
	_viewport.transparent_bg = false  # it paints its own sky now
	# Only while the chart is open: it is a whole 3D world with its own sky, and it used to render
	# every frame from the start of the game, hidden or not. open() / close() switch it.
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	container.add_child(_viewport)

	_world_root = Node3D.new()
	_viewport.add_child(_world_root)

	_camera = Camera3D.new()
	# Set rather than inherited: several distances are derived from it. See StarMapCamera.FOV_DEGREES.
	_camera.fov = StarMapCamera.FOV_DEGREES
	_camera.near = 0.05
	_camera.far = 100000.0
	# Space is black. Without an Environment the viewport clears to the editor's default grey, which
	# is what made the first version look like a diagram on cardboard.
	# The stars come from a real Sky rather than a quad behind the viewport: the renderer already knows
	# which way the camera points, so they sit in SPACE for free — orbiting the view sweeps past them
	# instead of dragging them along — and it is the same generator the game's night sky uses.
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky_material := ShaderMaterial.new()
	sky_material.shader = BACKDROP_SHADER
	sky_material.set_shader_parameter("star_brightness", BACKDROP_BRIGHTNESS)
	env.sky = Sky.new()
	env.sky.sky_material = sky_material
	# The chart lights its bodies with its own OmniLight; letting the starfield contribute here would
	# only wash the night sides back out.
	env.ambient_light_sky_contribution = 0.0
	# Dim, not full: the ambient is what lifts the night side off pure black, and at full strength it
	# would drown the lighting and flatten every body again.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = NIGHT_LEVEL
	_env = env
	_camera.environment = env
	_world_root.add_child(_camera)

	# The star, as a real light. Day and night then fall out of the rendering instead of being computed:
	# the terminator lands exactly where the geometry puts it, and it tracks each body's spin for free.
	# No falloff (one star lights the whole system) and no shadows (bodies would occlude one another,
	# which costs a lot and says nothing).
	_sunlight = OmniLight3D.new()
	_sunlight.omni_range = 1.0e6
	_sunlight.omni_attenuation = 0.0
	_sunlight.shadow_enabled = false
	_sunlight.light_energy = DAY_ENERGY
	_world_root.add_child(_sunlight)

	# Built with the camera and the light rather than per rebuild, because it holds a node pool and a
	# file cache of its own; _rebuild() spares all three.
	tok = _sm_mark("viewport", tok)
	_poi_layer = StarMapPoiLayer.new()
	_world_root.add_child(_poi_layer)

	_grid = EclipticGrid.new()
	_world_root.add_child(_grid)

	_stalks = MeshInstance3D.new()
	var stalk_material: StandardMaterial3D = _flat_material(Color.WHITE)
	stalk_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_stalks.material_override = stalk_material
	_world_root.add_child(_stalks)

	_halo = MeshInstance3D.new()
	var halo_material: StandardMaterial3D = _flat_material(Color.WHITE)
	# Forced on rather than inferred from the colour: _flat_material only turns blending on for a
	# colour that is itself translucent, and the halo's opacity travels in its VERTEX colours (faint for
	# a hover, strong for a selection). Left opaque, both rings would read the same.
	halo_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_halo.material_override = halo_material
	_world_root.add_child(_halo)

	# Over the 3D chart, under every panel: added here, after the viewport and before the rest.
	tok = _sm_mark("world", tok)
	_view_cone = StarMapViewCone.new()
	_surface.add_child(_view_cone)
	_cursor_readout = StarMapCursorReadout.new()
	_surface.add_child(_cursor_readout)
	_pins = StarMapPins.new()
	_surface.add_child(_pins)
	_gestures = StarMapGestures.new(self, _surface)
	# The chart's own numbers (bodies, zoom, relief tiles) are debug: they go to the debug panel
	# (debug_lines, Settings > Debug). What stays on the chart is for players: how to drive it, as play
	# hints (top left), gone once learnt.
	_hints = PlayHintsPanel.new()
	_hints.contexts = [&"star_map"]
	_surface.add_child(_hints)

	# The search box, under the buttons.
	#
	# This chart has no pan: the focus is the only thing that moves the camera, so the only way to reach
	# a body is to click it — and at system scale Tarsis VIII is three pixels wide. Typing is the way
	# out of that, and it is the ONLY way to reach a town, which is not drawn at all until you are
	# already close to the body carrying it.
	tok = _sm_mark("overlay", tok)
	var search_box := VBoxContainer.new()
	# Centred at the top: it is the one control you go looking for, and on an ultrawide the top-left
	# corner is a long way from where the eye is.
	search_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	search_box.position = Vector2(-150, 16)
	search_box.custom_minimum_size = Vector2(300, 0)
	search_box.add_theme_constant_override("separation", 2)
	search_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_surface.add_child(search_box)
	_search = LineEdit.new()
	_search.placeholder_text = "%%HUD_MAP_SEARCH"
	_search.custom_minimum_size = Vector2(300, 0)
	_search.clear_button_enabled = true
	_search.text_changed.connect(_on_search_changed)
	_search.text_submitted.connect(_on_search_submitted)
	search_box.add_child(_search)
	# The two shortcuts, right under the search box and as wide: Moi and Reset are what you reach for
	# after a search, and in the corner they were small and far from it (playtest 2026-10-19). Buttons
	# rather than keys: rare, deliberate actions, and a Control consumes its own click, so a body is never
	# picked underneath.
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE  # the row must not eat the mouse; each Button does
	search_box.add_child(buttons)
	for spec: Array in [["%%HUD_MAP_ME", "%%HUD_MAP_ME_TIP", _on_me_pressed],
			["%%HUD_MAP_RESET", "%%HUD_MAP_RESET_TIP", _on_reset_pressed]]:
		var button := Button.new()
		button.text = spec[0]
		button.tooltip_text = spec[1]
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
		button.add_theme_font_size_override("font_size", BUTTON_FONT_SIZE)
		button.pressed.connect(spec[2])
		buttons.add_child(button)
	_results = VBoxContainer.new()
	_results.add_theme_constant_override("separation", 0)
	_results.mouse_filter = Control.MOUSE_FILTER_IGNORE
	search_box.add_child(_results)

	# The scale bar, bottom left where a map's scale belongs.
	_scale = StarMapScale.new()
	_scale.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_scale.position = Vector2(16, -56)
	_scale.custom_minimum_size = Vector2(260, 40)
	_scale.size = Vector2(260, 40)
	_surface.add_child(_scale)

	# Info panel. Hidden until you pick a body, and filled from what the scene knows about it.
	tok = _sm_mark("search", tok)
	_info_panel = PanelContainer.new()
	_info_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_info_panel.position = Vector2(INFO_PANEL_X, 16)
	_info_panel.custom_minimum_size = Vector2(340, 0)
	_info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info_panel.hide()
	_surface.add_child(_info_panel)
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	_info_panel.add_child(margin)
	_info_text = RichTextLabel.new()
	_info_text.bbcode_enabled = true
	_info_text.fit_content = true
	_info_text.custom_minimum_size = Vector2(310, 0)
	_info_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(_info_text)
	_sm_mark("info", tok)


## Ends the sm:<[param scope_name]> scope begun at [param tok] and begins the next (ClientPerf, debug_perf).
static func _sm_mark(scope_name: String, tok: int) -> int:
	ClientPerf.scope_end("sm:" + scope_name, tok)
	return ClientPerf.scope_begin()


func _rebuild() -> void:
	_dressed = false
	# Taken off its sphere first, or freeing the spheres below would free the ground with them.
	_park_ground()
	# Everything EXCEPT the two fixtures built once with the world. Forgetting the light here is what
	# made the day/night faces never appear: it was created, then freed by the very first open().
	for child: Node in _world_root.get_children():
		if child != _camera and child != _sunlight and child != _poi_layer and child != _halo \
				and child != _grid and child != _stalks:
			child.queue_free()
	# With them, the marker's circle — freed with the world it was drawn in, and built again with the
	# next marker (_ensure_mission_ring). The reference must not outlive the node.
	_mission_ring = null
	_voyage = null
	_voyage_body = -1
	_voyage_arc = null
	_voyage_dot = null
	_voyage_label = null
	_bodies.clear()
	_cam.focus = -1  # re-resolved from the key at the end, once the bodies exist again
	# Hover is not re-resolved: it points into the list being thrown away, and would enlarge whatever now
	# sits at that index until the cursor moves.
	_hover = -1
	_poi_hover = -1
	_poi_cluster_hover = -1
	_player_index = -1
	_player_ray = null

	_add_star()
	# Bodies the chart can place on its own, read straight from the scene FILES.
	# body_files() returns them SORTED, which matters here: a moon's position is relative to its
	# planet and _process resolves primaries in index order, so "tarsis_3" must be built before
	# "tarsis_3_1".
	var files: PackedStringArray = SystemScenes.body_files(SYSTEM)
	var known: Dictionary = {}
	var index_of: Dictionary = {}  # scene key -> index in _bodies
	var props_of: Dictionary = {}  # scene key -> its saved properties, for the stations below
	for file_name: String in files:
		var key: String = file_name.get_basename()
		var props: Dictionary = SystemScenes.root_properties(SystemScenes.path_of(SYSTEM, file_name))
		if float(props.get("orbit_periapsis_au", 0.0)) <= 0.0 \
			and float(props.get("orbit_apoapsis_au", 0.0)) <= 0.0:
			continue  # no elements: it can only be placed from a live node (see below)
		known[key] = true
		props_of[key] = props
		# A moon's elements are measured from its PLANET, not the star, so its drawn position is its
		# planet's plus its own. SystemScenes owns the naming convention that pairs the two.
		var primary: int = -1
		var parent_key: String = SystemScenes.parent_key_of(key, index_of)
		if parent_key != "":
			primary = index_of[parent_key]
		index_of[key] = _bodies.size()
		# Name and colour come from the SCENE, which carries what the GDD says about the body — its
		# proper name, and a colour derived from its description (Tarsis III's corundum dust storm,
		# Tarsis VIII's tholins) or from its physics where the GDD is silent. The by-type guess is only
		# a fallback for a scene that has been given neither.
		var label_text: String = SystemScenes.display_name_of(key, props)
		var colour: Color = MOON_COLOR if primary >= 0 else PLANET_COLOR
		if props.has("map_color"):
			colour = props["map_color"]
		_add_body(key, label_text, colour,
				SystemScenes.radius_of(props), _orbit_from(props), null,
				float(props.get("rotation_period_hours", 0.0)),
				float(props.get("axial_tilt_deg", 0.0)), primary)
		_bodies[-1]["ground_rock"] = _ground_rock_of(props.get("planet_data") as PlanetData)
		# The panel wants the semi-major axis, and the elements are right here.
		_bodies[-1]["orbit_au"] = 0.5 * (float(props.get("orbit_periapsis_au", 0.0))
				+ float(props.get("orbit_apoapsis_au", 0.0)))

	_add_stations(index_of, props_of)
	_add_voyage(index_of)

	# Bodies with no elements of their own — the moons. They keep a network offset, so they can only
	# be drawn when they are actually loaded, and their position is read live.
	for body: Planet in PlanetRegistry.live_planets():
		var key: String = ""
		if body.planet_data != null:
			key = body.planet_data.planet_name
		if key != "" and known.has(key):
			continue
		var live_radius: float = body.map_radius_km * 1000.0
		if live_radius <= 0.0 and body.planet_data != null:
			live_radius = body.planet_data.radius  # correct once the manifest has been applied
		_add_body(key if key != "" else body.name,
				body.display_name if body.display_name != "" else body.name, body.map_color,
				live_radius,
				null, body, body.rotation_period_hours, body.axial_tilt_deg)
		_bodies[-1]["ground_rock"] = _ground_rock_of(body.planet_data)

	# The smallest orbit sets what "too big" means: a body wider than a good fraction of it hides
	# whatever travels along it.
	var smallest: float = INF
	var reach: float = 0.0
	for entry: Dictionary in _bodies:
		var orbit: KeplerOrbit = entry["orbit"]
		# Moons excluded on purpose: their orbits are a thousand times tighter, and letting one set the
		# ceiling would shrink every body in the chart to a speck. At system scale a moon is sub-pixel
		# and hidden by its planet anyway; approach and the boost falls to 1, so real sizes return and
		# they separate — which is exactly when you want to see them.
		if orbit != null and int(entry["primary"]) < 0:
			smallest = minf(smallest, orbit.position_at(0.0).length() * UNITS_PER_METRE)
			# The outermost point of this orbit, sampled: an ellipse's greatest radius is its apoapsis, and
			# where that falls depends on elements we would otherwise have to unpack.
			var period: float = orbit.period_seconds()
			for n: int in range(16):
				reach = maxf(reach, orbit.position_at(period * float(n) / 16.0).length() * UNITS_PER_METRE)
	_max_body_units = (smallest * MAX_BODY_FRACTION) if smallest < INF else 10.0
	_system_radius = maxf(reach, 100.0)

	# You. Added LAST so it never takes part in the size ceiling above, and given a zero radius so it
	# falls to the floor size: a marker should read the same whatever the zoom, not grow like a body.
	# Its position comes from the live node, the same path the network-placed bodies use — and being a
	# normal entry, it is clickable and followable like anything else.
	if is_instance_valid(_player):
		_add_body(PLAYER_KEY, tr("%%HUD_MAP_YOU"), PLAYER_COLOR, 0.0, null, _player, 0.0, 0.0, -1, true)
		_player_index = _bodies.size() - 1
		_player_ray = MeshInstance3D.new()
		# White: the colour is in the line's vertices (the highlight tint). A coloured material multiplied it
		# a second time, and the stem never matched the dot it stands on.
		_player_ray.material_override = _flat_material(Color.WHITE)
		_world_root.add_child(_player_ray)
		# Drawn over everything rather than depth-tested: the marker sits on the MEAN surface while the
		# relief around it rises by up to a couple of percent, so a hill between you and the camera would
		# otherwise bury the one thing on the chart you are looking for. The far side is handled by
		# _hidden_behind, which is a geometric question rather than a depth-buffer one.
		#
		# And drawn LAST, over everything else — towns, stations, names. Skipping the depth test is not
		# enough: Godot draws the opaque things first and the transparent ones after, and every badge is
		# transparent, so an opaque marker came out UNDER the towns around it. Moved to the transparent
		# pass, with the highest priority, nothing is drawn after it; the name above its own outline.
		for node: MeshInstance3D in [_bodies[_player_index]["sphere"], _player_ray]:
			var mat := node.material_override as StandardMaterial3D
			mat.no_depth_test = true
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.render_priority = PLAYER_RENDER_PRIORITY - 1
		var name_tag: Label3D = _bodies[_player_index]["label"]
		name_tag.outline_render_priority = PLAYER_RENDER_PRIORITY - 1
		name_tag.render_priority = PLAYER_RENDER_PRIORITY


	# Zoom, yaw and pitch simply survive as member state; the focus has to be looked up again, because
	# the bodies it indexes were just rebuilt.
	if _cam.focus_key != "":
		for i: int in range(_bodies.size()):
			if str(_bodies[i]["key"]) == _cam.focus_key:
				_cam.focus = i
				break
	# And the parked ground's body, so it stays the one elected while nothing looms larger: resolved from
	# the key because the index it had pointed into the list just thrown away.
	for i: int in range(_bodies.size()):
		if str(_bodies[i]["key"]) == _ground_key:
			_ground_body = i
			break
	_build_search_index()


## Everything typing can reach: every body, and every town of every body.
##
## Rebuilt with the chart rather than kept, because the body list is rebuilt and the indices stored here
## point into it.
func _build_search_index() -> void:
	_search_index.clear()
	for i: int in range(_bodies.size()):
		_search_index.append({
			"label": str(_bodies[i]["name"]), "alt": str(_bodies[i]["key"]),
			"body": i, "poi": -1,
		})
		var key: String = str(_bodies[i]["key"])
		if not _has_towns(_bodies[i]):
			continue
		# The SAME list the layer draws, not the export on its own: the index stores positions in the
		# layer's entries (a search result is read back with _poi_focus, an index into that array),
		# so counting only the export's towns would send the camera to whichever service POI had
		# taken that slot. See [method StarMapPoi.merged_for].
		var pois: Array[Dictionary] = StarMapPoi.merged_for(key, _service_pois)
		for p: int in range(pois.size()):
			_search_index.append({
				"label": str(pois[p]["label"]), "alt": str(pois[p]["name"]),
				"body": i, "poi": p,
			})

## The star sits at the origin of the universe scene and is a level node, not a replicated object, so
## it is always there and never needs an orbit.
func _add_star() -> void:
	_add_body(STAR_KEY, "Tarsis", STAR_COLOR, STAR_RADIUS_M, null, null, 0.0, 0.0, -1, true)


func _add_body(key: String, label_text: String, colour: Color, radius_m: float, orbit: KeplerOrbit,
		live: Node3D, spin_hours: float, tilt_deg: float, primary: int = -1,
		emissive: bool = false) -> void:
	var sphere := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radial_segments = 24
	mesh.rings = 12
	sphere.mesh = mesh
	# Kept, because a body swaps to a displaced globe when you get close and has to swap back when you
	# leave. Rebuilding the ball each time would be waste, and holding only the relief would leave the
	# eighteen bodies nobody has visited with nothing to draw.
	sphere.material_override = _flat_material(colour) if emissive else _body_material(colour)
	_world_root.add_child(sphere)

	var label := Label3D.new()
	label.text = label_text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = colour
	# fixed_size keeps a name the same size on screen whatever the distance — without it a body far
	# from the camera has a name too small to read, which on a chart spanning 16 AU is most of them.
	label.fixed_size = true
	# Bigger than the towns' labels, and deliberately so: nineteen worlds and their names are the
	# skeleton of the chart, where a town is detail on one of them. At the old size a planet's name was
	# the same weight as "Major railway city 04" printed beside it, and lost among a dozen of them.
	label.pixel_size = 0.00048
	label.outline_size = 10
	label.outline_modulate = Color(0, 0, 0, 0.9)
	# A SIBLING of the sphere, never its child. A Label3D under a scaled node inherits that scale, and
	# fixed_size does NOT protect against it: the star is drawn ~130x, so its name came out ~130x too,
	# filling the screen while the planets' names stayed unreadable. Placed each frame in _process.
	_world_root.add_child(label)

	if spin_hours > 0.0:
		# ONE line, doing both jobs: a meridian arc from pole to pole. It converges at the poles, so it
		# shows where the axis points and how the body is tilted, and it travels with the surface, so it
		# shows the rotation phase. Drawing a separate axis as well just read as two stray marks.
		var meridian := MeshInstance3D.new()
		meridian.mesh = _line_mesh(_meridian_points(), AXIS_COLOR)
		meridian.material_override = _flat_material(AXIS_COLOR)
		sphere.add_child(meridian)

	var ring: MeshInstance3D = null
	if orbit != null:
		ring = MeshInstance3D.new()
		var ring_colour: Color = _ring_colour(colour)
		ring.mesh = _orbit_mesh(orbit, ring_colour)
		ring.material_override = _flat_material(ring_colour)
		_world_root.add_child(ring)

	_bodies.append({
		"key": key, "name": label_text, "sphere": sphere, "label": label, "primary": primary,
		"sphere_mesh": mesh,
		# Where the body really is, as opposed to where it is drawn. The two part company only for the
		# star, which is drawn nearer than it is so that it never leaves the view; the camera must aim at
		# the real one or framing the star would fly it into the planet you were standing on.
		"true_pos": Vector3.ZERO,
		# Where this body's orbit ring is centred, absolute: the star for a planet, the planet for a moon.
		"ring_centre": Vector3.ZERO,
		"ring": ring, "ring_colour": _ring_colour(colour), "orbit_au": 0.0,
		"orbit": orbit, "live": live,
		"radius_m": radius_m, "spin_hours": spin_hours, "tilt_deg": tilt_deg,
		# What the chart knows about the SURFACE: the colour to fall back on, and the catalogue rock the
		# ground is made of when there is one. Posted by the caller right after this returns, the way
		# orbit_au is — a scene knows things _add_body has no business taking as arguments.
		"colour": colour, "ground_rock": "",
	})


## The system's stations, each drawn as a body orbiting its planet. Read from their StationSite files,
## never from the network, which only hands a client the stations within 200 km of it.
##
## A StationOrbit IS a KeplerOrbit, expressed in the same parent frame as a moon's, so the ring, the
## position that follows the clock, hover, focus and the ring fading all come with _add_body. What a
## station does not get is a globe: at 255 m it would be sub-pixel from anywhere a planet is visible.
## It gets its icon instead, at the constant on-screen size a zero radius gives (like your marker).
func _add_stations(index_of: Dictionary, props_of: Dictionary) -> void:
	for site: StationSite in StationSites.of_system(SYSTEM):
		if not index_of.has(site.body_key):
			continue  # its body has no elements, so there is nowhere to draw it from
		var body_props: Dictionary = props_of[site.body_key]
		# Named by its id, NOT its proper name: the icon rules are tried in order and the first one is
		# the capital's, which matches any name starting "palaka-pital" — the Palaka-Pital station came
		# out wearing the capital's icon. Only the kind has to match, and an id matches no town.
		var poi: Dictionary = {"kind": STATION_POI_KIND, "name": site.id}
		var tint: Color = StarMapPoiLayer.ICONS.tint_for(poi)
		_add_body(site.id, site.display_name(), tint, 0.0, site.orbit(body_props), null, 0.0, 0.0,
				int(index_of[site.body_key]), true)
		var entry: Dictionary = _bodies[-1]
		entry["station"] = site
		entry["altitude_m"] = site.altitude_above(body_props)
		entry["poi"] = poi
		_iconify(entry, StarMapPoiLayer.ICONS.icon_for(poi), tint)


## SandBox's journey since its orbit was set going: a dot where it was on 2026-06-13 with its caption
## (date, kilometres travelled, turns), and the stretch of its ring covered since, in the brand yellow.
## Placed and refreshed by [method _refresh_voyage].
func _add_voyage(index_of: Dictionary) -> void:
	if not index_of.has(StarMapVoyage.BODY_KEY):
		return
	_voyage_body = int(index_of[StarMapVoyage.BODY_KEY])
	_voyage = StarMapVoyage.new(_bodies[_voyage_body]["orbit"])
	_voyage_arc = MeshInstance3D.new()
	_voyage_arc.material_override = _flat_material(VOYAGE_COLOR)
	_world_root.add_child(_voyage_arc)
	_voyage_dot = _voyage_label3d("•", VOYAGE_DOT_PIXEL)
	_voyage_label = _voyage_label3d("", VOYAGE_LABEL_PIXEL)
	_voyage_label.offset = VOYAGE_LABEL_OFFSET
	_voyage_arc_at = -INF


## A caption of the journey: on screen at a constant size, over everything, like a body's name.
func _voyage_label3d(text: String, pixel: float) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = true
	label.pixel_size = pixel
	label.modulate = VOYAGE_COLOR
	label.outline_size = 10
	label.outline_modulate = Color(0, 0, 0, 0.9)
	_world_root.add_child(label)
	return label


## Shown with SandBox's ring (it fades with the others), the arc drawn again every VOYAGE_REBUILD_S of
## clock, the caption every frame: the kilometres run at 35 km/s.
func _refresh_voyage(t: float) -> void:
	if _voyage == null or not is_instance_valid(_voyage_arc):
		return
	var entry: Dictionary = _bodies[_voyage_body]
	var ring: MeshInstance3D = entry["ring"]
	var shown: bool = is_instance_valid(ring) and ring.visible
	_voyage_arc.visible = shown
	_voyage_dot.visible = shown
	_voyage_label.visible = shown
	if not shown:
		return
	if absf(t - _voyage_arc_at) >= VOYAGE_REBUILD_S:
		_voyage_arc_at = t
		var points := PackedVector3Array()
		for p: Vector3 in _voyage.arc_points(t):
			points.append(p * UNITS_PER_METRE)
		_voyage_arc.mesh = _line_mesh(points, VOYAGE_COLOR) if points.size() >= 2 else null
	var centre: Vector3 = entry["ring_centre"] - _shift
	_voyage_arc.position = centre
	_voyage_dot.position = centre + _voyage.start_position() * UNITS_PER_METRE
	_voyage_label.position = _voyage_dot.position
	_voyage_label.text = voyage_caption(_voyage.travelled_m(t), _voyage.turns(t), TranslationServer.get_locale())


## The journey's caption: the departure, then "<km> km travelled · <turns> orbit(s)" in [param locale].
func voyage_caption(metres: float, turns_done: float, locale: String) -> String:
	var key: String = "%%MAP_VOYAGE_TRAVELLED_MANY" if StarMapVoyage.turns_plural(turns_done, locale) \
			else "%%MAP_VOYAGE_TRAVELLED"
	return "%s\n%s" % [tr("%%MAP_VOYAGE_START"),
			tr(key) % [Globals.format_thousands(metres / 1000.0), StarMapVoyage.decimal_text(turns_done, locale)]]


## Draw [param entry] as [param icon] rather than a sphere. The sphere node stays — it is what the chart
## moves and picks — but loses its mesh. The icon is NOT its child: a zero-radius body is shrunk to a
## dot, and a child would shrink with it. It is placed and sized each frame instead
## (_place_station_icons), exactly like a town's.
func _iconify(entry: Dictionary, icon: Texture2D, tint: Color) -> void:
	var sphere: MeshInstance3D = entry["sphere"]
	sphere.mesh = null
	entry["sphere_mesh"] = null  # nothing to give back when the ground steps aside
	if icon == null:
		return
	var sprite := Sprite3D.new()
	sprite.texture = icon
	sprite.modulate = tint
	sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sprite.no_depth_test = true
	sprite.shaded = false
	sprite.pixel_size = 1.0 / float(maxi(icon.get_height(), 1))  # one unit TALL, as a town's (_place_icon)
	_world_root.add_child(sprite)
	entry["icon"] = sprite


## Show the stations whose body is near enough (STATION_VISIBLE_RADII), and only where their body does
## not hide them — like a town on the far side. Each icon is put on its station and sized on ITS distance
## to the camera, the towns' rule (StarMapPoiLayer.ICON_SIZE), so it reads like a place and not a speck.
##
## The sphere's visibility is set too: it carries no mesh, but it is what a click finds (see _pick_pass),
## and a station that is not shown must not be clickable.
func _refresh_stations() -> void:
	var eye: Vector3 = _camera.global_position
	for i: int in range(_bodies.size()):
		var entry: Dictionary = _bodies[i]
		if not entry.has("station"):
			continue
		var sphere: MeshInstance3D = entry["sphere"]
		var near: bool = _station_near(i)
		var shown: bool = _station_shown(i)
		sphere.visible = shown
		var ring: MeshInstance3D = entry["ring"]
		if ring != null:
			ring.visible = ring.visible and near  # the far half of the ring is the ring: not occluded
		var label: Label3D = entry["label"]
		label.visible = label.visible and shown
		var sprite: Sprite3D = entry.get("icon") as Sprite3D
		if sprite != null and is_instance_valid(sprite):
			# Pointed at or selected: bigger and brighter, the towns' own rule (StarMapPoiLayer).
			var selected: bool = i == _cam.focus
			var hovered: bool = i == _hover
			var grow: float = StarMapPoiLayer.ICON_HOVER_SCALE if selected or hovered else 1.0
			sprite.visible = shown
			sprite.position = sphere.position
			sprite.scale = Vector3.ONE * eye.distance_to(sprite.position) * StarMapPoiLayer.ICON_SIZE * grow
			sprite.modulate = StarMapPoiLayer.highlight_tint(entry["poi"], selected, hovered)


## Is station [param index] near enough to its body to be drawn (STATION_VISIBLE_RADII)? Its ring follows this.
func _station_near(index: int) -> bool:
	var body: MeshInstance3D = _bodies[int(_bodies[index]["primary"])]["sphere"]
	return is_instance_valid(body) and _camera.global_position.distance_to(body.position) \
			<= body.scale.x * MESH_RADIUS * STATION_VISIBLE_RADII


## ...and not hidden behind it, like a town on the far side. Its icon, its name, its pick and its halo all
## follow this: ONE answer, asked by each in the same frame — the names used to be ranked before it was known,
## so a hidden station could take the slot and hide its own planet's name.
func _station_shown(index: int) -> bool:
	var body: MeshInstance3D = _bodies[int(_bodies[index]["primary"])]["sphere"]
	var sphere: MeshInstance3D = _bodies[index]["sphere"]
	return _station_near(index) and not _behind_sphere(sphere.position, body)


## The catalogue rock a body's ground is made of, or "" when the chart cannot tell.
##
## The DEFAULT rock only — the one covering everything no populate zone claims, which on a corundum
## world is the entire surface. Read straight off the PlanetData the scene file carries, so nothing is
## instantiated and nothing has to happen on the main thread later.
##
## The populate zones would need [code]PlanetData.first_zone_at[/code], which loads from disk and is
## main-thread-only; they cover under a percent of the surface, so a body wearing its default rock
## everywhere is right almost everywhere and wrong nowhere that shows.
static func _ground_rock_of(data: PlanetData) -> String:
	if data == null or not data.corundum_default_biome:
		return ""
	return data.corundum_default_rock


## The colour a body is drawn in when nothing better is known about its ground.
func _body_colour(index: int) -> Color:
	if index < 0 or index >= _bodies.size():
		return Color.WHITE
	return _bodies[index]["colour"]


func _orbit_from(props: Dictionary) -> KeplerOrbit:
	return KeplerOrbit.new(
			float(props.get("orbit_periapsis_au", 0.0)) / Planet.DISTANCE_FACTOR,
			float(props.get("orbit_apoapsis_au", 0.0)) / Planet.DISTANCE_FACTOR,
			deg_to_rad(float(props.get("orbit_inclination_deg", 0.0))),
			deg_to_rad(float(props.get("orbit_ascending_node_deg", 0.0))),
			deg_to_rad(float(props.get("orbit_arg_periapsis_deg", 0.0))),
			deg_to_rad(float(props.get("orbit_mean_anomaly_deg", 0.0))),
			float(props.get("orbit_primary_mass_kg", 0.0)),
			float(props.get("orbit_mass_earths", 0.0)) * Planet.MASS_EARTH)


func _orbit_mesh(orbit: KeplerOrbit, colour: Color) -> ImmediateMesh:
	var period: float = orbit.period_seconds()
	var points: PackedVector3Array = PackedVector3Array()
	for i: int in range(ORBIT_SEGMENTS + 1):
		points.append(orbit.position_at(period * float(i) / float(ORBIT_SEGMENTS)) * UNITS_PER_METRE)
	return _line_mesh(points, colour)


## A half-circle over the surface from one pole to the other, in the body's LOCAL frame — so it turns
## with the body and points where its axis points. Slightly proud of the surface, or it would z-fight
## with the sphere it is drawn on.
func _meridian_points() -> PackedVector3Array:
	var points: PackedVector3Array = PackedVector3Array()
	var r: float = MESH_RADIUS * 1.01
	for i: int in range(MERIDIAN_SEGMENTS + 1):
		var a: float = PI * float(i) / float(MERIDIAN_SEGMENTS) - PI * 0.5
		points.append(Vector3(0.0, sin(a) * r, cos(a) * r))
	return points


func _line_mesh(points: PackedVector3Array, colour: Color) -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for p: Vector3 in points:
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(p)
	mesh.surface_end()
	return mesh


## Unshaded: there is no light in this world, and a chart wants flat colour rather than a lit render.
## A body that TAKES the light, so it shows a day face and a night face. Rough and non-metallic: a
## specular highlight on a chart would read as a second, fake star.
func _body_material(colour: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour
	# The displaced globes carry a per-vertex tint that darkens their basins and lifts their ridges, and
	# it MULTIPLIES this colour rather than replacing it, so each world keeps its own identity. Harmless
	# on the smooth sphere, which has no colour array: Godot then supplies white, and white changes
	# nothing.
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mat.metallic = 0.0
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return mat


## Unlit, for everything that is not a lit body: orbit lines, meridians, and the two things that emit
## rather than receive — the star and your own marker.
## The colour a body's ORBIT is drawn in: its own hue, lifted to a legible brightness. One rule, used
## both when the ring is built and when the hover highlight recomputes it.
func _ring_colour(body_colour: Color) -> Color:
	var peak: float = maxf(body_colour.r, maxf(body_colour.g, body_colour.b))
	if peak <= 0.0:
		return Color(ORBIT_MIN_VALUE, ORBIT_MIN_VALUE, ORBIT_MIN_VALUE, ORBIT_ALPHA)
	var lift: float = maxf(1.0, ORBIT_MIN_VALUE / peak)
	return Color(minf(body_colour.r * lift, 1.0), minf(body_colour.g * lift, 1.0),
			minf(body_colour.b * lift, 1.0), ORBIT_ALPHA)


## What the warm-up draws (Warmup.RUNTIME_SURFACES) so the chart's flat materials (_flat_material, opaque and
## blended) have their shaders before the player appears: two made with its face cost 31 ms then, on the main
## thread (2026-11-28). Kept: a StandardMaterial3D's shader goes when its last material does.
static func warm_surfaces() -> Array:
	if _warm_materials.is_empty():
		for blended: bool in [false, true]:
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.vertex_color_use_as_albedo = true
			if blended:
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			_warm_materials.append(mat)
	return [[QuadMesh.new(), _warm_materials.duplicate()]]


func _flat_material(colour: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = colour
	if colour.a < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat


func _process(delta: float) -> void:
	if not is_open():
		return
	# A message with a deadline ends on its own, and the line goes back to whatever the chart has to
	# say — the marker's own words, if it still stands.
	if _notice_until_ms > 0 and Time.get_ticks_msec() >= _notice_until_ms:
		_notice_until_ms = 0
		_mission_notice_refresh()
	_live_cache.clear()
	# Held rather than tapped: zooming across four orders of magnitude one notch at a time is tedious.
	# POLLED, not consumed — and that is why the search box has to be asked first. A LineEdit eats the
	# key events it receives, but it cannot eat a poll: typing "-" in the box would have zoomed the chart
	# out under the cursor while the character appeared in the field. Same defect, same remedy, as the
	# in-world screens.
	if keys_live and not is_typing():
		# The zoom keys have ONE answer while a mission marker stands: its width. Sizing the zone
		# and moving the view with the same gesture would be two answers to one question.
		if Input.is_action_pressed("star_map_zoom_in"):
			var grow: float = pow(StarMapCamera.KEY_ZOOM_RATE, delta)
			if not _mission_radius_step(true, grow):
				_zoom_by(1.0 / grow)
		if Input.is_action_pressed("star_map_zoom_out"):
			var shrink: float = pow(StarMapCamera.KEY_ZOOM_RATE, delta)
			if not _mission_radius_step(false, shrink):
				_zoom_by(shrink)
		# The right stick turns the view as a drag does, the triggers zoom (the zoom actions).
		var stick: Vector2 = InputDevice.pad_vector(&"star_map_orbit_left", &"star_map_orbit_right",
				&"star_map_orbit_up", &"star_map_orbit_down")
		if stick != Vector2.ZERO:
			_turn_view(stick * stick.length() * STICK_ORBIT_PX_PER_S * delta)
	_cam.advance(delta)
	# Before the distance is read, and every frame: the ground under the camera changes when you orbit,
	# and nothing else re-tests the floor once a gesture that is not a zoom has moved you.
	_cam.hold_above(_guard_radius())
	_view = _cam.distance()
	var t: float = Globals.sim_time()
	# Placed, THEN aimed, THEN dressed. The order matters twice over: everything in _dress_bodies reads
	# the camera — sizes, the star's proxy, label clearances — so aiming afterwards costs a frame of lag,
	# and on the very first frame after a rebuild, when no position has been computed yet, it aimed at
	# the origin. The origin is the inside of the star.
	_track_bodies(t)
	_follow_place(t)
	_follow_ground(t)
	# The origin goes on the GROUND under the camera (StarMapCamera.origin_point): everything drawn near
	# the camera is then within metres of zero, where float32 is exact to the millimetre. At the subject's
	# centre, 6 356 km below, the ground was drawn to half a metre and swam at metre zoom.
	_shift = _cam.origin_point(_watch_position(), _guard_radius())
	_place_bodies()
	_place_camera()
	_dress_bodies(t)
	_dressed = true
	_hide_occluded_labels()
	_place_player_marker()
	_refresh_ground()
	_refresh_lighting()
	_refresh_points_of_interest()
	_refresh_rings()
	_refresh_voyage(t)  # after the rings: it shows with SandBox's
	_refresh_stations()  # after the rings: it has the last word on a station's ring
	_refresh_plane()
	_refresh_halo()
	_refresh_info()
	_refresh_scale()
	# The mouse hovers as it moves (_unhandled_input); the pad's pointer stands still while the chart
	# turns under it, so it hovers once a frame.
	if keys_live and _pad_points() and not is_typing():
		_hover_at(_pointer())
	_refresh_cursor_readout()
	_refresh_mission_repere()  # before the pins: it hands them the marker's cross
	if _pins != null:
		_pins.refresh(_point_on_screen, _point_text)


## Where every body IS this frame — true positions only, nothing drawn yet. Runs before the origin is
## chosen, because the origin is one of these positions.
func _track_bodies(t: float) -> void:
	for i: int in range(_bodies.size()):
		var entry: Dictionary = _bodies[i]
		var pos: Vector3 = Vector3.ZERO
		var centre: Vector3 = Vector3.ZERO
		var orbit: KeplerOrbit = entry["orbit"]
		var live: Node3D = entry["live"]
		if orbit != null:
			# A moon's elements are measured from its PLANET, so both it AND its orbit ring hang off the
			# primary's current position. Forgetting the ring left every moon orbit drawn around the star,
			# thousands of times too far out, which read as bodies floating off their orbits.
			# The primary always has a lower index (the file list is sorted), so it is already tracked.
			var primary: int = int(entry["primary"])
			if primary >= 0 and primary < i:
				centre = _bodies[primary]["true_pos"]
			pos = centre + orbit.position_at(t) * UNITS_PER_METRE
		elif str(entry["key"]) == PLAYER_KEY and is_instance_valid(_player):
			# Last in the list, so every body it could be standing on is already tracked.
			pos = _player_true_position(t)
		elif live != null and is_instance_valid(live):
			pos = live.global_position * UNITS_PER_METRE
		entry["true_pos"] = pos
		entry["ring_centre"] = centre


## Keep the selected PLACE turned towards the camera as its world carries it along.
##
## A planet turns once every twenty-five hours and you walk about on it, so a town framed once drifts
## off within minutes and your own marker drifts off at once. What is followed is decided entirely by
## what is SELECTED — a town, or yourself — so the gesture that stops the following is the one that
## drops the selection: a click on empty space, or on any other body. There is no separate mode to
## enter or leave, and nothing that can disagree with what the info panel is showing.
func _follow_place(t: float) -> void:
	var id: String = _followed_id()
	var now: Vector3 = _followed_normal(t)
	# A DIFFERENT place, or none at all: nothing to carry over. Taking the difference between two
	# different towns turns the camera by the angle between them — so selecting a neighbouring village
	# swung the view across the planet, which read exactly like a double click. The place has to be the
	# same place for its movement to mean anything.
	if now == Vector3.ZERO or id != _follow_id:
		_follow_id = id
		_follow_dir = now
		return
	# Opposite directions have no shortest arc between them, and a place cannot cross the globe in one
	# frame in any case: the only way to see that is a rebuild, where starting afresh is what we want.
	if _follow_dir != Vector3.ZERO and _follow_dir.dot(now) > -0.999:
		_cam.turn_by(Quaternion(_follow_dir, now))
	_follow_dir = now


## Close over a body with nothing followed, turn the view with it: by the body's OWN turn since the
## last frame, the same for every point of its ground, so the ground under the camera stays put wherever
## the camera looks from — a pole included. A selected place is followed by [method _follow_place].
func _follow_ground(t: float) -> void:
	var body: int = _cam.anchor_body
	var height_m: float = (_view - _guard_radius()) / UNITS_PER_METRE
	var following_place: bool = _follow_dir != Vector3.ZERO
	# Also on the WAY to a place on that body: a kiosk's "Locate" travels from the whole system down to a
	# truck, and the spin of the seconds spent above GROUND_FOLLOW_M was never made up -- the view landed
	# 300 m beside the truck, off a screen 140 m across (playtest 2026-12-23).
	if body < 0 or body >= _bodies.size() \
			or not (follows_ground(height_m, following_place) or (_cam.is_travelling() and not following_place)):
		_spin_body = -1
		return
	var spin: Basis = _spin_basis(_bodies[body], t)
	if _spin_body == body:
		_cam.turn_by(Quaternion(spin * _ground_spin.inverse()))
	_spin_body = body
	_ground_spin = spin


## Does the view ride the ground, [param height_m] over it, with a place already
## [param following_place] or not? Under [constant GROUND_FOLLOW_M], when no place is followed.
static func follows_ground(height_m: float, following_place: bool) -> bool:
	return not following_place and height_m < GROUND_FOLLOW_M


## Which place is being followed, as something two frames can be compared on. Empty for none.
func _followed_id() -> String:
	if _poi_focus >= 0 and _poi_focus < _poi_layer.entries.size():
		return "poi:%s:%d" % [_poi_key, _poi_focus]
	if _cam.focus == _player_index and _player_index >= 0:
		return "me"
	if _cam.focus >= 0 and _cam.focus < _bodies.size() and _bodies[_cam.focus].has("station"):
		return "station:%s" % _bodies[_cam.focus]["key"]
	return ""


## The outward direction of whatever place is selected, in the drawn frame — or ZERO for none.
##
## Built from [method _spin_basis] rather than read off the drawn sphere, because this runs BEFORE
## anything is drawn: the camera has to be turned before it is placed, or the view lags a frame behind
## the ground it is supposed to be holding still.
func _followed_normal(t: float) -> Vector3:
	var body: int = _cam.anchor_body
	if body < 0 or body >= _bodies.size():
		return Vector3.ZERO
	var local: Vector3 = Vector3.ZERO
	# Each branch checks that the place belongs to the body being WATCHED. A direction is body-fixed:
	# applied to the wrong body's spin it names somewhere else entirely, and the view would creep away
	# from the thing it is supposed to be holding still.
	if _poi_focus >= 0 and _poi_focus < _poi_layer.entries.size() \
			and str(_bodies[body]["key"]) == _poi_key:
		local = _poi_layer.entries[_poi_focus]["dir"]
	elif _cam.focus == _player_index and _player_index >= 0 and body == _nearest_body_to_player():
		local = _player_local_dir(body)
	elif _cam.focus >= 0 and _cam.focus < _bodies.size() and _bodies[_cam.focus].has("station") \
			and int(_bodies[_cam.focus]["primary"]) == body:
		# A station is not body-fixed: it orbits. Its direction comes straight from where its ORBIT has it,
		# already in the drawn frame — at 7.7 km/s it would leave a 7 km view within a second otherwise.
		return (_bodies[_cam.focus]["true_pos"] - _bodies[body]["true_pos"]).normalized()
	if local.length_squared() <= 0.0:
		return Vector3.ZERO
	return (_spin_basis(_bodies[body], t) * local).normalized()


## Where every body is DRAWN: its true position, moved by the chart's floating origin.
func _place_bodies() -> void:
	for entry: Dictionary in _bodies:
		var sphere: MeshInstance3D = entry["sphere"]
		if is_instance_valid(sphere):
			sphere.position = entry["true_pos"] - _shift
		var ring: MeshInstance3D = entry["ring"]
		if is_instance_valid(ring):
			ring.position = entry["ring_centre"] - _shift
	# The light goes where the STAR is drawn, and it has to be told, because the chart's origin moves.
	#
	# It used to sit at the origin of the world node and never move, which is right for exactly one
	# view: the system seen from outside, where nothing is being watched and the shift is zero. Watch a
	# body and the shift becomes that body's own position — so the light ended up at the centre of the
	# very planet you were looking at, lighting every face of it equally. No terminator, no night side,
	# on every body at once. It read as the star having stopped shining.
	#
	# The TRUE position, never the proxy: _dress_bodies brings the star's disc inside the frustum so it
	# cannot leave the view, which puts it between the camera and where it really is. Lighting from
	# there would light whatever you look at from over your own shoulder.
	if is_instance_valid(_sunlight):
		_sunlight.position = _star_true_position() - _shift


## Where the star actually is, in absolute chart coordinates. Zero unless the scene says otherwise, and
## read from the body list rather than assumed so a system whose star is not at the origin still lights.
func _star_true_position() -> Vector3:
	for entry: Dictionary in _bodies:
		if str(entry["key"]) == STAR_KEY:
			return entry["true_pos"]
	return Vector3.ZERO


## How every body is drawn: how big, which way round, and where its name sits. Everything here reads the
## camera, so it runs after the camera has been placed.
func _dress_bodies(t: float) -> void:
	for entry: Dictionary in _bodies:
		var sphere: MeshInstance3D = entry["sphere"]
		if not is_instance_valid(sphere):
			continue
		var radius_units: float = float(entry["radius_m"]) * UNITS_PER_METRE
		var size: float = 0.0
		var gap_from: float = _view  # what the name's clearance is a share of (a station: its own distance)
		if str(entry["key"]) == STAR_KEY:
			# The star, brought inside the frustum rather than allowed to fall out of it. Everything else
			# is left where it is: a planet out of range at this distance is a sub-pixel dot, and faking
			# its presence would be inventing information. Done BEFORE the label is placed, or the name
			# stays behind at the true position while the disc moves — which is what it did.
			#
			# Drawn coordinates on both sides: the proxy is a fact about the picture, not about the sky.
			var eye: Vector3 = _camera.global_position
			var truth: Vector3 = entry["true_pos"] - _shift
			var away: float = eye.distance_to(truth)
			var drawn_at: float = minf(away, _view * STAR_PROXY_VIEWS)
			if away > 0.0:
				sphere.position = eye + (truth - eye) / away * drawn_at
			# True size, scaled by the same ratio so the angular size — all the eye has — is unchanged,
			# and then never allowed below a steady mark. No boost and no cap: see STAR_APPARENT.
			size = maxf(radius_units * drawn_at / maxf(away, drawn_at), drawn_at * STAR_APPARENT)
		elif str(entry["key"]) == PLAYER_KEY:
			# A placeholder only: _place_player_marker owns this one, and it has to, because the marker is
			# not drawn where it is tracked. It is lifted onto the EXAGGERATED ground, tens of km above
			# the position recorded here, and a size worked out from the tracked position is a size for a
			# distance forty times too long. That is what made it fill the screen at two hundred metres.
			size = _view * BODY_MIN_SIZE
		elif entry.has("station"):
			# A POINT, like your marker: sized on the distance to IT. On the view — the distance to the planet's
			# centre — a station framed from 7 km had a 3.4 km pick radius, a 26° cone that took every hover,
			# and its name 170 km up, off the screen.
			gap_from = _camera.global_position.distance_to(sphere.position)
			size = gap_from * BODY_MIN_SIZE
		else:
			# One boost shared by every body, so the ratios between them are exact whatever the zoom.
			var boost: float = maxf(1.0, _view * SIZE_BOOST)
			size = radius_units * boost
			# Cap FIRST (nothing swallows the inner system), floor SECOND (nothing vanishes).
			size = maxf(minf(size, _max_body_units), _view * BODY_MIN_SIZE)
		var label: Label3D = entry["label"]
		if is_instance_valid(label):
			# Offset along the CAMERA's up, not the world's. The world's +Y is the system's north pole:
			# seen from near the pitch limit it projects to almost nothing, and every name collapsed onto
			# the body it was naming. Screen-up gives the label the same clearance from any angle.
			# Clear of the body by a share of the body ITSELF, not only by a share of the view.
			#
			# The two are the same thing out in space, where a planet is a speck, and nothing alike once
			# one fills the screen: there the gap stayed a few pixels while the disc grew to a thousand,
			# so the name sat on the limb among the towns printed along it. Pushing it out by a fraction
			# of the drawn radius keeps the same clearance at every scale.
			label.position = sphere.position + _camera.global_basis.y \
					* (size * NAME_LIFT + gap_from * LABEL_GAP)
		sphere.basis = _spin_basis(entry, t) * Basis().scaled(Vector3.ONE * size / MESH_RADIUS)


## Which body you are standing on: simply the nearest one. Decided on your TRUE position, never on
## the drawn one — the size boost would otherwise let a distant giant claim you. -1 when there is no
## player, or nothing to be near.
func _nearest_body_to_player() -> int:
	if _player_index < 0 or _player_index >= _bodies.size():
		return -1
	if not is_instance_valid(_player):
		return -1
	# In TRUE positions, not drawn ones: this is asked while the bodies are being tracked, before
	# anything has been placed, and it is a question about where things ARE in any case.
	var truth: Vector3 = _player.global_position * UNITS_PER_METRE
	var host: int = -1
	var nearest: float = INF
	for i: int in range(_bodies.size()):
		# Never a station: 400 km up, it is nearer than the centre of the planet you walk on, and
		# electing it lost the marker the planet's own frame (it jittered, and "Me" framed nothing).
		# Aboard, your body of reference is still the planet: the marker then stands at your altitude.
		if i == _player_index or _bodies[i].has("station"):
			continue
		var d: float = truth.distance_to(_bodies[i]["true_pos"])
		if d < nearest:
			nearest = d
			host = i
	return host


## Put the "you" marker ON the drawn surface of the body you are standing on, with a stem rising from it
## to your name. Off the ground (weightless, flying) it is a bare dot at your true place, name above it.
##
## Needed because bodies are drawn BOOSTED while your position is real: standing on SandBox you sit
## deep inside the sphere that represents it, invisible and misleading. Projecting onto the drawn
## surface keeps the DIRECTION exact — which is the part that means something, your longitude and
## latitude — and the line makes it plain which body the marker belongs to.
func _place_player_marker() -> void:
	if _view_cone != null:
		_view_cone.hide_cone()  # aimed again below when there is a marker to aim from; never left up stale
	if _player_index < 0 or _player_index >= _bodies.size():
		return
	var marker: MeshInstance3D = _bodies[_player_index]["sphere"]
	if not is_instance_valid(marker) or not is_instance_valid(_player):
		return
	# The chart's OWN idea of where you are, drawn-frame, not the world's. Reading the world here would
	# put the shimmer back into the one place it was worst: see _player_true_position.
	var truth: Vector3 = _bodies[_player_index]["true_pos"] - _shift
	# The body you stand on is simply the nearest one, decided on your TRUE position and never on the
	# drawn one — the boost would otherwise let a distant giant claim you.
	var host: int = _nearest_body_to_player()
	if host < 0:
		return
	var host_sphere: MeshInstance3D = _bodies[host]["sphere"]
	var centre: Vector3 = host_sphere.position
	var radius: float = host_sphere.scale.x * MESH_RADIUS
	var offset: Vector3 = truth - centre
	# Dead centre has no direction to project along; leave the marker where it is.
	if offset.length() <= 0.0:
		return
	# THE local up: the outward radial under your feet, read from the planet's own frame.
	var up: Vector3 = _player_up(host, host_sphere)
	if up == Vector3.ZERO:
		return
	# The DIRECTION comes from the stable source above; the distance may keep coming from the chart's
	# own geometry, where half a kilometre of clock skew on an orbital radius is nothing.
	#
	# Floored at the GROUND under your feet rather than at the reference sphere, for the same reason the
	# town badges are: with the relief exaggerated, standing on a plateau would otherwise bury the
	# marker inside it.
	var ground: float = radius * _surface_at(host, up)
	marker.position = centre + up * maxf(ground, offset.length())
	# Sized HERE, on where it actually ended up. Nothing else knows that: the lift onto the relief
	# happens on this line, and a fraction of a distance is only a constant share of the screen if it is
	# a fraction of the RIGHT distance.
	# Pointed at or selected: bigger and brighter, the towns' own rule (StarMapPoiLayer).
	var selected: bool = _cam.focus == _player_index
	var hovered: bool = _hover == _player_index
	var grow: float = StarMapPoiLayer.ICON_HOVER_SCALE if selected or hovered else 1.0
	var tint: Color = StarMapPoiLayer.lift(PLAYER_COLOR, selected, hovered)
	(marker.material_override as StandardMaterial3D).albedo_color = tint
	var to_marker: float = _camera.global_position.distance_to(marker.position)
	var span: float = maxf(to_marker * PLAYER_MARKER * grow, PLAYER_TRUE_SPAN_M * UNITS_PER_METRE)
	marker.basis = Basis().scaled(Vector3.ONE * span / MESH_RADIUS)
	# The arrow points along that LOCAL up, never along the world's +Y.
	#
	# +Y is the system's north pole, which is the pole of the ORBITS, not of the ground you stand on. An
	# arrow drawn along it leaned further over the further you were from the equator, crossed straight
	# through the planet once you stood on the far hemisphere, and flattened to nothing whenever the
	# camera looked down the system axis — which is close to the default view.
	#
	# Off the ground — an EVA, deep space, the dev flight — you are no longer a place ON the body but a
	# point in the sky above it, and a stem standing on nothing says the opposite. There the marker is a
	# bare dot with its name straight over it, like any body's. A station's deck is under gravity, so
	# standing there keeps the stem.
	var grounded: bool = _player_grounded()
	var tip: Vector3 = marker.position + up * (to_marker * PLAYER_STEM) if grounded else marker.position
	var label: Label3D = _bodies[_player_index]["label"]
	if is_instance_valid(label):
		# The label rides at the arrow's tip, nudged clear along screen-up so it stays readable even when
		# the arrow points nearly at the camera and its whole length projects to a few pixels.
		#
		# Nudged by a share of the distance TO THE TIP, never of the distance to the body being watched.
		# The two part company completely once you are down among the towns: the tip stands on the
		# surface, thousands of km nearer the camera than the centre the view distance measures to, so a
		# nudge taken from the view came out several times too long and left the name floating in the
		# sky above the line instead of sitting on its end.
		#
		# This is the seventh time this exact mistake has been made in this file — badges, marker, scale
		# bar, orbit sensitivity, stalk feet, selection ring, and now this. The rule, once more: size a
		# thing on the distance to THAT THING.
		#
		# Without a stem there is no tip to sit on: the name clears the dot itself instead, by its drawn
		# radius (span) the way a body's name clears its disc (NAME_LIFT), plus the usual gap.
		var reach: float = _camera.global_position.distance_to(tip)
		var lift: float = reach * LABEL_GAP * 0.5 if grounded else span * NAME_LIFT + reach * LABEL_GAP
		label.position = tip + _camera.global_basis.y * lift
		label.modulate = tint
	# Both hidden together when the planet has come between: the marker is drawn without depth testing
	# so that terrain cannot bury it, which without this would also let it shine through the globe from
	# the far side.
	var swallowed: bool = _hidden_behind(marker.position)
	marker.visible = not swallowed
	_aim_view_cone(marker.position, up, host, host_sphere, swallowed)
	if is_instance_valid(_player_ray):
		_player_ray.visible = grounded and not swallowed
		if grounded:
			# A bare stem, no head. The direction is already told by where it starts — on the surface,
			# under your feet — and by the label at the other end; barbs only added clutter over a planet
			# that is already carrying its towns.
			_player_ray.mesh = _line_mesh(PackedVector3Array([marker.position, tip]), tint)


## Point the view cone the way your game camera faces, from your marker at [param at] (drawn frame).
##
## The same path as your UP (_player_up): the camera's forward read in the host planet's OWN frame, then
## turned by the drawn sphere — never the world's axes, which the planet's spin and the chart's shift
## both leave behind. Levelled on YOUR up rather than the radial, so aboard a station, whose floor is
## its own, the cone still says which way you face on that floor.
func _aim_view_cone(at: Vector3, up: Vector3, host: int, host_sphere: MeshInstance3D,
		swallowed: bool) -> void:
	if _view_cone == null:
		return
	var game_camera: Camera3D = _player.get_viewport().get_camera_3d() if is_instance_valid(_player) else null
	var planet: Planet = _live_planet(str(_bodies[host]["key"])) if host >= 0 else null
	# Close in AND over the body you are on: framed on a moon, the view is short too, and the cone used to
	# sprout from a speck of you across the system.
	var near: bool = _view / UNITS_PER_METRE <= StarMapViewCone.MAX_ZOOM_M and _cam.anchor_body == host
	if not near or swallowed or game_camera == null or planet == null or _camera.is_position_behind(at):
		_view_cone.hide_cone()
		return
	var to_drawn: Basis = host_sphere.basis.orthonormalized() * planet.global_basis.orthonormalized().inverse()
	var player_up: Vector3 = (_player as Player).up_direction if _player is Player else Vector3.ZERO
	var level_up: Vector3 = to_drawn * player_up if player_up != Vector3.ZERO else up
	var ahead: Vector3 = StarMapViewCone.level_forward(to_drawn * _facing(game_camera), level_up)
	if ahead == Vector3.ZERO:
		_view_cone.hide_cone()  # looking straight up or down: no heading to show
		return
	# A step ahead that is small next to the distance, so perspective barely bends it.
	var step: float = _camera.global_position.distance_to(at) * 0.02
	var origin: Vector2 = screen_of(_camera, at)
	var toward: Vector2 = screen_of(_camera, at + ahead * step) - origin
	_view_cone.aim(origin, toward)


## The way you face, in the world: the game camera's forward on foot; seated, the seat's (a vehicle's nose).
## The chart is read on the DataPad, which aims the camera at your wrist: on foot that only pitches it down,
## and its level part still says where you face; in a ship that rolled, "down at the wrist" leans sideways
## with the hull, and the cone swung with the roll.
func _facing(game_camera: Camera3D) -> Vector3:
	var seat = _player.get("_seat_node") if is_instance_valid(_player) else null
	if seat is Node3D and is_instance_valid(seat):
		return -(seat as Node3D).global_basis.z
	return -game_camera.global_basis.z


## Show the towns of the followed body once it is close enough for them to mean anything, and put them
## away again when it is not.
##
## Driven by apparent size rather than by a zoom threshold, because "close enough to read" is a fact
## about the screen: a gas giant and a small moon reach it at very different distances.
func _refresh_points_of_interest() -> void:
	var index: int = _blocker
	if index < 0:
		_forget_points_of_interest()
		return
	var sphere: MeshInstance3D = _bodies[index]["sphere"]
	var key: String = str(_bodies[index]["key"])
	if key != _poi_key:
		# Drifted onto another world: whatever was picked belonged to the last one, and the indices do
		# not carry over.
		_poi_key = key
		_poi_focus = -1
		_poi_hover = -1
		_poi_cluster_hover = -1
	# Where the player stands, for a group of places to say which one that is.
	_poi_layer.player_poi = _player_poi_index(index)
	# The camera itself rather than pieces of it: the layer sizes each badge on its own distance and
	# projects the names to screen to keep them from piling up, and both need the real thing.
	var tok: int = ClientPerf.scope_begin()
	_poi_layer.refresh(key, sphere.position, sphere.basis.orthonormalized(),
			sphere.scale.x * MESH_RADIUS, _camera, _poi_focus, _poi_hover, _poi_cluster_hover)
	ClientPerf.scope_end("map:pois", tok)


## Index, in the layer's entries, of the place the player stands at on body [param host]; -1 when the
## player is not on it or stands in none (the smallest place holding them wins, MusicPoi.containing).
func _player_poi_index(host: int) -> int:
	var dir: Vector3 = _player_local_dir(host)
	if dir.is_zero_approx():
		return -1
	var planet: Planet = _live_planet(str(_bodies[host]["key"]))
	if planet == null:
		return -1
	var at: Dictionary = MusicPoi.containing(_poi_layer.entries, dir, planet.planet_data.radius)
	return _poi_layer.entries.find(at) if not at.is_empty() else -1


## The ambient steps back as a body fills the screen.
##
## ⚠️ This replaces CAST SHADOWS, which were tried and abandoned. A directional light aimed star-to-body
## with a tight orthogonal box is the textbook answer, and it produced concentric stripes across the
## whole lit face at every bias that still let a shadow through. The reason is the subject: this relief
## is exaggerated twelvefold, so its slopes are far steeper than any shadow-map bias is tuned for, and
## the depth range a planet needs leaves too little precision on ground that steep. Three calibrations
## in, the honest reading was that the technique does not suit the subject.
##
## And it was treating a symptom. What hides the relief is not the absence of cast shadows, it is the
## AMBIENT: at 0.28 it lifts every slope facing away from the star almost back to the value of one
## facing it, which is precisely the difference the eye reads as shape. That number was calibrated for
## the far view, where a body is a few pixels and the ambient is all that keeps its night side from
## being a hole in the screen. Up close it is the thing flattening the ground.
##
## So it is made to depend on how much of the screen the body fills — continuously, because a switch
## would pop. Far away, the ambient it was always calibrated to; filling the view, a quarter of it, and
## the slopes come back on their own from the light that was already there.
func _refresh_lighting() -> void:
	if not is_instance_valid(_env):
		return
	var fill: float = 0.0
	var body: int = _blocker
	if body >= 0 and body < _bodies.size():
		var sphere: MeshInstance3D = _bodies[body]["sphere"]
		if is_instance_valid(sphere):
			var away: float = _camera.global_position.distance_to(sphere.position)
			if away > 0.0:
				var apparent: float = sphere.scale.x * MESH_RADIUS / away
				fill = clampf(apparent / AMBIENT_CLOSE_RATIO, 0.0, 1.0)
	_env.ambient_light_energy = lerpf(NIGHT_LEVEL, NIGHT_LEVEL * AMBIENT_CLOSE, fill)


## Where the camera is, as a direction in the BODY's own frame — which is the frame the height tiles
## are indexed in, and the only frame in which "the ground under the camera" names a tile.
func _local_under_camera(body: int) -> Vector3:
	if body < 0 or body >= _bodies.size():
		return Vector3.ZERO
	var sphere: MeshInstance3D = _bodies[body]["sphere"]
	if not is_instance_valid(sphere):
		return Vector3.ZERO
	return (sphere.basis.orthonormalized().inverse() * _cam.direction()).normalized()


## How high the camera stands over that body's GROUND, in metres. Negative when it is not watching it,
## which is what tells [method StarMapRelief.plan_patch] to hand back the whole globe instead of a patch.
func _altitude_m(body: int) -> float:
	if _cam.anchor_body != body:
		return -1.0
	return maxf(_cam.distance() - _field_guard_radius(), 0.0) / UNITS_PER_METRE


## Which body the chart draws GROUND for — which is not the same question as which body it labels.
##
## It starts from [member _blocker], and has to stop there. That one answers "is this body big enough on
## screen for its town names to be worth drawing", and it drops to -1 the moment the camera pulls back
## past that threshold. The ground's life was tied to it, so zooming out threw every tile away and
## zooming back in paid for all of them again. Measured on a zoom out and back: twelve tiles rebuilt
## from nothing, for a view that had not changed body. At a fine level that is not twelve but up to
## [constant StarMapRelief.PATCH_TILES_MAX].
##
## So while nothing is elected, the ground keeps the body it already has. It is not frozen meanwhile: it
## goes on following the camera, which coarsens it on the way out and refines it on the way back BY THE
## DIFFERENCE, instead of starting again. The ground is still dropped outright for the two things that
## really do end its life — another body being elected, and the chart closing.
func _relief_body() -> int:
	return _blocker if _blocker >= 0 else _ground_body


## Give the elected body its ground, and drive it.
##
## Everything this file used to do about relief — choosing a level, counting frames, deciding when a
## mesh was stale, waiting on a worker — belongs to [StarMapGround]. What is left here is the only part
## that is the chart's business: which body is being looked at, and where the camera stands on it.
func _refresh_ground() -> void:
	var index: int = _relief_body()
	var key: String = str(_bodies[index]["key"]) if index >= 0 else ""
	if key == "" or not StarMapRelief.has_data(key):
		_drop_ground()
		return
	var sphere: MeshInstance3D = _bodies[index]["sphere"]
	if not is_instance_valid(sphere):
		return
	if _ground != null and _ground_key == key:
		_ground_body = index
		# Parked by a rebuild: same body, new sphere. Put back as it was, tiles and all.
		if _ground.get_parent() != sphere:
			_adopt(sphere, _ground)
			_adopt(sphere, _roads)
			_adopt(sphere, _canyons)
			_adopt(sphere, _weather)
			_adopt(sphere, _metres)
	else:
		_drop_ground()
		_ground = StarMapGround.new()
		_ground.body_key = key
		# A CHILD of the sphere, so it inherits the body's spin and its drawn size for nothing. The
		# tiles are built in MESH_RADIUS units precisely so that this works.
		sphere.add_child(_ground)
		# The rock the level design lays down where it names one, and the body's own fallback elsewhere.
		# Read from the planet's SCENE FILE, never by instantiating it: instantiating a planet builds its
		# terrain, which is the whole reason this chart reads files.
		_zones = StarMapZones.new()
		_zones.body_key = key
		var props: Dictionary = SystemScenes.body_properties(SYSTEM, key)
		var rock: String = str(props.get("corundum_default_rock", DEFAULT_GROUND_ROCK))
		_zones.default_rock = rock if RockCatalogue.has(rock) else ""
		_zones.m_per_deg = float(_bodies[index]["radius_m"]) * PI / 180.0
		_ground.zones = _zones
		# White where the tiles carry their own colour, or the body's tint would be applied on top of the
		# rock's and every ground would come out the colour of the chart's palette anyway.
		_ground.mesh_material(Color.WHITE if _zones.default_rock != ""
				else _bodies[index]["colour"])
		# The TERRAIN's radius, the one the tiles are built against: not the system file's, which differs
		# for some bodies (Sandbox: 6 356 km, the file says 6 371).
		var radius_m: float = StarMapRelief.terrain_radius_m(key, float(_bodies[index]["radius_m"]))
		_metres = Node3D.new()
		_metres.name = "Metres"
		_metres.scale = Vector3.ONE * (MESH_RADIUS / radius_m)
		sphere.add_child(_metres)
		_markers = StarMapMarkers.new()
		_metres.add_child(_markers)
		_drawn = DrawnGround.new(_metres, radius_m, _ground.mesh_at,
				func(dir: Vector3) -> float: return radius_m * StarMapRelief.surface_factor(key, dir))
		_roads = StarMapRoads.new()
		_roads.body_key = key
		sphere.add_child(_roads)
		_canyons = StarMapCanyons.new()
		_canyons.body_key = key
		sphere.add_child(_canyons)
		_weather = WEATHER_LAYER.new()
		_weather.body_key = key
		sphere.add_child(_weather)
		# Its highs and lows are written over the chart's face, under the cursor's readout.
		_surface.add_child(_weather.labels)
		_surface.move_child(_weather.labels, _cursor_readout.get_index())
		_ground_body = index
		_ground_key = key
	# The real height above the ground, which is what makes the level follow the zoom. Safe to hand over
	# now, and only now: the reading the guard is built from no longer depends on the level being drawn
	# — see StarMapRelief.finest_nside() — so the altitude can no longer be moved by the very level it
	# chooses. That cycle is what this rewrite exists to remove.
	# Each layer on the [CPerf+] heartbeat under its own name: the chart's frame was once 60 ms that no
	# scope covered ("unbanded"), and finding which layer took it meant reading code (playtest 2026-11-28).
	var tok: int = ClientPerf.scope_begin()
	_ground.refresh(_local_under_camera(index), _altitude_m(index), _view_half_angle(index))
	ClientPerf.scope_end("map:ground", tok)
	var shown: Dictionary = _ground.wanted()
	# What is drawn over the ground, and what is asked of the tile service, goes by the tiles as the
	# body PUBLISHES them: near the ground the chart cuts finer than that to hold the canyons, and
	# neither a pack nor the service has anything at a level nobody exported.
	# The streets inside the villages are not in a pack: they are the loaded planet's, when it is loaded.
	tok = ClientPerf.scope_begin()
	if _roads != null:
		_roads.show_over(StarMapRelief.published(key, shown), _ground_scale(), float(_bodies[index]["radius_m"]),
				StarMapRoads.village_roads_of(_live_planet(key)))
	ClientPerf.scope_end("map:roads", tok)
	# The ground's OWN tiles here, not the published ones: a tile cut fine enough to carve the canyons
	# needs no line over them, and only the ground's set says which those are.
	tok = ClientPerf.scope_begin()
	if _canyons != null:
		_canyons.show_over(shown, _ground_scale())
	ClientPerf.scope_end("map:canyons", tok)
	if _markers != null:
		_markers.refresh(_live_planet(key), _camera, _gap() / UNITS_PER_METRE)
	# The lines float LIFT over the ground (190 m on Tarsis III) so that a fold between two facets never
	# hides them; close in, that is above the camera. They come down with the gap: 2 % of it, no less than
	# 5 cm, never more than they were laid at.
	var sphere_m: float = float(_bodies[index]["radius_m"])
	var lift: float = clampf(_gap() / UNITS_PER_METRE * LINE_LIFT_PER_GAP, LINE_LIFT_MIN_M,
			StarMapTileLines.LIFT * sphere_m) / sphere_m
	for lines: StarMapTileLines in [_roads, _canyons]:
		if lines != null:
			lines.set_lift(lift)
	tok = ClientPerf.scope_begin()
	if _weather != null:
		_weather.refresh(_live_planet(key), _weather_debug_on(), _ground_scale(), sphere_m, _local_under_camera(index),
				_surface_at(index, _cam.direction()) + lift, _camera)
	ClientPerf.scope_end("map:weather", tok)
	# And ask for what is wanted but has never been downloaded.
	var published: Dictionary = StarMapRelief.published(key, shown)
	_stream.want(key, published)
	# The answers land in the disk cache behind the ground's back, so it has to be told: a tile drawn
	# from a coarser ancestor a second before its own data arrived would otherwise stand for ever.
	if _stream.took_delivery():
		_ground.retry_provisional(GROUND_RETRY_PER_DELIVERY)
	# The smooth sphere steps aside only once the ground can replace it: swapping first would show a
	# body-shaped hole for as long as the first tiles take to build.
	var covered: bool = _ground.has_tiles()
	var wanted: Mesh = null if covered else _bodies[index]["sphere_mesh"] as Mesh
	if sphere.mesh != wanted:
		sphere.mesh = wanted


## How much of that body the SCREEN is showing, as a half-angle at its centre.
##
## The patch used to be sized on the HORIZON — all the ground that can be seen from a given height. Up
## close the two part company completely: measured at 224 km over Tarsis III, the horizon stood at 15°,
## some 1 660 km of ground, while the screen was showing about 340 km of it. The tile budget went five
## times wider than the view, and the level it could afford came out two to three steps coarser than it
## needed to be — on screen, a sample of ground as wide as the scale bar.
##
## Taken on the screen DIAGONAL so nothing in a corner falls outside, and widened a little because the
## cone is cut against the body's CENTRE while the camera may be framing a town on its surface.
func _view_half_angle(index: int) -> float:
	if index < 0 or index >= _bodies.size() or not is_instance_valid(_camera):
		return -1.0
	# Leaning about a station, the camera looks towards the horizon and the cone below is no longer
	# what the screen shows: no measurement to offer, the ground goes out to the horizon.
	if _cam.is_leaning():
		return -1.0
	var size: Vector2 = Vector2(_viewport.size)
	if size.y <= 0.0:
		return -1.0
	var aspect: float = size.x / size.y
	# Godot measures fov vertically; the corner of the screen is further out than that.
	var half_fov: float = atan(tan(deg_to_rad(_camera.fov) * 0.5) * sqrt(1.0 + aspect * aspect))
	var angle: float = StarMapRelief.view_half_angle(_cam.distance(),
			float(_bodies[index]["radius_m"]) * UNITS_PER_METRE, half_fov)
	return angle if angle <= 0.0 else angle * VIEW_ANGLE_MARGIN


## Take the ground and its roads off their sphere WITHOUT ending them, so a rebuild can free the
## spheres. The ground keeps its tiles, its queue and its builds in flight; [method _refresh_ground]
## hangs it back on the new sphere of the same body.
func _park_ground() -> void:
	for node: Node in [_ground, _roads, _canyons, _weather, _metres]:
		if node != null and is_instance_valid(node) and node.get_parent() != null:
			node.get_parent().remove_child(node)
	_ground_body = -1


func _adopt(sphere: Node, node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	sphere.add_child(node)


## Take the ground away and give the body back its sphere.
func _drop_ground() -> void:
	if _ground_body >= 0 and _ground_body < _bodies.size():
		var previous: MeshInstance3D = _bodies[_ground_body]["sphere"]
		if is_instance_valid(previous):
			previous.mesh = _bodies[_ground_body]["sphere_mesh"]
	_stream.close()
	if _zones != null:
		_zones.close()
	_zones = null
	for lines: StarMapTileLines in [_roads, _canyons]:
		if lines != null:
			lines.clear()
			if is_instance_valid(lines):
				lines.queue_free()
	_roads = null
	_canyons = null
	if _weather != null and is_instance_valid(_weather):
		_weather.clear()
		_weather.queue_free()
	_weather = null
	if _ground != null:
		_ground.clear()
		if is_instance_valid(_ground):
			_ground.queue_free()
	_ground = null
	if _metres != null and is_instance_valid(_metres):
		_metres.queue_free()
	_metres = null
	_markers = null  # freed with _metres
	_drawn = null
	_ground_body = -1
	_ground_key = ""


## Can [param entry] have towns on it? Not the star, not your marker, not a station: those are
## drawn at a fixed size on screen, and one of them would otherwise be elected the body to read.
func _has_towns(entry: Dictionary) -> bool:
	var key: String = str(entry["key"])
	return key != STAR_KEY and key != PLAYER_KEY and not entry.has("station")


## Whose towns to draw: simply the body that looms largest on screen, selected or not.
##
## Tied to the SELECTION at first, and that was wrong in the plainest way — you zoom in on a planet in
## order to look at it, and its towns stayed hidden because you had not also clicked it.
func _poi_body() -> int:
	var best: int = -1
	var best_ratio: float = 0.0
	var eye: Vector3 = _camera.global_position
	for i: int in range(_bodies.size()):
		if not _has_towns(_bodies[i]):
			continue
		var sphere: MeshInstance3D = _bodies[i]["sphere"]
		if not is_instance_valid(sphere):
			continue
		var distance: float = eye.distance_to(sphere.position)
		if distance <= 0.0:
			continue
		var ratio: float = (sphere.scale.x * MESH_RADIUS) / distance
		if ratio > best_ratio:
			best_ratio = ratio
			best = i
	# Harder to become the elected body than to stay it. A ratio resting on the threshold otherwise
	# flips every frame, taking every label on screen with it.
	var keep: float = StarMapPoiLayer.VISIBLE_RATIO
	if best >= 0 and best == _blocker:
		keep *= POI_BODY_KEEP
	return best if best_ratio >= keep else -1


func _forget_points_of_interest() -> void:
	_poi_layer.clear()
	_poi_key = ""
	_poi_focus = -1
	_poi_hover = -1
	_poi_cluster_hover = -1


## Names of bodies that the body in front of them has swallowed.
##
## Done after the whole dressing pass, because it needs every body already placed AND sized: the blocker
## is chosen on apparent size, and apparent size is the last thing computed.
func _hide_occluded_labels() -> void:
	_blocker = _poi_body()
	var eye: Vector3 = _camera.global_position
	var ranked: Array[Dictionary] = []
	for i: int in range(_bodies.size()):
		var label: Label3D = _bodies[i]["label"]
		var sphere: MeshInstance3D = _bodies[i]["sphere"]
		if not is_instance_valid(label) or not is_instance_valid(sphere):
			continue
		if _camera.is_position_behind(sphere.position) or _hidden_behind(sphere.position) \
				or (_bodies[i].has("station") and not _station_shown(i)):
			label.hide()
			continue
		var rank: int = 3
		if i == _cam.focus:
			rank = 0
		elif i == _hover:
			rank = 1
		elif i == _player_index:
			rank = 2
		ranked.append({
			"index": i, "rank": rank,
			# Apparent size breaks ties, so a planet keeps its name and its moon gives way — which is
			# also the order in which you would have read them.
			"size": sphere.scale.x / maxf(eye.distance_to(sphere.position), 1.0e-12),
			"at": screen_of(_camera, label.position),
		})
	ranked.sort_custom(_label_before)
	var taken := PackedVector2Array()
	for row: Dictionary in ranked:
		var label: Label3D = _bodies[int(row["index"])]["label"]
		var at: Vector2 = row["at"]
		# Harder to gain a place than to keep one. Two names a hair apart sit right on the threshold,
		# and the bodies move: the loser reappeared and vanished every other frame, which reads as a
		# flicker rather than as decluttering. A name already printed keeps its place until it is
		# clearly overlapped; one that is not has to be clearly clear.
		if _name_collides(at, taken, 0.75 if label.visible else 1.0):
			label.hide()
			continue
		taken.append(at)
		label.show()


static func _label_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["rank"]) != int(b["rank"]):
		return int(a["rank"]) < int(b["rank"])
	return float(a["size"]) > float(b["size"])


static func _name_collides(at: Vector2, taken: PackedVector2Array, keenness: float) -> bool:
	for used: Vector2 in taken:
		if absf(used.x - at.x) < NAME_CLEAR_X * keenness \
				and absf(used.y - at.y) < NAME_CLEAR_Y * keenness:
			return true
	return false


## A body's orientation at time [param t] — the same formula as [code]PlanetBody._place_at_time[/code],
## so the meridian shows the REAL current phase.
##
## Pulled out of the dressing pass because the player's position is rebuilt through it, and that happens
## a step earlier, before anything has been drawn.
static func _spin_basis(entry: Dictionary, t: float) -> Basis:
	var spin_hours: float = float(entry["spin_hours"])
	if spin_hours <= 0.0:
		return Basis.IDENTITY
	var turns: float = fmod(t / (spin_hours * 3600.0), 1.0)
	return Basis(Vector3.BACK, deg_to_rad(float(entry["tilt_deg"]))) * Basis(Vector3.UP, turns * TAU)


## Where YOU are, expressed the way every other position on this chart is expressed.
##
## Not simply your world position scaled down, and that is the whole point. Your world position advances
## in physics steps while the chart's bodies advance by Kepler at the frame rate; the two disagree by up
## to five hundred metres at any instant, and when the chart's origin is pinned to you — which is what
## following yourself does — that disagreement becomes the whole scene shaking around you.
##
## So it is REBUILT from the smooth side: the host body's own Kepler position, turned by the chart's own
## spin, along the direction your feet make in the planet's frame, at the distance the planet itself
## measures to you. Every term is then read from one clock.
##
## ⚠️ BOTH of the last two matter, and taking only the direction leaves a visible fault. The distance
## was at first a subtraction between your world position and the chart's Kepler one — dismissed as
## nine thousandths of a percent of a radius, which is true and irrelevant: at full approach the screen
## spans three hundred km, so five hundred metres of it is two pixels, and they came and went every
## frame. Sideways it had been a shimmer; radially it was a hop. Asking the PLANET how far away you are
## costs nothing and reads both terms from the same transform at the same instant.
##
## This is why the towns never shook and you did: they were always built this way.
func _player_true_position(t: float) -> Vector3:
	var raw: Vector3 = _player.global_position * UNITS_PER_METRE
	var host: int = _nearest_body_to_player()
	if host < 0:
		return raw
	var planet: Planet = _live_planet(str(_bodies[host]["key"]))
	if planet == null:
		return raw
	# Aboard a station the smooth side is the station's own orbit, at the chart's time (see below).
	var aboard: Vector3 = _aboard_station_offset(planet, t)
	if aboard != Vector3.ZERO:
		return _bodies[host]["true_pos"] + aboard * UNITS_PER_METRE
	var local: Vector3 = planet.local_dir_of(_player.global_position)
	if local.length_squared() <= 0.0:
		return raw
	var away: float = planet.global_position.distance_to(_player.global_position) * UNITS_PER_METRE
	return _bodies[host]["true_pos"] + (_spin_basis(_bodies[host], t) * local).normalized() * away


## Which way is UP under your feet, as a direction in the chart's DRAWN frame.
##
## Taken from the real planet's own frame whenever it is loaded — [code]Planet.local_dir_of[/code] is
## THE conversion for that — rather than from the difference between your world position and the
## chart's Kepler one.
##
## Those two are computed at different instants. The chart samples the clock in _process; the world
## places its planets in _physics_process. Eighty-two million km travelling at 33 km/s means that a
## sixteenth of a second of disagreement is five hundred metres — and projected onto a surface you are
## standing a kilometre above, five hundred metres is a marker that will not sit still. That is the
## shimmer the floating origin did NOT cure, because its cause was never precision: the two terms were
## simply read at different times. Inside the planet's own frame the question cannot arise, both being
## read from one transform at one instant.
func _player_up(host: int, host_sphere: MeshInstance3D) -> Vector3:
	var local: Vector3 = _player_local_dir(host)
	if local.length_squared() > 0.0:
		return (host_sphere.basis.orthonormalized() * local).normalized()
	# Not in range — fall back on the chart's own geometry, which is right to within the clock skew and
	# is all there is when the body itself is not loaded.
	var offset: Vector3 = _player.global_position * UNITS_PER_METRE - _shift - host_sphere.position
	return offset.normalized() if offset.length_squared() > 0.0 else Vector3.ZERO


## Frame YOU: the Moi button, a double click on your marker, a search for yourself.
##
## Seen from PLAYER_FOCUS_ALTITUDE_M above YOUR point, not above the ground under it. On the ground the
## two are the same; on a station's deck, floating, flying, they are hundreds of kilometres apart, and
## framing the ground left you a dot far above the view while the camera studied the rock below.
func _frame_on_player() -> void:
	var host: int = _nearest_body_to_player()
	_frame_on_surface(host, _player_local_dir(host), _player_height_m(host) + PLAYER_FOCUS_ALTITUDE_M)


## How high you are above the chart's ground under you, in metres; 0 on the ground. From the chart's
## own positions, the ones your marker is drawn from, so the camera comes to where the marker is.
func _player_height_m(host: int) -> float:
	if host < 0 or host >= _bodies.size() or _player_index < 0 or _player_index >= _bodies.size():
		return 0.0
	var up: Vector3 = _player_up(host, _bodies[host]["sphere"])
	if up == Vector3.ZERO:
		return 0.0
	return _height_above_ground_m(host, _bodies[_player_index]["true_pos"], up)


## How high [param true_pos] (chart units, as every true_pos) stands above [param body]'s drawn ground in the
## direction [param up], in metres; 0 on or under it. One rule for you and for a station.
func _height_above_ground_m(body: int, true_pos: Vector3, up: Vector3) -> float:
	var from_centre_m: float = true_pos.distance_to(_bodies[body]["true_pos"]) / UNITS_PER_METRE
	return maxf(0.0, from_centre_m - float(_bodies[body]["radius_m"]) * _surface_at(body, up))


## True while you stand on something — a body, a station's deck — rather than float: the server's own
## weightless state (Player.floating), replicated and published only after Player.ZERO_G_GRACE, so a jump
## never flickers it. Off the ground your marker is a bare point (see _place_player_marker).
func _player_grounded() -> bool:
	return not (_player is Player and (_player as Player).floating)


## Where you stand, as a direction in the HOST BODY's own frame — the same thing a town's record
## carries, which is what lets the two be framed by one function.
func _player_local_dir(host: int) -> Vector3:
	if host < 0 or host >= _bodies.size() or not is_instance_valid(_player):
		return Vector3.ZERO
	var planet: Planet = _live_planet(str(_bodies[host]["key"]))
	if planet == null:
		return Vector3.ZERO
	var t: float = Globals.sim_time()
	var aboard: Vector3 = _aboard_station_offset(planet, t)
	if aboard != Vector3.ZERO:
		return (_spin_basis(_bodies[host], t).inverse() * aboard).normalized()
	return planet.local_dir_of(_player.global_position)


## Aboard a station orbiting [param planet]: where you are from the planet's centre at time [param t], in its
## non-rotating frame, from the station's own orbit — ZERO when not aboard one, or while its orbit is unknown.
##
## Why not simply through the planet, as for everyone on the ground: a station MOVES against the ground, and
## on a client the planet's turn is refreshed only a few times a second. Read through that stale turn, a
## passenger hopped by up to ~150 m three times a second — at Moi's 7 km, a marker that would not sit still.
## The station's orbit and your place on it are both exact at any instant, and read from one clock.
func _aboard_station_offset(planet: Planet, t: float) -> Vector3:
	var station: OrbitalStation = OrbitalStation.of(_player)
	if station == null or Planet.of(station.get_parent()) != planet:
		return Vector3.ZERO
	var pose: Transform3D = station.orbit_pose_at(t)
	if pose == Transform3D.IDENTITY:
		return Vector3.ZERO
	return pose * (station.global_transform.affine_inverse() * _player.global_position)


## The real body behind a chart entry, or null when it is out of range. The chart reads scene FILES and
## does not need the tree; this is the one place where the live node knows something the file cannot.
func _live_planet(key: String) -> Planet:
	# Once per key and FRAME: PlanetRegistry walks the whole universe tree (thousands of rocks), and this is
	# asked several times a frame — your position, your up, the follow, the view cone.
	if _live_cache.has(key):
		var cached = _live_cache[key]
		if cached == null or is_instance_valid(cached):
			return cached
	var found: Planet = null
	for body: Planet in PlanetRegistry.live_planets():
		if body.planet_data != null and str(body.planet_data.planet_name) == key:
			found = body
			break
	_live_cache[key] = found
	return found


## Follow your own marker, framed on the body you are standing on rather than on yourself — you have
## no radius, so framing on you alone drives the zoom to its floor and shows nothing around you.
func _on_me_pressed() -> void:
	if _player_index < 0 or _player_index >= _bodies.size():
		return
	# Selected is YOU — the panel describes you — while what is WATCHED is the world under your feet,
	# exactly as for a town. That separation is the whole reason this needs no special case.
	# _select, not _cam.select: a town selected before must be let go too, or the panel keeps describing it
	# and the view keeps following it — reopening after a trip does this press for you (_open_on_player).
	_select(_player_index)
	_frame_on_player()


## Live results as you type. Rebuilt wholesale rather than diffed: there are at most eight of them,
## and a list that reorders itself in place is harder to follow than one that simply reappears.
func _on_search_changed(query: String) -> void:
	_drop_results()
	for index: int in StarMapSearch.rank(query, _search_index):
		var entry: Dictionary = _search_index[index]
		var row := Button.new()
		row.text = str(entry["label"])
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.tooltip_text = str(entry["alt"])
		row.pressed.connect(_go_to_result.bind(index))
		_results.add_child(row)


## Enter takes the first result. Typing a name and pressing Enter is the fast path; having to then aim
## at a list would undo the point of typing in the first place.
func _on_search_submitted(query: String) -> void:
	var found: Array[int] = StarMapSearch.rank(query, _search_index)
	if not found.is_empty():
		_go_to_result(found[0])


## Go to what was picked from the list: the body, and — when the result was one of its towns — the town
## as well, framed close enough that its marker is actually on screen when the camera arrives.
func _go_to_result(index: int) -> void:
	if index < 0 or index >= _search_index.size():
		return
	var entry: Dictionary = _search_index[index]
	var body: int = int(entry["body"])
	if body < 0 or body >= _bodies.size():
		return
	var poi: int = int(entry["poi"])
	# A search result is an explicit request to GO there, so it both selects and travels — unlike a
	# click, which only ever answers a question about what is already on screen.
	_cam.select(body, str(_bodies[body]["key"]))
	if poi < 0:
		# A body, a station or you: the double click's own framing, which already tells the three apart.
		# Framed here as a plain body, you and a station — both without a radius — sent the camera to the
		# absolute floor, a kilometre from a point, anchored on something that has no ground.
		_frame_body(body)
		_poi_focus = -1
		_clear_search()
		return
	var radius_units: float = float(_bodies[body]["radius_m"]) * UNITS_PER_METRE
	_cam.watch(body, radius_units, radius_units, _watch_position(), POI_FOCUS_ZOOM)
	_poi_focus = poi
	_clear_search()


## Empty the box and put the result list away — on closing the chart, and once a result has been taken.
## Leaving the list up would cover the very thing you had just asked to look at.
func _clear_search() -> void:
	if not is_instance_valid(_search):
		return
	_search.text = ""
	_search.release_focus()
	_drop_results()


## Take the old rows out of the container BEFORE freeing them. queue_free() is deferred, so a row freed
## and a row added in the same frame are both still children: the list visibly doubled with every
## keystroke, then halved again a frame later.
func _drop_results() -> void:
	for child: Node in _results.get_children():
		_results.remove_child(child)
		child.queue_free()


## Back to the view the chart opens on: the whole system, nothing followed.
func _on_reset_pressed() -> void:
	_cam.reset(_watch_position())


## Keep the starfield between the clip planes, and light up the hovered body's orbit.
func _refresh_rings() -> void:
	var fade: float = _orbit_fade()
	for i: int in range(_bodies.size()):
		var ring: MeshInstance3D = _bodies[i]["ring"]
		if not is_instance_valid(ring):
			continue
		# The selected body's own ring, and the rings of its moons, never fade: at the distance where
		# everything else turns to noise, those two are precisely what you came to look at — the moons'
		# rings are small, centred on the planet, and show the system you are standing in.
		# A station's ring never fades either, selected or not: a few hundred km across, it only means
		# something up close — exactly where the fade has emptied the chart — and _refresh_stations
		# already limits it to there (STATION_VISIBLE_RADII), like its icon.
		var related: bool = _bodies[i].has("station") or (_cam.focus >= 0
				and (i == _cam.focus or int(_bodies[i]["primary"]) == _cam.focus))
		var base: Color = _bodies[i]["ring_colour"]
		var mat: StandardMaterial3D = ring.material_override as StandardMaterial3D
		if mat == null:
			continue
		# Hovered or followed: opaque and lifted toward white, so which ring belongs to what you are
		# pointing at reads instantly among nineteen overlapping curves.
		if i == _hover or i == _cam.focus:
			mat.albedo_color = base.lerp(Color.WHITE, HOVER_LIFT)
			mat.albedo_color.a = HOVER_ALPHA
		else:
			mat.albedo_color = base
		var alpha: float = 1.0 if related else fade
		mat.albedo_color.a *= alpha
		# Hidden outright rather than merely transparent once they have faded: a fully transparent line
		# still costs a draw call and still writes nothing useful.
		ring.visible = alpha > 0.02


## How much of an orbit ring survives at the current distance, from 1 out at system scale to 0 up close.
## Interpolated in the log domain, like everything else that spans this chart's five orders of
## magnitude — a linear ramp would be fully faded across all but the outermost sliver of the range.
func _orbit_fade() -> float:
	var span: float = log(ORBIT_FADE_FULL / ORBIT_FADE_NONE)
	return clampf(log(maxf(_view, 1.0e-4) / ORBIT_FADE_NONE) / span, 0.0, 1.0)


## The orbital plane and the stalks that tie each body to it.
##
## This is what makes an inclined orbit readable. Nineteen ellipses crossing at every angle say nothing
## about which side of the system a body is on; a floor to read heights against, and a line from each
## body down to it, say everything. It fades with the rings, for the same reason: on a planet's surface
## the plane of the system is a line through your feet, and no longer information.
func _refresh_plane() -> void:
	var fade: float = _orbit_fade()
	# The orbits lie in y = 0 of the ABSOLUTE frame, and the scene is drawn offset from it.
	var plane_y: float = -_shift.y
	# The plane itself is ALWAYS drawn: it is the one fixed reference on a chart where everything else
	# moves, and losing it on approach is losing the horizon. The STALKS still go with the rings — they
	# measure a body's height above the plane, which is a system-scale question, and up close they are
	# lines shooting off the screen.
	if is_instance_valid(_grid):
		_grid.refresh(_view, _shift, _camera.global_position, plane_y)
	if not is_instance_valid(_stalks):
		return
	if fade <= 0.02:
		_stalks.mesh = null
		return
	var points := PackedVector3Array()
	var tints := PackedColorArray()
	var eye: Vector3 = _camera.global_position
	for entry: Dictionary in _bodies:
		var key: String = str(entry["key"])
		# The star defines the plane and you are not a body: neither has a height to report. Nor has a
		# station: it is drawn only near its planet, where the stalks have faded, and otherwise hidden.
		if key == STAR_KEY or key == PLAYER_KEY or entry.has("station"):
			continue
		var sphere: MeshInstance3D = entry["sphere"]
		if not is_instance_valid(sphere):
			continue
		var top: Vector3 = sphere.position
		var foot := Vector3(top.x, plane_y, top.z)
		# Sized on the distance to THE FOOT, not to the camera's subject. Seen at a shallow angle the
		# near ground is a fraction of the distance to the body being watched, so a cross scaled on the
		# latter came out ten times too large and scattered great X marks over the plane.
		var arm: float = eye.distance_to(foot) * STALK_FOOT
		# A body sitting in the plane has nothing to say about how far above it is, and a stalk shorter
		# than the cross at its foot reads as a blemish rather than a measurement.
		if absf(top.y - plane_y) <= arm:
			continue
		var tint: Color = entry["ring_colour"]
		tint.a = STALK_ALPHA * fade
		points.append_array([top, foot,
				foot - Vector3(arm, 0.0, 0.0), foot + Vector3(arm, 0.0, 0.0),
				foot - Vector3(0.0, 0.0, arm), foot + Vector3(0.0, 0.0, arm)])
		for _n: int in range(6):
			tints.append(tint)
	if points.is_empty():
		_stalks.mesh = null
		return
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i: int in range(points.size()):
		mesh.surface_set_color(tints[i])
		mesh.surface_add_vertex(points[i])
	mesh.surface_end()
	_stalks.mesh = mesh


## A ring around the body under the cursor, and around the selected one.
##
## This is the feedback the chart had none of: at system scale a body is a disc a few pixels across, and
## nothing whatever told you which one a click was about to take — you found out by clicking.
func _refresh_halo() -> void:
	var mesh := ImmediateMesh.new()
	var drawn: bool = false
	if _cam.focus >= 0 and _cam.focus != _hover:
		drawn = _add_halo(mesh, _cam.focus, Color(1.0, 1.0, 1.0, 0.80)) or drawn
	if _hover >= 0:
		drawn = _add_halo(mesh, _hover, Color(1.0, 1.0, 1.0, 0.42)) or drawn
	_halo.mesh = mesh if drawn else null


func _add_halo(mesh: ImmediateMesh, index: int, colour: Color) -> bool:
	if index < 0 or index >= _bodies.size():
		return false
	# Never around your own marker. The ring exists to say WHICH of nineteen near-identical specks is
	# meant; a red arrow with your name on it needs no help being told apart, and at close range the
	# ring simply drew a circle round half the planet.
	if index == _player_index:
		return false
	var sphere: MeshInstance3D = _bodies[index]["sphere"]
	if not is_instance_valid(sphere):
		return false
	if _bodies[index].has("station") and not _station_shown(index):
		return false  # a station not drawn gets no ring either
	# Floored so a distant body, drawn at the size floor, still gets a ring rather than a dot — and
	# floored against ITS OWN distance, not against the view. The view is the distance to whatever is
	# being watched, which near a planet is its centre thousands of km away; used here it drew rings
	# tens of times too wide around anything that was not the subject.
	var away: float = _camera.global_position.distance_to(sphere.position)
	var drawn: float = sphere.scale.x * MESH_RADIUS
	if away <= 0.0 or drawn / away > HALO_MAX_SHARE:
		return false
	var radius: float = maxf(drawn * HALO_RADIUS, away * 0.014)
	# Drawn in the camera's own plane, so it reads as a circle from wherever you are rather than as an
	# ellipse lying in some arbitrary world plane.
	var right: Vector3 = _camera.global_basis.x * radius
	var up: Vector3 = _camera.global_basis.y * radius
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for i: int in range(HALO_SEGMENTS + 1):
		var angle: float = TAU * float(i) / float(HALO_SEGMENTS)
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(sphere.position + right * cos(angle) + up * sin(angle))
	mesh.surface_end()
	return true


## Where on the ground the cursor is: longitude, latitude and height, beside it.
##
## Once a frame rather than on each mouse move: the body turns and the camera travels under a cursor
## that stays still, and the ground under it changes with them. Only over the body close enough for its
## towns to be drawn, and not while turning the view or pointing at a town, a group or you: a name is
## there already, and the numbers would sit on it.
func _refresh_cursor_readout() -> void:
	if _cursor_readout == null:
		return
	var body: int = _blocker
	var on_a_name: bool = _poi_hover >= 0 or _poi_cluster_hover >= 0 or (_hover >= 0 and _hover == _player_index)
	var on_pad: bool = _pad_points()
	var at: Vector2 = _pointer()
	var text: String = ""
	if body >= 0 and body < _bodies.size() and not _dragging and not on_a_name \
			and is_instance_valid(_bodies[body]["sphere"]):
		var sphere: MeshInstance3D = _bodies[body]["sphere"]
		var key: String = str(_bodies[body]["key"])
		var local: Vector3 = StarMapRelief.surface_hit(_camera.project_ray_origin(at),
				_camera.project_ray_normal(at), sphere.position, sphere.scale.x * MESH_RADIUS,
				sphere.basis.orthonormalized(), key)
		if local != Vector3.ZERO:
			text = cursor_text(key, local, _ground_scale(), float(_bodies[body]["radius_m"]))
			# The weather there, while its layer is drawn (weather debug option).
			var weather: String = _weather.cursor_line(local) if _weather != null and body == _ground_body else ""
			if weather != "":
				text += "   " + weather
	# Over an object on the ground: its name first, then where it stands.
	var title: String = ""
	if _marker_hover != -1 and _markers != null and not _dragging:  # a group is -2 - i (group_id)
		title = _markers.name_of(_marker_hover)
	# On the pad the cross stays with nothing to write: it is what hovers and selects. The mouse off the
	# face reads nothing, whatever lies under where it last was.
	if not on_pad and ((text == "" and title == "") or not _mouse_on_face):
		_cursor_readout.hide_readout()
	else:
		_cursor_readout.show_at(at, text, on_pad, title)


## Is the weather debug option on (Settings > Debug)? It draws the weather over the ground.
func _weather_debug_on() -> bool:
	return SettingsManager.debug.is_on(&"weather_debug")


## On the gamepad the cursor is put away (InputDevice.fit_cursor): the centre of the screen points
## instead — it hovers, selects with A and reads the ground, as the cursor does with the mouse.
func _pad_points() -> bool:
	return InputDevice.last == InputDevice.Kind.GAMEPAD


## Where the chart is pointed at, in the face's pixels: the cursor, or the centre of the face on the
## gamepad.
func _pointer() -> Vector2:
	return _surface.size * 0.5 if _pad_points() else _surface.get_local_mouse_position()


## What the cursor readout says for the ground along [param local] on [param body_key]: longitude and
## latitude to as many decimals as a pixel resolves ([param metres_per_pixel] on a body
## [param radius_m] across), and the height when the body has a relief to read it from.
static func cursor_text(body_key: String, local: Vector3, metres_per_pixel: float,
		radius_m: float) -> String:
	var lonlat: Vector2 = HEALPix.vec2lonlat(local)
	var decimals: int = 3
	if metres_per_pixel > 0.0 and radius_m > 0.0:
		var degrees_per_pixel: float = rad_to_deg(metres_per_pixel / radius_m)
		decimals = clampi(ceili(-log(degrees_per_pixel) / log(10.0)), 1, 6)  # 6: ~0.1 m, for metre zoom
	var number: String = "%." + str(decimals) + "f"
	var lon: String = number % lonlat.x
	var lat: String = number % lonlat.y
	if not StarMapRelief.has_data(body_key):
		return TranslationServer.translate("%%HUD_MAP_CURSOR_LONLAT") % [lon, lat]
	return TranslationServer.translate("%%HUD_MAP_CURSOR") % [lon, lat,
			Globals.format_thousands(StarMapRelief.ground_altitude_m(body_key, local))]


## The side panel: what the scene knows about the followed body. Deliberately the same numbers the
## chart is drawing from, so the panel can never disagree with what you see.
func _refresh_info() -> void:
	# A selected town wins: it is the more precise answer to "what am I looking at", and the body it
	# stands on is named in its own panel anyway.
	if _poi_focus >= 0 and _poi_focus < _poi_layer.entries.size():
		_show_poi_info(_poi_layer.entries[_poi_focus])
		return
	# Nor for YOU: a panel saying only "no orbit of its own" tells nothing (playtest 2026-10-19).
	if _cam.focus < 0 or _cam.focus >= _bodies.size() or _cam.focus == _player_index:
		_info_panel.hide()
		return
	var e: Dictionary = _bodies[_cam.focus]
	var colour: Color = _bodies[_cam.focus]["ring_colour"]
	var rows: Array[String] = []
	rows.append("[b][color=#%s]%s[/color][/b]" % [colour.to_html(false), str(e["name"])])
	rows.append("")
	if e.has("station"):
		_station_rows(e, rows)
		_info_text.text = "\n".join(rows)
		_info_panel.show()
		return
	var radius_m: float = float(e["radius_m"])
	if radius_m > 0.0:
		rows.append(_info_row("%%HUD_MAP_RADIUS", Globals.format_distance(radius_m)))
	var spin: float = float(e["spin_hours"])
	if spin > 0.0:
		rows.append(_info_row("%%HUD_MAP_DAY", tr("%%HUD_MAP_HOURS_VALUE") % spin))
		rows.append(_info_row("%%HUD_MAP_TILT", "%.1f\u00b0" % float(e["tilt_deg"])))
	var orbit: KeplerOrbit = e["orbit"]
	if orbit != null:
		var period_days: float = orbit.period_seconds() / 86400.0
		# Switched at two years, because "0.5 years" is harder to picture than "171 days" and
		# "1460 days" is harder than "4 years".
		var period: String = tr("%%HUD_MAP_DAYS_VALUE") % period_days
		if period_days >= 730.0:
			period = tr("%%HUD_MAP_YEARS_VALUE") % (period_days / 365.25)
		rows.append(_info_row("%%HUD_MAP_YEAR", period))
		var au: float = float(e["orbit_au"])
		if au > 0.0:
			rows.append(_info_row("%%HUD_MAP_SEMI_MAJOR", tr("%%HUD_MAP_AU_VALUE") % au))
		rows.append(_info_row("%%HUD_MAP_DISTANCE_NOW", Globals.format_distance(
				orbit.position_at(Globals.sim_time()).length())))
		var primary: int = int(e["primary"])
		var around: String = str(_bodies[0]["name"]) if primary < 0 \
				else str(_bodies[primary]["name"])
		rows.append(_info_row("%%HUD_MAP_ORBITS", around))
	else:
		rows.append("[i]%s[/i]" % tr("%%HUD_MAP_NO_ORBIT"))
	_info_text.text = "\n".join(rows)
	_info_panel.show()


## What the chart knows about a station: its kind, how high it flies, how its orbit is tilted and how
## long a lap takes — a period in DAYS, as the bodies get, would read "0.1 days" for one lap and a half
## an afternoon.
func _station_rows(e: Dictionary, rows: Array[String]) -> void:
	var site: StationSite = e["station"]
	rows.append(_info_row("%%HUD_MAP_POI_KIND", StarMapPoiLayer.ICONS.kind_label(e["poi"])))
	rows.append(_info_row("%%HUD_MAP_POI_ALTITUDE", Globals.format_distance(float(e["altitude_m"]))))
	rows.append(_info_row("%%HUD_MAP_INCLINATION", "%.1f\u00b0" % site.inclination_deg))
	var seconds: int = int(round((e["orbit"] as KeplerOrbit).period_seconds()))
	rows.append(_info_row("%%HUD_MAP_ORBIT_PERIOD",
			tr("%%HUD_MAP_HOURS_MINUTES_VALUE") % [floori(seconds / 3600.0), floori((seconds % 3600) / 60.0)]))
	var primary: int = int(e["primary"])
	if primary >= 0:
		rows.append(_info_row("%%HUD_MAP_ORBITS", str(_bodies[primary]["name"])))


## What the level design knows about one town. Same shape as the body panel, deliberately: the two are
## read in the same place for the same reason, and a second layout would only make them harder to scan.
func _show_poi_info(poi: Dictionary) -> void:
	var colour: Color = StarMapPoiLayer.ICONS.tint_for(poi)
	var rows: Array[String] = []
	rows.append("[b][color=#%s]%s[/color][/b]" % [colour.to_html(false), str(poi["label"])])
	rows.append("")
	# From the icon table, not from the record: twenty-two of the twenty-seven ship a BLANK poi_type,
	# so reading the export alone would leave most towns with no kind shown at all.
	var kind: String = StarMapPoiLayer.ICONS.kind_label(poi)
	if kind != "":
		rows.append(_info_row("%%HUD_MAP_POI_KIND", kind))
	var population: int = int(poi["population"])
	if population > 0:
		rows.append(_info_row("%%HUD_MAP_POI_POPULATION", Globals.format_thousands(population)))
	var extent: float = float(poi["radius_m"])
	if extent > 0.0:
		rows.append(_info_row("%%HUD_MAP_POI_EXTENT", Globals.format_distance(extent)))
	rows.append(_info_row("%%HUD_MAP_POI_ALTITUDE",
			tr("%%HUD_MAP_METRES_VALUE") % Globals.format_thousands(
					float(poi.get("altitude_m", 0.0)))))
	rows.append(_info_row("%%HUD_MAP_POI_COORDS",
			"%.3f° / %.3f°" % [float(poi["lon"]), float(poi["lat"])]))
	# Every record ships an empty description today; the field is in the export, so it is shown the day
	# somebody writes one rather than needing a code change then.
	var description: String = str(poi["description"])
	if description != "":
		rows.append("")
		rows.append("[i]%s[/i]" % description)
	_info_text.text = "\n".join(rows)
	_info_panel.show()


## One label-and-value line. Shared so the body panel and the town panel cannot drift apart, and so the
## padding lives in exactly one place rather than being counted out by hand in every string.
func _info_row(label_key: String, value: String) -> String:
	# The two spaces are not decoration: rpad only pads a label SHORTER than the width, so "Distance
	# actuelle" — seventeen characters — came out welded to its value. A guaranteed gap costs nothing
	# and no translation can take it away.
	return "%s  [color=#cfd6e0]%s[/color]" % [tr(label_key).rpad(16), value]


## Turns around the FOCUSED body — which is moving, so the target is re-read every frame rather than
## captured on click. That is what makes "follow this planet" work at all.
func _place_camera() -> void:
	# The camera hangs off the subject, which sits just under the origin -- the origin is the ground
	# beneath the camera (see _shift) -- so neither carries a large coordinate of its own.
	var subject: Vector3 = _cam.look_point(_watch_position()) - _shift
	var upright: Vector3 = _cam.direction() * _view
	# ...unless it is leaning about a station: then it has swung off that spot, around the station, and
	# looks at it. Stood upright again the moment there is no station under it to lean about.
	var station: int = _station_under_camera()
	if station < 0:
		_cam.stand_upright()
	if _cam.is_leaning():
		var leaned: Array[Vector3] = _cam.leaning(upright, _bodies[station]["true_pos"] - _shift - subject)
		_camera.look_at_from_position(subject + leaned[0], subject + leaned[1], leaned[2])
	else:
		_camera.look_at_from_position(subject + upright, subject, Vector3.UP)
	# Both planes move with the view: no fixed pair can serve a chart spanning five orders of
	# magnitude. `near` follows the ZOOM — at a fixed 0.05 units, following a moon from 0.01 put it
	# behind the near plane and the screen went black. `far` follows the SYSTEM, not the zoom: tied to
	# the zoom it only reached 100 units while approaching a planet, so the outer orbits were cut away
	# and came back on zooming out.
	# The far plane comes IN as the rings fade out, and that is what buys the near plane the room to let
	# you down to a surface.
	#
	# It used to stand at three system radii whatever the distance, so the depth-ratio guard below held
	# `near` at 3e-5 units — thirty km — for good. Over a planet that is harmless; over a five-hundred
	# km moon, whose surface sits twenty-five km from the camera at full approach, it clipped the very
	# thing you had come to look at. Nothing is lost by pulling it in: past this range the outer rings
	# are already gone and the other bodies are sub-pixel.
	# StarMapCamera.LOCAL_REACH itself gives way right down on a surface: keeping moons in frame is worth
	# nothing a few metres above the ground, and every unit of far plane costs near plane. The rule is the
	# camera's (StarMapCamera.clip_planes): the near plane follows the GAP to the ground,
	# never the distance to the body's centre, and never stands in front of YOUR marker, which is drawn
	# over everything (over a station the ground is 400 km down, and Moi brings the camera 7 km above you).
	var radius: float = 0.0
	var peak: float = 0.0
	var index: int = _cam.anchor_body
	if index >= 0 and index < _bodies.size():
		radius = float(_bodies[index]["radius_m"]) * UNITS_PER_METRE
		peak = StarMapRelief.peak_m(str(_bodies[index]["key"])) * UNITS_PER_METRE
	var planes: Vector2 = StarMapCamera.clip_planes(_gap(), _view, _view - radius, radius, peak,
			_system_radius * 3.0 * _orbit_fade(), _protected_distance())
	_camera.far = planes.y
	_camera.near = planes.x


## The camera's gap to the ground under it, in units: the height everything near the surface is decided
## from -- the zoom step, the near plane, the scale bar. Kept a hair above zero so nothing divides by it.
func _gap() -> float:
	return maxf(_view - _guard_radius(), StarMapCamera.SURFACE_CLEARANCE_M * StarMapCamera.METRE * 0.5)


## The selected station the camera is standing over, or -1: the one case where the orbit gesture turns
## about a place rather than about the world under it (StarMapCamera.lean).
##
## "Over" is what going to a station leaves you: on its vertical, and further out than it is. A station
## merely selected from across the planet is not that — the gesture there still turns the planet, as it
## does for everything else, and leaning about a point at the edge of the view would throw the camera
## sideways by the width of the screen.
func _station_under_camera() -> int:
	var index: int = _cam.focus
	if index < 0 or index >= _bodies.size() or not _bodies[index].has("station"):
		return -1
	var body: int = int(_bodies[index]["primary"])
	if body != _cam.anchor_body or _cam.is_travelling():
		return -1
	var out: Vector3 = _bodies[index]["true_pos"] - _bodies[body]["true_pos"]
	if out.length() >= _cam.distance() or out.normalized().dot(_cam.direction()) < STATION_ON_AXIS:
		return -1
	return index


## How far the nearest thing the near plane must never cut is from the camera, in units, or 0 for none: your
## marker, and a selected station — points above the ground the plane otherwise follows. From where they are
## TRACKED: this is asked before anything is placed for the frame. Off the ground that is the very point; on
## it, your marker stands on the drawn relief, a hair away.
func _protected_distance() -> float:
	var nearest: float = 0.0
	for i: int in [_player_index, _cam.focus]:
		if i < 0 or i >= _bodies.size() or (i != _player_index and not _bodies[i].has("station")):
			continue
		var d: float = _camera.position.distance_to(_bodies[i]["true_pos"] - _shift)
		if d > 0.0 and (nearest == 0.0 or d < nearest):
			nearest = d
	return nearest


## What the camera is aimed at — which is NOT what is selected. Reading "no selection" as "the origin"
## is precisely what used to fly the camera into the star on a stray click.
##
## The TRUE position, not the drawn one: the star is drawn nearer than it is, and aiming at its proxy
## would put the camera a few view-widths from wherever you happened to be standing.
func _watch_position() -> Vector3:
	var index: int = _cam.anchor_body
	if index < 0 or index >= _bodies.size():
		return _cam.anchor
	return _bodies[index]["true_pos"]


## A deliberate zoom — wheel or key — and it closes on what is SELECTED.
##
## Selecting still moves nothing by itself; that contract stands, and it is why a click does not travel.
## But a zoom IS a deliberate act, and it would be perverse for it to converge on the centre of the
## system while the panel beside it describes the moon you have just clicked. Zooming in then walked
## past the thing you had asked about.
##
## So the first notch after a selection re-centres on it, at the distance ALREADY in use: the gesture
## decides how close, this only decides towards what. Every zoom goes through here, so the rule cannot
## hold for the wheel and not for the keys.
func _zoom_by(factor: float) -> void:
	if _pins != null:
		_pins.clear_pin()
	_anchor_on_selection()
	_cam.scale_zoom(factor, _guard_radius())


## Point the camera at the selection without changing how far away it is.
##
## A travel, because the origin of the whole chart moves with what is watched: re-anchoring between two
## frames would teleport the view. Animated, it reads as the camera turning to face what you asked
## about — which is what it is.
func _anchor_on_selection() -> void:
	var body: int = _cam.focus
	if body == _player_index:
		# You have no radius of your own. What the camera can watch is the world under your feet, which
		# is the same answer every other path here gives.
		body = _nearest_body_to_player()
	elif body >= 0 and body < _bodies.size() and _bodies[body].has("station"):
		# Nor has a station: the camera watches the planet it orbits (see _frame_body). Anchored on the
		# station itself, the first wheel notch kept the distance to the PLANET's centre and flew 6 800 km out.
		body = int(_bodies[body]["primary"])
	if body < 0 or body >= _bodies.size() or _cam.anchor_body == body:
		return
	# Framing of one against the distance already in use: a re-centring, never an approach. Guarded on
	# the mean radius rather than the local ground — this body is not the one the camera has been
	# watching, so there is no direction on it to ask about yet.
	_cam.watch(body, _cam.distance(), float(_bodies[body]["radius_m"]) * UNITS_PER_METRE,
			_watch_position(), 1.0)


## Radius, in units, of whatever the camera is aimed at — the thing it must not end up inside.
func _guard_radius() -> float:
	# What the camera WATCHES, not what is selected: the clearance protects the thing it could fly into.
	var index: int = _cam.anchor_body
	if index < 0 or index >= _bodies.size():
		return 0.0
	# Against the ground UNDER THE CAMERA, not the reference sphere and not the highest summit anywhere.
	#
	# The mean radius is what let the camera fly through a mountain range and out the far side, since
	# the relief is exaggerated and stands well proud of it. The global summit fixed that and cost too
	# much in exchange: over a plain a hundred km below the highest peak, it held the camera a hundred
	# km higher than it needed to be. The local ground gives both — never inside the planet, and as low
	# over a plain as the plain allows.
	#
	# Not floored at the reference sphere: in a basin (Tarsis III goes 1 700 m below it) that floor held
	# the camera up to 1.7 km above the ground it was approaching.
	var dir: Vector3 = _cam.direction()
	var frame: int = Engine.get_process_frames()
	if int(_guard_memo[0]) == frame and _guard_memo[1] == dir and int(_guard_memo[3]) == index:
		return float(_guard_memo[2])
	var here: float = _surface_at(index, dir)
	var guard: float = float(_bodies[index]["radius_m"]) * UNITS_PER_METRE * here
	_guard_memo = [frame, dir, guard, index]
	return guard


## The guard as the height FIELD gives it, floored at the reference sphere: what chooses the ground's
## level (_altitude_m). Never the drawn surface: the drawn surface depends on the level, the level on
## the altitude -- the very cycle the ground rewrite removed.
func _field_guard_radius() -> float:
	var index: int = _cam.anchor_body
	if index < 0 or index >= _bodies.size():
		return 0.0
	var sphere: MeshInstance3D = _bodies[index]["sphere"]
	if not is_instance_valid(sphere):
		return float(_bodies[index]["radius_m"]) * UNITS_PER_METRE
	var local: Vector3 = sphere.basis.orthonormalized().inverse() * _cam.direction()
	var here: float = maxf(StarMapRelief.surface_factor(str(_bodies[index]["key"]), local), 1.0)
	return float(_bodies[index]["radius_m"]) * UNITS_PER_METRE * here


## Where the ground stands UNDER [param world_up], as a multiple of the body's reference radius.
##
## The local answer, not the global one. Asking for the highest summit anywhere is right for a promise
## the camera must keep everywhere — "never inside the planet" — and badly wrong for a measurement of
## the ground actually in front of you: the two differ by the whole relief of the body, a hundred and
## fifty exaggerated km on Tarsis III.
func _surface_at(index: int, world_up: Vector3) -> float:
	if index < 0 or index >= _bodies.size():
		return 1.0
	var sphere: MeshInstance3D = _bodies[index]["sphere"]
	if not is_instance_valid(sphere):
		return 1.0
	var key: String = str(_bodies[index]["key"])
	# Answered from the height FIELD, whether or not a relief mesh happens to be on screen yet.
	#
	# It used to answer 1.0 — the plain sphere — until the mesh existed, on the reasoning that the guard
	# should protect what is drawn. That reasoning breaks on exactly the gesture that needs it most: a
	# double click travels to a body the chart has never been close to, so the mesh is not built when
	# the destination is computed. The camera was sent to the mean sphere plus five hundred metres, the
	# relief arrived a moment later, and the ground rose seventy exaggerated km through the lens.
	#
	# Being told about relief that is not yet drawn costs a little distance for a frame or two. Not
	# being told costs the inside of a mountain.
	var local: Vector3 = sphere.basis.orthonormalized().inverse() * world_up
	# On the body whose ground is drawn: the SURFACE DRAWN, where you see it -- the game's chunks near the
	# player, the chart's tiles elsewhere (DrawnGround) -- so the camera stops two metres above what is on
	# screen, not above a reading that disagrees with it by tens of metres between samples.
	if index == _ground_body and _drawn != null:
		return _drawn.dist(local.normalized()) / StarMapRelief.terrain_radius_m(key, float(_bodies[index]["radius_m"]))
	# At a level fixed for the body, never at the level being drawn. Asking at the drawn level is what
	# closed the loop: the reading set the guard, the guard set the altitude, the altitude chose the
	# level, and the level chose the reading. And because that fixed level is also the finest the chart
	# will ever draw, the reading is never coarser than what is on screen — so the guard cannot end up
	# below visible terrain, which is the one error here that puts the camera inside a mountain.
	return StarMapRelief.surface_factor(key, local)


## Is [param point] on the far side of the body that currently fills the screen?
##
## Labels are drawn with no_depth_test, which is what keeps a name legible over the body it belongs to
## — and also what let the star's name sit calmly in the middle of a planet it was three astronomical
## units behind. A plain ray-sphere test against the one body big enough to hide anything settles it.
func _hidden_behind(point: Vector3) -> bool:
	if _blocker < 0 or _blocker >= _bodies.size():
		return false
	return _behind_sphere(point, _bodies[_blocker]["sphere"])


## Is [param point] hidden by the drawn body [param sphere], seen from the camera? A ray-sphere test.
func _behind_sphere(point: Vector3, sphere: MeshInstance3D) -> bool:
	if not is_instance_valid(sphere):
		return false
	var eye: Vector3 = _camera.global_position
	var to_point: Vector3 = point - eye
	var reach: float = to_point.length()
	if reach <= 0.0:
		return false
	var dir: Vector3 = to_point / reach
	var to_centre: Vector3 = sphere.position - eye
	var along: float = to_centre.dot(dir)
	# Behind the camera, or further away than the point itself: it cannot be in the way. This is also
	# what keeps a body from hiding its own name, and a marker from hiding under the ground it sits on.
	if along <= 0.0 or along >= reach:
		return false
	var perp_sq: float = to_centre.length_squared() - along * along
	var radius: float = sphere.scale.x * MESH_RADIUS
	return perp_sq < radius * radius


## Left click: select the body under the cursor, or deselect when it lands on nothing.
##
## The deselect branch is the fix for a real bug. The old code wrote the pick result straight into
## _focus, so a miss stored -1 — which _focus_position() reads as "the origin", and the origin is the
## star. The zoom was left alone, because its reset sat inside the `hit >= 0` branch: clicking empty
## space while following a moon at 0.01 units aimed the camera at a star 0.571 units in radius, from
## 0.01 away. You ended up inside it, staring at black, with only Reset to get out.
func _select(hit: int) -> void:
	if hit < 0:
		_deselect()
		return
	_poi_focus = -1
	_cam.select(hit, str(_bodies[hit]["key"]))


## Travel to a body and frame it — the double click.
func _frame_body(index: int) -> void:
	if index < 0 or index >= _bodies.size():
		return
	# Your own marker is not a body, it is a PLACE, and double-clicking it means the same thing as the
	# Moi button. Framed as a body it has no radius, so the distance falls to its floor and the camera
	# ends up inside the planet the marker is standing on — the very defect the two other paths were
	# unified to remove. This was the third door into it.
	if index == _player_index:
		_frame_on_player()
		return
	# A station is a PLACE above a world, like a town is one on it: go to its planet and turn it until
	# the station faces you. Framed as a body it has no radius, and the camera ended up next to a dot
	# with the planet filling the screen behind it.
	#
	# From PLACE_FOCUS_ALTITUDE_M above the STATION, not the towns' standard framing: that one stops 1.05
	# radii out — 318 km over the ground — and a station 400 km up was behind the camera. The same rule as
	# yours (_frame_on_player), from the same height helper. Followed afterwards: see _followed_normal.
	if _bodies[index].has("station"):
		var body: int = int(_bodies[index]["primary"])
		var sphere: MeshInstance3D = _bodies[body]["sphere"]
		var outward: Vector3 = (_bodies[index]["true_pos"] - _bodies[body]["true_pos"]).normalized()
		var height_m: float = _height_above_ground_m(body, _bodies[index]["true_pos"], outward)
		_frame_on_surface(body, sphere.basis.orthonormalized().inverse() * outward,
				height_m + PLACE_FOCUS_ALTITUDE_M)
		return
	var radius_units: float = float(_bodies[index]["radius_m"]) * UNITS_PER_METRE
	_cam.watch(index, radius_units, radius_units, _watch_position())


## Travel to the body carrying [param poi] and turn it so the town faces you.
func _frame_poi(poi_index: int) -> void:
	if poi_index < 0 or poi_index >= _poi_layer.entries.size():
		return
	_frame_on_surface(_blocker, _poi_layer.entries[poi_index]["dir"])


## Show one of the player's own points of interest on the chart: go to the body it stands on, wait
## for the chart to have got there, then turn the body until the point faces you.
##
## A coroutine, and the wait is the whole of the difficulty. The camera TRAVELS (StarMapCamera
## animates the move), and the layer only reloads a body's points once that body is the one looms
## largest on screen ([method _poi_body]) — so asking for the marker one frame after framing answers
## with whatever the chart was looking at before. Hence the poll: it ends the moment the index shows
## up, and gives up rather than hanging on a view that never came.
##
## Answers whether the point could be shown. A false means either the point is not in the scope this
## player can read, or its body is not in the chart at all — both of which the caller should say out
## loud rather than opening an empty view.
func focus_service_poi(poi_id: String) -> bool:
	if poi_id == "" or not is_instance_valid(_camera):
		return false
	if await _focus_mission_site(poi_id):
		return true
	# The list is fetched when the chart opens, and that fetch is an await: asking a moment after the
	# chart came up would otherwise find it empty and fall through to a fetch of its own for a point
	# the list already holds.
	if _service_pois.is_empty():
		if await MissionPoiCache.ensure_loaded():
			_push_service_pois()
	# Looked up, and fetched when this session has no record of it: a point belonging to someone
	# else's contract is not in the player's own list, yet the player can still read it and should
	# still be shown it. This is the one await of the lookup.
	var entry: Dictionary = await _adopt_service_poi(poi_id)
	if entry.is_empty():
		return false
	var key := str(entry.get("scene", ""))
	var body := _index_of_key(key)
	if body < 0:
		return false
	_cam.select(body, key)
	# Framed FROM the point, not merely at the body: the same call a double click on a town makes, so
	# a point asked for from a list lands on the chart exactly where a click on its badge would.
	_frame_on_surface(body, entry["dir"] as Vector3)
	for step: int in range(FOCUS_WAIT_FRAMES):
		if not is_open():
			return false
		var found := _poi_index_of(poi_id)
		if found >= 0:
			_poi_focus = found
			_frame_poi(found)
			return true
		await get_tree().process_frame
	return false


## Go to the zone of one of the player's missions whose point of interest is [param poi_id] (an
## inspection's, MissionSites): framed from above, at the height a place is shown from. False when no
## held mission has such a zone.
##
## Before the service's points: a zone is drawn by MissionSites, not by the points' layer, and its
## point is private -- asked for as a point, it was never found (playtest 2026-11-11).
func _focus_mission_site(poi_id: String) -> bool:
	var site: Dictionary = MissionSites.site_of_poi(poi_id)
	if site.is_empty():
		await MissionSites.refresh()  # the mission may have been taken a moment ago
		if not is_instance_valid(self):
			return false
		site = MissionSites.site_of_poi(poi_id)
	if site.is_empty():
		return false
	return _focus_local_place(_index_of_key(str(site.get("scene", ""))), site["position"], PLACE_FOCUS_ALTITUDE_M)


## Go to [param at] on [param body]: a place in metres from the body's centre, in the body's OWN frame
## (Planet.to_local) -- the frame every service place is written in, and the one [method _frame_on_surface]
## turns onto the drawn sphere. Framed from [param altitude_m] above the ground there; 0 frames it as a town.
## False when the body is not on the chart or the place is its very centre.
## [param exact]: that height even when the view is already closer (a machine, focus_machine).
func _focus_local_place(body: int, at: Vector3, altitude_m: float, exact: bool = false) -> bool:
	if body < 0 or body >= _bodies.size() or at.is_zero_approx():
		return false
	_cam.select(body, str(_bodies[body]["key"]))
	_frame_on_surface(body, at.normalized(), altitude_m, exact)
	return true


## Frame the chart on the machine [param machine_id] (a repair mission's `machineId`: a broken machine's
## MachineBreakdown.machine_id, or the uuid of a damaged object ARES Infra wants repaired), when it is loaded
## around the player: the mission only knows its village, and "the lift of M0001" is one of several. False
## when the machine is not loaded here -- the caller then shows the village's point instead.
func focus_machine(machine_id: String) -> bool:
	if machine_id == "" or not is_instance_valid(_camera) or not is_inside_tree():
		return false
	RepairTarget.set_located(machine_id)  # orange on the chart, held or not yet
	var machine_host := RepairTarget.host_of(get_tree(), machine_id)
	var planet: Planet = SurfaceProbe.planet_of(machine_host) if machine_host != null else null
	if planet == null:
		return false
	for body: int in _bodies.size():
		var key := str(_bodies[body]["key"])
		if _live_planet(key) != planet:
			continue
		# At that height whatever the view was: a truck seen from 2 m is a grey screen (playtest 2026-12-23).
		return _focus_local_place(body, planet.local_dir_of(machine_host.global_position), MACHINE_FOCUS_ALTITUDE_M,
				true)
	return false


## Show a mission's place: the first of [param targets] (MissionLocate.targets, the step under way's
## place first) the chart can show, whatever it is. False when none could be: the caller says so.
## A coroutine -- a point of interest may have to be fetched.
##
## The town selected before is dropped first. The follow (_follow_place) knows a town by its INDEX in the
## layer, and the layer is rebuilt when a fetched point joins it: the same index then named another town,
## and the next frame "followed" the camera by the angle between the two -- up to half the planet.
func focus_mission_targets(targets: Array) -> bool:
	if not is_instance_valid(_camera):
		return false
	_poi_focus = -1
	for target: Variant in targets:
		if not (target is Dictionary):
			continue
		var via: String = await _focus_mission_target(target)
		if via != "":
			if LocateProbe.enabled():
				LocateProbe.note_try(_locate_try_facts(target, via))
				_probe_after_travel(target)
			return true
		LocateProbe.note_try({"target": target, "shown": false})
	return false


## Frame [param target] (a MissionLocate target) and answer how ("machine", "position", "poi",
## "position_on_player_body", "village"), or "" when the chart could not. In this order: the broken
## machine itself when it is loaded here; the position the mission carries, on the body it names -- no
## lookup, no fetch, the exact spot; its point of interest (an inspection's zone, or a point the service
## hands out, which names its body); the position again on the body the player stands on, for a place
## whose body the mission does not name (a warehouse); the town of its village's name.
func _focus_mission_target(target: Dictionary) -> String:
	var at: Vector3 = target.get("position", Vector3.ZERO)
	var scene := str(target.get("scene", ""))
	if focus_machine(str(target.get("machine", ""))):
		return "machine"
	if scene != "" and _focus_local_place(_index_of_key(scene), at, PLACE_FOCUS_ALTITUDE_M):
		return "position"
	var poi := str(target.get("poi", ""))
	if poi != "":
		if await focus_service_poi(poi):
			return "poi"
	if scene == "" and _focus_local_place(_nearest_body_to_player(), at, PLACE_FOCUS_ALTITUDE_M):
		return "position_on_player_body"
	if _focus_village(str(target.get("village", "")), scene):
		return "village"
	return ""


## Go to the town called [param village] on the body [param scene] names (the player's when ""): the
## chart's own towns and the service's points, matched on their name or their label, case aside. Framed
## as a double click on the town frames it. False when the body holds no such town.
func _focus_village(village: String, scene: String) -> bool:
	if village == "":
		return false
	var body: int = _index_of_key(scene) if scene != "" else _nearest_body_to_player()
	if body < 0:
		return false
	var wanted := village.to_lower()
	for entry: Dictionary in StarMapPoi.merged_for(str(_bodies[body]["key"]), _service_pois):
		if str(entry.get("name", "")).to_lower() == wanted or str(entry.get("label", "")).to_lower() == wanted:
			return _focus_local_place(body, entry["dir"], 0.0)
	return false


## Where the camera is heading (its target yaw and pitch, not the blend under way), in the drawn frame.
func _camera_aim() -> Vector3:
	return Vector3(cos(_cam.pitch) * sin(_cam.yaw), sin(_cam.pitch), cos(_cam.pitch) * cos(_cam.yaw))


## The locate probe's facts on [param target] once framed ([param via], _focus_mission_target): the body
## the camera went to, the direction the mission gave and the one the camera aims at, each in every frame.
func _locate_try_facts(target: Dictionary, via: String) -> Dictionary:
	var body: int = _cam.anchor_body
	var facts := {"target": target, "shown": true, "via": via, "body_index": body}
	if body < 0 or body >= _bodies.size() or not is_instance_valid(_bodies[body]["sphere"]):
		return facts
	var drawn: Basis = (_bodies[body]["sphere"] as MeshInstance3D).basis
	var planet_basis: Variant = _live_planet_basis(body)
	var given: Vector3 = target.get("position", Vector3.ZERO)
	facts["body_key"] = str(_bodies[body]["key"])
	facts["given_position_m"] = given
	facts["given"] = LocateProbe.direction_facts(given, drawn, planet_basis)
	facts["aimed"] = LocateProbe.direction_facts(body_local_offset(drawn, _camera_aim()), drawn, planet_basis)
	facts["drawn_basis"] = LocateProbe.basis_facts(drawn)
	facts["chart_spin_basis"] = LocateProbe.basis_facts(_spin_basis(_bodies[body], Globals.sim_time()))
	if planet_basis is Basis:
		facts["planet_global_basis"] = LocateProbe.basis_facts(planet_basis)
	return facts


## The live planet's global_basis for [param body] (the world turn of its own frame), null when it is not
## loaded: what the locate probe compares the drawn sphere's basis with.
func _live_planet_basis(body: int) -> Variant:
	var planet: Planet = _live_planet(str(_bodies[body]["key"]))
	if planet == null:
		return null
	return planet.global_basis


## The camera once its travel to [param target] is over (two seconds at 60 fps, or the chart closed), for
## the locate probe, with the angle between where it looks from and the place the mission gave.
func _probe_after_travel(target: Dictionary) -> void:
	for step: int in range(2 * FOCUS_WAIT_FRAMES):
		if not is_inside_tree() or not is_open():
			break
		await get_tree().process_frame
	if not is_instance_valid(self):
		return
	var after := locate_probe_facts()
	var camera: Dictionary = after.get("camera", {})
	if camera.has("local"):
		after["camera_to_given_deg"] = LocateProbe.arc_deg(camera["local"], target.get("position", Vector3.ZERO))
	LocateProbe.note("after", after)


## What the locate probe reads of the chart now: the body the camera watches, where the camera is and
## looks from, in every frame, and where the player stands on that body. Only the camera's distance and
## position when the chart watches no body.
func locate_probe_facts() -> Dictionary:
	var body: int = _cam.anchor_body
	var facts := {"chart_open": is_open(), "body_index": body, "camera_distance_units": _cam.distance(),
		"camera_global_position": _camera.global_position if is_instance_valid(_camera) else Vector3.ZERO}
	if body < 0 or body >= _bodies.size() or not is_instance_valid(_bodies[body]["sphere"]):
		return facts
	var drawn: Basis = (_bodies[body]["sphere"] as MeshInstance3D).basis
	var planet_basis: Variant = _live_planet_basis(body)
	var camera_local: Vector3 = body_local_offset(drawn, _cam.direction())
	var player_local: Vector3 = _player_local_dir(body)
	facts["body_key"] = str(_bodies[body]["key"])
	facts["camera"] = LocateProbe.direction_facts(camera_local, drawn, planet_basis)
	facts["camera_aim"] = LocateProbe.direction_facts(body_local_offset(drawn, _camera_aim()), drawn, planet_basis)
	facts["player"] = LocateProbe.direction_facts(player_local, drawn, planet_basis)
	facts["camera_to_player_deg"] = LocateProbe.arc_deg(camera_local, player_local)
	facts["drawn_basis"] = LocateProbe.basis_facts(drawn)
	if planet_basis is Basis:
		facts["planet_global_basis"] = LocateProbe.basis_facts(planet_basis)
	var located := RepairTarget.located()
	if located != "" and _markers != null:
		var host := RepairTarget.host_of(get_tree(), located)
		var marker := RepairTarget.own_marker(host) if host != null else null
		facts["located_machine"] = {"id": located, "loaded": host != null, "has_marker": marker != null,
			"marker": _markers.probe_facts(marker) if marker != null else {}, "gap_m": _gap() / UNITS_PER_METRE}
	return facts


## How many frames [method focus_service_poi] waits for the camera's travel to bring its body big
## enough for the layer to draw its points. A second at 60 fps: the travels here are short and the
## body is large on screen by the end of them, so the wait ends long before it would matter.
const FOCUS_WAIT_FRAMES: int = 60


## The chart's own entry for [param poi_id], or {} when this session holds no record of it.
##
## Pure by design: it only reads what the chart already has, so it cannot be a coroutine and cannot
## need an [code]await[/code] at the call site. Fetching is [method _adopt_service_poi]'s job — an
## await has no business hiding inside a lookup, where a caller reasonably types the call without one
## and Godot only says so at compile time.
func _service_poi_entry(poi_id: String) -> Dictionary:
	var record := _service_poi_record(poi_id)
	if record.is_empty():
		return {}
	return StarMapPoi.service_entry(record, str(record.get("scene", "")))


## Look [param poi_id] up and, when this session has no record of it, fetch it from the service.
##
## A point can be readable — public, or one a mission grants — without being in the caller's own
## list, and answering "you have no such point" because it was not in a list nobody asked for would
## be a lie. The record joins the chart's own list rather than [MissionPoiCache]: the mission builder
## offers only the player's own points, and adopting someone else's there would put it in a list
## meant for choosing.
func _adopt_service_poi(poi_id: String) -> Dictionary:
	var entry := _service_poi_entry(poi_id)
	if not entry.is_empty():
		return entry
	var fetched: Dictionary = await PlayerServices.poi_get(poi_id)
	if not bool(fetched.get("ok", false)):
		return {}
	var data: Variant = fetched.get("data")
	if not (data is Dictionary):
		return {}
	var record := data as Dictionary
	_service_pois.append(record)
	if _poi_layer != null:
		_poi_layer.set_service_pois(_service_pois)
	return StarMapPoi.service_entry(record, str(record.get("scene", "")))


## The service's own record of [param poi_id], or {} when this session holds none.
func _service_poi_record(poi_id: String) -> Dictionary:
	for record: Variant in _service_pois:
		if record is Dictionary and str((record as Dictionary).get("id", "")) == poi_id:
			return record as Dictionary
	return {}


## Index of the layer's entry carrying [param poi_id], or -1 when the body being drawn has not
## loaded it (or is not its body).
func _poi_index_of(poi_id: String) -> int:
	for i: int in range(_poi_layer.entries.size()):
		if StarMapPoi.holds_service_id(_poi_layer.entries[i], poi_id):
			return i
	return -1


## Go down onto a group of towns until it comes apart — the click on a marker carrying a number.
##
## The group exists because its towns share a few pixels, so the height asked for is the one at which
## the ground they cover fills [constant CLUSTER_OPEN_FILL] of the screen: from there they are badges
## again, or smaller groups to open in turn. Never lower than the height a single place is shown from —
## towns standing on the very same spot would otherwise call the camera down to the floor.
func _open_poi_cluster(first: int) -> void:
	var extent: Dictionary = _poi_layer.cluster_extent(first)
	if extent.is_empty() or _blocker < 0:
		return
	var across_m: float = 2.0 * float(extent["spread"]) * float(_bodies[_blocker]["radius_m"])
	_frame_on_surface(_blocker, extent["dir"], maxf(PLACE_FOCUS_ALTITUDE_M,
			across_m / (StarMapCamera.SCREEN_SPAN * CLUSTER_OPEN_FILL)))


## Go to a PLACE ON A BODY: frame the body, and turn it until the place faces you.
##
## The single path for a town and for your own marker alike, and it exists because they were two.
## Framing a town watched the planet; framing yourself watched the marker, a point standing on its
## surface. Every consequence of that difference turned out to be a defect: the distance floor cleared
## a whole planet and held the camera 6 466 km off, the orbit sensitivity subtracted a radius from a
## height and froze, the marker sized itself on the wrong distance and covered the screen, and the
## camera needed a special correction to stop it sinking underground.
##
## A place on a world is reached by going to the world. There is nothing left to special-case.
##
## [param altitude_m], when positive, asks for a definite height above the ground AT THAT VERY POINT
## rather than the proportional framing a town gets — which is what "show me where I am" means. Never closer
## than the view already is, unless [param exact].
func _frame_on_surface(body: int, local_dir: Vector3, altitude_m: float = 0.0, exact: bool = false) -> void:
	if body < 0 or body >= _bodies.size() or float(_bodies[body]["radius_m"]) <= 0.0:
		return
	# The place is turned onto the screen through the sphere's basis, and the sphere is turned only once a
	# frame has dressed it. Opening the chart builds it afresh: framed in the same breath (a kiosk's
	# "Locate", the chart reopened where you left it), the place went through an UNTURNED sphere, and once
	# the body took its tilt and spin the camera stood 15 degrees away (playtest 2026-11-28: M0001-A,
	# 39.43 W 25.15 N, framed at 26.30 W 13.29 N -- exactly Tarsis III's 15 degree tilt and its turn then).
	if not _dressed:
		_process(0.0)
	var radius_units: float = float(_bodies[body]["radius_m"]) * UNITS_PER_METRE
	var sphere: MeshInstance3D = _bodies[body]["sphere"]
	var world_up: Vector3 = Vector3.ZERO
	if is_instance_valid(sphere) and local_dir.length_squared() > 0.0:
		world_up = (sphere.basis.orthonormalized() * local_dir).normalized()
	# The ground under THAT point, never the mean sphere — for the guard as well as for the height asked
	# for. Five hundred metres taken from the mean sphere, while you stand on a plateau three km up, is
	# five hundred metres UNDER the rock you are standing on.
	var ground: float = radius_units * _surface_at(body, world_up)
	var framing: float = POI_FOCUS_ZOOM
	if altitude_m > 0.0:
		framing = (ground + altitude_m * UNITS_PER_METRE) / radius_units
	if _cam.anchor_body == body and not exact:
		# Going to a place NEVER pulls back. The standard framing is a floor on how close it brings you,
		# not a distance it insists on: already down among the villages, double-clicking the next one
		# along is a slide across to it, and forcing the standard framing there threw the view back out
		# to planet scale before starting over. Only kept when it is the SAME body — a distance measured
		# against another one means nothing.
		framing = minf(framing, _cam.distance() / radius_units)
	_cam.watch(body, radius_units, ground, _watch_position(), framing)
	if world_up != Vector3.ZERO:
		_cam.aim_from(world_up)


## Nothing followed, and the view backed out to the whole system.
##
## Backing out is deliberate rather than a side effect: this chart has no pan, so the focus is the only
## thing that moves the camera. Merely dropping the target would strand you wherever you happened to be,
## at whatever zoom you had, with no gesture left to recover.
func _deselect() -> void:
	_poi_focus = -1
	_cam.deselect()


## Is the cursor on YOUR marker, the dot or its name? Asked before the towns and the bodies: the marker is
## drawn over everything, so whatever lies beneath it, the cursor is on you. The dot is a few pixels wide;
## the name is what people actually aim at, and a name a click falls straight through reads as broken.
func _player_under(screen_pos: Vector2) -> bool:
	if _player_index < 0 or _player_index >= _bodies.size():
		return false
	var marker: MeshInstance3D = _bodies[_player_index]["sphere"]
	if not is_instance_valid(marker) or not marker.visible or _camera.is_position_behind(marker.global_position):
		return false
	if screen_of(_camera, marker.global_position).distance_to(screen_pos) <= PLAYER_PICK_PX:
		return true
	var name_tag: Label3D = _bodies[_player_index]["label"]
	return is_instance_valid(name_tag) and name_tag.visible and _label_screen_rect(name_tag).has_point(screen_pos)


## Where a fixed-size, billboarded name is on screen, in pixels. fixed_size draws it as if it stood one unit
## from the camera, so its size in pixels is its size in units there (font pixels x pixel_size) times the
## camera's focal length in pixels; it is centred on its position, both ways.
func _label_screen_rect(label: Label3D) -> Rect2:
	var font: Font = label.font if label.font != null else ThemeDB.fallback_font
	var text_px: Vector2 = font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size)
	text_px += Vector2.ONE * float(label.outline_size) * 2.0
	var focal: float = float(_viewport.size.y) * 0.5 / tan(deg_to_rad(_camera.fov) * 0.5)
	var extent: Vector2 = text_px * label.pixel_size * focal
	return Rect2(screen_of(_camera, label.global_position) - extent * 0.5, extent)


## The body under [param screen_pos], or -1 for none. A plain ray-sphere test against what is drawn:
## this world has no physics at all, and giving a chart collision bodies just to be clickable would
## be a lot of machinery for one ray.
func _pick(screen_pos: Vector2) -> int:
	var origin: Vector3 = _camera.project_ray_origin(screen_pos)
	var dir: Vector3 = _camera.project_ray_normal(screen_pos)
	# Two passes, and the order is what makes clicking predictable: a body actually UNDER the cursor
	# always wins over one merely inside the tolerance cone. With a single pass a far-off moon, tiny
	# but near the ray, could beat the planet you were plainly aiming at.
	var exact: int = _pick_pass(origin, dir, false)
	return exact if exact >= 0 else _pick_pass(origin, dir, true)


## Nearest body along the ray. With [param tolerant], a body counts as hit when it falls inside a
## small cone around the ray rather than under it — without which anything drawn a couple of pixels
## wide, which at system scale is most of them, would be unclickable.
func _pick_pass(origin: Vector3, dir: Vector3, tolerant: bool) -> int:
	var best: int = -1
	var best_offset: float = INF
	for i: int in range(_bodies.size()):
		var sphere: MeshInstance3D = _bodies[i]["sphere"]
		if not is_instance_valid(sphere) or not sphere.visible:
			continue  # what is not shown cannot be clicked (a far station, your marker behind a planet)
		var to_centre: Vector3 = sphere.position - origin
		var along: float = to_centre.dot(dir)
		if along <= 0.0:
			continue  # behind us
		var radius: float = sphere.scale.x * MESH_RADIUS
		if tolerant:
			radius = maxf(radius, along * PICK_TOLERANCE)
		var perp_sq: float = to_centre.length_squared() - along * along
		if perp_sq > radius * radius:
			continue
		# Ranked by ANGULAR offset from the cursor, not by distance along the ray. Depth order is the
		# wrong question here: a moon crossing in front of its planet would take a click aimed squarely
		# at the planet's centre, and once a body is drawn big enough for the camera to sit inside it,
		# its near-plane section covers the screen and swallows everything. What you clicked ON is what
		# your cursor is closest to.
		var offset: float = sqrt(maxf(perp_sq, 0.0)) / along
		if offset < best_offset:
			best_offset = offset
			best = i
	return best


## How much GROUND one pixel covers.
##
## Measured at the depth of the GROUND the camera sees, not at the distance to the subject. That derivation
## was wrong by orders of magnitude: for a planet the subject is its centre, while what fills the screen
## is its surface. Two hundred km over a body of radius 6 356 km, those two differ by a factor of thirty —
## the bar read "1 000 km" across a view spanning forty.
func _refresh_scale() -> void:
	if not is_instance_valid(_scale):
		return
	_scale.set_ground_scale(_ground_scale())


func _ground_scale() -> float:
	var height: float = float(_viewport.size.y)
	if height <= 0.0:
		return 0.0
	# Nothing close enough to stand on: the subject's own depth is then the only sensible answer, and
	# it is also the right one, there being no surface in the way.
	var fallback: float = StarMapCamera.SCREEN_SPAN * _view / height / UNITS_PER_METRE
	if _blocker < 0 or _blocker >= _bodies.size():
		return fallback
	var sphere: MeshInstance3D = _bodies[_blocker]["sphere"]
	if not is_instance_valid(sphere):
		return fallback
	var eye: Vector3 = _camera.global_position
	var out: Vector3 = eye - sphere.position
	if out.length() <= 0.0:
		return fallback
	var up: Vector3 = out.normalized()
	var surface: float = sphere.scale.x * MESH_RADIUS * _surface_at(_blocker, up)
	# The point of ground directly under the camera, slid forward when the camera looks ahead until it is
	# in front of the near plane (which follows the ground): the ground the camera actually sees.
	var forward: Vector3 = -_camera.global_basis.z
	var ground: Vector3 = seen_ground(sphere.position + up * surface, up, eye, forward, _camera.near)
	var depth: float = forward.dot(ground - eye)
	if depth <= 0.0:
		return fallback
	# The size of a pixel at that depth, as the perspective draws it: depth over the focal length in pixels.
	# It used to project a short stick laid on that ground with unproject_position. Hundreds of metres up,
	# the chart's units (a billion metres each) put that stick at 1e-8 and the two ends came back either on
	# the same pixel or 200 000 pixels apart, a frame each: the bar read 20 cm or 2 000 km and the canyons,
	# the wind arrows and the cursor's figures, all sized from here, blinked with it (playtest 2026-12-23).
	return metres_per_pixel(depth / UNITS_PER_METRE, _camera.fov, height)


## Where [param world] is on [param camera]'s view, in pixels: the perspective worked out here, from the
## camera's own transform. Camera3D.unproject_position gave points a few metres from the chart's camera
## (whose units are a billion metres) 100 000 pixels out, or on top of one another: the scale bar blinked,
## the markers near the ground all fell into one group and the truck of a repair vanished from the chart
## (playtest 2026-12-23). Behind the camera, far off the view.
static func screen_of(camera: Camera3D, world: Vector3) -> Vector2:
	var local: Vector3 = camera.global_transform.affine_inverse() * world
	var size: Vector2 = camera.get_viewport().get_visible_rect().size
	if local.z >= 0.0 or size.y <= 0.0:
		return Vector2(-1.0e9, -1.0e9)
	var focal: float = size.y * 0.5 / tan(deg_to_rad(camera.fov) * 0.5)
	return size * 0.5 + Vector2(local.x, -local.y) * (focal / -local.z)


## How much ground a pixel covers [param depth_m] in front of a perspective camera of vertical field of
## view [param fov_degrees], on a view [param height_px] pixels high, in the unit of the depth. Pure.
static func metres_per_pixel(depth_m: float, fov_degrees: float, height_px: float) -> float:
	if depth_m <= 0.0 or height_px <= 0.0 or fov_degrees <= 0.0:
		return 0.0
	return depth_m * 2.0 * tan(deg_to_rad(fov_degrees) * 0.5) / height_px


## [param ground] (a point of ground, [param up] its vertical) slid along the ground in the direction
## [param forward] looks, until it is at least twice [param near] in front of [param eye]; unchanged when it
## is already, or when the view is too close to vertical to slide it. Pure.
static func seen_ground(ground: Vector3, up: Vector3, eye: Vector3, forward: Vector3, near: float) -> Vector3:
	var depth: float = forward.dot(ground - eye)
	var wanted: float = 2.0 * near
	if depth >= wanted:
		return ground
	var along: Vector3 = forward - up * forward.dot(up)
	var rate: float = forward.dot(along)
	if rate <= 1.0e-6:
		return ground
	return ground + along * ((wanted - depth) / rate)


## The chart's state, for the debug panel (DevOverlay, Settings > Debug > Star map debug): bodies,
## what is followed, zoom and simulated time, then the relief under the camera. Escaped for BBCode.
func debug_lines() -> PackedStringArray:
	var focused: String = tr("%%HUD_MAP_SYSTEM")
	if _cam.focus >= 0 and _cam.focus < _bodies.size():
		focused = str(_bodies[_cam.focus]["name"])
	# The zoom through the shared distance rule — metres, then km, then millions of km. Printed as
	# "%.2f million km" it read "0.00" for everything under 5 000 km, the whole range a planet is read in.
	# The HEIGHT over the ground under the camera, not the distance to the body's centre: that one read
	# "6 362 km" at every zoom a planet is looked at from (playtest 2026-11-12).
	var lines := PackedStringArray([tr("%%HUD_MAP_READOUT") % [
			_bodies.size(), focused, Globals.format_distance(_gap() / UNITS_PER_METRE), Globals.sim_time()]])
	var relief: String = _relief_readout()
	if relief != "":
		lines.append(relief)
	for i in lines.size():
		lines[i] = ReadoutFormat.escape(lines[i])
	return lines


## Keep the info panel clear of [param px] at the right edge: the debug panel, while it shows over the
## chart. 0 puts it back in its corner. Offsets, not position: the panel is anchored to the right edge,
## and once in the tree its position is measured from the LEFT one, so writing -360 there put the whole
## panel off screen, every time the chart opened.
func set_right_inset(px: float) -> void:
	var width: float = _info_panel.offset_right - _info_panel.offset_left
	_info_panel.offset_left = INFO_PANEL_X - px
	_info_panel.offset_right = _info_panel.offset_left + width


## What the ground under the camera is being drawn from, for the debug panel.
##
## Three facts, and each one answers a question the others cannot. The DEPTH says how fine the ground is;
## the TILE COUNT says whether it is finished, which is what separates a chart still filling in from one
## that has stopped; and the SPACING says what a pixel of it is worth on the real body, which is the only
## one of the three that means anything without knowing how HEALPix is numbered.
##
## It used to report an asked-for level beside an obtained one. There is no longer any difference to
## report: [method StarMapRelief.plan_patch] is already bounded by what the body publishes, so the level
## asked for is the level served.
func _relief_readout() -> String:
	var body: int = _relief_body()
	if body < 0 or body >= _bodies.size():
		return ""
	if _ground == null or _ground_body != body or not _ground.has_tiles():
		return tr("%%HUD_MAP_RELIEF_NONE")
	# The level the GROUND IS KNOWN TO, not the level it is drawn at. They are not the same, and the
	# difference is the whole of what this line is for: over a railway city the chart draws at n1024 from
	# data that stops at n16, and reporting the mesh's fineness there says 198 m of a ground known to
	# 12 km. A readout that flatters the chart is worse than none — it cost three rounds of hunting a
	# defect in the mesh that was never there.
	var got: int = StarMapRelief.data_depth(str(_bodies[body]["key"]), _local_under_camera(body))
	# Ground per sample: the whole sphere shared out over THAT level's tiles, 32 samples a side.
	var spacing: float = PI * float(_bodies[body]["radius_m"]) \
			/ (sqrt(3.0 * PI) * float(maxi(got, 1)) * float(RELIEF_TILE_SAMPLES))
	# Said as a LOD depth rather than as an nside, because that is the number people hold: 0 is the
	# whole world in twelve tiles and each step doubles. nside is the same fact written as 1, 2, 4, 8,
	# which nobody reads as "one level finer". The second number is how many of the level's tiles are
	# up out of how many are wanted — the ground fills in over a few frames, and seeing it fill is the
	# difference between "still working" and "stuck".
	return tr("%%HUD_MAP_RELIEF") % [HEALPix.nside_to_depth(got), _ground.tiles_up(),
			_ground.tiles_wanted(), Globals.format_distance(spacing)]


## Motion during a DRAG is handled here, ahead of the GUI, and nowhere else.
##
## _unhandled_input only runs on what no Control wanted, so dragging the view across a panel, a
## button row or a label simply stopped rotating halfway — the events were being consumed on the way.
## A gesture that has begun owns the mouse until the button comes back up; that holds for every drag
## in every tool, and it is not something the widget under the cursor gets a say in.
func _input(event: InputEvent) -> void:
	if not is_open():
		return
	# Escape closes the chart, exactly as F2 does — but it gets you out of the search box FIRST.
	#
	# Two steps, not one, because they are two different "cancels": while typing, the thing you want to
	# back out of is the box, and shutting the whole screen would also throw away the view you had just
	# travelled to. Handled here rather than left to fall through, since the same key opens the pause
	# menu: unconsumed, closing the chart would hand you the pause menu in the same breath.
	#
	# Closed when the key comes back UP: closed on the press, the game woke with B still down, and B is
	# crouch — the press that closed the chart crouched the player as well (as in the pause menu).
	#
	# Hosted, Escape is the host's: the DataPad backs out of its NAVIGATION tab itself (and out of the
	# search box first, the same two steps), so the chart must not close underneath it.
	if not _hosted:
		if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
			if is_typing():
				_search.release_focus()
			else:
				_close_armed = true
			get_viewport().set_input_as_handled()
			return
		if _close_armed and (event.is_action_released("ui_cancel") or event.is_action_released("pause")):
			_close_armed = false
			close()
			get_viewport().set_input_as_handled()
			return
	# Tab: straight into the search box, as in Google Maps.
	if keys_live and not is_typing() and is_instance_valid(_search) and _search.is_visible_in_tree() \
			and event.is_action_pressed("star_map_search", false, true):
		_search.grab_focus()
		get_viewport().set_input_as_handled()
		return
	if _gestures != null and _gestures.input(event):
		_claim(event)
		return
	if not _dragging:
		return
	# The release too: the button may come back up over a panel, which would keep it from the chart.
	if event.is_action_released("star_map_orbit"):
		_dragging = false
	elif event is InputEventMouseMotion:
		_turn_view((event as InputEventMouseMotion).relative)
	else:
		return
	_claim(event)


## [param event] was the chart's: nothing else acts on it.
##
## But for a mouse button coming back up while the face is in another viewport (the DataPad's, a cab
## screen's). The mouse is carried there by someone who reads it AFTER the chart (WristDatapad,
## PlayerClient for the cab), and the press went through them: kept from the release, that viewport
## went on believing the button held, and a click of ANOTHER button is given to whoever holds the mouse
## -- after a right click every left click went to the chart, then to the last tab pressed, and the
## DataPad's tabs were dead (playtest 2026-11-18). The face makes nothing of a release (_gesture).
func _claim(event: InputEvent) -> void:
	if releases_pass_on(event, _surface.get_viewport() != get_viewport()):
		return
	get_viewport().set_input_as_handled()


## A mouse button coming back up, with the chart's face [param hosted_elsewhere] (in another viewport
## than the chart's own): the one event the chart acts on without keeping it (_claim). Static and pure.
static func releases_pass_on(event: InputEvent, hosted_elsewhere: bool) -> bool:
	var button := event as InputEventMouseButton
	return hosted_elsewhere and button != null and not button.pressed


## Turn the view by [param relative], in pixels of drag: the mouse's middle button and the gamepad's
## right stick alike. Over a station the gesture turns about the station; anywhere else, about the world.
func _turn_view(relative: Vector2) -> void:
	if _station_under_camera() >= 0:
		_cam.lean(relative)
	else:
		_cam.orbit(relative, _guard_radius())


## The face's mouse, in its own pixels: hover, and the gestures bound to a button or the wheel. The
## drag's motion lives in _input, so it survives passing over the GUI. A click is a click even while
## the search box is typed into.
func _on_surface_input(event: InputEvent) -> void:
	if not is_open():
		return
	if event is InputEventMouseMotion:
		_hover_at((event as InputEventMouseMotion).position)
	elif event is InputEventMouseButton and _gesture(event):
		_surface.accept_event()


## The keys and the pad. The mouse never comes this way: the face stops it (_on_surface_input). A key
## typed into the search box is a letter, not a gesture.
func _unhandled_input(event: InputEvent) -> void:
	if not is_open() or not keys_live or event is InputEventMouse or is_typing():
		return
	if _gesture(event):
		get_viewport().set_input_as_handled()


## One gesture of the chart from [param event], true when it was one. Every gesture is an action
## (Settings > Controls > Star map), so any of them can be moved to another button, a key or the pad.
func _gesture(event: InputEvent) -> bool:
	var mouse := event as InputEventMouseButton
	# Exact: Ctrl + left is the turn, never a select as well (InputCombo's rule, for buttons).
	if event.is_action_pressed("star_map_tilt", false, true) and mouse != null:
		_gestures.begin_press(&"star_map_tilt", mouse)
	elif event.is_action_pressed("star_map_select", false, true):
		if mouse == null:
			_select_pressed(event)  # a key or the pad: a click at once, at the pointer
		elif mouse.double_click:
			_pins.clear_pin()
			_click_at(mouse.position, true)  # twice: go there
		else:
			_gestures.begin_press(&"star_map_select", mouse)  # a click or a drag: told apart as it moves
	elif event.is_action_pressed("star_map_menu", false, true):
		if mouse == null:
			_gestures.open_context(_pointer())
		else:
			_gestures.begin_press(&"star_map_menu", mouse)
	elif event.is_action_pressed("star_map_reset", false, true):
		# The way home. Select having been reduced to selecting, something still has to back the view
		# out — and a gesture beats hunting for the button, which on an ultrawide is a long way from
		# where you are looking.
		_on_reset_pressed()
	elif event.is_action_pressed("star_map_orbit"):
		_dragging = true  # until released, see _input
	elif event.is_action_pressed("star_map_zoom_step_in"):
		# The wheel has ONE answer while a mission marker stands: its width (see _mission_radius_step).
		if not _mission_radius_step(true, MISSION_RADIUS_STEP):
			_zoom_by(1.0 / StarMapCamera.ZOOM_STEP)
	elif event.is_action_pressed("star_map_zoom_step_out"):
		if not _mission_radius_step(false, MISSION_RADIUS_STEP):
			_zoom_by(StarMapCamera.ZOOM_STEP)
	else:
		return false
	return true


## Is one of the chart's named things under [param at] -- you, a town, a group, an object on the
## ground? A click there is about it, not about the ground.
func _named_under(at: Vector2) -> bool:
	var ray_from: Vector3 = _camera.project_ray_origin(at)
	var ray_dir: Vector3 = _camera.project_ray_normal(at)
	return _player_under(at) or _poi_layer.pick(ray_from, ray_dir) >= 0 \
			or _poi_layer.pick_cluster(ray_from, ray_dir) >= 0 \
			or (_markers != null and _markers.pick(at) != -1)


## The point of ground under [param at], on the body filling the view: {"body", "local"}, or {}.
func _point_under(at: Vector2) -> Dictionary:
	var body: int = _blocker
	if body < 0 or body >= _bodies.size() or not is_instance_valid(_bodies[body]["sphere"]):
		return {}
	var sphere: MeshInstance3D = _bodies[body]["sphere"]
	var local: Vector3 = StarMapRelief.surface_hit(_camera.project_ray_origin(at),
			_camera.project_ray_normal(at), sphere.position, sphere.scale.x * MESH_RADIUS,
			sphere.basis.orthonormalized(), str(_bodies[body]["key"]))
	return {} if local == Vector3.ZERO else {"body": body, "local": local.normalized()}


## Where [param point] (StarMapPins) is on screen this frame, or null when out of view.
func _point_on_screen(point: Dictionary) -> Variant:
	var body: int = int(point["body"])
	if body < 0 or body >= _bodies.size() or not is_instance_valid(_bodies[body]["sphere"]):
		return null
	var sphere: MeshInstance3D = _bodies[body]["sphere"]
	var up: Vector3 = sphere.basis.orthonormalized() * (point["local"] as Vector3)
	var world: Vector3 = sphere.position + up * (sphere.scale.x * MESH_RADIUS * _surface_at(body, up))
	if _camera.is_position_behind(world) or _behind_sphere(world, sphere):
		return null
	return screen_of(_camera, world)


func _point_text(point: Dictionary) -> String:
	var body: int = int(point["body"])
	return cursor_text(str(_bodies[body]["key"]), point["local"], _ground_scale(),
			float(_bodies[body]["radius_m"]))


## Select, from whatever it is bound to. A mouse button clicks where the cursor is and has its own
## double click; a key or the pad's A clicks at the pointer (the centre of the screen on the pad),
## and twice within DOUBLE_PRESS_MS is their double click.
func _select_pressed(event: InputEvent) -> void:
	var mouse := event as InputEventMouseButton
	if mouse != null:
		_click_at(mouse.position, mouse.double_click)
		return
	var now: int = Time.get_ticks_msec()
	var double: bool = now - _select_at <= DOUBLE_PRESS_MS
	_select_at = -DOUBLE_PRESS_MS if double else now
	_click_at(_pointer(), double)


## A click at [param at] (star_map_select: the mouse's left button, or A on the pad at the centre of
## the screen), with [param double] for a double click.
##
## Towns first. They are only ever drawn ON the body you are already looking at, so a marker under the
## cursor is unambiguously what you meant — and testing the body first would make every town
## unclickable, the planet being directly behind each of them.
##
## ...except YOU, before them. Your marker is drawn over everything, so whatever lies under it, what
## the cursor is on is you — the dot or its name (see _player_under).
func _click_at(at: Vector2, double: bool) -> void:
	# Placing answers with the MARKER on the map, never with this click: the right click's menu is
	# where "where" is said, so this click only confirms the marker already standing — and does
	# nothing at all until one does. The click is a name, not a selection.
	if _placing_poi:
		if _mission_repere.is_empty():
			return  # no marker yet: the menu is the only thing that can lay one
		var place: Dictionary = _mission_place()
		_clear_mission_repere()
		if place.is_empty():
			return  # the body it stood on went with it: still armed, simply without an answer to give
		poi_placed.emit(place)
		return
	var on_you: bool = _player_under(at)
	var ray_from: Vector3 = _camera.project_ray_origin(at)
	var ray_dir: Vector3 = _camera.project_ray_normal(at)
	var poi: int = -1 if on_you else _poi_layer.pick(ray_from, ray_dir)
	var cluster: int = -1 if on_you or poi >= 0 else _poi_layer.pick_cluster(ray_from, ray_dir)
	if poi >= 0:
		_poi_focus = poi
		if double:
			_frame_poi(poi)
	elif cluster >= 0:
		# A group is not a place to select: one click opens it.
		_open_poi_cluster(cluster)
	else:
		var hit: int = _player_index if on_you else _pick(at)
		_select(hit)
		# A double click is also a click: the selection above has already happened, and this only
		# adds the journey. Godot sends the plain press first, so both always agree.
		if double:
			_frame_body(hit)


## What [param at] is over, for the highlight. Same order as the click, or the highlight would point at
## something else than what a click would take.
func _hover_at(at: Vector2) -> void:
	var on_you: bool = _player_under(at)
	var ray_from: Vector3 = _camera.project_ray_origin(at)
	var ray_dir: Vector3 = _camera.project_ray_normal(at)
	_poi_hover = -1 if on_you else _poi_layer.pick(ray_from, ray_dir)
	_poi_cluster_hover = -1 if on_you or _poi_hover >= 0 else _poi_layer.pick_cluster(ray_from, ray_dir)
	if on_you:
		_hover = _player_index
	else:
		_hover = -1 if _poi_hover >= 0 or _poi_cluster_hover >= 0 else _pick(at)
	# The objects on the ground (MapMarker) under the towns and you: those win the pointer.
	var unclaimed: bool = not on_you and _poi_hover < 0 and _poi_cluster_hover < 0
	_marker_hover = _markers.pick(at) if _markers != null and unclaimed else -1
	if _markers != null:
		_markers.hovered = _marker_hover
