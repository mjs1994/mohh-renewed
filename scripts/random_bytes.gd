extends Reference
# Unpredictable bytes. The Vita's engine is built without the library behind Crypto: there ClassDB still says it can be made, but
# Crypto.new() gives nothing, and the release engine crashes on calling nothing. So never use Crypto directly.
static func make(count):
	if not OS.get_name() in ["Vita", "PSVita"]:
		var crypto = Crypto.new()
		if crypto != null:
			var bytes = crypto.generate_random_bytes(count)
			if bytes.size() == count: return bytes
	return gathered(count)

# Without the library: clocks, sensors and the engine's own generator, mixed. Weaker, but not the same twice.
static func gathered(count):
	var source = RandomNumberGenerator.new()
	source.randomize()
	var out = PoolByteArray()
	while out.size() < count:
		var context = HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(("%d %d %d %d %s %s %s" % [source.randi(), randi(), OS.get_ticks_usec(), out.size(), OS.get_unix_time(), Input.get_accelerometer(), Input.get_gyroscope()]).to_utf8())
		if out.size() > 0: context.update(out)
		out.append_array(context.finish())
	return out.subarray(0, count - 1)
