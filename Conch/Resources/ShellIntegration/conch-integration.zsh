# Conch native input-bar shell integration for zsh.
# - Chains Ghostty's bundled zsh integration (OSC 7 pwd + OSC 133 A/B/C/D) so
#   every command completion fires GHOSTTY_ACTION_COMMAND_FINISHED cleanly
# - Falls back to direct OSC 133 A/B/C/D + OSC 7 emission if Ghostty's script is absent
# - Wipes the `Last login:` banner once on initial startup and anchors to the bottom row
# - Keeps the initial/post-clear cursor anchored to the bottom row across launch resizes (TRAPWINCH)
# - Suppresses duplicate idle prompt without clearing or shifting command output
# - Replaces only the echoed command line(s) in preexec with a monochrome `❯ <command>` header
# - Live docked/classic switching: every hook re-reads `$CONCH_DOCKED_MODE_FILE` (zero-fork) so
#   toggling Settings → Docked Input Bar restores/suppresses the user's real prompt on next precmd

(( ${+_conch_integration_loaded} )) && return
typeset -g _conch_integration_loaded=1

[[ -o interactive && -t 1 ]] || return

# Chain Ghostty's bundled zsh integration first so `_ghostty_precmd` and `_ghostty_preexec`
# emit OSC 133 A/B/C/D and OSC 7 before Conch's hooks run.
if (( ! ${+_ghostty_integration_loaded} )); then
  typeset -g _conch_ghostty_script="${_conch_ghostty_resources_dir:-${GHOSTTY_RESOURCES_DIR:-}}/shell-integration/zsh/ghostty-integration"
  if [[ -r "$_conch_ghostty_script" ]]; then
    builtin source -- "$_conch_ghostty_script"
  fi
  unset _conch_ghostty_script
fi

builtin autoload -Uz add-zsh-hook

typeset -g _conch_did_initial_anchor=0
typeset -g _CONCH_AT_INITIAL_ANCHOR=0
typeset -g _CONCH_AT_RESTORED_ANCHOR=0
typeset -g _conch_anchor_blank_above=0
typeset -g _conch_restored_line_lens=""
typeset -g _CONCH_RAN_INITIAL_COMMAND=0
typeset -g _conch_fallback_command_ran=0
typeset -g PROMPT_EOL_MARK=""
typeset -g _conch_sentinel_prompt=$'%{\e]133;B\a%}'
typeset -g _conch_saved_prompt="${PROMPT-}"
typeset -g _conch_saved_rprompt="${RPROMPT-}"
typeset -g _conch_saved_prompt2="${PROMPT2-}"

# Returns success while Conch's docked input bar owns input. Reads one line from the shared
# live mode file with builtin `read` (no fork); falls back to the launch-time `CONCH_DOCKED_INPUT`.
function _conch_is_docked {
  emulate -L zsh
  local _conch_mode=
  if [[ -n "${CONCH_DOCKED_MODE_FILE:-}" && -r "$CONCH_DOCKED_MODE_FILE" ]]; then
    IFS= builtin read -r _conch_mode < "$CONCH_DOCKED_MODE_FILE" 2>/dev/null
  fi
  [[ -n "$_conch_mode" ]] || _conch_mode="${CONCH_DOCKED_INPUT:-1}"
  [[ "$_conch_mode" != "0" ]]
}

function clear {
  emulate -L zsh
  command clear "$@"
  if _conch_is_docked; then
    _CONCH_AT_RESTORED_ANCHOR=0
    _conch_restored_line_lens=""
    _CONCH_AT_INITIAL_ANCHOR=1
    builtin printf '\e[999;1H'
  fi
}

function _conch_zle_clear_anchor {
  emulate -L zsh
  if _conch_is_docked; then
    _CONCH_AT_RESTORED_ANCHOR=0
    _conch_restored_line_lens=""
    _CONCH_AT_INITIAL_ANCHOR=1
    builtin printf '\e[999;1H\e[?25l' >/dev/tty 2>/dev/null || builtin printf '\e[999;1H\e[?25l'
  else
    zle clear-screen
  fi
}
zle -N _conch_zle_clear_anchor
bindkey '^L' _conch_zle_clear_anchor 2>/dev/null || true
bindkey -M emacs '^L' _conch_zle_clear_anchor 2>/dev/null || true
bindkey -M viins '^L' _conch_zle_clear_anchor 2>/dev/null || true
bindkey -M vicmd '^L' _conch_zle_clear_anchor 2>/dev/null || true

