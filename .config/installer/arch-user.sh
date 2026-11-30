#!/bin/bash
set -euo pipefail

packages=(
  aimp bottles clion dotool dropbox gitkraken google-chrome google-earth-pro
  librewolf-bin rider spotify tkpacman tmog-bin unityhub xnviewmp
)

if [[ $# -gt 1 ]]; then
  echo 'Usage: arch-user.sh [--plan]' >&2
  exit 2
fi

case ${1:-} in
  --plan|'') ;;
  -h|--help) echo 'Usage: arch-user.sh [--plan]'; exit 0 ;;
  *) echo "Unknown option: $1" >&2; exit 2 ;;
esac

if command -v pacman >/dev/null && pacman -Q linux-surface >/dev/null 2>&1; then
  packages+=(libwacom-surface)
fi

if [[ ${1:-} == --plan ]]; then
  printf '%s\n' "${packages[@]}"
  exit 0
fi

if [[ $EUID -eq 0 || ! -f /etc/arch-release ]] || ! command -v pacman >/dev/null; then
  echo 'Run on Arch as your regular user after arch-root.sh.' >&2
  exit 1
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
