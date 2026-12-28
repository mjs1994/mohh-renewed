extends Reference
# Checksums and the password cipher ("SSC2") used by the original PSP online service.
static func table():
	var out = []
	for i in range(256):
		var c = i
		for _bit in range(8): c = (c >> 1) ^ (0xEDB88320 if c & 1 else 0)
		out.append(c)
	return out

static func crc32(bytes, lookup):
	var c = 0xFFFFFFFF
	for value in bytes: c = (c >> 8) ^ lookup[(c ^ value) & 255]
	return c ^ 0xFFFFFFFF

# The number both ends derive from the four addresses in the lobby's session message; the match server only answers when it agrees.
static func connect_token(text):
	var h = 0
	for value in text.to_ascii():
		var signed_h = h - 0x100000000 if h & 0x80000000 else h
		h = (value ^ ((signed_h >> 27) & 0xFFFFFFFF) ^ (h << 5)) & 0xFFFFFFFF
	return h

var box = []
var index = 0
var crc = 0
var lookup

func _init(key, shared_table):
	lookup = shared_table
	for i in range(256): box.append(i)
	var c = 0
	for i in range(key.size() * 256):
		c = (c >> 8) ^ lookup[(c ^ key[i % key.size()]) & 255]
		var k = i & 255
		c = (c >> 8) ^ lookup[(c ^ box[k]) & 255]
		var j = c & 255
		var held = box[k]
		box[k] = box[j]
		box[j] = held

func step(value):
	crc = (crc >> 8) ^ lookup[(crc ^ box[index]) & 255]
	index = (index + 1) & 255
	var j = crc & 255
	var a = box[index]
	var d = box[j]
	box[index] = d
	box[j] = a
	return value ^ box[(a - d) & 255]

func encrypt(text, length = 30):
	var source = text.to_ascii()
	var out = PoolByteArray()
	var e = 0
	for i in range(length):
		var c = 127
		if i < source.size(): c = source[i]
		elif i > source.size(): c = 32 + (randi() & 63)
		if c < 32 or c >= 127: c = 127
		e = step(e)
		out.append(32 + (64 + c + e % 96) % 96)
	return out.get_string_from_ascii()

func decrypt(text):
	var out = PoolByteArray()
	var e = 0
	for value in text.to_ascii():
		e = step(e)
		var c = 32 + posmod(64 + value - e % 96, 96)
		if c == 127: break
		out.append(c)
	return out.get_string_from_ascii()
