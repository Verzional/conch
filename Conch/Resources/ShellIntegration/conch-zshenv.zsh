# Conch bundled zsh bootstrap (.zshenv)
# Chains cleanly with Ghostty's bundled shell integration without touching $HOME.

if [[ ! -o interactive ]]; then
  if [[ -n "${CONCH_USER_ZDOTDIR:-}" ]]; then
    export ZDOTDIR="$CONCH_USER_ZDOTDIR"
  else
    unset ZDOTDIR
  fi
  unset CONCH_USER_ZDOTDIR CONCH_SHELL_INTEGRATION_DIR CONCH_GHOSTTY_RESOURCES_DIR CONCH_INITIAL_COMMAND
  if [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]]; then
    builtin source "${ZDOTDIR:-$HOME}/.zshenv"
  fi
  return
fi

typeset -g _conch_boot_dir="${CONCH_SHELL_INTEGRATION_DIR:-${ZDOTDIR:-}}"
typeset -g _conch_prev_user_zdotdir="${CONCH_USER_ZDOTDIR:-}"

if [[ -n "$_conch_prev_user_zdotdir" ]]; then
  export ZDOTDIR="$_conch_prev_user_zdotdir"
else
  unset ZDOTDIR
fi

if [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]]; then
  builtin source "${ZDOTDIR:-$HOME}/.zshenv"
fi

# Preserve any ZDOTDIR customized by the user's .zshenv so .zprofile/.zshrc/.zlogin find it.
if [[ -n "${ZDOTDIR:-}" && "$ZDOTDIR" != "$_conch_boot_dir" ]]; then
  export CONCH_USER_ZDOTDIR="$ZDOTDIR"
elif [[ -n "$_conch_prev_user_zdotdir" ]]; then
  export CONCH_USER_ZDOTDIR="$_conch_prev_user_zdotdir"
else
  unset CONCH_USER_ZDOTDIR
fi

if [[ -n "$_conch_boot_dir" ]]; then
  export ZDOTDIR="$_conch_boot_dir"
fi
unset _conch_boot_dir _conch_prev_user_zdotdir
