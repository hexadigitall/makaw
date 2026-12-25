#!/usr/bin/env bash
# Recreate the synthetic inputs. The checked-in encodings are the canonical bytes.
set -euo pipefail
umask 077
if [[ $# -ne 1 || ! -d "$1" || -n "$(ls -A -- "$1")" ]]; then
    echo 'Usage: bash Generate-MediaFixtures.sh EMPTY_OUTPUT_DIRECTORY' >&2
    exit 2
fi
out=$(cd -- "$1" && pwd -P)
raw=$(mktemp -d -t makaw-qa-raw.XXXXXXXX)
trap 'rm -rf -- "$raw"' EXIT
/usr/bin/python3 -B - "$raw" <<'PY'
from pathlib import Path
import struct
import sys

root = Path(sys.argv[1])
# Eight seconds at 16 kHz. A period of 40 samples changes to 20 at 00:04.
with (root / 'tone.s16').open('xb') as audio:
    for half_period in (20, 10):
        period = struct.pack('<h', 1024) * half_period + struct.pack('<h', -1024) * half_period
        audio.write(period * (64000 // (2 * half_period)))

# Eight seconds at 10 fps. A moving white marker and a red-to-blue cut at 00:04.
with (root / 'frames.rgb').open('xb') as video:
    for frame in range(80):
        pixel = b'\xff\x00\x00' if frame < 40 else b'\x00\x00\xff'
        x = 4 * frame % 144
        marker = pixel * x + b'\xff\xff\xff' * 12 + pixel * (148 - x)
        video.write(pixel * (160 * 80) + marker * 8 + pixel * (160 * 8))
PY
gst-launch-1.0 -q filesrc location="$raw/tone.s16" ! rawaudioparse format=pcm pcm-format=s16le \
    sample-rate=16000 num-channels=1 ! flacenc ! filesink location="$out/tone.flac"
gst-launch-1.0 -q filesrc location="$raw/frames.rgb" ! rawvideoparse format=rgb width=160 height=96 \
    framerate=10/1 ! videoconvert ! vp8enc deadline=1 threads=1 keyframe-max-dist=10 \
    ! webmmux writing-app=Makaw-QA ! filesink location="$out/marker.webm"
printf 'Makaw QA: deliberately invalid WebM bytes.\n' > "$out/corrupt.webm"
(cd -- "$out" && sha256sum tone.flac marker.webm corrupt.webm > SHA256SUMS)
