#!/bin/bash
# Run games/probe.lua on this machine's X display in several video states and count the frames
# that actually reach the screen (x11grab at 60 fps, unique frames by md5). Needs ffmpeg, X11.
#   games/probe.sh [video.mp4]
cd "$(dirname "$0")/.."
export DISPLAY=${DISPLAY:-:0}
D=/tmp/mpvprobe; mkdir -p $D; SOCK=$D/sock
VIDEO=${1:-}
ipc() { for a in "$@"; do printf '{"command":%s}\n' "$a"; done | python3 -c '
import socket,sys
for line in sys.stdin:
    s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.send(line.encode()); s.recv(4096); s.close()' $SOCK; }
start() {   # start <name> <mpv args...>
    pkill -u "$USER" -f "[i]nput-ipc-server=$SOCK" ; sleep 0.5
    mpv --no-border --geometry=1280x720+300+100 --no-osc --input-ipc-server=$SOCK --log-file=$D/$1.log \
        --script=games/probe.lua "${@:2}" >/dev/null 2>&1 & sleep 3
}
count() {   # count <label>: unique frames shown in 4 s, and mpv's CPU
    local pid; pid=$(pgrep -u "$USER" -f "[i]nput-ipc-server=$SOCK" -n)
    local cpu0; cpu0=$(awk '{print $14+$15}' /proc/$pid/stat)
    local n; n=$(ffmpeg -loglevel error -f x11grab -framerate 60 -video_size 1280x720 -i :0.0+300,100 -t 4 -f framemd5 - | grep -v '^#' | awk -F, '{print $6}' | uniq | wc -l)
    local cpu1; cpu1=$(awk '{print $14+$15}' /proc/$pid/stat)
    printf '%-42s %5.1f frames/s on screen  mpv cpu %3d%%\n' "$1" "$(echo "$n/4" | bc -l)" $(( (cpu1-cpu0) * 100 / $(getconf CLK_TCK) / 4 ))
}
BG="av://lavfi:color=c=0x101018:s=1920x1080:r=5"
start lavfi5 "$BG"
ipc '["script-message","probe-ass","on"]';           count "ASS 60 Hz over a 5 fps stream, playing"
ipc '["set","pause","yes"]';                         count "ASS 60 Hz over a 5 fps stream, paused"
ipc '["set","pause","no"]' '["script-message","probe-ass","off"]' '["script-message","probe-sprites","20"]'
                                                     count "20 sprites 60 Hz, 5 fps stream, playing"
ipc '["set","pause","yes"]';                         count "20 sprites 60 Hz, 5 fps stream, paused"
ipc '["script-message","probe-sprites","60"]';       count "60 sprites 60 Hz, paused"
ipc '["script-message","probe-sprites","0"]' '["script-message","probe-ass","on"]' '["script-message","probe-sprites","20"]'
                                                     count "ASS + 20 sprites, paused"
ipc '["quit"]'
start idle --idle=yes --force-window=yes
ipc '["script-message","probe-ass","on"]';           count "ASS 60 Hz, --idle (no file)"
ipc '["quit"]'
if [ -n "$VIDEO" ]; then
    start video "$VIDEO"
    ipc '["script-message","probe-ass","on"]';       count "ASS 60 Hz over a playing video"
    ipc '["quit"]'
fi
# a stand-in for the "cloud": a local web server with a content JSON
mkdir -p $D/www; printf '{"player":"tag 0008215582","game":"breakout","level":3,"video":"intro.mp4"}' > $D/www/content.json
[ -n "$VIDEO" ] && ln -sf "$VIDEO" $D/www/clip.mp4
python3 -m http.server 8765 --bind 127.0.0.1 --directory $D/www >/dev/null 2>&1 & WWW=$!
start misc "$BG"
ipc '["script-message","probe-write"]' '["script-message","probe-http","http://127.0.0.1:8765/content.json"]' \
    '["script-message","probe-sound","/usr/share/sounds/alsa/Front_Center.wav"]'
sleep 5
if [ -n "$VIDEO" ]; then   # a video straight from the server (another usage of the screen, e.g. a puzzle answer)
    ipc '["loadfile","http://127.0.0.1:8765/clip.mp4"]'; sleep 4
    ipc '["script-message","probe-pos"]'; sleep 0.5
fi
ipc '["quit"]'; kill $WWW
grep -h "probe:" $D/misc.log | sed 's/^.*probe: /  /'
