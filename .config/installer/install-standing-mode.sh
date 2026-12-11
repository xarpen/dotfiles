#!/bin/bash
set -euo pipefail
[[ $EUID -ne 0 && -f /etc/arch-release ]] || { echo 'Run as the regular Arch user.' >&2; exit 1; }
dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
bin="$HOME/.local/bin"
units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
for parent in "$HOME/.local" "$bin" "${XDG_CONFIG_HOME:-$HOME/.config}" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd" "$units"; do
  [[ ! -L $parent ]] || { echo "Refusing linked directory: $parent" >&2; exit 1; }
done
mkdir -p "$bin" "$units"
tmp=$(mktemp -d "$bin/.standing-install.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
pkg-config --exists gio-2.0 libudev
c++ -std=c++17 -O2 -Wall -Wextra -Werror $(pkg-config --cflags gio-2.0 libudev) \
  "$dir/standing-mode.cpp" -o "$tmp/standing-mode" $(pkg-config --libs gio-2.0 libudev)
sudo install -m644 "$dir/69-standing-mode.rules" /etc/udev/rules.d/69-standing-mode.rules
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=input --action=change
sudo udevadm settle
systemctl --user stop standing-mode.service dotfiles-standing-keyboard.service 2>/dev/null || true
# Clear inhibition left by the previous implementation, only for matched USB devices.
for node in /dev/input/event*; do
  [[ -c $node ]] || continue
  properties=$(udevadm info --query=property --name="$node")
  vendor=$(sed -n 's/^ID_VENDOR_ID=//p' <<< "$properties")
  product=$(sed -n 's/^ID_MODEL_ID=//p' <<< "$properties")
  case "$vendor:$product" in
    3554:fa09|1532:009c|1b1c:1b40|1532:0098)
      attr="/sys/class/input/${node##*/}/device/inhibited"
      if [[ -e $attr ]]; then printf 0 | sudo tee "$attr" >/dev/null; fi ;;
  esac
done
mv -fT "$tmp/standing-mode" "$bin/standing-mode"
install -m644 "$dir/standing-mode.service" "$units/standing-mode.service"
systemctl --user daemon-reload
systemctl --user enable --now standing-mode.service
echo 'Standing mode installed. Remove any GNOME shortcut bound to Pause.'
