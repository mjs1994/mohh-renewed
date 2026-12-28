extends Reference
# Numbers the PSP game uses on the wire, matched to this project's asset names.
const WEAPONS = ["mg_bar_gun_geo","pistol_p08_gun_geo","rifle_shotgun_gun_geo","misc_panzerschrek_gun_geo","misc_M1bazooka_gun_geo","grenade_stick_geo","grenade_frag_gun_geo","mg_stg_gun_geo","rifle_karabiner_gun_geo","smg_mp40_gun_geo","rifle_m1_gun_geo","smg_thompson_gun_geo","rifle_gewehrScoped_gun_geo","rifle_enfieldScoped_gun_geo","PISTOL_45auto_gun_geo"]
# Dropped guns are sent as the CRC-32 of the original definition name.
const DROPS = {0x1aa20fe4:0,0x30a9bc61:1,0x3d07d75c:2,0x496337de:3,0x496d946c:4,0x55f0f69e:5,0x564454f4:6,0x5d2ec45c:7,0x668b0716:8,0x884f2c3d:9,0x9b42a47b:10,0xad8567e5:11,0xbbbd860c:12,0xcae6f38c:13,0xd8f8c567:14}
const POUCH = 0xe6611a23 # grenades lying on the map
const FLAG_ITEMS = {0xb711e87f: "Allies", 0x651f5f95: "Axis"}
const BOMB_ITEM = 0xd1048261
const FRAG_PROJECTILE = 0xe19620af
# What flies through the air, by the weapon that sent it.
const PROJECTILES = {"grenade_frag_gun_geo": FRAG_PROJECTILE, "grenade_mills_geo": FRAG_PROJECTILE, "grenade_stick_geo": 0x4f41c991, "misc_M1bazooka_gun_geo": 0xc77a845c, "misc_panzerschrek_gun_geo": 0xbc289eae}
# Six uniforms per theatre and side: Italy, Holland, Belgium.
const ALLIED = [[0x50b61ab4,"MAjoeGriffen"],[0xe8e01e3b,"MAredBallExpress"],[0x370e6789,"MAgunnyPearlHarbor"],[0xc5663cb6,"MAunderwear"],[0x39cbd1bf,"MAranger"],[0x7f73fd6b,"MASeaman"],
	[0xc066b44e,"MBcommando"],[0xc14e0623,"MAinfantry"],[0x3788ba41,"MApilot"],[0x0a0cbde2,"MAdaleDye"],[0x0c0e617e,"MAgunnyRolledPants"],[0x10b6a631,"MBplaneCrew"],
	[0xf2b3a5af,"MAparatrooper"],[0xa289f1a8,"MAairborne"],[0x979cec4d,"MAofficer"],[0x3ce94eb3,"MGpanzerfaustNemesis"],[0xae60dd49,"MRpartisanB"],[0xcb7cd213,"MAoss"]]
const AXIS = [[0x4ae41c43,"MGgermanInfantry"],[0x56f4b1e8,"MGdesertInfantry"],[0xf06cbfd9,"MGKriegsmarine"],[0x609a75af,"MGwermachtGeneralNemesis"],[0x7f9e8386,"MGofficerVonCool"],[0xb58a0bfa,"MGlongJohn"],
	[0x4ae41c43,"MGgermanInfantry"],[0xf55eacac,"MGsecretFacilityInfantry"],[0x8050db4e,"MGengle"],[0xee015317,"MRpartisanPrisoner"],[0x4f34a4f3,"MGsecretFacilityOfficer"],[0x1cdbf773,"MGspy"],
	[0xf235ba45,"MGinfantryWinter"],[0x61829b73,"MRinfantry"],[0xd3d9f9c1,"MGfieldMarshallLow"],[0x43f33f77,"MGcampCommandant"],[0x748da73c,"MGssElite"],[0xd6ed5043,"MGssOfficer"]]
