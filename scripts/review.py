#!/usr/bin/env python3
"""Copy closed Debuggah review clips from a paired iOS device."""

import argparse
from functools import lru_cache
import json
import os
from uuid import UUID
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import time
import tempfile


ROOT = "Library/Caches/Debuggah"
TIMEOUT = "15"
CLIP = re.compile(r"(?:^|/)Library/Caches/Debuggah/([0-9a-fA-F-]{36})/([0-9]{13})\.(ready|end)(?:/(.*))?$")
FRAME = re.compile(r"\d{5}\.jpg\Z")


class ReviewError(Exception):
    pass


def run_devicectl(args):
    result = subprocess.run(
        ["xcrun", "devicectl", *args, "--quiet", "--timeout", TIMEOUT],
        check=False, capture_output=True, text=True,
    )
    if result.returncode:
        raise ReviewError(result.stderr.strip() or "devicectl failed")
    return result


def listed_paths(data, subdirectory):
    files = data.get("result", data).get("files")
    if not isinstance(files, list):
        raise ReviewError("Unrecognized devicectl file list")
    for entry in files:
        path = entry.get("name") or entry.get("path")
        if not isinstance(path, str) or ".." in PurePosixPath(path).parts:
            continue
        if path.startswith("/") or path.startswith(ROOT + "/"):
            yield path
        else:
            yield f"{subdirectory}/{path}"


def device_files(device, bundle_id, subdirectory):
    with tempfile.TemporaryDirectory(prefix="debuggah-list-") as temp:
        json_path = Path(temp) / "files.json"
        run_devicectl([
            "device", "info", "files", "--device", device,
            "--domain-type", "appDataContainer", "--domain-identifier", bundle_id,
            "--subdirectory", subdirectory, "--recurse", "--json-output", str(json_path),
        ])
        try:
            data = json.loads(json_path.read_text())
        except (OSError, json.JSONDecodeError) as exc:
            raise ReviewError(f"Could not read devicectl file list: {exc}") from exc
    return listed_paths(data, subdirectory)


def discover_clips(paths, since):
    clips = {}
    for path in paths:
        if ".." in PurePosixPath(path).parts:
            continue
        match = CLIP.search(path)
        if not match:
            continue
        session_id, stamp, state, child = match.groups()
        if child and child != "mic.caf" and not FRAME.fullmatch(child):
            continue
        try:
            if str(UUID(session_id)) != session_id.lower():
                continue
        except ValueError:
            continue
        if since is not None and int(stamp) <= since * 1000:
            continue
        key = (session_id, stamp, state)
        clips[key] = f"{ROOT}/{session_id}/{stamp}.{state}"
    return clips


def copy_folder(device, bundle_id, source, destination):
    run_devicectl([
        "device", "copy", "from", "--device", device,
        "--domain-type", "appDataContainer", "--domain-identifier", bundle_id,
        "--source", source, "--destination", str(destination),
    ])


@lru_cache(maxsize=1)
def transcription_model():
    """Use a cached local Whisper model. Never download a model."""
    try:
        import whisper
    except ImportError as exc:
        raise ReviewError("--transcribe needs the local whisper package") from exc
    cache = Path.home() / ".cache" / "whisper"
    models = getattr(whisper, "_MODELS", {})
    model_path = next((cache / f"{name}.pt" for name in models if (cache / f"{name}.pt").is_file()), None)
    if model_path is None:
        raise ReviewError(f"--transcribe needs a cached Whisper model in {cache}; no download was attempted")
    return whisper.load_model(str(model_path), device="cpu")


def transcribe(audio):
    return transcription_model().transcribe(str(audio), fp16=False).get("text", "").strip()


