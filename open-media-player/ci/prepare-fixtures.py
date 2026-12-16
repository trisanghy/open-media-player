#!/usr/bin/env python3
"""Source-owned synthetic test media: verified Git copy first, generate once on miss."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
KEY = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
TRACKED = ROOT / "previews-local/build-reuse/fixtures-v2"
STAGED = ROOT / "dist/build-reuse/fixtures-v2"
NAMES = ("fixture.mkv", "fixture.lrc", "fixture.srt", "Sample music.wav", "Sample image.png")
MAX_BYTES = 25 * 1024 * 1024

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def valid(folder, mode):
    try:
        record = json.loads((folder / "manifest.json").read_text(encoding="utf-8"))
        if record["generator_sha256"] != KEY or record["platform"] != mode or set(record["files"]) != set(NAMES):
            return False
        return all((folder / n).is_file() and 0 < (folder / n).stat().st_size <= MAX_BYTES
                   and digest(folder / n) == record["files"][n] for n in NAMES)
    except (OSError, ValueError, KeyError, TypeError):
        return False

def available(mode):
    return next((p / mode for p in (TRACKED, STAGED) if valid(p / mode, mode)), None)

def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args], check=True)

def prepare(mode):
    dest = STAGED / mode
    source = available(mode)
    if source is not None:
        if source != dest:
            dest.mkdir(parents=True, exist_ok=True)
            for n in (*NAMES, "manifest.json"):
                shutil.copy2(source / n, dest / n)
        print("FIXTURE HIT:", mode, source)
        return dest
    STAGED.mkdir(parents=True, exist_ok=True)
    if not shutil.which("ffmpeg"):
        raise SystemExit("Verified fixtures missing; FFmpeg is needed for the first generation only.")
    with tempfile.TemporaryDirectory(dir=STAGED) as tmp:
        stage = Path(tmp)
        codec = ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-preset", "ultrafast"] if mode == "mac" else ["-c:v", "mpeg4", "-q:v", "4"]
        ffmpeg("-f", "lavfi", "-i", "testsrc2=size=640x360:rate=25",
               "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
               "-t", "30", *codec, "-g", "25", "-c:a", "aac", str(stage / "fixture.mkv"))
        ffmpeg("-f", "lavfi", "-i", "sine=frequency=220", "-t", "2", str(stage / "Sample music.wav"))
        ffmpeg("-f", "lavfi", "-i", "testsrc2=size=320x180:rate=1", "-frames:v", "1", "-threads", "1", str(stage / "Sample image.png"))
        (stage / "fixture.lrc").write_text("[00:00.00] Synthetic test opening\n[00:05.00] First checkpoint\n[00:12.00] Selected lyric checkpoint\n[00:18.00] Final checkpoint\n", encoding="utf-8")
        (stage / "fixture.srt").write_text("1\n00:00:00,000 --> 00:00:08,000\nSynthetic subtitle\n\n2\n00:00:12,000 --> 00:00:16,000\nSeek checkpoint\n", encoding="utf-8")
        (stage / "manifest.json").write_text(json.dumps({"generator_sha256": KEY, "platform": mode, "files": {n: digest(stage / n) for n in NAMES}}, sort_keys=True, indent=2) + "\n", encoding="utf-8")
        if not valid(stage, mode):
            raise SystemExit("Generated fixture validation failed")
        dest.mkdir(parents=True, exist_ok=True)
        for n in (*NAMES, "manifest.json"):
            shutil.copy2(stage / n, dest / n)
    print("FIXTURE GENERATED:", mode)
    return dest

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["mac", "windows", "all"])
    parser.add_argument("destination", nargs="?", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    modes = ("mac", "windows") if args.mode == "all" else (args.mode,)
    if args.check:
        return 0 if all(available(mode) is not None for mode in modes) else 1
    if args.destination and args.mode == "all":
        parser.error("destination requires a single platform")
    for mode in modes:
        source = prepare(mode)
        if args.destination:
            args.destination.mkdir(parents=True, exist_ok=True)
            for n in NAMES:
                shutil.copy2(source / n, args.destination / n)
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
