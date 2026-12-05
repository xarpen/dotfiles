#!/bin/bash
set -euo pipefail
[[ $EUID -ne 0 ]] || { echo 'Install GNOME extensions as a regular user.' >&2; exit 1; }
config_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
shell_version=$(gnome-shell --version | awk '{print $NF}')
major=${shell_version%%.*}
[[ $major =~ ^[0-9]+$ ]] || { echo 'Could not determine GNOME Shell version.' >&2; exit 1; }
data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/gnome-shell/extensions"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

compatible() {
  jq -e --arg uuid "$1" --arg major "$major" --arg version "$shell_version" \
    '.uuid == $uuid and any(."shell-version"[]?; . == $major or . == $version)' \
    >/dev/null
}

enabled=$(gsettings get org.gnome.shell enabled-extensions)
missing=()
partial=false
while IFS= read -r uuid || [[ -n $uuid ]]; do
  [[ -n $uuid && $uuid != \#* ]] || continue
  [[ $uuid =~ ^[a-zA-Z0-9._+-]+@[a-zA-Z0-9._+-]+$ ]] || { echo 'Invalid extension UUID in manifest.' >&2; exit 1; }
  metadata="$data_dir/$uuid/metadata.json"
  if [[ ! -e "$data_dir/$uuid" && ! -L "$data_dir/$uuid" ]]; then
    metadata="/usr/share/gnome-shell/extensions/$uuid/metadata.json"
  fi
  if [[ -f $metadata ]]; then
    if ! compatible "$uuid" < "$metadata"; then
      printf 'Existing extension incompatible with GNOME %s: %s; keeping its files.\n' "$shell_version" "$uuid" >&2
      missing+=("$uuid")
      continue
    fi
  elif [[ -e "$data_dir/$uuid" || -L "$data_dir/$uuid" || -e "/usr/share/gnome-shell/extensions/$uuid" ]]; then
    printf 'Existing extension directory lacks metadata: %s; not replacing it.\n' "$uuid" >&2
    missing+=("$uuid")
    continue
  else
    echo "Installing GNOME extension: $uuid"
    if ! info=$(curl -fsSL --retry 2 --max-time 60 --get \
      --data-urlencode "uuid=$uuid" --data-urlencode "shell_version=$major" \
      https://extensions.gnome.org/extension-info/) ||
       ! url=$(jq -er '.download_url | select(type == "string" and startswith("/download-extension/"))' <<< "$info") ||
       ! curl -fsSL --retry 2 --max-time 120 "https://extensions.gnome.org$url" -o "$tmp/extension.zip" ||
       ! unzip -p "$tmp/extension.zip" metadata.json | compatible "$uuid" ||
       ! gnome-extensions install "$tmp/extension.zip"; then
      printf 'Compatible extension not installed: %s\n' "$uuid" >&2
      missing+=("$uuid")
      continue
    fi
  fi
  # Write the enabled list directly so new extensions also load on the next
  # login when no GNOME Shell session is currently running.
  if [[ $enabled != *"'$uuid'"* ]]; then
    if [[ $enabled == '@as []' || $enabled == '[]' ]]; then enabled="['$uuid']"
    else enabled="${enabled%]}, '$uuid']"
    fi
  fi
done < "$config_dir/extensions.txt"
gsettings set org.gnome.shell enabled-extensions "$enabled"
if [[ $(gsettings get org.gnome.shell disable-user-extensions) == true ]]; then
  echo 'GNOME user extensions are globally disabled; retaining that preference.' >&2
  partial=true
fi
if (( ${#missing[@]} )); then
  printf 'Extensions requiring attention: %s\n' "${missing[*]}" >&2
  partial=true
fi
if $partial; then exit 10; fi
