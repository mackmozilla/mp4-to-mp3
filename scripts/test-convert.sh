#!/bin/bash
# Convert a generated sample MP4, and a clip of it, with the ffmpeg inside the disk image.
set -euo pipefail

cd "$(dirname "$0")/.."
DMG="dist/MP4-to-MP3.dmg"
MOUNT="$(mktemp -d /tmp/mp4tomp3-dmg.XXXXXX)"
WORK="$(mktemp -d /tmp/mp4tomp3-test.XXXXXX)"

cleanup() {
  hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
  rm -rf "$MOUNT" "$WORK"
  rm -f \
    "$HOME/Downloads/temp/kimk.mp3" \
    "$HOME/Downloads/temp/kimk_clip.mp3" \
    "$HOME/Downloads/temp/.kimk.mp3.partial" \
    "$HOME/Downloads/temp/.kimk_clip.mp3.partial"
}
trap cleanup EXIT

if [[ ! -f "$DMG" ]]; then
  echo "Missing $DMG"
  exit 1
fi

hdiutil attach "$DMG" -mountpoint "$MOUNT" -nobrowse
APP="$MOUNT/MP4 to MP3.app"
FF="$APP/Contents/Resources/ffmpeg"

test -d "$APP"
test -x "$FF"
test -L "$MOUNT/Applications"
codesign --verify --deep --strict --verbose=2 "$APP"
lipo -info "$APP/Contents/MacOS/MP4 to MP3" | tee /tmp/app-lipo.txt
grep -q x86_64 /tmp/app-lipo.txt
grep -q arm64 /tmp/app-lipo.txt
lipo -info "$FF" | grep -q x86_64
lipo -info "$FF" | grep -q arm64

vtool -show-build "$APP/Contents/MacOS/MP4 to MP3" | tee /tmp/app-vtool.txt
python3 - << 'PY'
import sys
text = open("/tmp/app-vtool.txt").read()
print(text)
mins = [float(line.split()[1]) for line in text.splitlines() if line.split()[:1] == ["minos"]]
if not mins:
    sys.exit("app binary has no minimum OS version")
for value in mins:
    if value > 12.001:
        sys.exit("app requires macOS %s" % value)
print("app minos", mins)
PY

DISPLAY="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP/Contents/Info.plist")"
MINIMUM="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
echo "Display name: $DISPLAY"
echo "Minimum system: $MINIMUM"
test "$DISPLAY" = "MP4 to MP3"
case "$MINIMUM" in
  12|12.0|12.0.0) ;;
  *) echo "Unexpected minimum system version: $MINIMUM"; exit 1 ;;
esac

# The Swift command and this test must keep the same flags.
grep -q '"-ss"' App/FFmpegRunner.swift
grep -q '"-to"' App/FFmpegRunner.swift
grep -q 'libmp3lame' App/FFmpegRunner.swift
grep -q '0:a:0' App/FFmpegRunner.swift
grep -q '"-f", "mp3"' App/FFmpegRunner.swift
grep -q 'partialOutputURL' App/ConverterModel.swift

echo "---- generate a 3 second sample ----"
"$FF" -y -hide_banner \
  -f lavfi -i "sine=frequency=440:sample_rate=44100:duration=3" \
  -f lavfi -i "testsrc=size=320x240:rate=30:duration=3" \
  -shortest \
  -pix_fmt yuv420p \
  -c:v mpeg4 -q:v 6 \
  -c:a aac -b:a 128k \
  "$WORK/sample.mp4"

echo "---- whole file, same flags as the app ----"
"$FF" -hide_banner -y -nostdin \
  -i "$WORK/sample.mp4" \
  -vn -map 0:a:0 -c:a libmp3lame -b:a 192k \
  -progress pipe:1 -nostats \
  "$WORK/whole.mp3" | tee "$WORK/progress.txt"
grep -E -q "out_time_us=|out_time=" "$WORK/progress.txt"

echo "---- clip from 0.500 to 2.000 (1.5 seconds), -ss/-to before -i ----"
"$FF" -hide_banner -y -nostdin \
  -ss 0.500 -to 2.000 \
  -i "$WORK/sample.mp4" \
  -vn -map 0:a:0 -c:a libmp3lame -b:a 192k \
  -progress pipe:1 -nostats \
  "$WORK/clip.mp3" > "$WORK/clip-progress.txt"

if [[ "$(uname -m)" == "arm64" ]]; then
  echo "---- same clip on the Intel slice ----"
  arch -x86_64 "$FF" -hide_banner -y -nostdin \
    -ss 0.500 -to 2.000 \
    -i "$WORK/sample.mp4" \
    -vn -map 0:a:0 -c:a libmp3lame -b:a 192k \
    -nostats \
    "$WORK/clip-x64.mp3"
else
  echo "---- Intel host: the clip above already ran on the x86_64 slice ----"
  cp "$WORK/clip.mp3" "$WORK/clip-x64.mp3"
