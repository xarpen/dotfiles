#!/bin/bash
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
  echo 'Run as your regular GNOME user.' >&2
  exit 1
fi

config_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
dconf load /org/gnome/ < "$config_dir/settings.dconf"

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
      if [[ $(dconf read "${existing}command") != "$command" ]]; then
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

# Only enable already-installed extensions; never download extensions or
# override GNOME's extension version checks.
if installed=$(gnome-extensions list 2>/dev/null); then
  while IFS= read -r extension; do
    [[ -n $extension ]] || continue
    if grep -Fxq -- "$extension" <<< "$installed"; then
      gnome-extensions enable "$extension" || printf 'Could not enable %s\n' "$extension" >&2
    else
      printf 'GNOME extension not installed: %s\n' "$extension" >&2
    fi
  done < "$config_dir/extensions.txt"
else
  echo 'GNOME Shell unavailable; extension activation skipped.' >&2
fi
