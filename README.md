# Dotfiles recovery

Run from an **installed** Arch Linux or macOS system, as the normal user.
This does not partition disks, install the base OS, change bootloaders, or restore credentials.

```sh
git clone https://github.com/xarpen/dotfiles.git
cd dotfiles
bash bootstrap.sh --plan
bash bootstrap.sh
```

On Arch, if Git is not installed yet: `sudo pacman -Syu --needed git`.
On macOS, install Xcode Command Line Tools if prompted.

The default profile detects macOS or Arch, and distinguishes Surface hardware.
Arch uses the installed kernel and detects NVIDIA, AMD and Intel display devices.
The open NVIDIA kernel driver is the default for supported modern NVIDIA cards;
existing NVIDIA driver branches are retained. Older GPUs may require manual driver selection.
Surface kernels are installed but selecting the bootloader entry remains manual.
The workstation profiles install system packages, AUR apps, GNOME preferences,
compatible listed extensions, Gradia (Alt+Print), open fonts and desktop configs.
No Flatpak installation is used.

Options:

- `bash bootstrap.sh --profile runner`: Arch build tools and GitLab Runner package only; no registration.
- `bash bootstrap.sh --heavy`: additionally install Unreal Engine and DaVinci Resolve on Arch.
- `bash bootstrap.sh --unity-project /path/to/project`: read the project's Editor version locally and install it.
- `bash bootstrap.sh --unity-version lts --unity-module android --unity-module webgl`: explicitly select Unity and modules.
- `bash bootstrap.sh --plan`: detect the profile without changes.

Repeat from the repository after `git pull --ff-only`. Package managers skip already-installed
matching packages. Normal sudo, AUR review, license, and authentication prompts are retained.
Unavailable optional packages/extensions are reported rather than forcing incompatible versions.
A completed recovery with missing optional components exits with status 10.
Reboot after kernel/driver changes, or log out and back in after extension installation.

Existing changed config files and GNOME settings are backed up **locally** under
`$XDG_STATE_HOME` (default `~/.local/state`), in private directories.
The installer deploys tracked configuration files only and refuses to write through
linked parent directories. It does not erase extra applications or local shortcuts.

Private keys, tokens, VPN credentials, service registration, IDE accounts/settings,
Unity licenses, and personal data are not stored here. Microsoft fonts are not redistributed;
installed originals are kept, or open substitutes used. Local networking/daemon settings
are retained. GitLab Runner is enabled only if an existing runner registration is present;
Deluge daemon and VPN require their own local setup.
Waydroid is enabled only if already initialized. Recovery does not recreate partitions,
select a bootloader, or restore the contents of home directories.

## RGB lighting

The Arch desktop profile enables a one-shot `dotfiles-openrgb-off.service` at boot.
It detects supported RGB controllers, selects Off where available, and otherwise
uses a supported Direct, Static or Custom mode with black. No SDK server is started.
Surface, runner and macOS profiles do not enable this service automatically.

To install the service separately on an existing Arch installation with OpenRGB:

```sh
sudo bash .config/installer/install-openrgb-off.sh
sudo systemctl start dotfiles-openrgb-off.service
journalctl -b -u dotfiles-openrgb-off.service
```

Close any running OpenRGB GUI or server before testing. The service uses its own
local configuration in `/var/lib/dotfiles-openrgb`. Unsupported devices, firmware
lighting before Linux boots and other RGB applications are outside its control.
An independently enabled OpenRGB server may override the blackout with its own profile.
Disable automatic blackout with `sudo systemctl disable --now dotfiles-openrgb-off.service`.
