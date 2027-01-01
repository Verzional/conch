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

# When launching in docked mode, disable Powerlevel10k instant prompt during `.zshrc` load
# unless the user explicitly configured `POWERLEVEL9K_INSTANT_PROMPT`, so instant-prompt
# stdout capture never clashes with Conch's initial wipe or scrollback restore.
typeset -g _conch_forced_p10k_instant_prompt_off=0
if (( ! ${+POWERLEVEL9K_INSTANT_PROMPT} )); then
  typeset -g _conch_boot_mode=""
  if [[ -n "${CONCH_DOCKED_MODE_FILE:-}" && -r "$CONCH_DOCKED_MODE_FILE" ]]; then
    IFS= builtin read -r _conch_boot_mode < "$CONCH_DOCKED_MODE_FILE" 2>/dev/null
  fi
  [[ -n "$_conch_boot_mode" ]] || _conch_boot_mode="${CONCH_DOCKED_INPUT:-1}"
  if [[ "$_conch_boot_mode" != "0" ]]; then
    typeset -gx POWERLEVEL9K_INSTANT_PROMPT=off
    _conch_forced_p10k_instant_prompt_off=1
  fi
  unset _conch_boot_mode
fi

if [[ -r "${ZDOTDIR:-$HOME}/.zshrc" ]]; then
  builtin source "${ZDOTDIR:-$HOME}/.zshrc"
fi

if (( _conch_forced_p10k_instant_prompt_off )); then
  if [[ "${POWERLEVEL9K_INSTANT_PROMPT:-}" == "off" ]]; then
    unset POWERLEVEL9K_INSTANT_PROMPT
  fi
fi
unset _conch_forced_p10k_instant_prompt_off

if [[ -n "$_conch_integration_dir" && -r "$_conch_integration_dir/conch-integration" ]]; then
  builtin source "$_conch_integration_dir/conch-integration"
fi
unset _conch_integration_dir _conch_ghostty_resources_dir
