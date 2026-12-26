"""My Qtile configuration."""

import re
import socket
import subprocess
from pathlib import Path
from typing import Any

from libqtile import bar, hook, layout, widget  # type: ignore
from libqtile.config import Click, Drag, Group, Key, Match, Screen  # type: ignore
from libqtile.dgroups import simple_key_binder  # type: ignore
from libqtile.lazy import lazy  # type: ignore

mod = "mod4"
my_term = "terminator" if socket.gethostname() in ["pauline", "thinkpad"] else "ghostty"
# Wrapper from install_firefox strips proxy env vars; qtile's PATH lacks ~/.local/bin
_firefox_wrapper = Path("~/.local/bin/firefox").expanduser()
my_browser = str(_firefox_wrapper) if _firefox_wrapper.exists() else "firefox"
local_bin = Path.home() / ".local/bin"


def term_exec(*cmd: str) -> list[str]:
    """Build a command that runs ``cmd`` inside my terminal.

    Terminator's ``-e`` takes a single string, its ``-x`` takes the rest of
    the command line like ghostty's ``-e``.
    """
    return [my_term, "-x" if my_term == "terminator" else "-e", *cmd]


def rofi_power_menu(*args: str) -> list[str]:
    """Build a rofi command showing rofi-power-menu with ``args``."""
    modi = " ".join([f"p:{local_bin / 'rofi-power-menu'}", *args])
    return ["rofi", "-show", "p", "-modi", modi]