def make_frames(paths, destination):
    try:
        from PIL import Image, ImageOps, ImageDraw
    except ImportError:
        return False
    images = []
    for path in sorted(paths):
        try:
            with Image.open(path) as image:
                frame = ImageOps.contain(image.convert("RGB"), (240, 160))
                tile = Image.new("RGB", (240, 184), "white")
                tile.paste(frame, ((240 - frame.width) // 2, 0))
                ImageDraw.Draw(tile).text((4, 165), path.name, fill="black")
                images.append(tile)
        except OSError:
            continue
    if not images:
        return False
    sheet = Image.new("RGB", (240 * min(4, len(images)), 184 * ((len(images) + 3) // 4)), "white")
    for index, image in enumerate(images):
        sheet.paste(image, ((index % 4) * 240, (index // 4) * 184))
    sheet.save(destination, format="JPEG", quality=85)
    return True


def publish_clip(device, bundle_id, key, clip, output, do_transcribe):
    session_id, stamp, state = key
    final = output / f"{session_id}_{stamp}_{state}"
    if final.exists():
        return False
    staging = Path(tempfile.mkdtemp(prefix=".review-", dir=output))
    try:
        frames = []
        # One device transfer per closed clip. Publish only the expected regular files.
        with tempfile.TemporaryDirectory(dir=staging) as tmp:
            incoming = Path(tmp) / "clip"
            copy_folder(device, bundle_id, clip, incoming)
            if incoming.is_symlink() or not incoming.is_dir():
                raise ReviewError("Expected a clip directory")
            for item in incoming.iterdir():
                if item.is_symlink() or not item.is_file():
                    continue
                if item.name != "mic.caf" and not FRAME.fullmatch(item.name):
                    continue
                target = staging / item.name
                item.rename(target)
                if item.name != "mic.caf":
                    frames.append(target)
            if not (staging / "mic.caf").is_file():
                raise ReviewError("Missing microphone track")
        note = {"session_id": session_id, "timestamp_ms": int(stamp), "state": state}
        if do_transcribe:
            audio = staging / "mic.caf"
            try:
                note["transcript"] = transcribe(audio) if audio.is_file() else ""
            except Exception as exc:
                note["transcription_error"] = str(exc)
        if frames:
            make_frames(frames, staging / "frames.jpg")
        (staging / "note.json").write_text(json.dumps(note, indent=2) + "\n")
        os.replace(staging, final)
        return True
    except Exception:
        shutil.rmtree(staging, ignore_errors=True)
        raise


def parse_args(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True, help="paired device identifier")
    parser.add_argument("--bundle-id", required=True, help="app bundle identifier")
    parser.add_argument("--output", required=True, type=Path, help="local output directory")
    parser.add_argument("--since", type=int, help="include clips with timestamps after this Unix time")
    parser.add_argument("--transcribe", action="store_true", help="use a cached local Whisper model")
    parser.add_argument("--check", action="store_true", help="exit 2 when no clips are pending review")
    parser.add_argument("--until", type=int, help="stop without reading from the device after this Unix time")
    return parser.parse_args(argv)


def main(argv=None):
    os.umask(0o077)
    args = parse_args(argv)
    try:
        if args.until is not None and time.time() >= args.until:
            print("Review window closed.")
            return 0
        output = args.output.expanduser()
        if output.is_symlink():
            raise ReviewError("output directory must not be a symlink")
        output.mkdir(parents=True, exist_ok=True)
        if not output.is_dir():
            raise ReviewError("output path is not a directory")
        paths = device_files(args.device, args.bundle_id, ROOT)
        clips = discover_clips(paths, args.since)
        copied = sum(publish_clip(args.device, args.bundle_id, key, clip, output, args.transcribe)
                     for key, clip in sorted(clips.items(), key=lambda item: item[0][1]))
        print(f"Copied {copied} clip(s) to {output}")
        if args.check and not copied:
            pending = any(not (note.parent / ".reviewed").exists() for note in output.glob("*/note.json"))
            return 0 if pending else 2
        return 0
    except (ReviewError, OSError) as exc:
        print(f"review: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
