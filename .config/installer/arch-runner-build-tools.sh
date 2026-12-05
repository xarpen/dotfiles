#!/bin/bash
set -euo pipefail

if [[ $EUID -ne 0 || ! -f /etc/arch-release || -d /run/archiso ]] || ! command -v pacman >/dev/null; then
  echo 'Run on the Arch Linux runner as root.' >&2
  exit 1
fi

packages=(base-devel ccache clang cmake git git-lfs gitlab-runner lld mold ninja qt6-shadertools)
pacman -Syu --needed "${packages[@]}"

if [[ -r /etc/gitlab-runner/config.toml ]] &&
   grep -Eq '^[[:space:]]*\[\[runners\]\]' /etc/gitlab-runner/config.toml; then
  systemctl enable gitlab-runner.service
fi
