#!/bin/bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
profile=auto
heavy=false
plan=false
unity_version=
unity_project=
unity_modules=()

usage() {
  cat <<'HELP'
Usage: bash bootstrap.sh [options]
  --profile auto|desktop|surface|runner|macos
  --plan                 Show detected profile without making changes
  --heavy                Also install DaVinci Resolve and Unreal Engine on Arch
  --unity-version VERSION
  --unity-project PATH   Read ProjectSettings/ProjectVersion.txt
  --unity-module ID      Repeat for each Unity module
  --help
HELP
}

while (( $# )); do
  case "$1" in
    --profile|--unity-version|--unity-project|--unity-module)
      [[ $# -ge 2 && -n $2 ]] || { usage >&2; exit 2; }
      case "$1" in
        --profile) profile=$2 ;;
        --unity-version) unity_version=$2 ;;
        --unity-project) unity_project=$2 ;;
        --unity-module) unity_modules+=("$2") ;;
      esac
      shift 2 ;;
    --heavy) heavy=true; shift ;;
    --plan) plan=true; shift ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

if [[ $EUID -eq 0 ]]; then
  echo 'Run bootstrap as your regular user, not root.' >&2
  exit 1
fi
installer="$repo/.config/installer"
case "$(uname -s)" in
  Darwin)
    case "$profile" in auto|macos) profile=macos ;; *) echo 'Use the macos profile on Darwin.' >&2; exit 2 ;; esac ;;
  Linux)
    [[ -f /etc/arch-release && ! -d /run/archiso ]] || { echo 'Only installed Arch Linux is supported.' >&2; exit 1; }
    source "$installer/arch-profile.sh"
    if [[ $profile != runner ]]; then profile=$(resolve_arch_profile "$profile"); fi ;;
  *) echo 'Unsupported operating system.' >&2; exit 1 ;;
esac

if $heavy && [[ $profile != desktop && $profile != surface ]]; then
  echo '--heavy requires an Arch workstation profile.' >&2
  exit 2
fi
if [[ -n $unity_project ]]; then
  [[ -z $unity_version ]] || { echo 'Choose a Unity project or a version, not both.' >&2; exit 2; }
  version_file="$unity_project/ProjectSettings/ProjectVersion.txt"
  [[ -r $version_file ]] || { echo 'Unity ProjectVersion.txt not found.' >&2; exit 1; }
  unity_version=$(awk '$1 == "m_EditorVersion:" {print $2; exit}' "$version_file")
  [[ -n $unity_version ]] || { echo 'No Unity version found in project.' >&2; exit 1; }
fi
if [[ -n $unity_version && ! $unity_version =~ ^(latest|lts|[0-9]+(\.[0-9]+){0,2}([abfp][0-9]+)?)$ ]]; then
  echo 'Invalid Unity version.' >&2
  exit 2
fi
if [[ ${unity_modules[0]+set} && -z $unity_version ]]; then
  echo 'Unity modules require a Unity version or project.' >&2
  exit 2
fi
for module in "${unity_modules[@]+"${unity_modules[@]}"}"; do
  [[ $module =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]] || { echo 'Invalid Unity module ID.' >&2; exit 2; }
done

printf 'Profile: %s\n' "$profile"
if [[ $profile == desktop || $profile == surface ]]; then
  printf 'Detected GPU vendors: %s\n' "$(gpu_vendors | tr '\n' ' ')"
fi
printf 'Heavy applications: %s\nUnity Editor: %s\n' "$heavy" "${unity_version:-not selected}"
if $plan; then
  echo 'Plan only; no files, packages or services changed.'
  exit 0
fi

[[ $(git -C "$repo" rev-parse --show-toplevel) == "$repo" ]] || {
  echo 'Run bootstrap from the root of the dotfiles checkout.' >&2
  exit 1
}
home=$(cd -- "$HOME" && pwd -P)
backup_dir=
incomplete=false

