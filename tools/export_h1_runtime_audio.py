"""Build runtime H1 cue aliases and one source-matched ambience cue per MP map."""
from pathlib import Path
import argparse
import hashlib
import json
import re
import shutil
import struct
import wave

from export_h1_audio_review import (
    ASSUMED_RATE, VAG_START, decode_vag, export as export_review,
    parse_uber, read_aliases, scan_vag_samples, write_wav,
)


MAP_AMBIENCE = {
    # Each pairing comes from the map's explicit EXT_* entity alias and the
    # matching campaign level UBER descriptor. These are multiplayer-map beds.
    "2_181": ("1_101", "EXT_Beach"),
    "2_182": ("1_102", "EXT_Airport"),
    "2_183": ("1_103", "EXT_Street_FarBattle"),
    "2_184": ("1_104", "EXT_Street_FarBattle"),
    "2_185": ("1_105", "EXT_Street_FarBattle"),
    "2_281": ("1_202", "EXT_StreetBattle"),
    "2_282": ("1_202", "EXT_StreetBattle"),
    "2_283": ("1_203", "EXT_StreetBattle"),
    "2_285": ("1_205", "EXT_Bridge"),
    "2_286": ("1_206", "EXT_Bridge_FarBattle"),
    "2_381": ("1_301", "EXT_WinterFarm"),
    "2_382": ("1_302", "EXT_WinterFarm"),
    "2_383": ("1_303", "EXT_WinterFarm"),
    "2_384": ("1_304", "EXT_WinterForest"),
    "2_386": ("1_306", "EXT_CastleBattle"),
}

FOOTSTEP_SURFACES = {
    "2_181": "sand", "2_182": "concrete", "2_183": "dirt", "2_184": "dirt",
    "2_185": "concrete", "2_281": "concrete", "2_282": "concrete",
    "2_283": "concrete", "2_285": "concrete", "2_286": "concrete",
    "2_381": "snow", "2_382": "snow", "2_383": "snow", "2_384": "snow", "2_386": "concrete",
}

# These aliases need a reviewed alternate bank where the 1_101 references are
# invalid or the source-specific cue is otherwise not usable. Weapon samples
# approved from the review folder stay on the exact 1_101 WAVs heard there.
EXTRA_ALIAS_BANKS = {
    "explo_grenade": ("1_104", "explo_grenade"),
    # Original crouch-step/stop and jump-landing cues for surfaces missing from 1_101
    # (snow, grass, gravel, metal, ice, rubble). Same alias, first level bank that has it.
    "Mvmt_Crouch_Grass": ("1_103", "Mvmt_Crouch_Grass"),
    "Mvmt_Crouch_Gravel": ("1_205", "Mvmt_Crouch_Gravel"),
    "Mvmt_Crouch_Ice": ("1_302", "Mvmt_Crouch_Ice"),
    "Mvmt_Crouch_MetalGrate": ("1_102", "Mvmt_Crouch_MetalGrate"),
    "Mvmt_Crouch_MetalHeavy": ("1_205", "Mvmt_Crouch_MetalHeavy"),
    "Mvmt_Crouch_MetalLight": ("1_205", "Mvmt_Crouch_MetalLight"),
    "Mvmt_Crouch_Rubble": ("1_105", "Mvmt_Crouch_Rubble"),
    "Mvmt_Crouch_Snow": ("1_301", "Mvmt_Crouch_Snow"),
    "Mvmt_Crouch_SnowSlush": ("1_301", "Mvmt_Crouch_SnowSlush"),
    "Mvmt_Crouch_Stop_Grass": ("1_103", "Mvmt_Crouch_Stop_Grass"),
    "Mvmt_Crouch_Stop_Gravel": ("1_205", "Mvmt_Crouch_Stop_Gravel"),
    "Mvmt_Crouch_Stop_Ice": ("1_302", "Mvmt_Crouch_Stop_Ice"),
    "Mvmt_Crouch_Stop_MetalGrate": ("1_102", "Mvmt_Crouch_Stop_MetalGrate"),
    "Mvmt_Crouch_Stop_MetalHeavy": ("1_205", "Mvmt_Crouch_Stop_MetalHeavy"),
    "Mvmt_Crouch_Stop_MetalLight": ("1_205", "Mvmt_Crouch_Stop_MetalLight"),
    "Mvmt_Crouch_Stop_Rubble": ("1_105", "Mvmt_Crouch_Stop_Rubble"),
    "Mvmt_Crouch_Stop_Snow": ("1_301", "Mvmt_Crouch_Stop_Snow"),
    "Mvmt_Crouch_Stop_SnowSlush": ("1_301", "Mvmt_Crouch_Stop_SnowSlush"),
    "Mvmt_Jump_Land_Grass": ("1_103", "Mvmt_Jump_Land_Grass"),
    "Mvmt_Jump_Land_Gravel": ("1_205", "Mvmt_Jump_Land_Gravel"),
    "Mvmt_Jump_Land_Ice": ("1_302", "Mvmt_Jump_Land_Ice"),
    "Mvmt_Jump_Land_MetalGrate": ("1_102", "Mvmt_Jump_Land_MetalGrate"),
    "Mvmt_Jump_Land_MetalHeavy": ("1_205", "Mvmt_Jump_Land_MetalHeavy"),
    "Mvmt_Jump_Land_MetalLight": ("1_205", "Mvmt_Jump_Land_MetalLight"),
    "Mvmt_Jump_Land_Rubble": ("1_105", "Mvmt_Jump_Land_Rubble"),
    "Mvmt_Jump_Land_Snow": ("1_301", "Mvmt_Jump_Land_Snow"),
    "Mvmt_Jump_Land_SnowSlush": ("1_301", "Mvmt_Jump_Land_SnowSlush"),
}

