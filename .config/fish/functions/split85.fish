function split85 --wraps="ffmpeg -i '' -c copy -map 0 -segment_time 85 -f segment output_%03d.mp4" --description "alias split85=ffmpeg -i '' -c copy -map 0 -segment_time 85 -f segment output_%03d.mp4"
    ffmpeg -i '' -c copy -map 0 -segment_time 85 -f segment output_%03d.mp4 $argv
end