keys = [
    Key(
        [mod, "control"],
        "i",
        lazy.spawn(
            f"terminator -e \"bash -c '{str(Path('~/.local/bin/init').expanduser())} || bash'\""
        ),
        desc="Run init script in terminal",
    ),
    # A list of available commands that can be bound to keys can be found
    # at https://docs.qtile.org/en/latest/manual/config/lazy.html
    # Switch between windows
    Key([mod], "j", lazy.layout.left(), desc="Move focus to left"),
    Key([mod], "l", lazy.layout.right(), desc="Move focus to right"),
    Key([mod], "k", lazy.layout.down(), desc="Move focus down"),
    Key([mod], "i", lazy.layout.up(), desc="Move focus up"),
    Key(
        [mod],
        "o",
        lazy.layout.next(),
        desc="Navigate to next window in current stack pane",
    ),
    Key([mod], "n", lazy.layout.normalize(), desc="normalize window size ratios"),
    Key(
        [mod],
        "m",
        lazy.layout.maximize(),
        desc="toggle window between minimum and maximum sizes",
    ),
    Key([mod, "shift"], "f", lazy.window.toggle_floating(), desc="toggle floating"),
    Key([mod], "f", lazy.window.toggle_fullscreen(), desc="toggle fullscreen"),
    Key([mod], "Tab", lazy.group.next_window()),
    Key([mod, "shift"], "Tab", lazy.group.prev_window()),
    # Move windows between left/right columns or move up/down in current stack.
    # Moving out of range in Columns layout will create new column.
    Key(
        [mod, "shift"], "j", lazy.layout.shuffle_left(), desc="Move window to the left"
    ),
    Key(
        [mod, "shift"],
        "l",
        lazy.layout.shuffle_right(),
        desc="Move window to the right",
    ),
    Key([mod, "shift"], "k", lazy.layout.shuffle_down(), desc="Move window down"),
    Key([mod, "shift"], "i", lazy.layout.shuffle_up(), desc="Move window up"),
    # Move around workspaces
    Key(
        [mod, "control"],
        "l",
        lazy.screen.next_group(skip_empty=False),
        desc="Navigate to next group",
    ),
    Key(
        [mod, "control"],
        "j",
        lazy.screen.prev_group(skip_empty=False),
        desc="Navigate to previous group",
    ),
    Key(
        [mod, "control"],
        "o",
        lazy.next_screen(),
        desc="Navigate to next screen",
    ),
    # Toggle between split and unsplit sides of stack.
    # Split = all windows displayed
    # Unsplit = 1 window displayed, like Max layout, but still with
    # multiple stack panes
    Key(
        [mod, "control"],
        "Return",
        lazy.layout.toggle_split(),
        desc="Toggle between split and unsplit sides of stack",
    ),
    # Toggle between different layouts as defined below
    Key([mod, "control"], "Tab", lazy.next_layout(), desc="Toggle between layouts"),
    Key([mod], "w", lazy.window.kill(), desc="Kill focused window"),
    # Lock screen
    Key(
        [mod, "shift"],
        "x",
        lazy.spawn(
            [
                str(local_bin / "betterlockscreen"),
                "-l",
                "dimblur",
                "-u",
                str(
                    Path.home()
                    / ".local/share/backgrounds/pexels-eberhardgross-12365567.jpg"
                ),
            ]
        ),
        desc="Lock screen and update wallpaper",
    ),
    Key(
        [mod],
        "x",
        lazy.spawn([str(local_bin / "betterlockscreen"), "-l", "dimblur"]),
        desc="Lock screen",
    ),
    # --------------------------------------------------------
    # Personal key bindings
    Key(
        [mod, "shift"], "e", lazy.spawn("emacsclient -c -a emacs"), desc="Launch Emacs"
    ),
    Key([mod, "shift"], "d", lazy.spawn("emacs --daemon"), desc="Launch Emacs server"),
    Key([mod, "shift"], "Return", lazy.spawn(my_term), desc="Launch my terminal"),
    Key([mod, "shift"], "b", lazy.spawn(my_browser), desc="Launch my browser"),
    Key([mod, "shift"], "r", lazy.reload_config(), desc="Restart Qtile"),
    Key(
        [mod, "shift"],
        "q",
        lazy.spawn(rofi_power_menu("--choices=logout")),
        desc="Log out of Qtile (with confirmation)",
    ),
    Key([mod], "r", lazy.spawn("rofi -show run"), desc="Run Rofi"),
    Key([mod], "a", lazy.spawn(str(local_bin / "rofi-main"))),
    Key([mod], "s", lazy.spawn(rofi_power_menu()), desc="Power menu"),
    # Brightness
    Key([], "XF86MonBrightnessDown", lazy.spawn("brightnessctl set 10%-")),
    Key([], "XF86MonBrightnessUp", lazy.spawn("brightnessctl set +10%")),
    # Screenshot
    Key([mod], "p", lazy.spawn("flameshot gui"), desc="Screenshot with Flameshot"),
    # Monitor hotplug: re-run autorandr to re-detect displays
    Key(
        [mod, "shift"],
        "m",
        lazy.spawn("autorandr --change --default default"),
        desc="Re-detect monitors via autorandr",
    ),
    # Audio
    Key([], "XF86AudioMute", lazy.spawn("pactl set-sink-mute @DEFAULT_SINK@ toggle")),
    Key(
        [],
        "XF86AudioLowerVolume",
        lazy.spawn("pactl set-sink-volume @DEFAULT_SINK@ -5%"),
    ),
    Key(
        [],
        "XF86AudioRaiseVolume",
        lazy.spawn("pactl set-sink-volume @DEFAULT_SINK@ +5%"),
    ),
]

# --------------------------------------------------------

layout_theme = {
    "border_width": 1,
    "margin": 5,
    "border_focus": "#c792ea",  # doom-palenight magenta
    "border_normal": "#292D3E",  # doom-palenight dark-grey
}

layouts = [
    layout.MonadTall(name="\uf0db", **layout_theme),
    layout.Columns(name="\uf009", **layout_theme),
    layout.Max(name="\uf2d0", **layout_theme),
    layout.Floating(name="\uf24d", **layout_theme),
    layout.Matrix(name="\uf00a", **layout_theme),
]

# --------------------------------------------------------

groups = [
    Group("Dev"),
    Group("Com"),
    Group(
        "Remote",
        matches=[Match(title=re.compile(r"^(FE\-V\-013VV_S|Citrix Workspace)$"))],
    ),
    Group("Other"),
]

# MOD4 + [1-9, 0]: switch to group by position
# MOD4 + shift + [1-9, 0]: move active window to group
# MOD4 + control + [1-9, 0]: swap current group with group
# https://docs.qtile.org/en/stable/manual/config/groups.html
dgroups_key_binder = simple_key_binder(mod)

