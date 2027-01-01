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

shopt -s checkwinsize 2>/dev/null || true

_conch_did_initial_anchor=0
_CONCH_AT_INITIAL_ANCHOR=0
_CONCH_AT_RESTORED_ANCHOR=0
_conch_anchor_blank_above=0
_conch_restored_line_lens=""
_CONCH_RAN_INITIAL_COMMAND=0
_conch_command_ran=0
_conch_command_active=0
_conch_in_prompt_command=1
_conch_in_winch=0
_conch_in_debug_trap=0
_conch_ctrl_l_mode=""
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
    _CONCH_AT_RESTORED_ANCHOR=0
    _conch_restored_line_lens=""
    _CONCH_AT_INITIAL_ANCHOR=1
    builtin printf '\e[999;1H'
  fi
}

_conch_sync_ctrl_l_binding() {
  if _conch_is_docked; then
    if [[ "$_conch_ctrl_l_mode" != "docked" ]]; then
      bind -x '"\C-l": _conch_readline_clear_anchor' 2>/dev/null || true
      bind -m vi-insert -x '"\C-l": _conch_readline_clear_anchor' 2>/dev/null || true
      bind -m vi-command -x '"\C-l": _conch_readline_clear_anchor' 2>/dev/null || true
      bind -x '"\e[9999~": _conch_readline_reanchor_down' 2>/dev/null || true
      bind -m vi-insert -x '"\e[9999~": _conch_readline_reanchor_down' 2>/dev/null || true
      bind -m vi-command -x '"\e[9999~": _conch_readline_reanchor_down' 2>/dev/null || true
      _conch_ctrl_l_mode="docked"
    fi
  else
    if [[ "$_conch_ctrl_l_mode" != "classic" ]]; then
      bind '"\C-l": clear-screen' 2>/dev/null || true
      bind -m vi-insert '"\C-l": clear-screen' 2>/dev/null || true
      bind -m vi-command '"\C-l": clear-screen' 2>/dev/null || true
      bind -r '"\e[9999~"' 2>/dev/null || true
      bind -m vi-insert -r '"\e[9999~"' 2>/dev/null || true
      bind -m vi-command -r '"\e[9999~"' 2>/dev/null || true
      _conch_ctrl_l_mode="classic"
    fi
  fi
}

_conch_readline_reanchor_down() {
  if _conch_is_docked; then
    builtin printf '\e[1T\e[999;1H\e[?25l' >/dev/tty 2>/dev/null || builtin printf '\e[1T\e[999;1H\e[?25l'
  fi
}

_conch_readline_clear_anchor() {
  if _conch_is_docked; then
    _CONCH_AT_RESTORED_ANCHOR=0
    _conch_restored_line_lens=""
    _CONCH_AT_INITIAL_ANCHOR=1
    builtin printf '\e[999;1H\e[?25l'
  else
    _CONCH_AT_RESTORED_ANCHOR=0
    _conch_restored_line_lens=""
    _CONCH_AT_INITIAL_ANCHOR=0
    if [[ "$PS1" == "$_conch_sentinel_prompt" ]]; then
      PS1="$_conch_saved_ps1"
      PS2="$_conch_saved_ps2"
    fi
    _conch_sync_ctrl_l_binding
    builtin printf '\e[H\e[2J\e[?25h'
  fi
}
_conch_sync_ctrl_l_binding

_conch_term_size() {
  local _sz="" _r="" _c=""
  _sz="$(command stty size 2>/dev/null)" || _sz="$(command stty size </dev/tty 2>/dev/null)" || _sz=""
  _r="${_sz%% *}"
  _c="${_sz##* }"
  case "$_r" in
    ''|*[!0-9]*) _r="${LINES:-0}" ;;
    *) if (( _r < 1 )); then _r="${LINES:-0}"; fi ;;
  esac
  case "$_r" in
    ''|*[!0-9]*) _r=0 ;;
    *) if (( _r < 1 )); then _r=0; fi ;;
  esac
  case "$_c" in
    ''|*[!0-9]*) _c="${COLUMNS:-80}" ;;
    *) if (( _c < 1 )); then _c="${COLUMNS:-80}"; fi ;;
  esac
  case "$_c" in
    ''|*[!0-9]*) _c=80 ;;
    *) if (( _c < 1 )); then _c=80; fi ;;
  esac
  _conch_term_rows_out="$_r"
  _conch_term_cols_out="$_c"
}

