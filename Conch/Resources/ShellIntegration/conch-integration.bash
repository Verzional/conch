# Conch native input-bar shell integration for bash (3.2 & 5.x compatible).
# - Zero Bash 4+ features (no PS0, no PROMPT_COMMAND arrays, no ${var,,}, no declare -A, no local -n)
# - Emits OSC 7 (pure Bash 3.2 percent-encoding, zero forks) and OSC 133 A/B/C/D
# - Wipes startup output once and anchors to the bottom row when docked
# - Keeps initial/post-clear cursor anchored to bottom row across resizes (WINCH)
# - Suppresses duplicate idle prompt when docked; restores saved PS1/PS2 live when classic
# - Replaces echoed command line(s) in guarded DEBUG trap with a monochrome `❯ <command>` header

if [[ -n "${_conch_integration_loaded:-}" ]]; then
  return
fi
_conch_integration_loaded=1

[[ $- == *i* && -t 1 ]] || return

_conch_did_initial_anchor=0
_CONCH_AT_INITIAL_ANCHOR=0
_CONCH_RAN_INITIAL_COMMAND=0
_conch_command_ran=0
_conch_command_active=0
_conch_in_prompt_command=1
_conch_sentinel_prompt=$'\[\e]133;B\a\]'
_conch_saved_ps1="${PS1-}"
_conch_saved_ps2="${PS2-}"

# Returns success while Conch's docked input bar owns input. Zero-fork read of 1 line.
_conch_is_docked() {
  local _conch_mode=""
  if [[ -n "${CONCH_DOCKED_MODE_FILE:-}" && -r "$CONCH_DOCKED_MODE_FILE" ]]; then
    IFS= read -r _conch_mode < "$CONCH_DOCKED_MODE_FILE" 2>/dev/null
  fi
  if [[ -z "$_conch_mode" ]]; then
    _conch_mode="${CONCH_DOCKED_INPUT:-1}"
  fi
  [[ "$_conch_mode" != "0" ]]
}

clear() {
  command clear "$@"
  if _conch_is_docked; then
    _CONCH_AT_INITIAL_ANCHOR=1
    builtin printf '\e[999;1H'
  fi
}

# Pure Bash 3.2 percent-encoder for PWD (zero subshells/forks).
# Writes result into `_conch_encoded_pwd_out`.
_conch_encoded_pwd() {
  local LC_ALL=C
  local _p="$PWD"
  local _len=${#_p}
  local _i=0
  local _c _ord _hex
  _conch_encoded_pwd_out=""
  while (( _i < _len )); do
    _c="${_p:_i:1}"
    case "$_c" in
      [A-Za-z0-9/_.~-])
        _conch_encoded_pwd_out="${_conch_encoded_pwd_out}${_c}"
        ;;
      *)
        builtin printf -v _ord '%d' "'$_c"
        builtin printf -v _hex '%%%02X' "$(( _ord & 255 ))"
        _conch_encoded_pwd_out="${_conch_encoded_pwd_out}${_hex}"
        ;;
    esac
    _i=$(( _i + 1 ))
  done
}

# Ensures `_conch_precmd` is always the final entry in string `PROMPT_COMMAND`
# without breaking Starship or user-defined hooks.
_conch_ensure_prompt_command() {
  local _pc="${PROMPT_COMMAND:-}"
  case "$_pc" in
    "_conch_precmd"|*"; _conch_precmd"|*";_conch_precmd")
      return
      ;;
  esac

  # Remove any earlier `_conch_precmd` occurrences so it does not run twice.
  _pc="${_pc//; _conch_precmd/}"
  _pc="${_pc//;_conch_precmd/}"
  _pc="${_pc//_conch_precmd; /}"
  _pc="${_pc//_conch_precmd;/}"
  if [[ "$_pc" == "_conch_precmd" ]]; then
    _pc=""
  fi

  # Trim trailing whitespace and semicolons.
  while [[ "$_pc" == *" " || "$_pc" == *$'\t' || "$_pc" == *";" || "$_pc" == *$'\n' ]]; do
    _pc="${_pc%?}"
  done

  if [[ -z "$_pc" ]]; then
    PROMPT_COMMAND="_conch_precmd"
  else
    PROMPT_COMMAND="${_pc}; _conch_precmd"
  fi
}

