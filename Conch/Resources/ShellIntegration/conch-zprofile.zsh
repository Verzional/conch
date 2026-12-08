# Conch bundled zsh bootstrap (.zprofile)
# Sources the user's real .zprofile while preserving Conch's ZDOTDIR until .zshrc runs.

typeset -g _conch_boot_dir="${CONCH_SHELL_INTEGRATION_DIR:-${ZDOTDIR:-}}"
typeset -g _conch_saved_user_zdotdir="${CONCH_USER_ZDOTDIR:-}"

if [[ -n "$_conch_saved_user_zdotdir" ]]; then
  export ZDOTDIR="$_conch_saved_user_zdotdir"
else
  unset ZDOTDIR
fi

if [[ -r "${ZDOTDIR:-$HOME}/.zprofile" ]]; then
  builtin source "${ZDOTDIR:-$HOME}/.zprofile"
fi

if [[ -n "${ZDOTDIR:-}" && "$ZDOTDIR" != "$_conch_boot_dir" ]]; then
  export CONCH_USER_ZDOTDIR="$ZDOTDIR"
fi

if [[ -n "$_conch_boot_dir" ]]; then
  export ZDOTDIR="$_conch_boot_dir"
fi
unset _conch_boot_dir _conch_saved_user_zdotdir