function _conch_zle_reanchor_down {
  emulate -L zsh
  if _conch_is_docked; then
    builtin printf '\e[1T\e[999;1H\e[?25l' >/dev/tty 2>/dev/null || builtin printf '\e[1T\e[999;1H\e[?25l'
  fi
}
zle -N _conch_zle_reanchor_down
bindkey '\e[9999~' _conch_zle_reanchor_down 2>/dev/null || true
bindkey -M emacs '\e[9999~' _conch_zle_reanchor_down 2>/dev/null || true
bindkey -M viins '\e[9999~' _conch_zle_reanchor_down 2>/dev/null || true
bindkey -M vicmd '\e[9999~' _conch_zle_reanchor_down 2>/dev/null || true

# Guard against p10k / Starship / vi-mode ZLE widgets repainting PROMPT/RPROMPT while docked.
function _conch_enforce_docked_prompt {
  emulate -L zsh
  if _conch_is_docked; then
    if [[ "${PROMPT-}" != "$_conch_sentinel_prompt" ]]; then
      _conch_saved_prompt="${PROMPT-}"
      _conch_saved_rprompt="${RPROMPT-}"
      _conch_saved_prompt2="${PROMPT2-}"
    fi
    if [[ "${PROMPT-}" != "$_conch_sentinel_prompt" || -n "${RPROMPT-}" || -n "${PROMPT2-}" ]]; then
      PROMPT="$_conch_sentinel_prompt"
      PS1="$PROMPT"
      RPROMPT=""
      RPS1=""
      PROMPT2=""
      PS2=""
      zle && zle reset-prompt 2>/dev/null || true
    fi
  fi
}

function _conch_zle_line_init {
  if (( ${+widgets[_conch_orig_zle_line_init]} )); then
    zle _conch_orig_zle_line_init -- "$@"
  fi
  _conch_enforce_docked_prompt
}

function _conch_zle_keymap_select {
  if (( ${+widgets[_conch_orig_zle_keymap_select]} )); then
    zle _conch_orig_zle_keymap_select -- "$@"
  fi
  _conch_enforce_docked_prompt
}

function _conch_wrap_zle_widget {
  emulate -L zsh
  local _name="$1" _wrapper="$2" _orig="$3"
  if (( ${+widgets[$_name]} )) && [[ "${widgets[$_name]}" != "user:${_wrapper}" ]]; then
    zle -A "$_name" "$_orig" 2>/dev/null || true
  fi
  zle -N "$_name" "$_wrapper" 2>/dev/null || true
}

_conch_wrap_zle_widget zle-line-init _conch_zle_line_init _conch_orig_zle_line_init
_conch_wrap_zle_widget zle-keymap-select _conch_zle_keymap_select _conch_orig_zle_keymap_select

function _conch_term_size {
  emulate -L zsh
  local _sz="" _r="" _c=""
  _sz="$(command stty size 2>/dev/null)" || _sz="$(command stty size </dev/tty 2>/dev/null)" || _sz=""
  _r="${_sz%% *}"
  _c="${_sz##* }"
  if [[ "$_r" != <-> ]] || (( _r < 1 )); then
    _r="${LINES:-0}"
  fi
  [[ "$_r" == <-> ]] && (( _r > 0 )) || _r=0
  if [[ "$_c" != <-> ]] || (( _c < 1 )); then
    _c="${COLUMNS:-80}"
  fi
  [[ "$_c" == <-> ]] && (( _c > 0 )) || _c=80
  _conch_term_rows_out=$_r
  _conch_term_cols_out=$_c
}

function _conch_measure_line_lens {
  emulate -L zsh
  builtin setopt extendedglob
  local _text="$1" _line _plain _count=0 _lens=""
  for _line in "${(@ps:\n:)_text}"; do
    _plain="${_line//$'\e'\[[0-9;?]#[^0-9;?]/}"
    _lens+="${#_plain} "
    (( _count += 1 ))
    if (( _count >= 512 )); then
      _conch_line_lens_out=""
      _conch_line_count_out=$_count
      return
    fi
  done
  _conch_line_lens_out="$_lens"
  _conch_line_count_out=$_count
}

