#!/bin/sh
# Record bot-vs-bot footage (no Python needed): tools/record_bots.sh out.mp4 [seconds] [layout]
cd "$(dirname "$0")/.." || exit 1
OUT="$1"; SECS="${2:-20}"; LAYOUT="${3:-parkour_v1}"
D=$(mktemp -d)
DISPLAY="${DISPLAY:-:77}" timeout 900 ./tag.x86_64 --opponent=bots --layout="$LAYOUT" --speedup=0.25 \
  --record_dir="$D" --record_seconds="$SECS" --record_quit=1 --resolution 1280x720 >/dev/null 2>&1
ffmpeg -loglevel error -y -framerate 30 -i "$D/f_%05d.png" -c:v libx264 -pix_fmt yuv420p -crf 23 "$OUT"
rm -rf "$D"
echo "wrote $OUT"
