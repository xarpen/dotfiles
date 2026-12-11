#!/bin/bash
set -euo pipefail

if [[ $EUID -eq 0 || ! -f /etc/arch-release || -d /run/archiso ]] || ! command -v pacman >/dev/null; then
  echo 'Run on Arch as your regular user after arch-root.sh.' >&2
  exit 1
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/arch-profile.sh"
profile=$(resolve_arch_profile "${1:-auto}")
heavy=false
if [[ "${2:-}" == --heavy ]]; then heavy=true
elif [[ -n "${2:-}" ]]; then echo 'Unknown arch-user option.' >&2; exit 2
fi

packages=(
  aimp bottles clion dotool dropbox gitkraken google-chrome google-earth-pro
  librewolf-bin pureref rider spotify tkpacman tmog-bin xnviewmp
)
if $heavy; then packages+=(davinci-resolve unreal-engine-bin); fi
if is_surface; then packages+=(libwacom-surface); fi

if ! pacman -Q base-devel git >/dev/null 2>&1 || ! command -v makepkg >/dev/null; then
  echo 'Run arch-root.sh first to install the build prerequisites.' >&2
  exit 1
fi

available=()
failed=()
partial=false
if ! command -v paru >/dev/null; then
  if ! (
    build_dir=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$build_dir"' EXIT
    git clone https://aur.archlinux.org/paru.git "$build_dir/paru" &&
      cd -- "$build_dir/paru" &&
      makepkg -si
  ); then
    echo 'Paru installation failed; continuing with GNOME recovery.' >&2
  fi
fi

if command -v paru >/dev/null; then
  if [[ -f /etc/paru.conf ]]; then
    sudo sed -i -E 's/^[[:space:]]*#[[:space:]]*(BottomUp|RemoveMake|CleanAfter)(.*)$/\1\2/' /etc/paru.conf
  fi
  for package in "${packages[@]}"; do
    if paru -Si "$package" >/dev/null 2>&1; then available+=("$package")
    elif ! pacman -Q "$package" >/dev/null 2>&1; then failed+=("$package")
    fi
  done
else
  failed+=(paru)
  for package in "${packages[@]}"; do
    if ! pacman -Q "$package" >/dev/null 2>&1; then failed+=("$package"); fi
  done
fi
# Preserve AUR review and package/license confirmations.
# Continue with the remaining packages and GNOME setup if one build fails.
for package in "${available[@]}"; do
  if ! paru -S --needed "$package"; then failed+=("$package"); fi
done
if (( ${#failed[@]} )); then
  printf 'AUR packages not restored: %s\n' "${failed[*]}" >&2
  partial=true
fi

if [[ $profile == desktop ]]; then
  if ! bash "$script_dir/install-standing-mode.sh"; then partial=true; fi
fi

# Apply portable GNOME preferences and shortcuts.
if bash "$script_dir/../gnome/apply.sh"; then :
else
  status=$?
  if [[ $status == 10 ]]; then partial=true; else exit "$status"; fi
fi

# The user manager starts these sockets/services at login, not as root.
for unit in wireplumber.service xdg-user-dirs.service gnome-keyring-daemon.socket \
  p11-kit-server.socket pipewire-pulse.socket pipewire.socket speech-dispatcher.socket; do
  if systemctl --user cat "$unit" >/dev/null 2>&1; then
    if ! systemctl --user enable "$unit"; then
      printf 'Could not enable user unit: %s\n' "$unit" >&2
      partial=true
    fi
  fi
done
if command -v xdg-user-dirs-update >/dev/null; then xdg-user-dirs-update; fi
if $partial; then exit 10; fi
