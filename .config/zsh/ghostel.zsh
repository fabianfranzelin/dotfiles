#!/usr/bin/env zsh

# Ghostel injects its own shell integration (directory tracking, prompt
# marks and ghostel_cmd).  Point the Emacs helpers of vterm.zsh to
# ghostel_cmd; the functions must be listed in `ghostel-eval-cmds'.
# A plain `clear' already erases the scrollback in ghostel.
if [[ "${${INSIDE_EMACS-}%%,*}" = 'ghostel' ]] && (( $+functions[ghostel_cmd] )); then
    find_file() {
        ghostel_cmd find-file "$(realpath "${@:-.}")"
    }

    say() {
        ghostel_cmd message "%s" "$*"
    }
fi