function _conch_visual_rows_for_cols {
  emulate -L zsh
  local _cols="$1" _rows=0 _len
  (( _cols < 1 )) && _cols=80
  for _len in ${(s: :)_conch_restored_line_lens}; do
    if (( _len > 0 )); then
      (( _rows += ((_len - 1) / _cols) + 1 ))
    else
      (( _rows += 1 ))
    fi
  done
  (( _rows < 1 )) && _rows=1
  _conch_visual_rows_out=$_rows
}

function _conch_reanchor_restored {
  emulate -L zsh
  (( _CONCH_AT_RESTORED_ANCHOR )) || return
  [[ -n "$_conch_restored_line_lens" ]] || return
  _conch_is_docked || return
  _conch_term_size
  local _new_rows=$_conch_term_rows_out
  local _new_cols=$_conch_term_cols_out
  (( _new_rows > 0 )) || return
  _conch_visual_rows_for_cols "$_new_cols"
  local _total_rows=$(( _conch_anchor_blank_above + _conch_visual_rows_out + 1 ))
  if (( _new_rows > _total_rows )); then
    local _gap=$(( _new_rows - _total_rows ))
    builtin printf '\e[%dT\e[999;1H' "$_gap"
    (( _conch_anchor_blank_above += _gap ))
  fi
}

# Chain any existing TRAPWINCH so launch-time / fullscreen resizes keep an empty
# fresh (or freshly cleared) viewport and restored scrollback anchored to the bottom row.
if (( $+functions[TRAPWINCH] )) && (( ! $+functions[_conch_orig_trapwinch] )); then
  functions[_conch_orig_trapwinch]="$functions[TRAPWINCH]"
fi

function TRAPWINCH {
  if (( $+functions[_conch_orig_trapwinch] )); then
    _conch_orig_trapwinch "$@"
  fi
  emulate -L zsh
  if ! _conch_is_docked; then
    return
  fi
  if (( _CONCH_AT_INITIAL_ANCHOR )); then
    builtin printf '\e[999;1H'
  elif (( _CONCH_AT_RESTORED_ANCHOR )); then
    _conch_reanchor_restored
  fi
}

function _conch_encoded_pwd {
  emulate -L zsh
  builtin setopt nomultibyte
  local out= byte
  for byte in ${(s::)PWD}; do
    case "$byte" in
      [A-Za-z0-9/_.~-]) out+="$byte" ;;
      *) out+="$(builtin printf '%%%02X' "'$byte")" ;;
    esac
  done
  builtin print -rn -- "$out"
}

