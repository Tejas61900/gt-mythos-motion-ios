#!/usr/bin/env python3
"""
Packs scene images, optional depth maps, audio stems, and Devanagari subtitles
into a single 1-tap `.gtmythos` Director Bundle for GT Mythos Motion v2.0 (iOS).
"""
import argparse
import json
import os
import zipfile


def main():
    parser = argparse.ArgumentParser(description="Create a .gtmythos Director Bundle")
    parser.add_argument("--title", required=True, help="Episode title")
    parser.add_argument("--vibe", default="divine_epic", choices=["divine_epic", "wrath_tandav", "calm_bhakti"])
    parser.add_argument("--fps", type=int, default=30, choices=[30, 60])
    parser.add_argument("--images", nargs="+", required=True, help="Ordered list of scene image paths")
    parser.add_argument("--duration-per-scene", type=float, default=4.5)
    parser.add_argument("--vo", default=None, help="Optional Hindi VO audio file (.m4a/.mp3/.wav)")
    parser.add_argument("--bgm", default=None, help="Optional BGM bed audio file")
    parser.add_argument("--subtitles-json", default=None, help="Optional SubtitleTrack JSON file")
    parser.add_argument("--out", required=True, help="Output .gtmythos path")
    args = parser.parse_args()

    moves = ["hero_orbit", "slow_push_in", "dramatic_punch", "low_angle_tilt_up", "parallax_drift", "vertigo_dolly"]
    transitions = ["golden_flash", "whip_pan", "zoom_portal", "smoke_wipe", "cross_dissolve"]

    scenes = []
    files_to_pack = []

    for idx, img_path in enumerate(args.images):
        ext = os.path.splitext(img_path)[1].lower() or ".jpg"
        rel = f"assets/scenes/s{idx+1:02d}{ext}"
        files_to_pack.append((img_path, rel, zipfile.ZIP_STORED))
        scenes.append({
            "id": f"s{idx+1:02d}",
            "imageFile": rel,
            "duration": args.duration_per_scene,
            "choreography": moves[idx % len(moves)],
            "vibe": args.vibe,
            "intensity": "balanced",
            "depthStrength": 0.045,
            "transitionOut": transitions[idx % len(transitions)],
            "transitionDuration": 0.45,
        })

    audio_spec = None
    if args.vo or args.bgm:
        audio_spec = {"bgm_base_db": -11.0, "bgm_duck_db": -22.0, "sfx_events": []}
        if args.vo:
            rel_vo = f"assets/audio/vo{os.path.splitext(args.vo)[1].lower()}"
            files_to_pack.append((args.vo, rel_vo, zipfile.ZIP_STORED))
            audio_spec["vo_file"] = rel_vo
        if args.bgm:
            rel_bgm = f"assets/audio/bgm{os.path.splitext(args.bgm)[1].lower()}"
            files_to_pack.append((args.bgm, rel_bgm, zipfile.ZIP_STORED))
            audio_spec["bgm_file"] = rel_bgm

    subtitles = None
    if args.subtitles_json:
        with open(args.subtitles_json, "r", encoding="utf-8") as f:
            subtitles = json.load(f)

    script = {
        "schema_version": "2.0.0",
        "title": args.title,
        "fps": args.fps,
        "vibe": args.vibe,
        "scenes": scenes,
        "subtitles": subtitles,
        "audio": audio_spec,
    }

    with zipfile.ZipFile(args.out, "w") as zf:
        zf.writestr("director_script.json", json.dumps(script, ensure_ascii=False, indent=2), compress_type=zipfile.ZIP_DEFLATED)
        for src, arcname, ctype in files_to_pack:
            zf.write(src, arcname=arcname, compress_type=ctype)

    print(f"Packed {len(scenes)} scenes into {args.out}")


if __name__ == "__main__":
    main()
