extends Reference
# Reads the PSP game's least-significant-bit-first messages. Reading past the end sets `failed` instead of stopping the game.
var data
var at = 0
var size = 0
var failed = false
var floats = StreamPeerBuffer.new()

func _init(bytes):
	data = bytes
	size = bytes.size() * 8

func bits(count):
	if at + count > size:
		failed = true
		at = size
		return 0
	var out = 0
	var got = 0
	while got < count:
		var offset = at & 7
		var take = 8 - offset
		if take > count - got: take = count - got
		out |= ((data[at >> 3] >> offset) & ((1 << take) - 1)) << got
		got += take
		at += take
	return out

func flag(): return bits(1) == 1
func signed(count):
	var value = bits(count)
	return value - (1 << count) if value >> (count - 1) else value
func real():
	floats.seek(0)
	floats.put_u32(bits(32))
	floats.seek(0)
	var value = floats.get_float()
	if is_nan(value) or is_inf(value):
		failed = true
		return 0.0
	return value
func quantized(count, low, high): return low + (high - low) * float(bits(count)) / float((1 << count) - 1)
func ranged(low, high):
	var width = 0
	while (high - low) >> width: width += 1
	return bits(width) + low
func id():
	var owner = bits(6)
	return [255 if owner == 63 else owner, bits(9)]
func text():
	var out = PoolByteArray()
	for _i in range(bits(8)):
		if failed: break
		out.append(bits(8))
	return out.get_string_from_ascii()
func position(bounds):
	return [quantized(13, bounds[0], bounds[1]), quantized(13, bounds[2], bounds[3]), quantized(8, bounds[4], bounds[5])]