function _conch_precmd {
  local _conch_exit_code=$?
  emulate -L zsh

  # Keep Conch's prompt suppression last so prompt themes (Starship, p10k, OMZ) and
  # Ghostty's hook run first (preserving OSC 7 pwd and OSC 133 A/B/C/D).
  if [[ "${precmd_functions[-1]:-}" != "_conch_precmd" ]]; then
    precmd_functions=(${precmd_functions:#_conch_precmd} _conch_precmd)
  fi

  local _conch_is_initial=0
  local _conch_docked=1
  _conch_is_docked || _conch_docked=0

  if (( ! _conch_docked )); then
    # Classic mode: restore the user's real prompt unless a dynamic theme (Starship, p10k)
    # already refreshed `PROMPT` earlier in this precmd, keep the cursor visible, and never wipe.
    if [[ "${PROMPT-}" == "$_conch_sentinel_prompt" ]]; then
      PROMPT="$_conch_saved_prompt"
      PS1="$PROMPT"
      RPROMPT="$_conch_saved_rprompt"
      RPS1="$RPROMPT"
      PROMPT2="$_conch_saved_prompt2"
      PS2="$PROMPT2"
    fi
    _CONCH_AT_INITIAL_ANCHOR=0
    _CONCH_AT_RESTORED_ANCHOR=0
    _conch_restored_line_lens=""
    if (( ! _conch_did_initial_anchor )); then
      _conch_did_initial_anchor=1
      _conch_is_initial=1
    fi
    builtin printf '\e[?25h'
  else
    if [[ "${PROMPT-}" != "$_conch_sentinel_prompt" ]]; then
      _conch_saved_prompt="${PROMPT-}"
      _conch_saved_rprompt="${RPROMPT-}"
      _conch_saved_prompt2="${PROMPT2-}"
    fi
    PROMPT="$_conch_sentinel_prompt"
    PS1="$PROMPT"
    RPROMPT=""
    RPS1=""
    PROMPT2=""
    PS2=""
  fi

  # Docked: wipe any startup output, anchor to the bottom row, and hide the idle cursor BEFORE
  # emitting the initial post-wipe OSC 7 readiness signal. When a one-shot preset command
  # just ran (`_CONCH_RAN_INITIAL_COMMAND == 1`), preserve its exit/error output above the dock.
  if (( ! _conch_docked )); then
    : # Classic mode was fully handled above (no wipe, visible cursor).
  elif (( ! _conch_did_initial_anchor )); then
    _conch_did_initial_anchor=1
    _conch_is_initial=1
    if (( _CONCH_RAN_INITIAL_COMMAND )); then
      _CONCH_AT_INITIAL_ANCHOR=0
      builtin printf '\e[?25l'
    else
      _CONCH_AT_INITIAL_ANCHOR=1
      builtin printf '\e[2J\e[3J\e[999;1H\e[?25l'
    fi
  else
    # Reconcile any startup resize that arrived while a foreground child ran before precmd,
    # then hide the idle terminal cursor without saving/restoring cursor or erasing any lines.
    if (( _CONCH_AT_RESTORED_ANCHOR )); then
      _conch_reanchor_restored
    fi
    builtin printf '\e[?25l'
  fi

  # Fallback OSC 133 D / A + OSC 7 when Ghostty's bundled script was not loaded,
  # plus an explicit post-wipe OSC 7 on initial ready so the host boot veil lifts
  # only after the wipe and cursor hide have reached Ghostty.
  if (( ! ${+_ghostty_integration_loaded} )); then
    if (( _conch_fallback_command_ran )); then
      builtin print -n -- $'\e]133;D;'"$_conch_exit_code"$'\a'
      _conch_fallback_command_ran=0
    fi
    builtin print -n -- $'\e]133;A\a'
    builtin print -n -- $'\e]7;file://'"${HOST-}$(_conch_encoded_pwd)"$'\a'
  elif (( _conch_is_initial )); then
    builtin print -n -- $'\e]7;file://'"${HOST-}$(_conch_encoded_pwd)"$'\a'
  fi
}

function _conch_preexec {
  emulate -L zsh
  local _conch_cmd="$1"
  _CONCH_AT_RESTORED_ANCHOR=0
  _conch_restored_line_lens=""

  # Classic mode: leave the native terminal echo untouched.
  if ! _conch_is_docked; then
    _CONCH_AT_INITIAL_ANCHOR=0
    if (( ! ${+_ghostty_integration_loaded} )); then
      _conch_fallback_command_ran=1
      builtin print -n -- $'\e]133;C\a'
    fi
    return
  fi

  local _conch_cols=${COLUMNS:-80}
  (( _conch_cols < 1 )) && _conch_cols=80

  local _conch_rows=0
  local _conch_line
  for _conch_line in "${(@ps:\n:)_conch_cmd}"; do
    local _conch_len=${#_conch_line}
    if (( _conch_len > 0 )); then
      (( _conch_rows += ((_conch_len - 1) / _conch_cols) + 1 ))
    else
      (( _conch_rows += 1 ))
    fi
  done
  (( _conch_rows < 1 )) && _conch_rows=1

  # Replace only the echoed command line(s) using per-line erase (\e[2K) — never \e[J
  # or cursor save/restore — so subsequent stdout/stderr is completely untouched.
  local _conch_i=0
  while (( _conch_i < _conch_rows )); do
    builtin printf '\e[1A\r\e[2K'
    (( _conch_i += 1 ))
  done

  # If the shell was still at its initial (or post-clear) anchor, force bottom row
  # right before printing the first command header so launch-time resizes never strand it.
  # Otherwise emit a single blank separator line above the next command header.
  if (( _CONCH_AT_INITIAL_ANCHOR )); then
    _CONCH_AT_INITIAL_ANCHOR=0
    builtin printf '\e[999;1H'
  else
    builtin printf '\n'
  fi

  builtin printf '\e[2m❯\e[0m \e[1m%s\e[0m\n\e[?25h' "$_conch_cmd"

  if (( ! ${+_ghostty_integration_loaded} )); then
    _conch_fallback_command_ran=1
    builtin print -n -- $'\e]133;C\a'
  fi
}

add-zsh-hook precmd _conch_precmd
add-zsh-hook preexec _conch_preexec

# Restore persisted ANSI scrollback BEFORE the first precmd / OSC 133;A fires so Ghostty
# classifies restored lines as normal output rather than a semantic prompt region that
# gets erased on launch-time window resize.
if [[ -z "${CONCH_INITIAL_COMMAND:-}" ]] \
  && (( ${+CONCH_RESTORE_SCROLLBACK_FILE} )) \
  && [[ -n "$CONCH_RESTORE_SCROLLBACK_FILE" && -f "$CONCH_RESTORE_SCROLLBACK_FILE" && ! -L "$CONCH_RESTORE_SCROLLBACK_FILE" && -r "$CONCH_RESTORE_SCROLLBACK_FILE" && "$CONCH_RESTORE_SCROLLBACK_FILE" == *.ansi ]]; then
  _conch_buf="$(<"$CONCH_RESTORE_SCROLLBACK_FILE")"
  command rm -f -- "$CONCH_RESTORE_SCROLLBACK_FILE" 2>/dev/null
  unset CONCH_RESTORE_SCROLLBACK_FILE
  if [[ -n "$_conch_buf" ]]; then
    _conch_did_initial_anchor=1
    _CONCH_AT_INITIAL_ANCHOR=0
    _conch_measure_line_lens "$_conch_buf"
    _conch_restored_line_lens="$_conch_line_lens_out"
    _conch_term_size
    if (( _conch_term_rows_out > 0 )); then
      _conch_anchor_blank_above=$(( _conch_term_rows_out - 1 ))
    else
      _conch_anchor_blank_above=0
    fi
    if _conch_is_docked; then
      builtin printf '\e[2J\e[3J\e[999;1H%s\e[0m\n\e[?25l' "$_conch_buf"
      if [[ -n "$_conch_restored_line_lens" ]]; then
        _CONCH_AT_RESTORED_ANCHOR=1
        _conch_reanchor_restored
      else
        _CONCH_AT_RESTORED_ANCHOR=0
      fi
    else
      builtin printf '\e[2J\e[3J\e[999;1H%s\e[0m\n\e[?25h' "$_conch_buf"
      _CONCH_AT_RESTORED_ANCHOR=0
      _conch_restored_line_lens=""
    fi
  fi
  unset _conch_buf
fi

# Run one-shot preset command (e.g., `conch spawn`) once after user `.zshrc` and Ghostty
# integration have loaded, then hand straight back into Conch's docked shell prompt.
if (( ${+CONCH_INITIAL_COMMAND} )) && [[ -n "$CONCH_INITIAL_COMMAND" ]]; then
  typeset -g _conch_init_cmd="$CONCH_INITIAL_COMMAND"
  unset CONCH_INITIAL_COMMAND _conch_integration_dir _conch_ghostty_resources_dir
  _CONCH_RAN_INITIAL_COMMAND=1
  _conch_did_initial_anchor=1
  _CONCH_AT_INITIAL_ANCHOR=0

  # Arm Ghostty/fallback command-ran state before `eval` so even a Ctrl+C (SIGINT) that
  # unwinds this sourced file still emits OSC 133;D in `_ghostty_precmd`/`_conch_precmd`.
  if (( ${+_ghostty_integration_loaded} )); then
    _ghostty_command_ran=1
  else
    _conch_fallback_command_ran=1
  fi

  if _conch_is_docked; then
    builtin printf '\e[2J\e[3J\e[999;1H\e[?25h'
  else
    builtin printf '\e[?25h'
  fi
  builtin print -n -- $'\e]133;C\a'
  eval -- "$_conch_init_cmd"
  typeset -g _conch_init_rc=$?
  unset _conch_init_cmd

  _ghostty_command_ran=0
  _conch_fallback_command_ran=0
  builtin print -n -- $'\e]133;D;'"${_conch_init_rc}"$'\a'
  unset _conch_init_rc
fi
