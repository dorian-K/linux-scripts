#!/bin/sh
# Called by hypridle. "dim" lowers the backlight to 10% while hyprlock is up,
# but never raises it: if it is already at or below 10%, nothing happens.
# "restore" puts back the brightness saved by "dim", and only if "dim" actually
# changed it, so a stale saved value is never restored.

marker="${XDG_RUNTIME_DIR:-/tmp}/hypridle-dimmed"

case $1 in
dim)
    pidof hyprlock >/dev/null || exit 0
    cur=$(brightnessctl get) || exit 1
    max=$(brightnessctl max) || exit 1
    target=$((max / 10))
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
