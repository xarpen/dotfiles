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
zstyle ':vcs_info:git:*' stagedstr ' +'
zstyle ':vcs_info:git:*' unstagedstr ' ✗'
zstyle ':vcs_info:git:*' formats '%F{blue}git:(%F{red}%b%F{blue})%f%F{yellow}%c%u%f'
zstyle ':vcs_info:git:*' actionformats '%F{blue}git:(%F{red}%b|%a%F{blue})%f%F{yellow}%c%u%f'
add-zsh-hook precmd vcs_info
PROMPT='%(?:%F{green}➜:%F{red}➜)%f %F{cyan}%c%f${vcs_info_msg_0_:+ ${vcs_info_msg_0_}} '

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

# IDE-style command line editing.
bindkey -e
WORDCHARS='_'

_dotfiles_select_all() {
  MARK=0
  CURSOR=${#BUFFER}
  REGION_ACTIVE=1
}

_dotfiles_clear_selection() {
  REGION_ACTIVE=0
}

# Keep the tty's normal interrupt character outside ZLE.
# While editing, let ZLE receive Ctrl+C; Ctrl+G remains an interrupt.
_dotfiles_edit_intr() {
  command stty intr '^G' < /dev/tty
}

_dotfiles_restore_intr() {
  command stty intr '^C' < /dev/tty
}

autoload -Uz add-zle-hook-widget
add-zle-hook-widget line-init _dotfiles_edit_intr
add-zle-hook-widget line-finish _dotfiles_restore_intr

_dotfiles_copy_selection() {
  if (( ! REGION_ACTIVE || MARK == CURSOR )); then
    zle .send-break
    return
  fi
  local -i start=$(( MARK < CURSOR ? MARK : CURSOR ))
  local -i end=$(( MARK > CURSOR ? MARK : CURSOR ))
  local encoded
  encoded=$(printf '%s' "${BUFFER:$start:$((end - start))}" | command base64 | command tr -d '\r\n') || return 1
  # OSC 52 writes to the terminal's clipboard, including over SSH.
  printf '\e]52;c;%s\a' "$encoded" > /dev/tty
}

_dotfiles_delete_selection() {
  (( REGION_ACTIVE )) || return 1
  local -i start=$(( MARK < CURSOR ? MARK : CURSOR ))
  local -i end=$(( MARK > CURSOR ? MARK : CURSOR ))
  BUFFER="${BUFFER:0:$start}${BUFFER:$end}"
  CURSOR=$start
  REGION_ACTIVE=0
}

_dotfiles_self_insert() {
  _dotfiles_delete_selection || true
  zle .self-insert
}

_dotfiles_backspace() {
  _dotfiles_delete_selection || zle .backward-delete-char
}

_dotfiles_delete() {
  _dotfiles_delete_selection || zle .delete-char
}

_dotfiles_backward_word() {
  REGION_ACTIVE=0
  zle .backward-word
}

_dotfiles_forward_word() {
  REGION_ACTIVE=0
  zle .forward-word
}

_dotfiles_backward_char() {
  if (( REGION_ACTIVE )); then
    CURSOR=$(( MARK < CURSOR ? MARK : CURSOR ))
    REGION_ACTIVE=0
  else
    zle .backward-char
  fi
}

_dotfiles_forward_char() {
  if (( REGION_ACTIVE )); then
    CURSOR=$(( MARK > CURSOR ? MARK : CURSOR ))
    REGION_ACTIVE=0
  else
    zle .forward-char
  fi
}

_dotfiles_extend_selection() {
  if (( ! REGION_ACTIVE )); then
    MARK=$CURSOR
    REGION_ACTIVE=1
  fi
  zle .$1
  REGION_ACTIVE=1
}

_dotfiles_select_left() { _dotfiles_extend_selection backward-char }
_dotfiles_select_right() { _dotfiles_extend_selection forward-char }
_dotfiles_select_word_left() { _dotfiles_extend_selection backward-word }
_dotfiles_select_word_right() { _dotfiles_extend_selection forward-word }
_dotfiles_select_home() { _dotfiles_extend_selection beginning-of-line }
_dotfiles_select_end() { _dotfiles_extend_selection end-of-line }

_dotfiles_home() { REGION_ACTIVE=0; zle .beginning-of-line }
_dotfiles_end() {
  REGION_ACTIVE=0
  # zsh-autosuggestions skips widget names beginning with an underscore.
  # Accept explicitly when End is pressed at the end of the buffer.
  if (( CURSOR == ${#BUFFER} && ${+widgets[autosuggest-accept]} )) && [[ -n $POSTDISPLAY ]]; then
    zle autosuggest-accept
  else
    zle .end-of-line
  fi
}
_dotfiles_buffer_start() { REGION_ACTIVE=0; CURSOR=0 }
_dotfiles_buffer_end() { REGION_ACTIVE=0; CURSOR=${#BUFFER} }

_dotfiles_kill_word_left() {
  _dotfiles_delete_selection || zle .backward-kill-word
}

_dotfiles_kill_word_right() {
  _dotfiles_delete_selection || zle .kill-word
}

_dotfiles_duplicate_line() {
  REGION_ACTIVE=0
  local left=${LBUFFER##*$'\n'} right=${RBUFFER%%$'\n'*}
  local -i pos=$CURSOR
  RBUFFER="$right"$'\n'"$left$right${RBUFFER:${#right}}"
  CURSOR=$((pos + ${#left} + ${#right} + 1))
}

_dotfiles_delete_line() {
  REGION_ACTIVE=0
  local left=${LBUFFER##*$'\n'} right=${RBUFFER%%$'\n'*}
  local -i start=$((CURSOR - ${#left})) end=$((CURSOR + ${#right}))
  if (( end < ${#BUFFER} )); then
    (( ++end ))
  elif (( start > 0 )); then
    (( --start ))
  fi
  BUFFER="${BUFFER:0:$start}${BUFFER:$end}"
  CURSOR=$start
}

_dotfiles_newline() {
  _dotfiles_delete_selection || true
  LBUFFER+=$'\n'
}

_dotfiles_paste() {
  _dotfiles_delete_selection || true
  zle .bracketed-paste
}

for _widget in select_left select_right select_word_left select_word_right select_home select_end \
  home end buffer_start buffer_end kill_word_left kill_word_right duplicate_line delete_line newline; do
  zle -N "_dotfiles_$_widget"
done
unset _widget
zle -N bracketed-paste _dotfiles_paste

zle -N _dotfiles_select_all
zle -N _dotfiles_clear_selection
zle -N _dotfiles_copy_selection
zle -N _dotfiles_backward_word
zle -N _dotfiles_forward_word
zle -N self-insert _dotfiles_self_insert
zle -N backward-delete-char _dotfiles_backspace
zle -N delete-char _dotfiles_delete
zle -N backward-char _dotfiles_backward_char
zle -N forward-char _dotfiles_forward_char

zle -N _dotfiles_complete
zle -N _dotfiles_sudo
for _keymap in emacs viins; do
  bindkey -M "$_keymap" '^I' _dotfiles_complete
  bindkey -M "$_keymap" '^A' _dotfiles_select_all
  bindkey -M "$_keymap" '^Z' undo
  bindkey -M "$_keymap" '^Y' redo
  bindkey -M "$_keymap" '^[' _dotfiles_clear_selection
  bindkey -M "$_keymap" '^C' _dotfiles_copy_selection
  bindkey -M "$_keymap" '^[[1;5D' _dotfiles_backward_word
  bindkey -M "$_keymap" '^[[1;5C' _dotfiles_forward_word
  bindkey -M "$_keymap" '^[[H' _dotfiles_home
  bindkey -M "$_keymap" '^[[F' _dotfiles_end
  bindkey -M "$_keymap" '^[OH' _dotfiles_home
  bindkey -M "$_keymap" '^[OF' _dotfiles_end
  bindkey -M "$_keymap" '^[[4~' _dotfiles_end
  bindkey -M "$_keymap" '^[[8~' _dotfiles_end
  bindkey -M "$_keymap" '^[[1;2D' _dotfiles_select_left
  bindkey -M "$_keymap" '^[[1;2C' _dotfiles_select_right
  bindkey -M "$_keymap" '^[[1;6D' _dotfiles_select_word_left
  bindkey -M "$_keymap" '^[[1;6C' _dotfiles_select_word_right
  bindkey -M "$_keymap" '^[[1;2H' _dotfiles_select_home
  bindkey -M "$_keymap" '^[[1;2F' _dotfiles_select_end
  bindkey -M "$_keymap" '^[[1;5H' _dotfiles_buffer_start
  bindkey -M "$_keymap" '^[[1;5F' _dotfiles_buffer_end
  bindkey -M "$_keymap" '^[[127;5u' _dotfiles_kill_word_left
  bindkey -M "$_keymap" '^H' _dotfiles_kill_word_left
  bindkey -M "$_keymap" '^[[3;5~' _dotfiles_kill_word_right
  bindkey -M "$_keymap" '^D' _dotfiles_duplicate_line
  bindkey -M "$_keymap" '^[[107;6u' _dotfiles_delete_line
  bindkey -M "$_keymap" '^[[13;6u' _dotfiles_newline
  bindkey -M "$_keymap" '^[[1;5A' history-beginning-search-backward
  bindkey -M "$_keymap" '^[[1;5B' history-beginning-search-forward
  bindkey -M "$_keymap" '^@' _dotfiles_complete
  bindkey -M "$_keymap" '^[[3~' delete-char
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
