#!/bin/bash
set -euo pipefail

if [[ $EUID -ne 0 || ! -f /etc/arch-release || -d /run/archiso ]] || ! command -v pacman >/dev/null; then
  echo 'Run on the installed Arch system as root.' >&2
  exit 1
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/arch-profile.sh"
profile=$(resolve_arch_profile "${1:-auto}")
printf 'Detected workstation profile: %s\n' "$profile"

surface=false
if is_surface; then surface=true; fi

required=(
  base-devel curl dbus dconf fontconfig gdm git glib2 gnome-control-center
  gnome-shell gradia jq nautilus networkmanager pipewire pipewire-pulse
  python unzip wireplumber xdg-desktop-portal-gnome zsh
)
packages=(
  alacritty aria2 aspell baobab bind blender bluez bluez-utils btrfs-progs
  ccache clang cmake deluge deluge-gtk dos2unix dosfstools dotnet-sdk
  doublecmd-qt5 efibootmgr exfatprogs fail2ban fd ffmpeg4.4 gamemode ghostscript
  git-lfs gnome-calculator gnome-clocks gnome-color-manager gnome-disk-utility
  gnome-extensions-app gnome-keyring gnome-menus gnome-remote-desktop
  gnome-shell-extension-appindicator gnome-shell-extensions gnome-tweaks
  gnome-user-share grilo-plugins gst-plugin-pipewire gst-plugins-ugly gtk4
  gvfs-afc gvfs-dnssd gvfs-goa gvfs-gphoto2 gvfs-mtp gvfs-nfs gvfs-onedrive
  gvfs-smb gvfs-wsdd ifuse inetutils kernel-modules-hook less lib32-pcre2
  libpulse libreoffice-fresh libunrar libvoikko libxml2-legacy linux-firmware
  lld mangohud mold mono mono-msbuild mpv mpv-mpris nano network-manager-applet
  networkmanager-l2tp ninja noto-fonts nuspell nvtop oath-toolkit obs-studio
  openrgb p11-kit pavucontrol-qt pipewire-alsa pipewire-jack python-pip
  qt5-wayland qt6-shadertools qtkeychain-qt6 remmina ripgrep rygel samba
  seahorse speech-dispatcher steam sublime-text subversion tecla telegram-desktop
  tesseract-data-jpn tldr tree ttf-dejavu ttf-liberation umu-launcher unison
  vulkan-headers wayland-utils xdg-user-dirs xl2tpd xorg-mkfontscale xorg-server
  xorg-server-devel xorg-xauth yt-dlp zenity zoxide zsh-autosuggestions
  zsh-completions zsh-syntax-highlighting
)
if [[ $profile == desktop ]]; then packages+=(gitlab-runner waydroid); fi

# Keep the installed base kernel. Install the microcode for the detected CPU only.
if grep -q AuthenticAMD /proc/cpuinfo; then packages+=(amd-ucode)
elif grep -q GenuineIntel /proc/cpuinfo; then packages+=(intel-ucode)
fi
if $surface; then required+=(linux-surface linux-surface-headers iptsd); fi

vendors=$(gpu_vendors)
printf 'Detected GPU vendors: %s\n' "$vendors"
required+=(mesa lib32-mesa)
if grep -Fxq amd <<< "$vendors"; then required+=(vulkan-radeon lib32-vulkan-radeon); fi
if grep -Fxq intel <<< "$vendors"; then required+=(vulkan-intel lib32-vulkan-intel); fi

