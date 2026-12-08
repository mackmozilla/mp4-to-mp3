#!/bin/bash
# Confirm the bundled ffmpeg is a universal static binary that can encode MP3
# on both Apple silicon and Intel, with a macOS 12 deployment target.
set -euo pipefail

cd "$(dirname "$0")/.."
BIN="Vendor/ffmpeg"

if [[ ! -x "$BIN" ]]; then
  echo "Missing executable $BIN"
  exit 1
fi

echo "---- lipo ----"
lipo -info "$BIN" | tee /tmp/ffmpeg-lipo.txt
grep -q "x86_64" /tmp/ffmpeg-lipo.txt
grep -q "arm64" /tmp/ffmpeg-lipo.txt

echo "---- deployment target ----"
vtool -show-build "$BIN" | tee /tmp/ffmpeg-vtool.txt
python3 - << 'PY'
import sys
text = open("/tmp/ffmpeg-vtool.txt").read()
mins = []
for line in text.splitlines():
    parts = line.split()
    if len(parts) >= 2 and parts[0] == "minos":
        mins.append(float(parts[1]))
if not mins:
    sys.exit("vtool did not report a minimum OS version")
print("minimum OS versions:", mins)
for value in mins:
    if value > 12.001:
        sys.exit(f"ffmpeg requires macOS {value}, which is newer than macOS 12")
PY

echo "---- linked libraries ----"
otool -L "$BIN" | tee /tmp/ffmpeg-otool.txt
python3 - << 'PY'
import sys
lines = open("/tmp/ffmpeg-otool.txt").read().splitlines()[1:]
bad = []
for line in lines:
    path = line.strip().split()[0] if line.strip() else ""
    if not path:
        continue
    if path.startswith("/usr/lib/") or path.startswith("/System/"):
        continue
    bad.append(path)
if bad:
    sys.exit("ffmpeg is not static. Unexpected libraries: " + ", ".join(bad))
print("only system libraries")
PY

echo "---- libmp3lame ----"
"$BIN" -hide_banner -encoders | grep -q libmp3lame
"$BIN" -y -hide_banner -f lavfi -i sine=frequency=440:duration=0.4 -c:a libmp3lame -b:a 128k /tmp/ff-native.mp3
test -s /tmp/ff-native.mp3

if [[ "$(uname -m)" == "arm64" ]]; then
  echo "---- Intel slice via Rosetta ----"
  arch -x86_64 "$BIN" -hide_banner -encoders | grep -q libmp3lame
  arch -x86_64 "$BIN" -y -hide_banner -f lavfi -i sine=frequency=440:duration=0.4 -c:a libmp3lame -b:a 128k /tmp/ff-x64.mp3
  test -s /tmp/ff-x64.mp3
else
  echo "This runner is Intel, so the arm64 slice is checked with lipo and not executed."
fi
echo "ffmpeg looks good"
