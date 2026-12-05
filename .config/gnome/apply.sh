#!/bin/bash
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
  echo 'Run as your regular GNOME user.' >&2
  exit 1
fi

# Support first-time recovery from a TTY, before GNOME is running.
if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
  exec dbus-run-session -- bash "$0" "$@"
fi
config_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Keep the full prior dconf state only in a private local backup.
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}"
mkdir -p "$state_dir"
backup_dir=$(mktemp -d "$state_dir/gnome-backup.XXXXXX")
chmod 700 "$backup_dir"
(umask 077; dconf dump /org/gnome/ > "$backup_dir/gnome.dconf")
printf 'Local GNOME backup: %s\n' "$backup_dir"
dconf load /org/gnome/ < "$config_dir/settings.dconf"

# Proprietary Microsoft fonts are not redistributed. Prefer installed originals,
# otherwise use the open fonts installed by the Arch package manager.
if command -v fc-match >/dev/null; then
  if ! fc-match -f '%{family}\n' 'Segoe UI' | grep -Fiq 'Segoe UI'; then
    gsettings set org.gnome.desktop.interface font-name 'Noto Sans 11'
    gsettings set org.gnome.desktop.interface document-font-name 'Noto Sans 11'
  fi
  if ! fc-match -f '%{family}\n' Consolas | grep -Fiq Consolas; then
    gsettings set org.gnome.desktop.interface monospace-font-name 'DejaVu Sans Mono 11'
  fi
fi

# Merge portable shortcuts with existing local shortcuts, without replacing
# the user's list or activating a second shortcut for the same key.
schema=org.gnome.settings-daemon.plugins.media-keys
prefix=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/
bindings=$(gsettings get "$schema" custom-keybindings)
for id in audio-player browser file-manager git-client gradia screenshot terminal; do
  path="${prefix}dotfiles-${id}/"
  binding=$(dconf read "${path}binding")
  command=$(dconf read "${path}command")
  if [[ -z $binding || -z $command ]]; then
    echo "Missing managed shortcut: $id" >&2
    exit 1
  fi

  found=false
  while IFS= read -r existing; do
    if [[ $existing == "$path" ]]; then
      found=true
      break
    fi
    if [[ $(dconf read "${existing}binding") == "$binding" ]]; then
      old_command=$(dconf read "${existing}command")
      if [[ $id == screenshot && $old_command == "'flatpak run org.flameshot.Flameshot gui'" ]]; then
        dconf write "${existing}command" "$command"
      elif [[ $old_command != "$command" ]]; then
        printf 'Keeping existing shortcut for %s\n' "$binding" >&2
      fi
      found=true
      break
    fi
  done < <(printf '%s\n' "$bindings" | grep -oE "'/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/[^']+/'" | tr -d "'")

  if $found; then
    continue
  fi
  if [[ $bindings == '@as []' || $bindings == '[]' ]]; then
    bindings="['$path']"
  else
    bindings="${bindings%]}, '$path']"
  fi
done
gsettings set "$schema" custom-keybindings "$bindings"

# Download only compatible versions of the explicitly listed extensions.
bash "$config_dir/extensions.sh"
