#!/bin/sh
# Called by hypridle. "dim" lowers the backlight to 10% while hyprlock is up,
# but never raises it: if it is already at or below 10%, nothing happens.
#
# 10% is meant in backlight power, not perceived brightness: 0% is the dimmest
# level that is still on (raw 1, the floor osd-fade.sh uses too) and 100% is
# full. Backlight power scales roughly linearly with the raw value, so this is
# a linear step on the raw scale (unlike the perceptual curve the OSD shows).
# "restore" puts back the brightness saved by "dim", and only if "dim" actually
# changed it, so a stale saved value is never restored.

marker="${XDG_RUNTIME_DIR:-/tmp}/hypridle-dimmed"

case $1 in
dim)
    pidof hyprlock >/dev/null || exit 0
    cur=$(brightnessctl get) || exit 1
    max=$(brightnessctl max) || exit 1
    target=$((1 + ((max - 1) * 10 + 50) / 100)) # 10% of the way from 1 to max, rounded
    [ "$cur" -gt "$target" ] || exit 0
    brightnessctl -q -s set "$target" && touch "$marker"
    ;;
restore)
    rm "$marker" 2>/dev/null && brightnessctl -q -r
    ;;
*)
    echo "usage: $0 <dim|restore>" >&2
    exit 2
    ;;
esac
