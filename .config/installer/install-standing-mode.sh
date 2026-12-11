#!/bin/bash
set -euo pipefail
[[ $EUID -ne 0 && -f /etc/arch-release ]] || { echo 'Run as the regular Arch user.' >&2; exit 1; }
dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
bin="$HOME/.local/bin"
for parent in "$HOME/.local" "$bin"; do
  [[ ! -L $parent ]] || { echo "Refusing linked directory: $parent" >&2; exit 1; }
done
mkdir -p "$bin"
tmp=$(mktemp -d "$bin/.standing-install.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
c++ -std=c++17 -O2 -Wall -Wextra -Werror "$dir/standing-mode.cpp" -o "$tmp/standing-mode"
if [[ -e "$bin/toggle-standing.zsh" && ! -L "$bin/toggle-standing.zsh" ]]; then
  mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}"
  backup=$(mktemp -d "${XDG_STATE_HOME:-$HOME/.local/state}/standing-backup.XXXXXX")
  cp -p "$bin/toggle-standing.zsh" "$backup/"
  printf 'Backup: %s\n' "$backup"
fi
mv -fT "$tmp/standing-mode" "$bin/standing-mode"
rm -f "$bin/toggle-standing.zsh"
rm -f "$bin/standing-pause"
echo 'Standing mode installed.'
