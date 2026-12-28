extends Reference
# The three medal scores of each Skirmish map. The starting values are the original game's (read from its Skirmish screen);
# the player's own Deathmatch results take their place once they are better.
const ORIGINAL = {
	"2_181": [25, 12, 8], "2_182": [22, 15, 7], "2_183": [26, 17, 9], "2_184": [27, 14, 10], "2_185": [25, 17, 11],
	"2_281": [24, 16, 9], "2_282": [22, 16, 7], "2_283": [23, 13, 6], "2_285": [23, 14, 7], "2_286": [28, 19, 12],
	"2_381": [23, 15, 9], "2_382": [25, 15, 10], "2_383": [22, 13, 8], "2_384": [25, 16, 8], "2_386": [26, 18, 11]
}
const OTHER = [25, 15, 8] # Heroes 2 maps have no original values
const PATH = "user://skirmish_records.json"

static func saved():
	var file = File.new()
	if not file.file_exists(PATH) or file.open(PATH, File.READ) != OK: return {}
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	return parsed.result if parsed.error == OK and parsed.result is Dictionary else {}

static func scores(map_id):
	var own = saved().get(str(map_id), null)
	if own is Array and own.size() == 3: return [int(own[0]), int(own[1]), int(own[2])]
	return ORIGINAL.get(str(map_id), OTHER).duplicate()

# Returns 1, 2 or 3 for the medal won, 0 for none.
static func submit(map_id, score):
	var list = scores(map_id)
	for place in range(3):
		if int(score) > list[place]:
			list.insert(place, int(score))
			list.resize(3)
			var all = saved()
			all[str(map_id)] = list
			var file = File.new()
			if file.open(PATH, File.WRITE) == OK:
				file.store_string(JSON.print(all))
				file.close()
			return place + 1
	return 0