nvidia=false
if grep -Fxq nvidia <<< "$vendors"; then
  nvidia=true
  existing_driver=$(pacman -Qq | grep -E '^nvidia(-open)?(-dkms|-lts)?$|^nvidia-[0-9]+xx-dkms$' || true)
  if [[ -z $existing_driver ]]; then
    # The open kernel driver is the default for supported modern NVIDIA GPUs.
    required+=(nvidia-open-dkms lib32-nvidia-utils)
  elif ! grep -Eq '^nvidia-[0-9]+xx-dkms$' <<< "$existing_driver"; then
    required+=(lib32-nvidia-utils)
  fi
  if [[ -z $existing_driver || $existing_driver == *-dkms* ]]; then
    headers=()
    for kernel in linux linux-lts linux-zen linux-hardened linux-surface; do
      if pacman -Q "$kernel" >/dev/null 2>&1; then headers+=("$kernel-headers"); fi
    done
    if $surface; then headers+=(linux-surface-headers); fi
    if (( ${#headers[@]} == 0 )); then
      echo 'No supported installed kernel found for NVIDIA DKMS.' >&2
      exit 1
    fi
    required+=("${headers[@]}")
  fi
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

# Full upgrade first; never refresh repositories and perform a partial upgrade.
pacman -Syu --needed "${required[@]}"
available=()
missing=()
for package in "${packages[@]}"; do
  if pacman -Q "$package" >/dev/null 2>&1; then continue; fi
  if pacman -Si "$package" >/dev/null 2>&1; then available+=("$package")
  else missing+=("$package")
  fi
done
if (( ${#available[@]} )) && ! pacman -S --needed "${available[@]}"; then
  echo 'Optional package transaction failed; trying packages individually.' >&2
  for package in "${available[@]}"; do
    if ! pacman -S --needed "$package"; then missing+=("$package"); fi
  done
fi
if (( ${#missing[@]} )); then
  printf 'Optional repository packages unavailable: %s\n' "${missing[*]}" >&2
fi

if [[ ! -x /usr/local/bin/unity ]]; then
  (
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    curl -fsSL https://unity.com/install.sh -o "$tmp"
    env UNITY_CLI_HOME=/usr/local bash "$tmp"
  )
fi
/usr/local/bin/unity --version
install -d -m 0755 /opt/Unity/Hub/Editor

if $nvidia; then
  if ! command -v mkinitcpio >/dev/null; then
    echo 'NVIDIA early loading requires mkinitcpio.' >&2
    exit 1
  fi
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

# GDM keyboard layout
localectl --no-convert set-x11-keymap us

systemctl enable gdm.service

# Turn off desktop RGB lighting at boot, without a persistent RGB server.
if [[ $profile == desktop && -x /usr/bin/openrgb ]]; then
  if ! bash "$script_dir/install-openrgb-off.sh"; then
    missing+=(dotfiles-openrgb-off.service)
  fi
fi

# Restore safe boot-time services without starting or replacing live networking.
enable_if_present() {
  local unit=$1
  if systemctl cat "$unit" >/dev/null 2>&1; then
    systemctl enable "$unit" || { printf 'Could not enable system unit: %s\n' "$unit" >&2; missing+=("$unit"); }
  fi
}
enable_if_present bluetooth.service
enable_if_present linux-modules-cleanup.service
enable_if_present fail2ban.service
if ! systemctl is-enabled --quiet systemd-networkd.service 2>/dev/null &&
   ! systemctl is-active --quiet systemd-networkd.service 2>/dev/null; then
  enable_if_present NetworkManager.service
  enable_if_present NetworkManager-dispatcher.service
  enable_if_present NetworkManager-wait-online.service
else
  echo 'Keeping existing systemd-networkd networking.' >&2
fi
if ! systemctl is-enabled --quiet chronyd.service 2>/dev/null &&
   ! systemctl is-enabled --quiet ntpd.service 2>/dev/null; then
  enable_if_present systemd-timesyncd.service
fi
if [[ -f /var/lib/waydroid/waydroid.cfg ]]; then enable_if_present waydroid-container.service; fi

if [[ -r /etc/gitlab-runner/config.toml ]] &&
   grep -Eq '^[[:space:]]*\[\[runners\]\]' /etc/gitlab-runner/config.toml; then
  enable_if_present gitlab-runner.service
fi

# GitLab runner registration, Deluge daemon and VPN configurations are local.
# Do not register runners or enable unconfigured network daemons automatically.
if (( ${#missing[@]} )); then exit 10; fi
