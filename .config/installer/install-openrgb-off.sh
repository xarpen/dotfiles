#!/bin/bash
set -euo pipefail

if [[ $EUID -ne 0 || ! -f /etc/arch-release || -d /run/archiso ]]; then
  echo 'Run on the installed Arch system as root.' >&2
  exit 1
fi
[[ -x /usr/bin/openrgb ]] || { echo 'Install OpenRGB first.' >&2; exit 1; }
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
install -Dm755 "$script_dir/openrgb-off.sh" /usr/local/libexec/dotfiles-openrgb-off
install -Dm644 "$script_dir/dotfiles-openrgb-off.service" /etc/systemd/system/dotfiles-openrgb-off.service
systemctl daemon-reload
systemctl enable dotfiles-openrgb-off.service
if systemctl is-enabled --quiet openrgb.service 2>/dev/null; then
  echo 'The separate OpenRGB server is enabled and may override the blackout; review its startup profile.' >&2
fi
