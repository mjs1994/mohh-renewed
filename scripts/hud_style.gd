extends Reference
# The two displays to choose from (Options, "HUD Style"). Places in our 960 x 544, which is the PSP's 480 x 272 twice over: they are
# those of the games' own data/hud/shared/hud2.xml, checked against both games running in an emulator (26 December 2026).
# Pictures: tools/recover_hud.py and tools/recover_hud_h2.py.
const HEROES1 = 0
const HEROES2 = 1
const NAMES = ["Heroes 1", "Heroes 2"]
const FEED_LINES = 3 # what fits between the messages' first line and the ammunition

const PLACES = [
	{
		"font": "res://assets/ui/original/moh_18.fnt", "font_scale": 1.375, "outline": false,
		"radar": Rect2(8, 374, 164, 164), "radar_radius": 61.0, "stance": Rect2(182, 426, 36, 64), "health": Vector2(178, 496),
		"ammo": Rect2(832, 494, 34, 46), "grenade": Rect2(912, 494, 42, 46), "count_y": 504.0, "timer_y": 6.0,
		"prompt_y": 339.0, "pickup": Rect2(444, 382, 72, 50), "no_ammo_y": 259.0, "feed_bottom": 502.0, "feed_spacing": -13,
		"headshot": Rect2(676, 488, 56, 52), "star": Rect2(0, 0, 56, 50), "message": Vector2(66, 16)
	},
	{
		"font": "res://assets/ui/hud/h2/hud_font.fnt", "font_scale": 2.0, "outline": true,
		"radar": Rect2(6, 358, 180, 180), "radar_radius": 66.0, "stance": Rect2(222, 448, 46, 88), "health": Vector2(188, 456),
		"ammo": Rect2(832, 486, 42, 52), "grenade": Rect2(912, 486, 42, 52), "count_y": 501.0, "timer_y": 6.0,
		"prompt_y": 400.0, "pickup": Rect2(360, 344, 240, 50), "no_ammo_y": 260.0, "feed_bottom": 478.0, "feed_spacing": 0,
		"headshot": Rect2(690, 476, 50, 64), "star": Rect2(4, 6, 56, 50), "message": Vector2(68, 18)
	}
]

const GUNS = {"smg_thompson": "thompson", "smg_mp40": "mp40", "rifle_m1": "garand", "rifle_karabiner": "karabiner", "rifle_enfieldScoped": "enfield",
	"rifle_gewehrScoped": "gewehr", "rifle_shotgun": "shotgun", "mg_bar": "bar", "mg_stg": "stg", "misc_M1bazooka": "bazooka", "misc_panzerschrek": "panzerschreck",
	"pistol_p08": "luger", "pistol_colt": "colt", "grenade_frag": "frag"}

static func art(id): return load("res://assets/ui/hud/h2/" + id + ".png")

static func gun(weapon_id):
	for key in GUNS:
		if str(weapon_id).begins_with(key): return art("gun_" + GUNS[key])
	return art("gun_garand")
