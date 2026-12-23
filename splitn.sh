#!/usr/bin/env bash
# Split a video into T-second chunks; every chunk's timestamps start at 0.
# Usage: ./split.sh input.mp4 T [copy|exact]
#   copy  (default) - no re-encode, very fast; cuts land on the nearest keyframe,
#                     so chunks may be slightly longer/shorter than T.
#   exact           - re-encodes with a keyframe forced every T seconds,
#                     so every chunk is exactly T seconds (last one may be shorter).
set -euo pipefail

in="${1:?usage: $0 input T [copy|exact]}"
t="${2:?usage: $0 input T [copy|exact]}"
mode="${3:-copy}"

base="${in%.*}"
ext="${in##*.}"

case "$mode" in
  copy)
    ffmpeg -hide_banner -i "$in" \
      -map 0 -c copy \
      -f segment -segment_time "$t" \
      -reset_timestamps 1 -avoid_negative_ts make_zero \
      "${base}_%03d.${ext}"
    ;;
  exact)
    ffmpeg -hide_banner -i "$in" \
      -map 0:v:0 -map 0:a? \
      -c:v libx264 -crf 18 -preset fast \
      -force_key_frames "expr:gte(t,n_forced*${t})" \
      -c:a aac -b:a 192k \
      -f segment -segment_time "$t" \
      -reset_timestamps 1 -avoid_negative_ts make_zero \
      "${base}_%03d.mp4"
    ;;
  *)
    echo "mode must be 'copy' or 'exact'" >&2
    exit 1
    ;;
esac

