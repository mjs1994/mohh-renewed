extends Reference
var data = PoolByteArray()
var at = 0
var floats = StreamPeerBuffer.new()

func bits(value, count):
	value = int(value) & ((1 << count) - 1)
	var put = 0
	while put < count:
		var offset = at & 7
		if offset == 0: data.append(0)
		var take = 8 - offset
		if take > count - put: take = count - put
		data[at >> 3] = data[at >> 3] | (((value >> put) & ((1 << take) - 1)) << offset)
		put += take
		at += take
	return self

func flag(value): return bits(1 if value else 0, 1)
func real(value):
	floats.seek(0)
	floats.put_float(value)
	floats.seek(0)
	return bits(floats.get_u32(), 32)
func quantized(value, count, low, high):
	return bits(int(round((clamp(value, low, high) - low) / (high - low) * ((1 << count) - 1))), count)
func ranged(value, low, high):
	var width = 0
	while (high - low) >> width: width += 1
	return bits(value - low, width)
func id(pair): return bits(63 if pair[0] == 255 else pair[0], 6).bits(pair[1], 9)
func text(value):
	var raw = value.to_ascii()
	if raw.size() > 255: raw = raw.subarray(0, 254)
	bits(raw.size(), 8)
	for character in raw: bits(character, 8)
	return self
func position(point, bounds):
	return quantized(point[0], 13, bounds[0], bounds[1]).quantized(point[1], 13, bounds[2], bounds[3]).quantized(point[2], 8, bounds[4], bounds[5])
func append(other):
	var left = other.at
	for value in other.data:
		var take = 8 if left > 8 else left
		if take <= 0: break
		bits(value, take)
		left -= take
	return self
