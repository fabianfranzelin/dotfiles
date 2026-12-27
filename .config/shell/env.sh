#!/usr/bin/env sh

# shellcheck disable=SC1090,SC1091

#------------------------------------------------------------------------------#
# XDG Base Directories - use values already set by the rc file, or defaults
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"

#------------------------------------------------------------------------------#
# Shell library path
export __SHELL_LIB="${XDG_CONFIG_HOME}/shell"

#------------------------------------------------------------------------------#
# Personal defaults

export EDITOR="vim"
export VISUAL=$EDITOR

export LS_COLORS='rs=0:di=01;34:ln=01;36:mh=00:pi=40;33:so=01;35:do=01;35:bd=40;33;01:cd=40;33;01:or=40;31;01:mi=00:su=37;41:sg=30;43:ca=30;41:tw=30;42:ow=34;42:st=37;44:ex=01;32:*.tar=01;31:*.tgz=01;31:*.arc=01;31:*.arj=01;31:*.taz=01;31:*.lha=01;31:*.lz4=01;31:*.lzh=01;31:*.lzma=01;31:*.tlz=01;31:*.txz=01;31:*.tzo=01;31:*.t7z=01;31:*.zip=01;31:*.z=01;31:*.dz=01;31:*.gz=01;31:*.lrz=01;31:*.lz=01;31:*.lzo=01;31:*.xz=01;31:*.zst=01;31:*.tzst=01;31:*.bz2=01;31:*.bz=01;31:*.tbz=01;31:*.tbz2=01;31:*.tz=01;31:*.deb=01;31:*.rpm=01;31:*.jar=01;31:*.war=01;31:*.ear=01;31:*.sar=01;31:*.rar=01;31:*.alz=01;31:*.ace=01;31:*.zoo=01;31:*.cpio=01;31:*.7z=01;31:*.rz=01;31:*.cab=01;31:*.wim=01;31:*.swm=01;31:*.dwm=01;31:*.esd=01;31:*.jpg=01;35:*.jpeg=01;35:*.mjpg=01;35:*.mjpeg=01;35:*.gif=01;35:*.bmp=01;35:*.pbm=01;35:*.pgm=01;35:*.ppm=01;35:*.tga=01;35:*.xbm=01;35:*.xpm=01;35:*.tif=01;35:*.tiff=01;35:*.png=01;35:*.svg=01;35:*.svgz=01;35:*.mng=01;35:*.pcx=01;35:*.mov=01;35:*.mpg=01;35:*.mpeg=01;35:*.m2v=01;35:*.mkv=01;35:*.webm=01;35:*.webp=01;35:*.ogm=01;35:*.mp4=01;35:*.m4v=01;35:*.mp4v=01;35:*.vob=01;35:*.qt=01;35:*.nuv=01;35:*.wmv=01;35:*.asf=01;35:*.rm=01;35:*.rmvb=01;35:*.flc=01;35:*.avi=01;35:*.fli=01;35:*.flv=01;35:*.gl=01;35:*.dl=01;35:*.xcf=01;35:*.xwd=01;35:*.yuv=01;35:*.cgm=01;35:*.emf=01;35:*.ogv=01;35:*.ogx=01;35:*.aac=00;36:*.au=00;36:*.flac=00;36:*.m4a=00;36:*.mid=00;36:*.midi=00;36:*.mka=00;36:*.mp3=00;36:*.mpc=00;36:*.ogg=00;36:*.ra=00;36:*.wav=00;36:*.oga=00;36:*.opus=00;36:*.spx=00;36:*.xspf=00;36:'

# Make sure `ls` collates dotfiles first (for dired)
export LC_COLLATE="C"

#------------------------------------------------------------------------------#
# PATH
# Join colon-separated lists into $__dp_out, keeping the first occurrence of
# each entry and dropping empty ones (which would mean the current dir).
# Nested shells source this file again, so plain prepending would grow the
# lists with every level.
__dedup_path() {
    __dp_rest="$1:" __dp_out=""
    while [ -n "$__dp_rest" ]; do
        __dp_dir="${__dp_rest%%:*}"
        __dp_rest="${__dp_rest#*:}"
        [ -n "$__dp_dir" ] || continue
        case ":${__dp_out}:" in
            *":${__dp_dir}:"*) ;;
            *) __dp_out="${__dp_out:+${__dp_out}:}${__dp_dir}" ;;
        esac
    done
}

__dedup_path "${HOME}/.local/bin:${HOME}/.opencode/bin:${HOME}/.local/share/npm/bin:/usr/lib/ccache:/usr/sbin:${PATH}"
export PATH="$__dp_out"

# Add some default directories to LD_LIBRARY_PATH
__dedup_path "/usr/local/lib:${LD_LIBRARY_PATH}"
export LD_LIBRARY_PATH="$__dp_out"

unset -f __dedup_path
unset __dp_rest __dp_out __dp_dir

#------------------------------------------------------------------------------#
# History
[ ! -d "${XDG_CACHE_HOME}/shell" ] && mkdir -p "${XDG_CACHE_HOME}/shell"
HISTFILE="${XDG_CACHE_HOME}/shell/.history"
HISTSIZE=10000
HISTFILESIZE=10000

#------------------------------------------------------------------------------#
# Virtual environments for python
export WORKON_HOME="${HOME}/.virtualenvs"
export PIP_VIRTUALENV_BASE="${WORKON_HOME}"

#------------------------------------------------------------------------------#
# NPM
export NPM_CONFIG_USERCONFIG="${XDG_CONFIG_HOME}/npm/npmrc"

#------------------------------------------------------------------------------#
# R setup
export R_ENVIRON_USER="${XDG_CONFIG_HOME}/R/environ.sh"
export R_PROFILE_USER="${XDG_CONFIG_HOME}/R/profile.R"

#------------------------------------------------------------------------------#
# certificates path
export CERT_PATH="${HOME}/.local/share/certificates"

# Postgres debug port
export POSTGRES_PORT=2345

#------------------------------------------------------------------------------#
# pass
export PASSWORD_STORE_DIR="${XDG_DATA_HOME}/password-store"
export PASSWORD_STORE_DIR_RELATIVE
PASSWORD_STORE_DIR_RELATIVE="$(echo "${PASSWORD_STORE_DIR}" | sed "s|^${HOME}/||")"

#------------------------------------------------------------------------------#
# Bazel
export USE_BAZEL_VERSION="8.5.1"
