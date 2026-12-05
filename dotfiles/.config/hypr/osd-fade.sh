#!/bin/sh
# Step brightness or volume by $2 percent (e.g. 8 or -8) and ease the SwayOSD
# bar to the new level. Brightness also fades the backlight itself.
#
# Brightness percentages are perceptual: raw = (percent / 100) ^ exponent * max.
# A higher exponent spends more of the range on dim levels; 4 (brightnessctl -e's
# default) left the bottom ~20% looking all the same on this panel.

usage="usage: $0 <brightness|volume> <+N|-N>"
kind=${1:?$usage}
delta=${2:?$usage}
frames=8
frame_delay=0.01
exponent=2
sink=@DEFAULT_AUDIO_SINK@
state="${XDG_RUNTIME_DIR:-/tmp}/osd-fade-$kind"

case $kind in
volume)
    # Change the volume before anything else, in one relative wpctl call, so it
    # reacts immediately even while the key repeats. Everything after this is
    # only the bar.
    case $delta in
    -*) wpctl set-volume "$sink" "${delta#-}%-" ;;
    *) wpctl set-volume -l 1 "$sink" "${delta#+}%+" ;;
    esac
    frames=4
    ;;
brightness) ;;
*)
    echo "$usage" >&2
    exit 1
    ;;
esac

# If an earlier fade is still running (key held down), take over from it:
# continue from the level it was heading to instead of where it got to.
base=""
if [ -f "$state.pid" ]; then
    old=$(cat "$state.pid")
    if grep -qs osd-fade "/proc/$old/cmdline" && kill "$old" 2>/dev/null; then
        base=$(cat "$state.target" 2>/dev/null)
    fi
fi
echo $$ > "$state.pid"

# from/to are percentages (0..100) on the scale the bar shows.
if [ "$kind" = brightness ]; then
    max=$(brightnessctl m)
    from=$(awk -v c="$(brightnessctl g)" -v m="$max" -v e="$exponent" 'BEGIN { print (c / m) ^ (1 / e) * 100 }')
    to=$(awk -v f="${base:-$from}" -v d="$delta" 'BEGIN { t = f + d; print (t < 0 ? 0 : t > 100 ? 100 : t) }')
else
    vol=$(wpctl get-volume "$sink") # "Volume: 0.45" or "Volume: 0.45 [MUTED]"
    case $vol in *MUTED*) muted=1 ;; esac
    to=$(echo "$vol" | awk '{ print $2 * 100 }')
    from=$(awk -v b="$base" -v t="$to" -v d="$delta" 'BEGIN { f = (b == "" ? t - d : b); print (f < 0 ? 0 : f > 100 ? 100 : f) }')
fi
echo "$to" > "$state.target"

# One "progress raw" pair per frame, eased out from `from` to `to`. progress
# is 0..1 for the bar; raw is the backlight value (never fully dark).
plan=$(awk -v from="$from" -v to="$to" -v n="$frames" -v e="$exponent" -v max="${max:-0}" 'BEGIN {
    for (i = 1; i <= n; i++) {
        p = (from + (to - from) * (1 - (1 - i / n) ^ 2)) / 100
        raw = int(p ^ e * max + 0.5)
        print p, (raw < 1 ? 1 : raw)
    }
}')

icon() {
    if [ "$kind" = brightness ]; then
        echo display-brightness-symbolic
    elif [ -n "$muted" ]; then
        echo audio-volume-muted-symbolic
    else
        awk -v p="$1" 'BEGIN {
            print "audio-volume-" (p < 0.34 ? "low" : p < 0.67 ? "medium" : "high") "-symbolic"
        }'
    fi
}

while read -r progress raw; do
    [ "$kind" = brightness ] && brightnessctl -q s "$raw"
    swayosd-client --custom-icon "$(icon "$progress")" --custom-progress "$progress"
    sleep "$frame_delay"
done <<PLAN
$plan
PLAN

[ "$(cat "$state.pid" 2>/dev/null)" = "$$" ] && rm -f "$state.pid"
