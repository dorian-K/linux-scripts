#!/bin/bash

set -euo pipefail

# sudo pacman -Syu --noconfirm

sudo pacman -S --needed --noconfirm zoxide fzf ripgrep hyprland hyprpaper hyprlauncher \
  waybar kitty hypridle hyprlock hyprpolkitagent wofi brightnessctl wireplumber pavucontrol hyprshot grim libnotify \
  gnome-keyring network-manager-applet dunst hyprpicker swayosd

install -Dm755 misc/aur-llm-review ~/.local/bin/aur-llm-review
cc -O2 -o ~/.local/bin/hyprlauncher-open misc/hyprlauncher-open.c

yay --save --answerdiff=All --version

