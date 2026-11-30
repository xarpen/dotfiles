#!/usr/bin/env zsh

export EDITOR=subl
export UPM_ENABLE_GIT_LFS_CACHE=true

typeset -U path fpath

if [[ $OSTYPE == darwin* ]]; then
  for _brew in "${commands[brew]:-}" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [[ -x $_brew ]]; then
      eval "$("$_brew" shellenv zsh)"
      break
    fi
  done
  unset _brew
fi

path=("$HOME/.local/bin" "$HOME/.cargo/bin" $path)

p() { ping 8.8.8.8 }
clear() { tput clear }
kilall() { command killall "$@" }
if (( $+commands[pacman] )); then
  pacrem() { sudo pacman -Rns "$@" }
fi

if [[ ! -o interactive || ! -t 0 || ! -t 1 ]]; then
  export PAGER=${PAGER:-cat} GIT_PAGER=${GIT_PAGER:-cat}
  [[ -r ~/.zshrc-extra ]] && source ~/.zshrc-extra
  return 0
fi

HISTFILE=${HISTFILE:-$HOME/.zsh_history}
HISTSIZE=50000
SAVEHIST=10000

for _dir in ~/.zsh/completions ~/.zsh/completions/src; do
  [[ -d $_dir ]] && fpath=("$_dir" $fpath)
done
if [[ -n ${HOMEBREW_PREFIX:-} ]]; then
  for _dir in "$HOMEBREW_PREFIX/share/zsh/site-functions" "$HOMEBREW_PREFIX/share/zsh-completions"; do
    [[ -d $_dir ]] && fpath=("$_dir" $fpath)
  done
fi
unset _dir

autoload -Uz compinit add-zsh-hook vcs_info
_cache=${XDG_CACHE_HOME:-$HOME/.cache}/zsh
mkdir -p -m 700 -- "$_cache"
compinit -d "$_cache/zcompdump-$ZSH_VERSION"
zstyle ':completion:*' use-cache yes
zstyle ':completion:*' cache-path "$_cache"
unset _cache

if (( $+commands[pacman] )); then
  _dotfiles_pacrem() {
    local -a packages
    packages=("${(@f)$(command pacman -Qq 2>/dev/null)}")
    compadd -a packages
  }
  compdef _dotfiles_pacrem pacrem
fi

zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
zstyle ':completion:*' menu select

setopt PROMPT_SUBST
zstyle ':vcs_info:*' enable git
zstyle ':vcs_info:git:*' check-for-changes true
zstyle ':vcs_info:git:*' stagedstr '+'
zstyle ':vcs_info:git:*' unstagedstr '✗'
zstyle ':vcs_info:git:*' formats '%F{blue}git:(%F{red}%b%F{blue})%f %F{yellow}%c%u%f '
zstyle ':vcs_info:git:*' actionformats '%F{blue}git:(%F{red}%b|%a%F{blue})%f %F{yellow}%c%u%f '
add-zsh-hook precmd vcs_info
PROMPT='%(?:%F{green}➜:%F{red}➜)%f  %F{cyan}%c%f ${vcs_info_msg_0_}'

_dotfiles_complete() {
  zle -R '...'
  zle expand-or-complete
}

_dotfiles_sudo() {
  [[ -n $BUFFER ]] || zle up-history
  [[ -n $BUFFER ]] || return 0

  if [[ $BUFFER == 'sudo '* ]]; then
    BUFFER=${BUFFER#sudo }
    CURSOR=$(( CURSOR > 5 ? CURSOR - 5 : 0 ))
  else
    BUFFER="sudo $BUFFER"
    (( CURSOR += 5 ))
  fi
}

zle -N _dotfiles_complete
zle -N _dotfiles_sudo
for _keymap in emacs viins; do
  bindkey -M "$_keymap" '^I' _dotfiles_complete
  bindkey -M "$_keymap" '\e\e' _dotfiles_sudo
done
unset _keymap

(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"
[[ $PWD == $HOME && -d ~/Downloads ]] && cd ~/Downloads
[[ -r ~/.zshrc-extra ]] && source ~/.zshrc-extra

for _plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  for _file in "$HOME/.zsh/${_plugin#zsh-}/$_plugin.zsh" \
    "${HOMEBREW_PREFIX:+$HOMEBREW_PREFIX/share/$_plugin/$_plugin.zsh}" \
    "/usr/share/zsh/plugins/$_plugin/$_plugin.zsh"; do
    if [[ -r $_file ]]; then
      source "$_file"
      break
    fi
  done
done
unset _plugin _file
