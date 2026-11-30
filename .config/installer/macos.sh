#!/bin/bash
set -euo pipefail

formulae=(
  fd git git-lfs jq less ripgrep tree zenity zoxide zsh-autosuggestions zsh-completions
  zsh-syntax-highlighting
)
casks=(alacritty sublime-text)

if [[ $# -gt 1 ]]; then
  echo 'Usage: macos.sh [--plan]' >&2
  exit 2
fi

case ${1:-} in
  --plan)
    printf '[Formulae]\n%s\n' "${formulae[@]}"
    printf '\n[Casks]\n%s\n' "${casks[@]}"
    exit 0
    ;;
  -h|--help) echo 'Usage: macos.sh [--plan]'; exit 0 ;;
  '') ;;
  *) echo "Unknown option: $1" >&2; exit 2 ;;
esac

if [[ $(uname -s) != Darwin || $EUID -eq 0 ]]; then
  echo 'Run on macOS as your regular user.' >&2
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install
  echo 'Complete Command Line Tools installation, then rerun this script.'
  exit 1
fi

find_brew() {
  local candidate
  if command -v brew >/dev/null; then
    command -v brew
    return
  fi
  for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [[ -x $candidate ]]; then
      printf '%s\n' "$candidate"
      return
    fi
  done
  return 1
}

if ! brew_bin=$(find_brew); then
  (
    installer=$(mktemp)
    trap 'rm -f -- "$installer"' EXIT
    curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$installer"
    /bin/bash "$installer"
  )
  brew_bin=$(find_brew)
fi

eval "$("$brew_bin" shellenv bash)"

installed=$(brew list --formula)
missing=()
for formula in "${formulae[@]}"; do
  if ! grep -Fxq "$formula" <<< "$installed"; then
    missing+=("$formula")
  fi
done

if (( ${#missing[@]} )); then
  brew install "${missing[@]}"
fi

installed_casks=$(brew list --cask)

for cask in "${casks[@]}"; do
  case $cask in
    alacritty) app=Alacritty.app ;;
    sublime-text) app='Sublime Text.app' ;;
  esac
  if ! grep -Fxq "$cask" <<< "$installed_casks" && [[ ! -d /Applications/"$app" && ! -d "$HOME/Applications/$app" ]]; then
    brew install --cask "$cask"
  fi
done
