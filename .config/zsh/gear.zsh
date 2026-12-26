#!/usr/bin/env zsh

#------------------------------------------------------------------------------#
# autoloading own functions

fpath=(
    "${__SHELL_LIB}/func"
    "${fpath[@]}"
)

# Only zsh builtins here (no head/sed/ls subprocesses): this runs for
# every file on every shell start.
() {
    local file shebang meta
    for file in "${__SHELL_LIB}/func/"*(N-.); do
        shebang="" meta=""
        # Read shebang and the metadata line to determine shell compatibility
        { IFS= read -r shebang; IFS= read -r meta } <"$file" 2>/dev/null
        # Skip bash-only files (can't be autoloaded in zsh)
        case "$shebang" in
            *"/bash")
                # Unless explicitly marked as compatible with zsh
                case "$meta" in
                    *"# shell: zsh"*|*"# shell: all"*) ;;
                    *) continue ;;
                esac
                ;;
        esac
        # Skip files explicitly marked for bash only
        case "$meta" in
            *"# shell: bash"*) continue ;;
        esac
        autoload -Uz "${file}"
    done
}

#------------------------------------------------------------------------------#
# autoloading others
# NOTE: compinit is handled by oh-my-zsh, no need to call it again here.

autoload colors && colors

# bash auto completion compatibility
autoload -U bashcompinit
bashcompinit

# append to the history file, don't overwrite it
setopt append_history
# share history across terminals
setopt share_history
# immediately append to history file, not just when a term is killed
setopt inc_append_history
# do not save duplicated command
setopt hist_save_no_dups
# make history compatible with bash. This disables the znt-history
# widget, hence, I need to enable it manually once more
unsetopt extendedhistory

#------------------------------------------------------------------------------#
# keybindings

# man zshzle
# shows manual for bindkey

# zle -al
# shows all available cmds

# showkey -a
# shows keys when pressed

# default: emacs
bindkey -e

# load zsh history widget
autoload znt-history-widget
zle -N znt-history-widget
bindkey "^R" znt-history-widget

# Make zsh know about hosts already accessed by SSH
zstyle -e ':completion:*:(ssh|scp|sftp|rsh|rsync):hosts' hosts 'reply=(${=${${(f)"$(cat {/etc/ssh_,~/.ssh/known_}hosts(|2)(N) /dev/null)"}%%[# ]*}//,/ })'
