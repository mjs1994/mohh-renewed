extends Reference
# Where the original game puts the objectives of each team map, by the number in their original names.
# Capture zones and bomb sites by number; flags as [Allies, Axis]. Taken from assets/mohh1/multiplayer_layouts.
const PLACES = {
	115: [[-39.67, -0.16, 12.25], [-34.02, -0.13, -11.85], [24.16, -0.13, 48.7]],
	124: [[-23.6, 6.81, -54.66], [12.21, -5.12, 38.87]],
	131: [[-29.56, 33.61, -40.65], [59.04, 18.59, -44.23]],
	132: [[-83.46, 4.46, 25.07], [-64.61, 7.15, -42.38]],
	153: [[9.04, -5.67, 23.1], [-35.07, -0.76, -15.12], [27.67, -0.2, -28.09]],
	211: [[-8.55, -5.1, 53.43], [-9.07, -0.72, -30.68], [-3.09, -0.09, 21.08]],
	216: [[-39.58, 3.14, 69.16], [-21.15, 3.27, -4.45], [17.01, -2.0, -63.79]],
	222: [[-68.37, -1.21, 28.01], [37.14, 0.83, -59.32]],
	245: [[-21.67, 3.32, -3.94]],
	324: [[3.28, -0.01, 62.07], [-4.86, 10.08, -65.67]],
	336: [[-25.98, 7.48, -30.23], [-19.7, -7.61, -18.01]],
	341: [[-12.96, -8.28, -40.85]],
	352: [[20.63, -0.2, -6.72], [-28.57, -0.2, 27.64], [24.64, 9.11, 43.8]]
}

# The server numbers them by their order in the level file instead: ORDER[map][server number] is the place in the list above.
# Measured on 115, 153, 211 and 216; the others follow from the same rule. Maps that are not listed use the same order.
const ORDER = {
	115: [1, 2, 0],
	132: [1, 0],
	153: [1, 2, 0],
	211: [1, 2, 0],
	216: [2, 1, 0],
	352: [1, 2, 0]
}

static func place(map, number): return ORDER[map][number] if ORDER.has(map) and number < ORDER[map].size() else number
static func number(map, place): return ORDER[map].find(place) if ORDER.has(map) else place
