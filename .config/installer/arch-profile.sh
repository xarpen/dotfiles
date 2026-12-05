#!/bin/bash
# Shared hardware detection; safe to source without modifying the system.

is_surface() {
  local model
  [[ -r /sys/class/dmi/id/product_name ]] || return 1
  model=$(< /sys/class/dmi/id/product_name)
  case "$model" in
    Surface*|Microsoft\ Surface*) return 0 ;;
    *) return 1 ;;
  esac
}

resolve_arch_profile() {
  case "${1:-auto}" in
    auto) if is_surface; then echo surface; else echo desktop; fi ;;
    desktop) echo desktop ;;
    surface)
      if ! is_surface; then
        echo 'Surface profile requires detected Surface hardware.' >&2
        return 1
      fi
      echo surface ;;
    *) echo 'Expected Arch profile: auto, desktop or surface.' >&2; return 1 ;;
  esac
}

gpu_vendors() {
  local device class vendor
  for device in /sys/bus/pci/devices/*; do
    [[ -r "$device/class" && -r "$device/vendor" ]] || continue
    class=$(< "$device/class")
    [[ $class == 0x03* ]] || continue
    vendor=$(< "$device/vendor")
    case "$vendor" in
      0x10de) echo nvidia ;;
      0x1002) echo amd ;;
      0x8086) echo intel ;;
    esac
  done | sort -u
}