# The PC attack alias resolves to sample 245, which is identical to the old
# fallback. Keep the reviewed sample 96 on the loop alias only; runtime MP40
# playback intentionally uses this sustained source on its own.
REVIEWED_ALIAS_OVERRIDES = {
    "WpnFire_PC_MP40_LP": ("WpnFire_PC_MP40_LP", [96]),
    "WpnFire_PC_MP40_IRON_LP": ("WpnFire_PC_MP40_IRON_LP", [96]),
}

MAP_AMBIENCE_LAYERS = {
    # The source map contains two Electricalbuzz emitters in addition to its
    # EXT_Airport bed. Keep their recovered world positions and spatialize them.
    "2_182": [("1_102", "Electricalbuzz", -16.0, 22.0)],
}


def crc_table(path):
    result = {}
    for row in read_aliases(path):
        result.setdefault(row["alias"], row["hash"])
    return result


def hex_color(value):
    return "#" + value


def export_extra_aliases(source, project_root, alias_hashes, aliases, samples):
    """Publish selected valid variants from level banks when 1_101 is invalid."""
    next_id = 1000
    catalog = {}
    for runtime_alias, (level_id, source_alias) in EXTRA_ALIAS_BANKS.items():
        sound_dir = source / "data" / "1" / level_id / "sound"
        _, _, _, by_hash = parse_uber(sound_dir / "audio.ubr")
        descriptors = by_hash.get(alias_hashes[source_alias], [])
        bank = (sound_dir / "scr.abk").read_bytes()
        ranges = scan_vag_samples(bank, VAG_START)
        exported = []
        seen_indices = set()
        for descriptor in descriptors:
            sample_index = int(descriptor["sample_index"])
            if sample_index in seen_indices or sample_index >= len(ranges):
                continue
            start, end = ranges[sample_index]
            try:
                pcm = decode_vag(bank[start:end])
            except ValueError:
                continue
            if len(pcm) < 1000:
                continue
            seen_indices.add(sample_index)
            runtime_index = next_id
            next_id += 1
            path = project_root / "assets" / "audio" / "h1_samples" / ("sample_%04d.wav" % runtime_index)
            write_wav(path, pcm)
            samples[str(runtime_index)] = {
                "path": "res://assets/audio/h1_samples/" + path.name,
                "sample_count": len(pcm),
                "sample_rate": ASSUMED_RATE,
                "source_level": level_id,
                "source_alias": source_alias,
                "source_sample_index": sample_index,
                "source_range": [start, end],
                "source_sha256": hashlib.sha256(bank).hexdigest(),
            }
            exported.append(runtime_index)
        if exported:
            aliases[runtime_alias] = exported
            catalog[runtime_alias] = {"source_level": level_id, "source_alias": source_alias,
                                      "runtime_sample_ids": exported}
    return catalog


