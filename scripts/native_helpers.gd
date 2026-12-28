extends Reference
# The C++ versions of the hottest small loops (tools/vita_native_helpers.py), or null on an engine without them.
# Every caller keeps its script version for that case; tools/native_helpers_test.gd compares the two.
const SHARED = {}

static func get_native():
	if not SHARED.has("native"):
		SHARED["native"] = ClassDB.instance("MohhNative") if ClassDB.class_exists("MohhNative") and OS.get_environment("MOHH_NO_NATIVE") == "" else null
	return SHARED["native"]
