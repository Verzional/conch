# Conch native input-bar shell integration for fish.
# Loaded via `$XDG_DATA_DIRS/fish/vendor_conf.d/conch-integration.fish`.
# - Strips `$CONCH_FISH_XDG_DIR` from `XDG_DATA_DIRS` immediately (even in non-interactive shells)
# - Defers prompt wrapping, scrollback restore, and `CONCH_INITIAL_COMMAND` to the first
#   `fish_prompt` event so `~/.config/fish/config.fish` (PATH, Starship, Tide, etc.) loads first
# - Emits OSC 7 (percent-encoded PWD) and OSC 133 A/B/C/D across prompt/preexec/postexec
# - Live docked/classic switching via zero-fork read of `$CONCH_DOCKED_MODE_FILE`

if set -q CONCH_FISH_XDG_DIR
    set -l _conch_xdg_remove "$CONCH_FISH_XDG_DIR"
    set -e CONCH_FISH_XDG_DIR
    if set -q XDG_DATA_DIRS
        set -l _conch_filtered
        for _conch_dir in $XDG_DATA_DIRS
            if test "$_conch_dir" != "$_conch_xdg_remove"
                set -a _conch_filtered "$_conch_dir"
            end
        end
        if test (count $_conch_filtered) -gt 0
            set -gx XDG_DATA_DIRS $_conch_filtered
        else
            set -e XDG_DATA_DIRS
        end
    end
end

status is-interactive; or return

if set -q _conch_integration_loaded
    return
end
set -g _conch_integration_loaded 1

set -g _conch_initialized 0
set -g _conch_did_initial_anchor 0
set -g _CONCH_AT_INITIAL_ANCHOR 0
set -g _CONCH_RAN_INITIAL_COMMAND 0

# Suppress default startup greeting when docked or launching a one-shot initial command.
function _conch_is_docked
    set -l _conch_mode ""
    if set -q CONCH_DOCKED_MODE_FILE; and test -r "$CONCH_DOCKED_MODE_FILE"
        read -l _conch_mode < "$CONCH_DOCKED_MODE_FILE" 2>/dev/null
    end
    if test -z "$_conch_mode"
        if set -q CONCH_DOCKED_INPUT
            set _conch_mode "$CONCH_DOCKED_INPUT"
        else
            set _conch_mode 1
        end
    end
    test "$_conch_mode" != "0"
end

if _conch_is_docked; or begin; set -q CONCH_INITIAL_COMMAND; and test -n "$CONCH_INITIAL_COMMAND"; end
    set -g fish_greeting ""
end

function clear --wraps clear
    command clear $argv
    if _conch_is_docked
        set -g _CONCH_AT_INITIAL_ANCHOR 1
        printf '\e[999;1H'
    end
end

function _conch_winch --on-signal WINCH
    if test "$_CONCH_AT_INITIAL_ANCHOR" = "1"; and _conch_is_docked
        printf '\e[999;1H'
    end
end

function _conch_wrap_prompts
    if functions -q fish_prompt
        if not string match -q '*_conch_prompt_wrapper*' -- (functions fish_prompt)
            functions --erase _conch_orig_fish_prompt
            functions --copy fish_prompt _conch_orig_fish_prompt
            function fish_prompt
                # _conch_prompt_wrapper
                if _conch_is_docked
                    printf '\e]133;B\a'
                else
                    _conch_orig_fish_prompt
                end
            end
        end
    end

    if functions -q fish_right_prompt
        if not string match -q '*_conch_right_prompt_wrapper*' -- (functions fish_right_prompt)
            functions --erase _conch_orig_fish_right_prompt
            functions --copy fish_right_prompt _conch_orig_fish_right_prompt
            function fish_right_prompt
                # _conch_right_prompt_wrapper
                if not _conch_is_docked
                    _conch_orig_fish_right_prompt
                end
            end
        end
    end
end

