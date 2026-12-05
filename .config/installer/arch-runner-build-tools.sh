#!/bin/bash
set -euo pipefail

if [[ $EUID -ne 0 || ! -f /etc/arch-release ]] || ! command -v pacman >/dev/null; then
  echo 'Run on the Arch Linux runner as root.' >&2
  exit 1
fi

packages=(base-devel ccache clang cmake lld mold ninja qt6-shadertools)
pacman -S --needed "${packages[@]}"