_conch_precmd() {
  local _conch_exit_code=$?
  _conch_in_prompt_command=1

  _conch_ensure_prompt_command

  local _conch_docked=1
  _conch_is_docked || _conch_docked=0

  if (( ! _conch_docked )); then
    if [[ "$PS1" == "$_conch_sentinel_prompt" ]]; then
      PS1="$_conch_saved_ps1"
      PS2="$_conch_saved_ps2"
    fi
    _CONCH_AT_INITIAL_ANCHOR=0
    if (( ! _conch_did_initial_anchor )); then
      _conch_did_initial_anchor=1
    fi
    builtin printf '\e[?25h'
  else
    if [[ "$PS1" != "$_conch_sentinel_prompt" ]]; then
      _conch_saved_ps1="$PS1"
      _conch_saved_ps2="$PS2"
    fi
    PS1="$_conch_sentinel_prompt"
    PS2=""

    if (( ! _conch_did_initial_anchor )); then
      _conch_did_initial_anchor=1
      if (( _CONCH_RAN_INITIAL_COMMAND )); then
        _CONCH_AT_INITIAL_ANCHOR=0
        builtin printf '\e[?25l'
      else
        _CONCH_AT_INITIAL_ANCHOR=1
        builtin printf '\e[2J\e[3J\e[999;1H\e[?25l'
      fi
    else
      builtin printf '\e[?25l'
    fi
  fi

  if (( _conch_command_ran )); then
    builtin printf '\e]133;D;%d\a' "$_conch_exit_code"
    _conch_command_ran=0
  fi

  builtin printf '\e]133;A\a'
  _conch_encoded_pwd
  builtin printf '\e]7;file://%s%s\a' "${HOSTNAME:-}" "$_conch_encoded_pwd_out"

  _conch_command_active=0
  _conch_in_prompt_command=0
}

_conch_debug_trap() {
  if [[ "${_conch_in_prompt_command:-0}" == "1" || "${_conch_command_active:-0}" == "1" ]]; then
    return
  fi

  local _conch_cmd="${BASH_COMMAND:-}"
  if [[ -z "$_conch_cmd" || "$_conch_cmd" == "_conch_precmd" ]]; then
    return
  fi

  if [[ -n "${PROMPT_COMMAND:-}" ]]; then
    case ";${PROMPT_COMMAND};" in
      *";${_conch_cmd};"*|*" ${_conch_cmd};"*|*";${_conch_cmd} "*|*" ${_conch_cmd} "*)
        return
        ;;
    esac
  fi

  _conch_command_active=1
  _conch_command_ran=1

  if ! _conch_is_docked; then
    _CONCH_AT_INITIAL_ANCHOR=0
    builtin printf '\e]133;C\a'
    return
  fi

  local _conch_cols="${COLUMNS:-80}"
  if (( _conch_cols < 1 )); then
    _conch_cols=80
  fi

  local _conch_rows=0
  local _conch_rest="$_conch_cmd"
  local _conch_line _conch_len
  while :; do
    case "$_conch_rest" in
      *$'\n'*)
        _conch_line="${_conch_rest%%$'\n'*}"
        _conch_rest="${_conch_rest#*$'\n'}"
        _conch_len=${#_conch_line}
        if (( _conch_len > 0 )); then
          _conch_rows=$(( _conch_rows + ((_conch_len - 1) / _conch_cols) + 1 ))
        else
          _conch_rows=$(( _conch_rows + 1 ))
        fi
        ;;
      *)
        _conch_len=${#_conch_rest}
        if (( _conch_len > 0 )); then
          _conch_rows=$(( _conch_rows + ((_conch_len - 1) / _conch_cols) + 1 ))
        else
          _conch_rows=$(( _conch_rows + 1 ))
        fi
        break
        ;;
    esac
  done
  if (( _conch_rows < 1 )); then
    _conch_rows=1
  fi

  local _conch_i=0
  while (( _conch_i < _conch_rows )); do
    builtin printf '\e[1A\r\e[2K'
    _conch_i=$(( _conch_i + 1 ))
  done

  if (( _CONCH_AT_INITIAL_ANCHOR )); then
    _CONCH_AT_INITIAL_ANCHOR=0
    builtin printf '\e[999;1H'
  else
    builtin printf '\n'
  fi

  builtin printf '\e[2m❯\e[0m \e[1m%s\e[0m\n\e[?25h' "$_conch_cmd"
  builtin printf '\e]133;C\a'
}

