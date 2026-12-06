#!/bin/zsh
# Rebuilds icon/menu-demo.gif from the frames drawn by make_demo.swift. Needs ffmpeg.
set -e
cd "$(dirname "$0")"
F=$(mktemp -d)
swift make_demo.swift "$F" >/dev/null
for i in 0 1 2 3 4 5; do
  echo "file '$F/frame0$i.png'"; echo "duration $(( i % 2 == 0 ? 0.9 : 2.6 ))"
done > "$F/list.txt"
echo "file '$F/frame05.png'" >> "$F/list.txt"   # concat needs the last frame twice
ffmpeg -loglevel error -y -f concat -safe 0 -i "$F/list.txt" \
  -vf "scale=840:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a" \
  -loop 0 menu-demo.gif
rm -rf "$F"
echo "Wrote icon/menu-demo.gif"