# --------------------------------------------------------

# Based on the Emacs Doom Palenight theme
# https://github.com/doomemacs/themes/blob/master/themes/doom-palenight-theme.el
my_colors = {
    "bg": "#282c34",
    "fg": "#EEFFFF",
    "dark-grey": "#292D3E",
    "grey": "#676E95",
    "red": "#ff5370",
    "orange": "#f78c6c",
    "green": "#c3e88d",
    "teal": "#44b9b1",
    "yellow": "#ffcb6b",
    "blue": "#82aaff",
    "dark-blue": "#2257A0",
    "magenta": "#c792ea",
    "violet": "#a9a1e1",
    "cyan": "#89DDFF",
    "dark-cyan": "#5699AF",
}

widget_defaults = {
    "font": "JetBrainsMono Nerd Font",
    "fontsize": 14,
    "padding": 4,
    "background": my_colors["bg"],
    "foreground": my_colors["fg"],
}
extension_defaults = widget_defaults.copy()


def _poll_cmd(cmd: list[str], fallback: str = "n/a") -> str:
    """Return the stripped output of ``cmd`` or ``fallback`` if it fails."""
    try:
        return subprocess.check_output(cmd, text=True, timeout=3).strip()
    except (OSError, subprocess.SubprocessError):
        return fallback


def _bluetooth_status() -> str:
    connected = _poll_cmd(["bluetoothctl", "devices", "Connected"], fallback="")
    return f"\uf293 {len(connected.splitlines())}"


def _sep() -> Any:
    return widget.Sep(linewidth=1, padding=10, foreground=my_colors["grey"])


def _icon(glyph: str, color: str) -> Any:
    return widget.TextBox(glyph, foreground=my_colors[color], padding=6)


def _has_backlight() -> bool:
    backlight_dir = Path("/sys/class/backlight")
    return backlight_dir.is_dir() and any(backlight_dir.iterdir())


def _has_battery() -> bool:
    return any(Path("/sys/class/power_supply").glob("BAT*"))


def init_widgets_list(hide_sys_tray: bool = False) -> list[Any]:
    """Create my widgets for the top toolbar.

    :returns: List of widgets
    """
    widgets_list = [
        widget.GroupBox(
            margin_y=3,
            margin_x=4,
            padding_y=5,
            padding_x=5,
            borderwidth=3,
            active=my_colors["fg"],
            inactive=my_colors["grey"],
            highlight_method="block",
            highlight_color=my_colors["dark-grey"],
            block_highlight_text_color=my_colors["dark-grey"],
            this_current_screen_border=my_colors["blue"],
            this_screen_border=my_colors["dark-blue"],
            other_current_screen_border=my_colors["magenta"],
            urgent_border=my_colors["red"],
            rounded=False,
        ),
        _sep(),
        widget.CurrentLayout(
            foreground=my_colors["cyan"],
            padding=8,
        ),
        _sep(),
        widget.WindowCount(
            fmt="\uf2d2 {}",
            foreground=my_colors["violet"],
            show_zero=True,
        ),
        _sep(),
        widget.WindowName(
            foreground=my_colors["fg"],
            padding=10,
            max_chars=100,
        ),
    ]
    # Only one systray can exist across all bars
    if not hide_sys_tray:
        widgets_list += [
            widget.Systray(padding=8),
            widget.Spacer(length=10),
        ]
    widgets_list += [
        _sep(),
        _icon("\uf023", "teal"),
        widget.GenPollText(
            func=lambda: _poll_cmd([str(local_bin / "vpn-status")]),
            update_interval=5,
            foreground=my_colors["teal"],
            padding=4,
        ),
        _sep(),
        widget.GenPollText(
            func=_bluetooth_status,
            update_interval=5,
            foreground=my_colors["blue"],
            padding=4,
            mouse_callbacks={"Button1": lazy.spawn("blueman-manager")},
        ),
        _sep(),
        _icon("\uf028", "green"),
        widget.PulseVolume(foreground=my_colors["green"], padding=4),
    ]
    if _has_backlight():
        widgets_list += [
            _sep(),
            widget.Backlight(
                change_command="brightnessctl set {0}%",
                update_interval=1,
                fmt="💡 {}",
                foreground=my_colors["yellow"],
                padding=4,
            ),
        ]
    if _has_battery():
        widgets_list += [
            _sep(),
            _icon("\uf244", "teal"),
            widget.Battery(
                foreground=my_colors["teal"],
                format="{percent:2.0%} {hour:d}:{min:02d}",
                low_foreground=my_colors["red"],
                low_percentage=0.15,
                padding=4,
            ),
        ]
    widgets_list += [
        _sep(),
        _icon("\uf2db", "orange"),
        widget.CPU(
            foreground=my_colors["orange"],
            format="{load_percent}%",
            mouse_callbacks={"Button1": lazy.spawn(term_exec("htop"))},
            padding=4,
        ),
        _sep(),
        _icon("\uf085", "magenta"),
        widget.Memory(
            foreground=my_colors["magenta"],
            format="{MemUsed:.1f}{mm}/{MemTotal:.1f}{mm}",
            measure_mem="G",
            padding=4,
        ),
        _sep(),
        _icon("\uf073", "blue"),
        widget.Clock(
            foreground=my_colors["blue"],
            format="%a %b %d  %H:%M",
            padding=4,
            mouse_callbacks={"Button1": lazy.spawn("gsimplecal")},
        ),
        widget.Spacer(length=4),
    ]
    return widgets_list


