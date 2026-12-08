# Conch bundled zsh bootstrap (.zshrc)
# Restores the user's original ZDOTDIR immediately so .zshrc, .zlogin, and child processes never notice.

typeset -g _conch_integration_dir="${CONCH_SHELL_INTEGRATION_DIR:-}"
typeset -g _conch_ghostty_resources_dir="${GHOSTTY_RESOURCES_DIR:-${CONCH_GHOSTTY_RESOURCES_DIR:-}}"

if [[ -n "${CONCH_USER_ZDOTDIR:-}" ]]; then
  export ZDOTDIR="$CONCH_USER_ZDOTDIR"
else
  unset ZDOTDIR
fi
unset CONCH_USER_ZDOTDIR CONCH_SHELL_INTEGRATION_DIR CONCH_GHOSTTY_RESOURCES_DIR

if [[ -r "${ZDOTDIR:-$HOME}/.zshrc" ]]; then
  builtin source "${ZDOTDIR:-$HOME}/.zshrc"
fi

if [[ -n "$_conch_integration_dir" && -r "$_conch_integration_dir/conch-integration" ]]; then
  builtin source "$_conch_integration_dir/conch-integration"
fi
unset _conch_integration_dir _conch_ghostty_resources_dir
