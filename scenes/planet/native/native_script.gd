class_name NativeScript
extends RefCounted
## Loading a C# twin so that a missing OR STALE assembly falls back to the GDScript instead of failing.
##
## load() alone is not enough. The .cs file is always there, and loads, whatever DyingStar.dll holds;
## when the assembly was built before a class or a method existed — a pull followed by headless tests
## or a probe, where nothing rebuilds it — the instance comes out without the method, and the first
## call fails ("Nonexistent function 'Configure' in base 'RefCounted (MountainZoneNative.cs)'", seen
## 2026-09-23). The GDScript twin would have answered the same values; it just was never asked.
##
## So a twin is used only once an instance of it has been made and found to carry every method its
## caller will call. The probe instance is dropped at once: one per script, per session.


## The scripts the chunks' tasks use. Listed: an exported build cannot scan the folder.
const CHUNK_SCRIPTS: PackedStringArray = [
	"res://scenes/common/charpy/CharpyReelNative.cs",
	"res://scenes/planet/cave/CaveNetworkMesher.cs",
	"res://scenes/planet/lava/LavaStepNative.cs",
	"res://scenes/planet/lava/LavaSummaryNative.cs",
	"res://scenes/planet/native/CanalTalusNative.cs",
	"res://scenes/planet/native/CanalWallNative.cs",
	"res://scenes/planet/native/CanyonBlocksNative.cs",
	"res://scenes/planet/native/CanyonPackSetNative.cs",
	"res://scenes/planet/native/CanyonTilesNative.cs",
	"res://scenes/planet/native/CrackVoronoiNative.cs",
	"res://scenes/planet/native/DmChainNative.cs",
	"res://scenes/planet/native/DmCrystalNative.cs",
	"res://scenes/planet/native/DmMassifNative.cs",
	"res://scenes/planet/native/DmVolcanNative.cs",
	"res://scenes/planet/native/DuneFieldNative.cs",
	"res://scenes/planet/native/DuneFineHeightNative.cs",
	"res://scenes/planet/native/DuneMeshNative.cs",
	"res://scenes/planet/native/EarthSiteNative.cs",
	"res://scenes/planet/native/GradeCarveNative.cs",
	"res://scenes/planet/native/MountainRidgeNative.cs",
	"res://scenes/planet/native/MountainSetNative.cs",
	"res://scenes/planet/native/MountainVolcanoNative.cs",
	"res://scenes/planet/native/MountainZoneNative.cs",
	"res://scenes/planet/native/NovaCellsNative.cs",
	"res://scenes/planet/native/NovaLayNative.cs",
	"res://scenes/planet/native/NovaSharesNative.cs",
	"res://scenes/planet/native/PadBedNative.cs",
	"res://scenes/planet/native/PlateauBlocksNative.cs",
	"res://scenes/planet/native/PortableMathNative.cs",
	"res://scenes/planet/native/RiverNetNative.cs",
	"res://scenes/planet/native/RockFieldNative.cs",
	"res://scenes/planet/native/RockImpurityNative.cs",
	"res://scenes/planet/native/ShoreCliffNative.cs",
	"res://scenes/planet/native/TileFrameNative.cs",
	"res://scenes/planet/sea/SeaFftNative.cs",
	"res://scenes/planet/water/FloatNative.cs",
	"res://scenes/planet/water/FloatReelNative.cs",
	"res://scenes/planet/water/SeaSwellNative.cs",
]

## CHUNK_SCRIPTS once loaded: kept, so that no task loads one again.
static var _kept: Array[Resource] = []


## Load the chunks' scripts, off the worker pool, before the first chunk (PlanetData.warm_mountains). A task that loads
## one waits inside the pool, which hands it another load meanwhile; that one waited for a shader, the other workers for
## the first task's lock, and nobody was left to compile it: the game froze for good (4 CPUs, 2026-12-17).
static func warm() -> void:
	if not _kept.is_empty():
		return
	var kept: Array[Resource] = []
	for path in CHUNK_SCRIPTS:
		if ResourceLoader.exists(path):
			kept.append(load(path))
	_kept = kept


## [param path]'s script when it can really be used — it loads, instantiates, and the instance has
## every method of [param methods] — else null, and the caller keeps its GDScript path.
static func load_usable(path: String, methods: Array[String]) -> Script:
	if not ResourceLoader.exists(path):
		return null
	var script: Script = load(path) as Script
	if script == null or not script.can_instantiate():
		return null
	var probe: Object = script.new()
	if probe == null:
		return null
	for method: String in methods:
		if not probe.has_method(method):
			return null
	return script