# Extent of the collision triangles of each place in the original files: x, y, z ranges in PSP axes (z up).
# Positions travel as fractions of this, so a wrong range puts everybody at the wrong height.
const EXTENTS = {
	181: [-140.495117, 129.370743, -159.416412, 100.460197, 11.313272, 78.660439],
	182: [-108.009506, 30.311874, -83.007576, 74.270775, -8.926014, 26.607115],
	183: [-77.771767, 61.894417, -75.406082, 95.904236, -7.537631, 23.741253],
	184: [-77.771767, 68.03817, -75.406082, 95.904236, -7.537631, 23.741253],
	185: [-85.998077, 58.560711, -66.164948, 61.633919, -3.687753, 17.856529],
	281: [-68.927109, 78.870071, -120.96521, 83.620613, -10.303507, 14.426025],
	282: [-116.326439, 56.583397, -60.195358, 72.809013, -11.575585, 14.077252],
	283: [-257.608429, 23.134579, -125.174011, 47.863052, -5.945023, 34.152107],
	285: [-75.000008, 63.772415, -100.786583, 132.115585, -13.663042, 20.786709],
	286: [-75.000008, 63.772415, -100.786583, 132.115585, -13.663042, 20.786709],
	381: [-188.851364, 120.23407, -76.265434, 104.819115, -28.785078, 9.810514],
	382: [-78.34063, 78.34063, -70.506584, 66.589546, -4.151065, 22.951674],
	383: [-188.851364, 120.23407, -76.265427, 104.819115, -19.517952, 10.360861],
	384: [-158.68132, 139.071777, -108.20668, 153.579712, -4.743708, 35.167339],
	386: [-50.87587, 55.996742, -65.246666, 86.980431, -9.195798, 16.652569]
}
const MODES = {1:"domination",2:"infiltration",3:"demolition",4:"hold_the_line",5:"battlelines",7:"tdm",8:"dm"}
const MODE_NAMES = {1:"Domination",2:"Infiltration",3:"Demolition",4:"Hold the Line",5:"Battlelines",7:"Team Deathmatch",8:"Deathmatch"}
const MAP_NAMES = {181:"The Beachhead",182:"The Airfield",183:"Mountain Village Night",184:"Mountain Village Day",185:"Italy City",281:"Netherlands City",282:"Netherlands Street",283:"Netherlands Church",285:"Holland Bridge Rain",286:"Holland Bridge Dusk",381:"Belgium River Night",382:"Belgium Ranch",383:"Belgium River Day",384:"Belgium Forest",386:"Belgium Castle"}

# Every mode of a place shares its scenery: 1st digit theatre, 2nd digit mode, 3rd digit place.
static func place(map_number): return int(map_number) / 100 * 100 + 80 + int(map_number) % 10
static func project_map(map_number): return "2_%d" % place(map_number)
static func mode_digit(map_number): return int(map_number) / 10 % 10
static func mode_id(map_number): return MODES.get(mode_digit(map_number), "")
static func mode_label(map_number): return preload("res://scripts/mode_names.gd").short(MODES.get(mode_digit(map_number), "?"))
static func mode_name(map_number): return MODE_NAMES.get(mode_digit(map_number), "Unknown")
static func bounds(map_number):
	var e = EXTENTS.get(place(map_number))
	return null if e == null else [e[0] - 0.01, e[1] + 0.01, e[2] - 0.01, e[3] + 0.01, e[4] - 0.01, e[5] + 0.01]
static func map_name(map_number): return MAP_NAMES.get(place(map_number), "Map %d" % int(map_number))
# The seven calls of the communication wheel by number, as places in quick_communication.gd's list.
# Allied players send 0..6, Axis players 7..13; 14 is never shown.
const CALLS = [9, 1, 8, 4, 0, 2, 10]
static func projectile_weapon(number):
	for id in PROJECTILES:
		if PROJECTILES[id] == number: return id
	return "grenade_frag_gun_geo"
static func weapon_id(index): return WEAPONS[index] if index != null and index >= 0 and index < WEAPONS.size() else ""
static func weapon_index(id): return 6 if id == "grenade_mills_geo" else WEAPONS.find(id)
static func uniform_name(number):
	for table in [ALLIED, AXIS]:
		for entry in table:
			if entry[0] == number: return entry[1]
	return ""
static func uniform_team(name):
	for entry in AXIS:
		if entry[1] == name: return 2
	return 1
# The server refuses a uniform that belongs to another theatre, so fall back to that theatre's first one.
static func uniform_number(name, map_number, side = ""):
	var first = (int(map_number) / 100 - 1) * 6
	var choices = [AXIS] if side == "Axis" else ([ALLIED] if side == "Allies" else [ALLIED, AXIS])
	for table in choices:
		for i in range(first, first + 6):
			if table[i][1] == name: return table[i][0]
	return (AXIS if side == "Axis" else ALLIED)[first][0]