# Only deploy tracked, portable configuration files. Never copy .git, credentials,
# raw dumps, or arbitrary untracked files into the home directory.
deploy_configs() {
  local path src dest parent temp
  local state_dir="${XDG_STATE_HOME:-$HOME/.local/state}"
  if [[ "$repo" == "$home" ]]; then
    echo 'Repository already lives in the home directory; no file copy needed.'
    return
  fi
  while IFS= read -r -d '' path; do
    case "$profile:$path" in
      macos:.zshrc|macos:.config/alacritty/*|macos:.config/mpv/*|macos:.config/installer/macos.sh) ;;
      desktop:.zshrc|surface:.zshrc|desktop:.tkpacman|surface:.tkpacman|desktop:.config/*|surface:.config/*|desktop:.local/share/applications/*|surface:.local/share/applications/*|desktop:.local/share/icons/*|surface:.local/share/icons/*) ;;
      *) continue ;;
    esac
    src="$repo/$path"
    dest="$home/$path"
    [[ -f $src && ! -L $src ]] || { printf 'Not a regular source file: %s\n' "$path" >&2; return 1; }
    if [[ -e $dest && $src -ef $dest ]]; then continue; fi
    parent=$(dirname -- "$dest")
    while [[ $parent != "$home" ]]; do
      if [[ -L $parent || ( -e $parent && ! -d $parent ) ]]; then
        printf 'Refusing to write through a linked or non-directory parent: %s\n' "$path" >&2
        return 1
      fi
      parent=$(dirname -- "$parent")
    done
    if [[ -d $dest || ( -e $dest && ! -f $dest && ! -L $dest ) ]]; then
      printf 'Destination is not a regular file: %s\n' "$path" >&2
      return 1
    fi
    if [[ -f $dest && ! -L $dest ]] && cmp -s "$src" "$dest" && { { [[ -x $src ]] && [[ -x $dest ]]; } || { [[ ! -x $src ]] && [[ ! -x $dest ]]; }; }; then
      continue
    fi
    if [[ -e $dest || -L $dest ]]; then
      if [[ -z $backup_dir ]]; then
        mkdir -p "$state_dir"
        backup_dir=$(mktemp -d "$state_dir/dotfiles-backup.XXXXXX")
        chmod 700 "$backup_dir"
        printf 'Local configuration backup: %s\n' "$backup_dir"
      fi
      mkdir -p "$backup_dir/$(dirname -- "$path")"
      cp -pP "$dest" "$backup_dir/$path"
    fi
    mkdir -p "$(dirname -- "$dest")"
    temp=$(mktemp "$(dirname -- "$dest")/.dotfiles.XXXXXX")
    if ! cp -p "$src" "$temp" || ! mv -f "$temp" "$dest"; then
      rm -f "$temp"
      return 1
    fi
  done < <(git -C "$repo" ls-files -z)
}

# Status 10 means a completed stage reported missing optional components.
run_stage() {
  local status
  if "$@"; then return 0; else status=$?; fi
  if [[ $status == 10 ]]; then incomplete=true; return 0; fi
  return "$status"
}

case "$profile" in
  desktop|surface)
    run_stage sudo bash "$installer/arch-root.sh" "$profile"
    deploy_configs
    if $heavy; then
      run_stage bash "$installer/arch-user.sh" "$profile" --heavy
    else
      run_stage bash "$installer/arch-user.sh" "$profile"
    fi ;;
  runner)
    sudo bash "$installer/arch-runner-build-tools.sh" ;;
  macos)
    bash "$installer/macos.sh"
    deploy_configs ;;
esac

if command -v git-lfs >/dev/null && ! git lfs install --skip-repo; then
  echo 'Git LFS requires attention.' >&2
  incomplete=true
fi

# Editor versions are not guessed: use the actual project version or an explicit
# selection. Authentication and license agreements remain under user control.
if [[ -n $unity_version ]]; then
  unity_bin=$(command -v unity || true)
  for candidate in "$unity_bin" /usr/local/bin/unity "$HOME/.local/bin/unity"; do
    if [[ -n $candidate && -x $candidate ]]; then unity_bin=$candidate; break; fi
  done
  if [[ -z $unity_bin || ! -x $unity_bin ]]; then
    (
      tmp=$(mktemp)
      trap 'rm -f "$tmp"' EXIT
      curl -fsSL https://unity.com/install.sh -o "$tmp"
      bash "$tmp"
    )
    unity_bin=$(command -v unity || true)
    if [[ -z $unity_bin && -x "$HOME/.local/bin/unity" ]]; then unity_bin="$HOME/.local/bin/unity"; fi
  fi
  [[ -n $unity_bin && -x $unity_bin ]] || { echo 'Unity CLI not found after installation.' >&2; exit 1; }
  args=()
  for module in "${unity_modules[@]+"${unity_modules[@]}"}"; do args+=(-m "$module"); done
  "$unity_bin" install "$unity_version" "${args[@]+"${args[@]}"}"
fi

if $incomplete; then
  echo 'Bootstrap completed with missing optional components. Review the messages above.' >&2
else
  echo 'Bootstrap finished.'
fi
if [[ $profile == desktop || $profile == surface ]]; then
  echo 'Log out and back in (or reboot after kernel/driver updates) to load GNOME extensions and services.'
fi
if $incomplete; then exit 10; fi
