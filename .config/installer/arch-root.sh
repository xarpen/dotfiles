#!/bin/bash
set -euo pipefail

packages=(
  alacritty aria2 baobab base-devel blender deluge-gtk dos2unix dotnet-sdk
  doublecmd-qt5 fail2ban fd gdm git git-lfs gnome-calculator gnome-clocks
  gnome-control-center gnome-disk-utility gnome-extensions-app gnome-keyring
  gnome-remote-desktop gnome-shell-extension-appindicator gnome-shell-extensions
  gnome-tweaks gradia ifuse jq less libreoffice-fresh meld mono-msbuild mpv-mpris nano nautilus
  networkmanager-l2tp oath-toolkit obs-studio openrgb pavucontrol-qt ripgrep samba
  seahorse steam sublime-text subversion telegram-desktop tldr tree unison
  xdg-desktop-portal-gnome zenity zoxide zsh zsh-autosuggestions zsh-completions
  zsh-syntax-highlighting
)

surface=false
plan=false

for arg in "$@"; do
  case $arg in
    --surface) surface=true ;;
    --plan) plan=true ;;
    -h|--help) echo 'Usage: arch-root.sh [--surface] [--plan]'; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

if $surface; then
  packages+=(linux-surface linux-surface-headers iptsd mesa lib32-mesa)
  if grep -q AuthenticAMD /proc/cpuinfo; then
    packages+=(vulkan-radeon lib32-vulkan-radeon)
  else
    packages+=(vulkan-intel lib32-vulkan-intel)
  fi
else
  packages+=(nvidia-open-dkms lib32-nvidia-utils)
  headers=()
  if command -v pacman >/dev/null; then
    for kernel in linux linux-lts linux-zen linux-hardened; do
      if pacman -Q "$kernel" >/dev/null 2>&1; then
        headers+=("$kernel-headers")
      fi
    done
  fi
  packages+=("${headers[@]}")
fi

if $plan; then
  printf '%s\n' "${packages[@]}"
  exit 0
fi

if [[ $EUID -ne 0 || ! -f /etc/arch-release ]] || ! command -v pacman >/dev/null; then
  echo 'Run on the installed Arch system as root.' >&2
  exit 1
fi

if ! $surface; then
  if [[ ${#headers[@]} -eq 0 ]]; then
    echo 'No supported installed kernel found for NVIDIA DKMS.' >&2
    exit 1
  fi
  if ! command -v mkinitcpio >/dev/null; then
    echo 'NVIDIA early loading requires mkinitcpio.' >&2
    exit 1
  fi
fi

sed -i -E 's/^[[:space:]]*#[[:space:]]*Color[[:space:]]*$/Color/; s/^[[:space:]]*#[[:space:]]*ParallelDownloads = 5[[:space:]]*$/ParallelDownloads = 5/' /etc/pacman.conf

if ! pacman-conf --repo-list | grep -Fx multilib >/dev/null; then
  printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> /etc/pacman.conf
fi

add_repo() {
  local name=$1 server=$2 url=$3 key=$4 answer
  if pacman-conf --repo-list | grep -Fx "$name" >/dev/null; then
    return
  fi
  curl -fsSL "$url" | pacman-key --add -
  pacman-key --finger "$key"
  read -r -p "Trust the displayed $name signing key? [y/N] " answer
  [[ $answer == [yY] ]] || exit 1
  pacman-key --lsign-key "$key"
  printf '\n[%s]\nServer = %s\n' "$name" "$server" >> /etc/pacman.conf
}

add_repo sublime-text https://download.sublimetext.com/arch/stable/x86_64 \
  https://download.sublimetext.com/sublimehq-pub.gpg 8A8F901A

if $surface; then
  add_repo linux-surface https://pkg.surfacelinux.com/arch/ \
    https://raw.githubusercontent.com/linux-surface/linux-surface/master/pkg/keys/surface.asc \
    87DEFA4AB94A99A4C8C3112556C464BAAC421453
fi

pacman -Syu --needed "${packages[@]}"

if ! $surface; then
  if ! find /usr/lib/modules -name 'nvidia.ko*' -print -quit | grep -q .; then
    echo 'NVIDIA kernel module not found; check the driver and kernel headers.' >&2
    exit 1
  fi
  install -d /etc/mkinitcpio.conf.d /etc/modprobe.d
  printf '%s\n' 'MODULES+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)' > /etc/mkinitcpio.conf.d/90-dotfiles-nvidia.conf
  printf '%s\n' 'options nvidia_drm modeset=1 fbdev=1' > /etc/modprobe.d/90-dotfiles-nvidia.conf
  mkinitcpio -P
fi

if $surface; then
  systemctl enable iptsd.service
  echo 'Check your bootloader and select the Surface kernel before rebooting.'
fi

systemctl enable gdm.service
