"""What is made from the discs, and in which order. Stages follow each other; the lanes of a stage run side by side."""
R, P = "research", "project"   # where a step runs
def own(step): return (step, R, ["{python}", "{installer}/sources.py", step])
def lib(name, *more): return (name, R, ["{python}", name + ".py", *more])
def tool(name, *more, label=None): return (label or name, P, ["{python}", f"tools/{name}.py", *more])
def finish(step): return (step, P, ["{python}", "{installer}/finish.py", step])
def engine(script, *more, label=None): return (label or script, P, ["{engine}", "--path", ".", "--no-window", "--audio-driver", "Dummy", "--video-driver", "GLES2", "--script", f"res://tools/{script}.gd", *more])
def blender(script, where, *more, label=None): return (label or script.split("/")[-1][:-3], where, ["{blender}", "--background", "--python-exit-code", "1", "--python", script, "--", *more])

MAPS = ("2_181 2_182 2_183 2_184 2_185 2_281 2_282 2_283 2_285 2_286 2_381 2_382 2_383 2_384 2_386 h2_2_181 h2_2_281 h2_2_381 h2_2_481 h2_2_581 h2_2_681 "
        "h2_1_101 h2_1_102 h2_1_103 h2_1_201 h2_1_202 h2_1_301 h2_1_302 h2_1_303 h2_1_401 h2_1_402 h2_1_403 h2_1_501 h2_1_502 h2_1_601 h2_1_602 h2_1_603 h2_1_701").split()

STAGES = [
    ("Opening the archives", [[lib("moh_assets", "{h1}", "extracted"), own("banks"), lib("recover_models"), lib("catalog_assets")], [own("model_locations")]]),
    ("Maps", [[own("maps")], [tool("export_mohh2_maps")]]),
    ("Weapons and pictures", [[blender("export_weapon_glbs.py", R), tool("import_assets")], [tool("export_mohh2_models"), tool("export_mohh2_map_textures")],
        [tool("export_mohh2_audio"), tool("export_map_entities"), tool("export_sounds")], [tool("export_native_menu_art"), tool("export_options_fonts")]]),
    ("Soldiers, animations, display", [[lib("recover_roster")], [lib("recover_ui")], [lib("recover_bridge_extras"), lib("recover_hud")], [tool("export_multiplayer_layouts"), tool("extract_map_spawns")],
        [own("texture_addresses"), tool("repair_h2_palette_formats"), tool("setup_all_mohh2_maps")]]),
    ("Scenery and interface", [[own("h2_scenery")], [tool("setup_h2_campaign_maps")], [tool("export_original_interface"), tool("export_combat_sprites")], [tool("export_communication_art"), tool("export_frontend_art"), tool("recover_menu_motion")],
        [tool("recover_mode_hud"), tool("recover_loading_art"), tool("export_loading_medals"), tool("recover_hud_h2")], [blender("tools/export_mohh2_weapon_glbs.py", P)]]),
    ("Plants, flags, skies", [[tool("export_holland_foliage", "--all"), tool("export_holland_wire"), tool("export_map_details"), tool("recover_holland_gate"), tool("recover_holland_effects"), tool("export_original_flags"), tool("repair_airfield_scenery")],
        [tool("export_h1_skies"), tool("export_verified_skies", "--apply", "--include-holland")], [tool("export_h2_gameplay_markers")]]),
    ("Sounds, campaign, films", [[tool("repair_sewers_layers"), tool("export_pickup_locations"), tool("export_original_pickups")],
        [tool("export_h1_runtime_audio"), tool("recover_reference_audio"), tool("recover_grenade_bounce"), tool("export_voices", "{vgmstream}"), tool("compose_weapon_reports"), tool("compose_launcher_report")],
        [tool("export_campaign"), tool("export_campaign", "--props", label="campaign_props"), tool("export_campaign_h2"), tool("export_campaign_h2", "--props", label="campaign_h2_props")], [tool("export_campaign_films")]]),
    ("Menus and simpler models", [[tool("export_campaign_menus"), tool("make_menu_flipbook")], [tool("build_character_lods"), tool("export_bomb_accessories"), blender("tools/make_character_lods.py", P)],
        [blender("tools/make_gun_lods.py", P), blender("tools/make_gun_lods.py", P, "--name", "gun_lod2.glb", "--max-error", "0.015", "--ratios", "0.12,0.15,0.2,0.25,0.3,0.35", label="make_gun_lods_vita")]]),
    ("Surfaces", [[tool("fix_coplanar_surfaces"), tool("restore_fades")], [finish("pictures"), finish("artwork")]]),
    ("The author's changes", [[finish("tuning")]]),
    ("Importing", [[finish("imports"), tool("import_project")]]),
    ("Pictures of maps and soldiers", [[engine("make_bot_animation_pack")], [engine("make_viewmodel_animations")], [engine("render_ui_assets"), finish("touch")], [engine("make_artwork_shots"), ("artwork_with_bridge", P, ["{python}", "{installer}/finish.py", "artwork"])]] + [[engine("make_map_previews", "--only=" + ",".join(MAPS[i::4]), label=f"make_map_previews_{i + 1}")] for i in range(4)]),
    ("Preparing the maps", [[tool("export_skirmish_slides"), ("imports_again", P, ["{python}", "{installer}/finish.py", "imports"]), tool("bake_maps")]]),
]

# The project's own files. Nothing recovered from the discs may be listed here: this is what a release carries.
OWN_FOLDERS = ["scripts", "scenes", "shaders", "addons", "platform", "config", "server", "assets/effects/shaders"]
OWN_FILES = ["docs/DEDICATED_SERVER.md", "project.godot", "export_presets.cfg", "README.md",
             "assets/map_foliage_catalog.json", "assets/weapons/balance.json", "assets/audio/sound_mappings.json", "assets/profiling/build.json",
             "assets/touch/icons.png", "assets/touch/style_g.png", "assets/touch/KENNEY_LICENSE.txt",
             "assets/touch/ICON_CREDITS.txt", "assets/own/renewed.png"] + [f"assets/touch/button_{n}.png" for n in ("aim", "crouch", "fire", "jump", "melee", "pause", "reload", "sprint", "stand", "use")]
TARGETS = {"windows": "exe", "linux": "linux", "macos": "macos", "ios": "ios", "android": "apk", "vita": "vita", "switch": "switch", "server": "server"}