def init_screen(hide_sys_tray: bool) -> Screen:
    """Create a screen with my top bar."""
    return Screen(
        top=bar.Bar(
            widgets=init_widgets_list(hide_sys_tray=hide_sys_tray),
            opacity=0.95,
            size=24,
            margin=[4, 8, 0, 8],
        )
    )


# Qtile ignores screens without a connected monitor, so define enough for any
# setup.
screens = [init_screen(hide_sys_tray=index > 0) for index in range(4)]


# Drag floating layouts.
mouse = [
    Drag(
        [mod],
        "Button1",
        lazy.window.set_position_floating(),
        start=lazy.window.get_position(),
    ),
    Drag(
        [mod], "Button3", lazy.window.set_size_floating(), start=lazy.window.get_size()
    ),
    Click([mod], "Button2", lazy.window.bring_to_front()),
]

dgroups_app_rules: list[Any] = []
follow_mouse_focus = False
bring_front_click = False
cursor_warp = False
floating_layout = layout.Floating(
    float_rules=[
        # Run the utility of `xprop` to see the wm class and name of
        # an X client.
        *layout.Floating.default_float_rules,
        Match(wm_class="confirmreset"),  # gitk
        Match(wm_class="makebranch"),  # gitk
        Match(wm_class="maketag"),  # gitk
        Match(wm_class="ssh-askpass"),  # ssh-askpass
        Match(wm_class="evolution-alarm-notify"),  # evolution notifier
        Match(wm_class="Evolution-alarm-notify"),  # evolution notifier
        Match(title="branchdialog"),  # gitk
        Match(title="pinentry"),  # GPG key password entry
        Match(wm_class="r_x11"),  # plots with R
        Match(wm_class="pinentry-gtk-2"),
        Match(wm_class="Matplotlib"),  # plots with Python
        Match(wm_class="file_progress"),
        Match(title="Execute File"),
        Match(title="Open"),
        Match(title="Confirm File Replacing"),
        Match(title="about"),
    ]
)
auto_fullscreen = True
focus_on_window_activation = "smart"
reconfigure_screens = True

# If things like steam games want to auto-minimize themselves when losing
# focus, should we respect this or not?
auto_minimize = True


@hook.subscribe.startup_once  # type: ignore
def startup() -> None:
    """Execute some applications at startup of qtile."""
    subprocess.Popen([Path("~/.config/qtile/startup.sh").expanduser()])  # noqa: SIM115


# When using the Wayland backend, this can be used to configure input devices.
wl_input_rules = None
