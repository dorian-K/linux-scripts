#!/bin/sh
# Fade brightness or volume by $2 percent (e.g. 8 or -8) instead of jumping,
# moving the SwayOSD bar along with it.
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
brightness)
    max=$(brightnessctl m)
    cur=$(awk -v c="$(brightnessctl g)" -v m="$max" -v e="$exponent" 'BEGIN { print (c / m) ^ (1 / e) * 100 }')
    ;;
volume)
    vol=$(wpctl get-volume "$sink") # "Volume: 0.45" or "Volume: 0.45 [MUTED]"
    cur=$(echo "$vol" | awk '{ print $2 * 100 }')
    case $vol in *MUTED*) muted=1 ;; esac
    ;;
*)
    echo "$usage" >&2
    exit 1
    ;;
esac

# If an earlier fade is still running (key held down), take over from it and
# step from its target, so repeated presses add up instead of getting lost.
base=""
if [ -f "$state.pid" ]; then
    old=$(cat "$state.pid")
    if grep -qs osd-fade "/proc/$old/cmdline" && kill "$old" 2>/dev/null; then
        base=$(cat "$state.target" 2>/dev/null)
    fi
fi
echo $$ > "$state.pid"

# First line: new target percentage. Then one "progress value" pair per frame,
# eased out from the current level to the target. progress is 0..1 for the
# OSD; value is what gets set (raw backlight, never fully dark, or a volume).
plan=$(awk -v kind="$kind" -v from="$cur" -v base="$base" -v d="$delta" -v n="$frames" \
    -v e="$exponent" -v max="$max" 'BEGIN {
    to = (base == "" ? from : base) + d
    if (to < 0) to = 0
    if (to > 100) to = 100
    print to
    for (i = 1; i <= n; i++) {
        p = (from + (to - from) * (1 - (1 - i / n) ^ 2)) / 100
        if (kind == "brightness") {
            raw = int(p ^ e * max + 0.5)
            print p, (raw < 1 ? 1 : raw)
        } else {
            print p, p
        }
    }
}')

echo "$plan" | head -n 1 > "$state.target"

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

# Volume jumps straight to the target and only the bar is eased: every
# `wpctl set-volume` is a fresh PipeWire connection, which made fading the
# audio itself feel sluggish.
if [ "$kind" = volume ]; then
    wpctl set-volume "$sink" "$(awk -v t="$(echo "$plan" | head -n 1)" 'BEGIN { print t / 100 }')"
fi

while read -r progress value; do
    [ "$kind" = brightness ] && brightnessctl -q s "$value"
    swayosd-client --custom-icon "$(icon "$progress")" --custom-progress "$progress"
    sleep "$frame_delay"
done <<PLAN
$(echo "$plan" | tail -n +2)
PLAN

[ "$(cat "$state.pid" 2>/dev/null)" = "$$" ] && rm -f "$state.pid"
