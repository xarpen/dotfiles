#!/bin/bash
set -euo pipefail

if [[ $EUID -ne 0 || ! -f /etc/arch-release ]] || ! command -v pacman >/dev/null; then
  echo 'Run on the installed Arch system as root.' >&2
  exit 1
fi

packages=(
  alacritty aria2 baobab base-devel blender ccache clang cmake curl deluge-gtk dos2unix dotnet-sdk
  doublecmd-qt5 fail2ban fd gdm git git-lfs gnome-calculator gnome-clocks
  gnome-control-center gnome-disk-utility gnome-extensions-app gnome-keyring
  gnome-remote-desktop gnome-shell-extension-appindicator gnome-shell-extensions
  gnome-tweaks gradia ifuse jq less libreoffice-fresh lld mold mono-msbuild mpv-mpris nano nautilus
  networkmanager-l2tp ninja oath-toolkit obs-studio openrgb pavucontrol-qt ripgrep samba
  qt6-shadertools seahorse steam sublime-text subversion telegram-desktop tldr tree unison
  xdg-desktop-portal-gnome zenity zoxide zsh zsh-autosuggestions zsh-completions
  zsh-syntax-highlighting
)

if [[ ! -r /sys/class/dmi/id/product_name ]]; then
  echo 'Cannot identify hardware.' >&2
  exit 1
fi

model=$(< /sys/class/dmi/id/product_name)
if [[ -z $model ]]; then
  echo 'Cannot identify hardware.' >&2
  exit 1
fi

surface=false
case $model in
  Surface*|Microsoft\ Surface*) surface=true ;;
esac

printf 'Detected hardware: %s\n' "$model"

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
  for kernel in linux linux-lts linux-zen linux-hardened; do
    if pacman -Q "$kernel" >/dev/null 2>&1; then
      headers+=("$kernel-headers")
    fi
  done

  if [[ ${#headers[@]} -eq 0 ]]; then
    echo 'No supported installed kernel found for NVIDIA DKMS.' >&2
    exit 1
  fi
  if ! command -v mkinitcpio >/dev/null; then
    echo 'NVIDIA early loading requires mkinitcpio.' >&2
    exit 1
  fi

  packages+=("${headers[@]}")
fi

sed -i -E 's/^[[:space:]]*#[[:space:]]*Color[[:space:]]*$/Color/; s/^[[:space:]]*#[[:space:]]*ParallelDownloads = 5[[:space:]]*$/ParallelDownloads = 5/' /etc/pacman.conf

repos=$(pacman-conf --repo-list)
if ! grep -Fxq multilib <<< "$repos"; then
  printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> /etc/pacman.conf
fi

add_repo() (
  local name=$1 server=$2 url=$3 fingerprint=$4 repos key_dir actual
  repos=$(pacman-conf --repo-list)
  if grep -Fxq "$name" <<< "$repos"; then
    return 0
  fi

  key_dir=$(mktemp -d)
  trap 'rm -rf -- "$key_dir"' EXIT
  curl -fsSL "$url" -o "$key_dir/key"
  actual=$(gpg --batch --homedir "$key_dir" --with-colons --show-keys "$key_dir/key" |
    awk -F: '$1 == "pub" { primary = 1; next } $1 == "fpr" && primary { print $10; primary = 0 }')
  if [[ $actual != "$fingerprint" ]]; then
    printf 'Unexpected signing key for %s: %s\n' "$name" "$actual" >&2
    return 1
  fi
  pacman-key --add "$key_dir/key"
  pacman-key --lsign-key "$fingerprint"
  printf '\n[%s]\nServer = %s\n' "$name" "$server" >> /etc/pacman.conf
)

add_repo sublime-text https://download.sublimetext.com/arch/stable/x86_64 \
  https://download.sublimetext.com/sublimehq-pub.gpg 1EDDE2CDFC025D17F6DA9EC0ADAE6AD28A8F901A

if $surface; then
  add_repo linux-surface https://pkg.surfacelinux.com/arch/ \
    https://raw.githubusercontent.com/linux-surface/linux-surface/master/pkg/keys/surface.asc \
    87DEFA4AB94A99A4C8C3112556C464BAAC421453
fi

pacman -Syu --needed "${packages[@]}"

if [[ ! -x /usr/local/bin/unity ]]; then
  curl -fsSL https://unity.com/install.sh | env UNITY_CLI_HOME=/usr/local bash
fi
/usr/local/bin/unity --version
install -d -m 0755 /opt/Unity/Hub/Editor

if ! $surface; then
  if ! find /usr/lib/modules -name 'nvidia.ko*' -print -quit | grep -q .; then
    echo 'NVIDIA kernel module not found; check the driver and kernel headers.' >&2
    exit 1
  fi
  install -d /etc/mkinitcpio.conf.d /etc/modprobe.d
  printf '%s\n' 'MODULES+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)' > /etc/mkinitcpio.conf.d/90-dotfiles-nvidia.conf
  printf '%s\n' 'options nvidia_drm modeset=1 fbdev=1' > /etc/modprobe.d/90-dotfiles-nvidia.conf
  mkinitcpio -P
else
  systemctl enable iptsd.service
  echo 'Check your bootloader and select the Surface kernel before rebooting.'
fi

# GDM keyboard layout
localectl --no-convert set-x11-keymap us

systemctl enable gdm.service
