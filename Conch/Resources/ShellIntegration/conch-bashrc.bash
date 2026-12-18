# Conch bundled bash bootstrap (.bashrc)
# Strictly compatible with macOS /bin/bash 3.2 and Homebrew Bash 5.x.
# Launched via `<bash> --rcfile <staged/.bashrc> -i` (never combined with `-l`,
# because Bash ignores `--rcfile` on login shells).

[[ $- == *i* && -t 1 ]] || return

_conch_integration_dir="${CONCH_SHELL_INTEGRATION_DIR:-}"
_conch_ghostty_resources_dir="${GHOSTTY_RESOURCES_DIR:-${CONCH_GHOSTTY_RESOURCES_DIR:-}}"
unset CONCH_SHELL_INTEGRATION_DIR CONCH_GHOSTTY_RESOURCES_DIR

# Emulate macOS login-shell profile loading cleanly without double-sourcing:
# /etc/profile -> first readable of ~/.bash_profile, ~/.bash_login, ~/.profile -> else ~/.bashrc.
if [[ -r /etc/profile ]]; then
  builtin source /etc/profile
fi

if [[ -r "$HOME/.bash_profile" ]]; then
  builtin source "$HOME/.bash_profile"
elif [[ -r "$HOME/.bash_login" ]]; then
  builtin source "$HOME/.bash_login"
elif [[ -r "$HOME/.profile" ]]; then
  builtin source "$HOME/.profile"
elif [[ -r "$HOME/.bashrc" ]]; then
  builtin source "$HOME/.bashrc"
fi

if [[ -n "$_conch_integration_dir" && -r "$_conch_integration_dir/conch-integration" ]]; then
  builtin source "$_conch_integration_dir/conch-integration"
fi
unset _conch_integration_dir _conch_ghostty_resources_dir
