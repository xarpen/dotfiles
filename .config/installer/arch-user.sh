#!/bin/bash
set -euo pipefail

if [[ $EUID -eq 0 || ! -f /etc/arch-release ]] || ! command -v pacman >/dev/null; then
  echo 'Run on Arch as your regular user after arch-root.sh.' >&2
  exit 1
fi

packages=(
  aimp bottles clion dotool dropbox gitkraken google-chrome google-earth-pro
  librewolf-bin pureref rider spotify tkpacman tmog-bin xnviewmp
)

if pacman -Q linux-surface >/dev/null 2>&1; then
  packages+=(libwacom-surface)
fi

if ! pacman -Q base-devel git >/dev/null 2>&1 || ! command -v makepkg >/dev/null; then
  echo 'Run arch-root.sh first to install the build prerequisites.' >&2
  exit 1
fi

if ! command -v paru >/dev/null; then
  (
    build_dir=$(mktemp -d)
    trap 'rm -rf -- "$build_dir"' EXIT
    git clone https://aur.archlinux.org/paru.git "$build_dir/paru"
    cd -- "$build_dir/paru"
    makepkg -si
  )
fi

if ! command -v paru >/dev/null; then
  echo 'Paru installation failed.' >&2
  exit 1
fi

sudo sed -i -E 's/^[[:space:]]*#[[:space:]]*(BottomUp|RemoveMake|CleanAfter)(.*)$/\1\2/' /etc/paru.conf
paru -Syu --needed "${packages[@]}"

# GNOME keyboard layouts
gsettings set org.gnome.desktop.input-sources sources \
  "[('xkb', 'us'), ('xkb', 'ru+unipunct')]"

gsettings set org.gnome.desktop.input-sources mru-sources \
  "[('xkb', 'us'), ('xkb', 'ru+unipunct')]"

gsettings set org.gnome.desktop.input-sources per-window false

# GNOME window and application switching
gsettings set org.gnome.desktop.wm.keybindings switch-applications "['<Super>Tab']"
gsettings set org.gnome.desktop.wm.keybindings switch-applications-backward "['<Shift><Super>Tab']"
gsettings set org.gnome.desktop.wm.keybindings switch-windows "['<Alt>Tab']"
gsettings set org.gnome.desktop.wm.keybindings switch-windows-backward "['<Shift><Alt>Tab']"
gsettings set org.gnome.shell.window-switcher current-workspace-only false