function _conch_precmd --on-event fish_prompt
    set -l _conch_last_status $status

    # One-shot initialization AFTER `~/.config/fish/config.fish` has configured PATH & themes.
    if test "$_conch_initialized" != "1"
        set -g _conch_initialized 1

        if not set -q CONCH_INITIAL_COMMAND; or test -z "$CONCH_INITIAL_COMMAND"
            if set -q CONCH_RESTORE_SCROLLBACK_FILE; and test -n "$CONCH_RESTORE_SCROLLBACK_FILE"; and test -f "$CONCH_RESTORE_SCROLLBACK_FILE"; and not test -L "$CONCH_RESTORE_SCROLLBACK_FILE"; and test -r "$CONCH_RESTORE_SCROLLBACK_FILE"; and string match -q '*.ansi' -- "$CONCH_RESTORE_SCROLLBACK_FILE"
                set -g _conch_did_initial_anchor 1
                set -g _CONCH_AT_INITIAL_ANCHOR 0
                printf '\e[2J\e[3J\e[999;1H'
                command cat -- "$CONCH_RESTORE_SCROLLBACK_FILE"
                if _conch_is_docked
                    printf '\e[0m\n\e[?25l'
                else
                    printf '\e[0m\n\e[?25h'
                end
                command rm -f -- "$CONCH_RESTORE_SCROLLBACK_FILE" 2>/dev/null
                set -e CONCH_RESTORE_SCROLLBACK_FILE
            end
        else
            set -l _conch_init_cmd "$CONCH_INITIAL_COMMAND"
            set -e CONCH_INITIAL_COMMAND
            set -g _CONCH_RAN_INITIAL_COMMAND 1
            set -g _conch_did_initial_anchor 1
            set -g _CONCH_AT_INITIAL_ANCHOR 0
            printf '\e[?25h\e]133;C\a'
            eval -- "$_conch_init_cmd"
            set -l _conch_init_rc $status
            printf '\e]133;D;%d\a' $_conch_init_rc
        end
    end

    _conch_wrap_prompts

    if not _conch_is_docked
        set -g _CONCH_AT_INITIAL_ANCHOR 0
        set -g _conch_did_initial_anchor 1
        printf '\e[?25h'
    else if test "$_conch_did_initial_anchor" != "1"
        set -g _conch_did_initial_anchor 1
        if test "$_CONCH_RAN_INITIAL_COMMAND" = "1"
            set -g _CONCH_AT_INITIAL_ANCHOR 0
            printf '\e[?25l'
        else
            set -g _CONCH_AT_INITIAL_ANCHOR 1
            printf '\e[2J\e[3J\e[999;1H\e[?25l'
        end
    else
        printf '\e[?25l'
    end

    printf '\e]133;A\a'
    set -l _conch_encoded_pwd (string escape --style=url -- "$PWD" | string replace -a '%2F' '/')
    printf '\e]7;file://%s%s\a' "$hostname" "$_conch_encoded_pwd"
end

function _conch_preexec --on-event fish_preexec
    set -l _conch_cmd "$argv[1]"

    if not _conch_is_docked
        set -g _CONCH_AT_INITIAL_ANCHOR 0
        printf '\e]133;C\a'
        return
    end

    set -l _conch_cols $COLUMNS
    if test -z "$_conch_cols"; or test "$_conch_cols" -lt 1
        set _conch_cols 80
    end

    set -l _conch_rows 0
    for _conch_line in (string split \n -- "$_conch_cmd")
        set -l _conch_len (string length -- "$_conch_line")
        if test "$_conch_len" -gt 0
            set _conch_rows (math "$_conch_rows + floor(($_conch_len - 1) / $_conch_cols) + 1")
        else
            set _conch_rows (math "$_conch_rows + 1")
        end
    end
    if test "$_conch_rows" -lt 1
        set _conch_rows 1
    end

    set -l _conch_i 0
    while test "$_conch_i" -lt "$_conch_rows"
        printf '\e[1A\r\e[2K'
        set _conch_i (math "$_conch_i + 1")
    end

    if test "$_CONCH_AT_INITIAL_ANCHOR" = "1"
        set -g _CONCH_AT_INITIAL_ANCHOR 0
        printf '\e[999;1H'
    else
        printf '\n'
    end

    printf '\e[2m❯\e[0m \e[1m%s\e[0m\n\e[?25h' "$_conch_cmd"
    printf '\e]133;C\a'
end

function _conch_postexec --on-event fish_postexec
    printf '\e]133;D;%d\a' $status
end