# Chain any existing WINCH trap safely so resizes preserve bottom-row anchor.
_conch_orig_winch_trap=""
_conch_extract_trap_action() {
  eval "set -- $1"
  if [[ "${1:-}" == "trap" && "${2:-}" == "--" && $# -ge 4 ]]; then
    _conch_orig_winch_trap="$3"
  fi
}
_conch_existing_winch="$(trap -p WINCH 2>/dev/null)"
if [[ -n "$_conch_existing_winch" ]]; then
  _conch_extract_trap_action "$_conch_existing_winch"
fi
unset -f _conch_extract_trap_action
unset _conch_existing_winch

_conch_winch_trap() {
  if [[ -n "${_conch_orig_winch_trap:-}" ]]; then
    eval -- "$_conch_orig_winch_trap"
  fi
  if (( _CONCH_AT_INITIAL_ANCHOR )) && _conch_is_docked; then
    builtin printf '\e[999;1H'
  fi
}

_conch_ensure_prompt_command
trap '_conch_winch_trap' WINCH
trap '_conch_debug_trap' DEBUG

# Restore persisted ANSI scrollback BEFORE the first prompt / OSC 133;A fires.
if [[ -z "${CONCH_INITIAL_COMMAND:-}" && -n "${CONCH_RESTORE_SCROLLBACK_FILE:-}" && -f "$CONCH_RESTORE_SCROLLBACK_FILE" && ! -L "$CONCH_RESTORE_SCROLLBACK_FILE" && -r "$CONCH_RESTORE_SCROLLBACK_FILE" && "$CONCH_RESTORE_SCROLLBACK_FILE" == *.ansi ]]; then
  _conch_did_initial_anchor=1
  _CONCH_AT_INITIAL_ANCHOR=0
  builtin printf '\e[2J\e[3J\e[999;1H'
  command cat -- "$CONCH_RESTORE_SCROLLBACK_FILE"
  if _conch_is_docked; then
    builtin printf '\e[0m\n\e[?25l'
  else
    builtin printf '\e[0m\n\e[?25h'
  fi
  command rm -f -- "$CONCH_RESTORE_SCROLLBACK_FILE" 2>/dev/null
  unset CONCH_RESTORE_SCROLLBACK_FILE
fi

# Run one-shot preset command once after profile load, preserving output above the dock.
if [[ -n "${CONCH_INITIAL_COMMAND:-}" ]]; then
  _conch_init_cmd="$CONCH_INITIAL_COMMAND"
  unset CONCH_INITIAL_COMMAND
  _CONCH_RAN_INITIAL_COMMAND=1
  _conch_did_initial_anchor=1
  _CONCH_AT_INITIAL_ANCHOR=0
  _conch_command_active=1
  _conch_command_ran=1

  builtin printf '\e[?25h\e]133;C\a'
  eval -- "$_conch_init_cmd"
  _conch_init_rc=$?
  unset _conch_init_cmd

  _conch_command_ran=0
  _conch_command_active=0
  builtin printf '\e]133;D;%d\a' "$_conch_init_rc"
  unset _conch_init_rc
fi

_conch_command_active=0
_conch_in_prompt_command=0
