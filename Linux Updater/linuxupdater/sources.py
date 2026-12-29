# Made with Open Code (AI) for the world
# ============================================================================
# Linux Updater - software sources (where does the installed software come from?)
# ============================================================================
# Collects the installed software grouped by its source:
#   - system software (apt / dnf / pacman - the online repositories)
#   - Flatpak apps
#   - Snap apps
#   - AppImages
#   - other sources (foreign packages like AUR builds, pip/pipx user
#     packages - everything that does not come from the system repos)
#
# Every command is optional: when a tool is missing, its list simply stays
# empty. The functions never raise - the GUI must always open.
# ============================================================================

import os
import subprocess


def _run(cmd, timeout=30):
    """Runs a command and returns its output lines. Never raises."""
    try:
        out = subprocess.run(
            cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=timeout, check=False,
        )
    except Exception:
        return []
    text = out.stdout.decode("utf-8", "replace")
    return [line.rstrip() for line in text.splitlines() if line.strip()]


def _have(cmd):
    """Is the program available?"""
    for path in os.environ.get("PATH", "").split(os.pathsep):
        if path and os.path.isfile(os.path.join(path, cmd)):
            return True
    return False


def system_packages():
    """Packages from the online repositories of the system package manager."""
    lines = []
    if _have("apt"):
        # apt list --installed shows every installed package (name, version,
        # origin); packages installed from a downloaded .deb file appear in
        # the "other sources" list instead.
        for line in _run(["apt", "list", "--installed"], timeout=120):
            if "/" not in line:
                continue
            name = line.split("/", 1)[0]
            rest = line.rsplit("]", 1)[-1].strip()
            lines.append("%s | %s" % (name, rest))
    elif _have("dnf"):
        for line in _run(["dnf", "repoquery", "--installed",
                          "--qf", "%{name} | %{version}"], timeout=120):
            lines.append(line)
    elif _have("pacman"):
        # pacman -Q lists only repository packages; foreign packages
        # (AUR / manually installed) come from pacman -Qm (other sources).
        for line in _run(["pacman", "-Q"], timeout=120):
            lines.append(line.replace(" ", " | "))
    return lines


def flatpak_apps():
    """Apps installed as Flatpaks (application, version, origin)."""
    if not _have("flatpak"):
        return []
    return _run(["flatpak", "list", "--app",
                 "--columns=application,version,origin"], timeout=60)


def snap_apps():
    """Apps installed as Snaps."""
    if not _have("snap"):
        return []
    lines = _run(["snap", "list"], timeout=60)
    return lines[1:] if lines else []


def appimages():
    """AppImage files in the usual locations (same paths as the update step)."""
    results = []
    for base in ("/opt", "/usr/local/bin", os.path.expanduser("~")):
        for root, _dirs, files in os.walk(base):
            # do not descend into the tool folder of Linux Updater itself
            if root.startswith("/opt/linuxupdater/tools"):
                continue
            for name in files:
                if name.lower().endswith(".appimage"):
                    path = os.path.join(root, name)
                    try:
                        size = os.path.getsize(path) // 1024
                        results.append("%s | %d KB" % (path, size))
                    except OSError:
                        results.append(path)
    return sorted(results)


def other_sources():
    """Everything that does NOT come from the system repositories:
    foreign packages (pacman -Qm, i.e. AUR or local builds) and
    Python packages installed by the user (pipx / pip --user)."""
    lines = []

    if _have("pacman"):
        for line in _run(["pacman", "-Qm"], timeout=60):
            lines.append("package (foreign) | " + line.replace(" ", " | "))

    if _have("pipx"):
        for line in _run(["pipx", "list", "--short"], timeout=60):
            lines.append("pipx | " + line)

    pip = "pip3" if _have("pip3") else ("pip" if _have("pip") else None)
    if pip:
        for line in _run([pip, "list", "--user", "--format=freeze"], timeout=60):
            lines.append("pip (user) | " + line.replace("==", " | "))

    return lines


def collect():
    """Gathers all five lists at once. Returns a dict of lists."""
    return {
        "system": system_packages(),
        "flatpak": flatpak_apps(),
        "snap": snap_apps(),
        "appimage": appimages(),
        "other": other_sources(),
    }
