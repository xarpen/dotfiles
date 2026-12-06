#!/bin/bash
set -euo pipefail

# Never compete with a running OpenRGB system server for device access.
if systemctl is-active --quiet openrgb.service; then
  echo 'OpenRGB server is active; stop it before running this one-shot service.' >&2
  exit 1
fi

rgb=(/usr/bin/openrgb --noautoconnect --config /var/lib/dotfiles-openrgb)
# Modern OpenRGB separates the detailed listing from the short device list.
listing=$("${rgb[@]}" --list-detailed)

# Choose only modes reported by the controller. Do not guess device numbers
# or force a mode that a controller does not advertise.
mapfile -t devices < <(awk '
  /^[0-9]+: / { id=$1; sub(/:$/, "", id); next }
  /^[[:space:]]+Modes:/ && id != "" {
    line=$0; sub(/^[[:space:]]+Modes:[[:space:]]*/, "", line)
    gsub(/\[|\]/, "", line)
    off=direct=static=custom=0
    while (match(line, /\047[^\047]*\047|[^[:space:]]+/)) {
      mode=tolower(substr(line, RSTART, RLENGTH))
      gsub(/^\047|\047$/, "", mode)
      if (mode == "off") off=1
      if (mode == "direct") direct=1
      if (mode == "static") static=1
      if (mode == "custom") custom=1
      line=substr(line, RSTART+RLENGTH)
    }
    mode=off ? "off" : direct ? "direct" : static ? "static" : custom ? "custom" : ""
    if (mode != "") print id, mode
    else print "No supported blackout mode for device " id > "/dev/stderr"
    id=""
  }
' <<< "$listing")
if (( ${#devices[@]} == 0 )); then
  echo 'No RGB controllers with a supported blackout mode detected.'
  exit 0
fi

args=()
for device in "${devices[@]}"; do
  read -r id mode <<< "$device"
  args+=(--device "$id" --mode "$mode")
  if [[ $mode != off ]]; then args+=(--color 000000); fi
done
"${rgb[@]}" "${args[@]}"
