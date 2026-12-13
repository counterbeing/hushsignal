"""Check only fresh synthetic Photos output on a dedicated iOS simulator."""
import json
from pathlib import Path
import subprocess
import sys
import time
import uuid


def run(*command):
    return subprocess.check_output(command, stdin=subprocess.DEVNULL)


if len(sys.argv) != 3 or not sys.argv[1].startswith("Hushsignal Photos "):
    sys.exit('Usage: python3 Tools/check_photos.py "Hushsignal Photos Test" .build/before-shutter')
devices = json.loads(run("xcrun", "simctl", "list", "devices", "available", "--json"))["devices"]
matches = [d for group in devices.values() for d in group if d["name"] == sys.argv[1]]
if len(matches) != 1:
    sys.exit("Choose one uniquely named, isolated Photos test simulator.")
device = str(uuid.UUID(matches[0]["udid"])).upper()
media = Path.home() / "Library/Developer/CoreSimulator/Devices" / device / "data/Media/DCIM"
since = Path(sys.argv[2]).stat().st_mtime
if not 0 < time.time() - since < 3600:
    sys.exit("Touch a new marker just before running the shutter UI test.")
files = sorted(p for p in media.glob("*/*") if p.suffix.lower() == ".png"
               and p.is_file() and not p.is_symlink() and p.stat().st_mtime > since)
if len(files) != 2:
    sys.exit(f"Expected two new fixture PNGs, found {len(files)}.")
for image, (width, height), color in zip(files, [(1920, 1080), (1280, 720)], ["red", "blue"]):
    meta = json.loads(run("ffprobe", "-v", "error", "-show_entries", "stream=width,height,codec_name",
                          "-of", "json", str(image)))["streams"][0]
    if (meta["codec_name"], meta["width"], meta["height"]) != ("png", width, height):
        sys.exit(f"Expected the {color} source at {width} × {height}.")
    rgb = run("ffmpeg", "-v", "error", "-i", str(image), "-frames:v", "1",
              "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1")
    center = (height // 2 * width + width // 2) * 3
    r, g, b = rgb[center:center + 3]
    dominant, other = (r, b) if color == "red" else (b, r)
    if dominant < 220 or max(other, g) > 40:
        sys.exit(f"Expected the {color} camera after the shutter tap.")
    print(f"Verified {color} PNG at {width} × {height} in simulator Photos.")
