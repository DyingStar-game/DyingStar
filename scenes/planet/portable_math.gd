@tool
class_name PortableMath
extends RefCounted
## Sines and angles that are the same, to the bit, on every machine: what the ground is computed from (HEALPix, the reliefs, the
## roads' and pads' beds) must use these, never the engine's sin / cos / atan2 / asin / pow, which are the machine's C library:
## the client is on Windows, the server on Linux, and their last bits differ.
## The numbers are PortableMathNative's (C#: CanyonMath, fdlibm's algorithms). Without a usable assembly, the engine's.
## @tool: the planet's scripts call it in the editor too, which sets no static variable of a script without it (no lock then).

const NATIVE := "res://scenes/planet/native/PortableMathNative.cs"

static var _native: RefCounted = null
## Held twice: a C# object whose references fall to one and rise again on two threads at once loses its handle.
static var _held: Array[RefCounted] = []
static var _tried := false
static var _lock := Mutex.new()


## The PortableMathNative every thread shares, or null without a usable assembly.
static func native() -> RefCounted:
	if _tried:
		return _native
	_lock.lock()
	if not _tried:
		var script := NativeScript.load_usable(NATIVE, ["Sine", "Cosine", "Tangent", "ArcSine", "ArcTangent2", "Power", "PixelOf",
				"FaceXY", "DirectionOf", "Grid"])
		if script != null:
			var one: RefCounted = script.new()
			_held = [one, one]
			_native = one
		_tried = true
	_lock.unlock()
	return _native


static func sine(x: float) -> float:
	return native().Sine(x) if native() != null else sin(x)


static func cosine(x: float) -> float:
	return native().Cosine(x) if native() != null else cos(x)


static func tangent(x: float) -> float:
	return native().Tangent(x) if native() != null else tan(x)


static func arc_sine(x: float) -> float:
	return native().ArcSine(x) if native() != null else asin(x)


static func arc_tangent2(y: float, x: float) -> float:
	return native().ArcTangent2(y, x) if native() != null else atan2(y, x)


static func power(x: float, e: float) -> float:
	return native().Power(x, e) if native() != null else pow(x, e)
