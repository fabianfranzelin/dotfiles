#!/bin/sh

# Set default keyboard layout to german and replace caps lock by
# control
~/.local/bin/set_keyboard_layout

# Display managers start gnome-keyring via PAM, startx (~/.xinitrc)
# does not. Start it only if it is not running yet. SSH is handled by
# gpg-agent / gcr-ssh-agent, so skip the deprecated ssh component.
if ! pgrep -u "$(id -u)" -x gnome-keyring-d >/dev/null 2>&1 \
        && command -v gnome-keyring-daemon >/dev/null 2>&1; then
    eval "$(gnome-keyring-daemon --start --components=pkcs11,secrets)"
    export GNOME_KEYRING_CONTROL
fi

# Ensure the desktop identity is qtile, not something inherited from the
# display manager or an earlier GNOME session.
export XDG_CURRENT_DESKTOP=qtile
export XDG_SESSION_DESKTOP=qtile
unset GNOME_DESKTOP_SESSION_ID GNOME_SHELL_SESSION_MODE

# DBus/systemd-activated services (e.g. xdg-desktop-portal) inherit the
# systemd user manager environment, so propagate the qtile identity there
# too. ~/.config/xdg-desktop-portal/qtile-portals.conf then routes the
# portals to the gtk backend.
#
# Do NOT stop the portal services here: ibus (started by Xsession.d before
# this file runs) already activates xdg-desktop-portal. Stopping that start
# job leaves dbus-daemon waiting for the activation until its 120s timeout,
# and every GTK4/libadwaita app (e.g. Ghostty) blocks on the portal until
# then. A portal started before this point uses the gtk backend anyway, and
# qtile-portals.conf never selects the GNOME backend.
if command -v systemctl >/dev/null 2>&1; then
    systemctl --user import-environment \
        XDG_CURRENT_DESKTOP XDG_SESSION_DESKTOP
    systemctl --user unset-environment \
        GNOME_DESKTOP_SESSION_ID GNOME_SHELL_SESSION_MODE
fi
if command -v dbus-update-activation-environment >/dev/null 2>&1; then
    dbus-update-activation-environment --systemd \
        XDG_CURRENT_DESKTOP XDG_SESSION_DESKTOP
fi

# Start Qtile (exec: the session ends when qtile exits)
exec ~/.local/bin/startqtile

# Start xcfe
# /usr/bin/startxfce4
