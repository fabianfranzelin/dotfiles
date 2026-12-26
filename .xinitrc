#!/bin/sh

# Used by startx. Everything session related lives in ~/.xsession so
# that startx and the display manager (custom.desktop -> Xsession)
# share one setup.
#
# Note: do not source /etc/X11/Xsession here. It ends with
# `exec $STARTUP`, so nothing after it would ever run.
exec "${HOME}/.xsession"