_conch_strip_ansi() {
  local _s="$1" _prefix _after _csi=$'\e['
  _conch_strip_ansi_out=""
  while [[ "$_s" == *"$_csi"* ]]; do
    _prefix="${_s%%"$_csi"*}"
    _conch_strip_ansi_out="${_conch_strip_ansi_out}${_prefix}"
    _after="${_s#*"$_csi"}"
    case "$_after" in
      *m*) _s="${_after#*m}" ;;
      *) _s="" ;;
    esac
  done
  _conch_strip_ansi_out="${_conch_strip_ansi_out}${_s}"
}

_conch_measure_line_lens() {
  local _rest="$1" _line _len _count=0 _lens="" _csi=$'\e['
  while :; do
    case "$_rest" in
      *$'\n'*)
        _line="${_rest%%$'\n'*}"
        _rest="${_rest#*$'\n'}"
        if [[ "$_line" == *"$_csi"* ]]; then
          _conch_strip_ansi "$_line"
          _len=${#_conch_strip_ansi_out}
        else
          _len=${#_line}
        fi
        _lens="${_lens}${_len} "
        _count=$(( _count + 1 ))
        if (( _count >= 512 )); then
          _conch_line_lens_out=""
          return
        fi
        ;;
      *)
        if [[ "$_rest" == *"$_csi"* ]]; then
          _conch_strip_ansi "$_rest"
          _len=${#_conch_strip_ansi_out}
        else
          _len=${#_rest}
        fi
        _lens="${_lens}${_len} "
        _count=$(( _count + 1 ))
        break
        ;;
    esac
  done
  if (( _count >= 512 )); then
    _conch_line_lens_out=""
  else
    _conch_line_lens_out="$_lens"
  fi
}

_conch_visual_rows_for_cols() {
  local _cols="$1" _rows=0 _len IFS=' '
  if (( _cols < 1 )); then
    _cols=80
  fi
  for _len in $_conch_restored_line_lens; do
    if (( _len > 0 )); then
      _rows=$(( _rows + ((_len - 1) / _cols) + 1 ))
    else
      _rows=$(( _rows + 1 ))
    fi
  done
  if (( _rows < 1 )); then
    _rows=1
  fi
  _conch_visual_rows_out=$_rows
}

_conch_reanchor_restored() {
  if (( ! _CONCH_AT_RESTORED_ANCHOR )); then
    return
  fi
  if [[ -z "${_conch_restored_line_lens:-}" ]]; then
    return
  fi
  if ! _conch_is_docked; then
    return
  fi
  _conch_term_size
  local _new_rows="$_conch_term_rows_out"
  local _new_cols="$_conch_term_cols_out"
  if (( _new_rows < 1 )); then
    return
  fi
  _conch_visual_rows_for_cols "$_new_cols"
  local _total_rows=$(( _conch_anchor_blank_above + _conch_visual_rows_out + 1 ))
  if (( _new_rows > _total_rows )); then
    local _gap=$(( _new_rows - _total_rows ))
    builtin printf '\e[%dT\e[999;1H' "$_gap"
    _conch_anchor_blank_above=$(( _conch_anchor_blank_above + _gap ))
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

# Ensures `_conch_precmd` is always the final entry in `PROMPT_COMMAND` (supporting both
# Bash 5.1+ arrays and scalar strings with trailing semicolons/newlines from direnv/Starship)
# while staying 100% syntax-valid on macOS /bin/bash 3.2.
_conch_ensure_prompt_command() {
  case "$(declare -p PROMPT_COMMAND 2>/dev/null)" in
    "declare -a "*)
      local _conch_new_pc=()
      local _conch_item=""
      for _conch_item in "${PROMPT_COMMAND[@]}"; do
        if [[ -n "$_conch_item" && "$_conch_item" != "_conch_precmd" ]]; then
          _conch_new_pc+=("$_conch_item")
        fi
      done
      _conch_new_pc+=("_conch_precmd")
      PROMPT_COMMAND=("${_conch_new_pc[@]}")
      return
      ;;
  esac

  local _pc="${PROMPT_COMMAND:-}"
  case "$_pc" in
    "_conch_precmd"|*"; _conch_precmd"|*";_conch_precmd"|*$'\n'"_conch_precmd")
      return
      ;;
  esac

  # Remove any earlier `_conch_precmd` occurrences so it does not run twice.
  _pc="${_pc//; _conch_precmd/}"
  _pc="${_pc//;_conch_precmd/}"
  _pc="${_pc//_conch_precmd; /}"
  _pc="${_pc//_conch_precmd;/}"
  _pc="${_pc//$'\n'_conch_precmd/}"
  _pc="${_pc//_conch_precmd$'\n'/}"
  if [[ "$_pc" == "_conch_precmd" ]]; then
    _pc=""
  fi

  # Trim leading/trailing whitespace, semicolons, and newlines so entries like `_direnv_hook;`
  # never produce `;;` syntax errors.
  while [[ "$_pc" == " "* || "$_pc" == $'\t'* || "$_pc" == ";"* || "$_pc" == $'\n'* || "$_pc" == $'\r'* ]]; do
    _pc="${_pc#?}"
  done
  while [[ "$_pc" == *" " || "$_pc" == *$'\t' || "$_pc" == *";" || "$_pc" == *$'\n' || "$_pc" == *$'\r' ]]; do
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
  _conch_sync_ctrl_l_binding

  local _conch_docked=1
  _conch_is_docked || _conch_docked=0

  if (( ! _conch_docked )); then
    if [[ "$PS1" == "$_conch_sentinel_prompt" ]]; then
      PS1="$_conch_saved_ps1"
      PS2="$_conch_saved_ps2"
    fi
    _CONCH_AT_INITIAL_ANCHOR=0
    _CONCH_AT_RESTORED_ANCHOR=0
    _conch_restored_line_lens=""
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
      if (( _CONCH_AT_RESTORED_ANCHOR )); then
        _conch_reanchor_restored
      fi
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
  if [[ "${_conch_in_debug_trap:-0}" == "1" || "${_conch_in_prompt_command:-0}" == "1" || "${_conch_in_winch:-0}" == "1" || "${_conch_command_active:-0}" == "1" ]]; then
    return
  fi

  local _conch_prev_arg="${1-}"
  local _conch_cmd="${BASH_COMMAND:-}"
  if [[ -z "$_conch_cmd" || "$_conch_cmd" == "_conch_precmd" || "$_conch_cmd" == "_conch_winch_trap" || "$_conch_cmd" == "_conch_readline_clear_anchor" || "$_conch_cmd" == "_conch_readline_reanchor_down" || "$_conch_cmd" == _conch_debug_trap* ]]; then
    return
  fi

  if [[ ${#PROMPT_COMMAND[@]} -gt 0 ]]; then
    local _conch_pc_entry=""
    for _conch_pc_entry in "${PROMPT_COMMAND[@]}"; do
      case ";${_conch_pc_entry};" in
        *";${_conch_cmd};"*|*" ${_conch_cmd};"*|*";${_conch_cmd} "*|*" ${_conch_cmd} "*|*$'\n'"${_conch_cmd}"$'\n'*|*$'\n'"${_conch_cmd};"*|*";${_conch_cmd}"$'\n'*)
          return
          ;;
      esac
    done
  fi

  _conch_command_active=1
  _conch_command_ran=1
  _CONCH_AT_RESTORED_ANCHOR=0
  _conch_restored_line_lens=""

  if ! _conch_is_docked; then
    _CONCH_AT_INITIAL_ANCHOR=0
    builtin printf '\e]133;C\a'
    if [[ -n "${_conch_orig_debug_trap:-}" ]]; then
      _conch_in_debug_trap=1
      : "$_conch_prev_arg"
      eval -- "$_conch_orig_debug_trap"
      _conch_in_debug_trap=0
    fi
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

  if [[ -n "${_conch_orig_debug_trap:-}" ]]; then
    _conch_in_debug_trap=1
    : "$_conch_prev_arg"
    eval -- "$_conch_orig_debug_trap"
    _conch_in_debug_trap=0
  fi
}

# Chain any existing WINCH and DEBUG traps safely (preserving bash-preexec / Atuin / Starship).
_conch_orig_winch_trap=""
_conch_orig_debug_trap=""
_conch_extract_trap_action() {
  _conch_extracted_trap=""
  eval "set -- $1"
  if [[ "${1:-}" == "trap" && "${2:-}" == "--" && $# -ge 4 ]]; then
    _conch_extracted_trap="$3"
  fi
}
_conch_existing_winch="$(trap -p WINCH 2>/dev/null)"
if [[ -n "$_conch_existing_winch" ]]; then
  _conch_extract_trap_action "$_conch_existing_winch"
  if [[ -n "$_conch_extracted_trap" && "$_conch_extracted_trap" != *"_conch_winch_trap"* ]]; then
    _conch_orig_winch_trap="$_conch_extracted_trap"
  fi
fi
_conch_existing_debug="$(trap -p DEBUG 2>/dev/null)"
if [[ -n "$_conch_existing_debug" ]]; then
  _conch_extract_trap_action "$_conch_existing_debug"
  if [[ -n "$_conch_extracted_trap" && "$_conch_extracted_trap" != *"_conch_debug_trap"* ]]; then
    _conch_orig_debug_trap="$_conch_extracted_trap"
  fi
fi
unset -f _conch_extract_trap_action
unset _conch_existing_winch _conch_existing_debug _conch_extracted_trap

_conch_winch_trap() {
  _conch_in_winch=1
  if [[ -n "${_conch_orig_winch_trap:-}" ]]; then
    eval -- "$_conch_orig_winch_trap"
  fi
  if ! _conch_is_docked; then
    _conch_in_winch=0
    return
  fi
  if (( _CONCH_AT_INITIAL_ANCHOR )); then
    builtin printf '\e[999;1H'
  elif (( _CONCH_AT_RESTORED_ANCHOR )); then
    _conch_reanchor_restored
  fi
  _conch_in_winch=0
}

_conch_ensure_prompt_command
trap '_conch_winch_trap' WINCH
trap '_conch_debug_trap "$_"' DEBUG

# Restore persisted ANSI scrollback BEFORE the first prompt / OSC 133;A fires.
if [[ -z "${CONCH_INITIAL_COMMAND:-}" && -n "${CONCH_RESTORE_SCROLLBACK_FILE:-}" && -f "$CONCH_RESTORE_SCROLLBACK_FILE" && ! -L "$CONCH_RESTORE_SCROLLBACK_FILE" && -r "$CONCH_RESTORE_SCROLLBACK_FILE" && "$CONCH_RESTORE_SCROLLBACK_FILE" == *.ansi ]]; then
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

# Run one-shot preset command once after profile load, preserving output above the dock.
if [[ -n "${CONCH_INITIAL_COMMAND:-}" ]]; then
  _conch_init_cmd="$CONCH_INITIAL_COMMAND"
  unset CONCH_INITIAL_COMMAND
  _CONCH_RAN_INITIAL_COMMAND=1
  _conch_did_initial_anchor=1
  _CONCH_AT_INITIAL_ANCHOR=0
  _conch_command_active=1
  _conch_command_ran=1
  _CONCH_AT_RESTORED_ANCHOR=0
  _conch_restored_line_lens=""

  if _conch_is_docked; then
    builtin printf '\e[2J\e[3J\e[999;1H\e[?25h'
  else
    builtin printf '\e[?25h'
  fi
  builtin printf '\e]133;C\a'
  eval -- "$_conch_init_cmd"
  _conch_init_rc=$?
  unset _conch_init_cmd

  _conch_command_ran=0
  _conch_command_active=0
  builtin printf '\e]133;D;%d\a' "$_conch_init_rc"
  unset _conch_init_rc
fi

_conch_command_active=0
# Keep `_conch_in_prompt_command=1` until the first `_conch_precmd` runs so
# trailing rcfile cleanup commands never fire `_conch_debug_trap` during startup.