fi

# Same save the owner used: a chosen folder plus a custom name with no extension
# typed in the field. The app writes ".kimk.mp3.partial" first, then moves it.
CHOICE="$HOME/Downloads/temp"
mkdir -p "$CHOICE"
echo "---- .partial name without -f mp3 must fail the way v1.0.0 did ----"
set +e
"$FF" -hide_banner -y -nostdin \
  -i "$WORK/sample.mp4" \
  -vn -map 0:a:0 -c:a libmp3lame -b:a 320k \
  -nostats \
  "$CHOICE/.kimk.mp3.partial" >"$WORK/partial-out.txt" 2>"$WORK/partial-err.txt"
partial_status=$?
set -e
if [[ "$partial_status" -eq 0 ]]; then
  echo "A .partial filename should not convert unless -f mp3 is set."
  exit 1
fi
if ! grep -q "Invalid argument" "$WORK/partial-err.txt"; then
  echo "Expected 'Invalid argument' for the .partial output:"
  cat "$WORK/partial-err.txt"
  exit 1
fi
rm -f "$CHOICE/.kimk.mp3.partial"

echo "---- chosen folder ~/Downloads/temp, name kimk, 320 kbps, whole file ----"
"$FF" -hide_banner -y -nostdin \
  -i "$WORK/sample.mp4" \
  -vn -map 0:a:0 -c:a libmp3lame -b:a 320k \
  -progress pipe:1 -nostats \
  -f mp3 \
  "$CHOICE/.kimk.mp3.partial" >"$WORK/kimk-progress.txt"
test -s "$CHOICE/.kimk.mp3.partial"
mv "$CHOICE/.kimk.mp3.partial" "$CHOICE/kimk.mp3"

echo "---- same folder, clip, name kimk_clip ----"
"$FF" -hide_banner -y -nostdin \
  -ss 0.500 -to 2.000 \
  -i "$WORK/sample.mp4" \
  -vn -map 0:a:0 -c:a libmp3lame -b:a 320k \
  -progress pipe:1 -nostats \
  -f mp3 \
  "$CHOICE/.kimk_clip.mp3.partial" >"$WORK/kimk-clip-progress.txt"
test -s "$CHOICE/.kimk_clip.mp3.partial"
mv "$CHOICE/.kimk_clip.mp3.partial" "$CHOICE/kimk_clip.mp3"
cp "$CHOICE/kimk.mp3" "$WORK/kimk.mp3"
cp "$CHOICE/kimk_clip.mp3" "$WORK/kimk_clip.mp3"

echo "---- silent video must fail with no audio track ----"
"$FF" -y -hide_banner \
  -f lavfi -i "testsrc=size=160x120:rate=30:duration=1" \
  -c:v mpeg4 -pix_fmt yuv420p -an \
  "$WORK/silent.mp4"
set +e
"$FF" -hide_banner -y -nostdin \
  -i "$WORK/silent.mp4" \
  -vn -map 0:a:0 -c:a libmp3lame -b:a 192k \
  -nostats \
  "$WORK/silent.mp3" > "$WORK/silent-out.txt" 2> "$WORK/silent-err.txt"
silent_status=$?
set -e
if [[ "$silent_status" -eq 0 ]]; then
  echo "A video with no audio should not convert."
  exit 1
fi
if ! grep -E -q "matches no streams|does not contain any stream|Output file is empty" "$WORK/silent-err.txt"; then
  echo "Unexpected error for a silent video:"
  cat "$WORK/silent-err.txt"
  exit 1
fi

python3 - "$FF" "$WORK" << 'PY'
import re, subprocess, sys

ffmpeg, work = sys.argv[1], sys.argv[2]

def duration(path):
    result = subprocess.run(
        [ffmpeg, "-hide_banner", "-i", path, "-f", "null", "-"],
        capture_output=True, text=True,
    )
    match = re.search(r"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)", result.stderr)
    if not match:
        sys.exit(f"No duration for {path}\n{result.stderr}")
    hours, minutes, seconds = match.groups()
    return int(hours) * 3600 + int(minutes) * 60 + float(seconds)

def check(path, expected, tolerance):
    actual = duration(path)
    print(f"{path}: {actual:.3f}s (expected {expected:.3f}s)")
    if abs(actual - expected) > tolerance:
        sys.exit(f"{path} duration {actual:.3f}s is not within {tolerance}s of {expected:.3f}s")

check(f"{work}/whole.mp3", 3.0, 0.40)
check(f"{work}/clip.mp3", 1.5, 0.40)
check(f"{work}/clip-x64.mp3", 1.5, 0.40)
check(f"{work}/kimk.mp3", 3.0, 0.40)
check(f"{work}/kimk_clip.mp3", 1.5, 0.40)
print("durations ok")
PY

echo "Conversion test passed."