def export_runtime(source, project_root):
    source = source.resolve()
    project_root = project_root.resolve()
    review_dir = project_root / "research" / "audio_h1_review"
    review = export_review(source, review_dir)
    aliases_file = source / "data" / "globalalias.txt"
    alias_hashes = crc_table(aliases_file)
    sample_root = project_root / "assets" / "audio" / "h1_samples"
    sample_root.mkdir(parents=True, exist_ok=True)
    samples = {}
    for sample_file in sorted((review_dir / "samples").glob("sample_*.wav")):
        shutil.copy2(sample_file, sample_root / sample_file.name)
        sample_index = int(sample_file.stem.split("_")[1])
        with wave.open(str(sample_file), "rb") as inp:
            sample_count = inp.getnframes()
            sample_rate = inp.getframerate()
        samples[str(sample_index)] = {
            "path": "res://assets/audio/h1_samples/" + sample_file.name,
            "sample_count": sample_count,
            "sample_rate": sample_rate,
        }
    alias_samples = {}
    for item in review["matched_aliases"]:
        alias_samples.setdefault(item["alias"], set()).add(int(item["sample_index"]))
    aliases = {}
    for alias, indices in sorted(alias_samples.items()):
        resolved = [i for i in sorted(indices) if str(i) in samples]
        # Fire aliases can include tiny ADPCM fragments alongside complete
        # shots. Randomly choosing a 1-20 ms fragment makes weapon reports
        # sound like clicks. Keep the short samples in the review catalogue,
        # but don't expose them as runtime primary shots.
        primary_weapon_fire = alias.startswith("WpnFire_PC_") and not alias.endswith(("_LP", "_END"))
        if primary_weapon_fire:
            resolved = [i for i in resolved
                        if int(samples[str(i)].get("sample_count", 0)) >= int(ASSUMED_RATE * 0.06)]
        aliases[alias] = resolved
    reviewed_alias_overrides = {}
    for runtime_alias, (review_alias, sample_ids) in REVIEWED_ALIAS_OVERRIDES.items():
        valid_ids = [sample_id for sample_id in sample_ids if str(sample_id) in samples]
        if valid_ids:
            aliases[runtime_alias] = valid_ids
            reviewed_alias_overrides[runtime_alias] = {
                "review_alias": review_alias,
                "review_sample_ids": valid_ids,
                "review_path": "research/audio_h1_review/samples",
            }
    extra_alias_sources = export_extra_aliases(source, project_root, alias_hashes, aliases, samples)
    (project_root / "assets" / "audio" / "h1_aliases.json").write_text(
        json.dumps({"source": "MOH Heroes 1 UBER/SCR banks", "aliases": aliases, "samples": samples,
                    "extra_alias_sources": extra_alias_sources,
                    "reviewed_alias_overrides": reviewed_alias_overrides}, indent=2) + "\n",
        encoding="utf-8")
    # Map beds come from the BNKl patch table. This script used to cut them at guessed boundaries, and a re-run on 24 November
    # replaced the accepted Holland recording with a 0.6 s fragment.
    from recover_reference_audio import recover_ambience
    ambience = {"maps": recover_ambience()}
    ambience_layers = {k: v["layers"] for k, v in ambience["maps"].items()}
    # No H2 ambience cue is assigned until its cue table is resolved. Sky
    # metadata is preserved because H2 render scenery is still undecoded.
    h2_map = project_root / "assets" / "maps" / "h2_1_101" / "map.json"
    if h2_map.exists():
        metadata = json.loads(h2_map.read_text(encoding="utf-8"))
        metadata["footstep_surface"] = "concrete"
        metadata["ambience"] = {"status": "No H2 cue alias mapping assigned yet."}
        h2_map.write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
    print("Exported spatial ambience layers:", sum(len(items) for items in ambience_layers.values()))
    return len(samples), len(aliases), len(ambience["maps"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path(r"D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR"))
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    samples, aliases, maps = export_runtime(args.source, args.project)
    print(f"Exported {samples} runtime samples, {aliases} cue aliases, and ambience for {maps} H1 maps.")


if __name__ == "__main__":
    main()
