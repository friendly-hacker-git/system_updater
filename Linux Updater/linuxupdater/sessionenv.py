# Made with Open Code (AI) for the world
"""Desktop session environment for a root process (pkexec / sudo).

GTK opens its display connection the moment the Gtk module is imported.
pkexec strips the session environment (and sudo leaves a mix that cannot
reach the user's session bus), so a GUI started from the application
menu could never open a window: by the time gui.main() ran, GTK was
already dead. The session variables MUST therefore be restored BEFORE
anything imports Gtk - app.py calls adopt_desktop_session() before it
imports the gui module, which is exactly why THIS module must stay free
of every GTK import.

The display variables are rebuilt from the invoking account's runtime
directory (PKEXEC_UID / SUDO_USER). The desktop identification
variables (XDG_CURRENT_DESKTOP, KDE_FULL_SESSION, ...) are copied from
the user's session processes via /proc: xdg-open and friends need them
to pick the right way to open a folder or file.
"""

import os
import pwd

# Variables that identify the desktop session. They are copied from the
# user's session processes so helpers (xdg-open, kde-open, ...) find the
# right way to open a folder or file after a root start.
SESSION_VARS = (
    "XDG_CURRENT_DESKTOP",
    "XDG_SESSION_DESKTOP",
    "XDG_SESSION_TYPE",
    "KDE_FULL_SESSION",
    "KDE_SESSION_VERSION",
    "KDE_APPLICATIONS_AS_SCOPE",
    "XDG_DATA_DIRS",
)


def desktop_user():
    """The account the program was STARTED from (root itself -> None).

    The window usually runs as root (sudo / pkexec). Everything that
    touches the DESKTOP session - opening folders, launching programs -
    must happen as THIS user, never as root: Dolphin refuses to run
    under sudo, gvfs/xdg-open fail without the user's session bus and
    self-updating programs must not patch themselves as root."""
    if os.geteuid() != 0:
        return None
    hint = os.environ.get("PKEXEC_UID") or os.environ.get("SUDO_USER")
    if not hint:
        return None
    try:
        if hint.isdigit():
            record = pwd.getpwuid(int(hint))
        else:
            record = pwd.getpwnam(hint)
    except (KeyError, ValueError):
        return None
    if record.pw_uid == 0:
        return None
    return record.pw_name, record.pw_uid


def _parse_environ(data):
    """Splits a NUL separated /proc/<pid>/environ blob into a dict."""
    values = {}
    for item in data.split(b"\0"):
        if b"=" not in item:
            continue
        key, _, value = item.partition(b"=")
        if key and value:
            values[key.decode("utf-8", "replace")] = value.decode("utf-8", "replace")
    return values


def session_vars_from_proc(uid):
    """Reads the desktop identification variables from the user's session
    processes (plasmashell, gnome-shell, the session dbus-daemon, ...).

    /proc/<pid>/environ is only readable by root - which is exactly the
    situation this runs in (the GUI runs as root after pkexec/sudo).
    Returns {} when nothing could be read."""
    found = {}
    try:
        pids = os.listdir("/proc")
    except OSError:
        return found
    for pid in pids:
        if not pid.isdigit():
            continue
        base = os.path.join("/proc", pid)
        try:
            if os.stat(base).st_uid != uid:
                continue
            with open(os.path.join(base, "environ"), "rb") as handle:
                data = handle.read()
        except OSError:
            continue
        values = _parse_environ(data)
        for key in SESSION_VARS:
            if key not in found and values.get(key):
                found[key] = values[key]
        if "XDG_CURRENT_DESKTOP" in found and "KDE_FULL_SESSION" in found:
            break  # a complete KDE session environment was found
    return found


def adopt_desktop_session():
    """Gives the root process access to the desktop session it came from.

    pkexec strips the session environment (Wayland/GUI start = crash)
    and sudo leaves a mix that cannot reach the user's session bus
    (dbind/accessibility warnings, dead xdg-open). The session variables
    are rebuilt from the invoking account's runtime directory and
    session processes. MUST be called before anything imports Gtk (see
    the module docstring). Idempotent: existing variables are kept."""
    info = desktop_user()
    if not info:
        return
    _name, uid = info
    runtime = "/run/user/%d" % uid
    if not os.path.isdir(runtime):
        return
    os.environ.setdefault("XDG_RUNTIME_DIR", runtime)
    os.environ.setdefault(
        "DBUS_SESSION_BUS_ADDRESS", "unix:path=%s/bus" % runtime)
    if not os.environ.get("WAYLAND_DISPLAY") \
            and os.path.exists(os.path.join(runtime, "wayland-0")):
        os.environ["WAYLAND_DISPLAY"] = "wayland-0"
    if not os.environ.get("DISPLAY"):
        os.environ["DISPLAY"] = ":0"
    # Desktop identification (XDG_CURRENT_DESKTOP, KDE_FULL_SESSION,
    # ...): xdg-open needs it to open folders through the right helper.
    for key, value in session_vars_from_proc(uid).items():
        os.environ.setdefault(key, value)
