#!/usr/bin/env sh

# shellcheck disable=SC1090,SC1091

#------------------------------------------------------------------------------#
# Tool initialization - these are heavier operations that may add startup time

#------------------------------------------------------------------------------#
# Java
if command -v java > /dev/null 2>&1; then
    JAVA_HOME="$(dirname "$(dirname "$(readlink "$(readlink "$(command -v java)")")")")"
    export JAVA_HOME
fi

#------------------------------------------------------------------------------#
# NVM
# Sourcing nvm.sh takes ~0.5s in bash and ~2.5s in zsh, so only put the
# default node on PATH here (node, npm, npx and `#!/usr/bin/env node`
# scripts work right away) and load nvm itself on the first `nvm` call.
export NVM_DIR="${HOME}/.config/nvm"

__nvm_load() {
    unset -f nvm __nvm_load
    . "$NVM_DIR/nvm.sh"
    [ -s "$NVM_DIR/bash_completion" ] && . "$NVM_DIR/bash_completion"
}

# Print the bin dir of the version the default alias points to, if exactly
# one installed version matches (e.g. "22.19" -> v22.19.0). Anything nvm
# has to resolve itself (lts/*, node, ambiguous matches) fails.
__nvm_default_bin() {
    [ -n "$ZSH_VERSION" ] && setopt localoptions nullglob
    local alias dir bin=""
    read -r alias <"$NVM_DIR/alias/default" 2>/dev/null || return 1
    alias="v${alias#v}"
    for dir in "$NVM_DIR"/versions/node/v*; do
        case "${dir##*/}" in
            "$alias" | "$alias".*)
                [ -n "$bin" ] && return 1
                bin="$dir/bin"
                ;;
        esac
    done
    [ -x "$bin/node" ] && echo "$bin"
}

if [ -s "$NVM_DIR/nvm.sh" ]
then
    unset -f nvm node npm npx 2>/dev/null
    if __nvm_bin="$(__nvm_default_bin)"
    then
        case ":${PATH}:" in
            *":${__nvm_bin}:"*) ;;
            *) export PATH="${__nvm_bin}:${PATH}" ;;
        esac
        export NVM_BIN="$__nvm_bin"
        export NVM_INC="${__nvm_bin%/bin}/include/node"
        nvm() { __nvm_load; nvm "$@"; }
    else
        __nvm_load
    fi
    unset __nvm_bin
fi
unset -f __nvm_default_bin

#------------------------------------------------------------------------------#
# SSH agent management
# If no SSH_AUTH_SOCK is set (and not overridden by workstation config),
# start or reuse an ssh-agent.
if [ -z "$SSH_AUTH_SOCK" ]; then
    __SSH_AGENT_ENV="${XDG_STATE_HOME:-$HOME/.local/state}/ssh/agent.env"
    if [ -f "$__SSH_AGENT_ENV" ]; then
        . "$__SSH_AGENT_ENV" > /dev/null
        # Check if the agent is still running
        if ! kill -0 "$SSH_AGENT_PID" 2>/dev/null; then
            unset SSH_AGENT_PID SSH_AUTH_SOCK
        fi
    fi

    if [ -z "$SSH_AUTH_SOCK" ]; then
        mkdir -p "$(dirname "$__SSH_AGENT_ENV")"
        eval "$(ssh-agent -s)" > /dev/null
        echo "export SSH_AUTH_SOCK=$SSH_AUTH_SOCK" > "$__SSH_AGENT_ENV"
        echo "export SSH_AGENT_PID=$SSH_AGENT_PID" >> "$__SSH_AGENT_ENV"
    fi
    unset __SSH_AGENT_ENV
fi
