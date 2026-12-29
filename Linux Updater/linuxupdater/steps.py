# Made with Open Code (AI) for the world
"""Read, write, seed and validate the editable update steps script."""

import os
import subprocess

from . import config


def default_steps_path():
    candidates = [
        config.DEFAULT_STEPS_FILE,
        os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "defaults", "steps.sh"),
    ]
    for path in candidates:
        if os.path.isfile(path):
            return path
    return candidates[0]


def read_default():
    try:
        with open(default_steps_path(), "r", encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        return "#!/usr/bin/env bash\n# Default steps file not found.\n"


def ensure_steps(path=None):
    path = path or config.STEPS_FILE
    if not os.path.exists(path):
        config.write_text(path, read_default(), 0o755)
    try:
        os.chmod(path, 0o755)
    except OSError:
        pass
    return path


def read_steps(path=None):
    path = ensure_steps(path)
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return handle.read()
    except OSError:
        return ""


def write_steps(text, path=None):
    path = path or config.STEPS_FILE
    config.write_text(path, text, 0o755)
    return path


def reset_steps(path=None):
    path = path or config.STEPS_FILE
    return write_steps(read_default(), path)


def read_downloads(path=None):
    """Reads the DOWNLOADS=(Name|URL ...) section from the steps script.

    The manual downloads are no longer executed as a step DURING the run:
    the GUI downloads them at the very END of the update flow (after the
    self-updating programs), each batch confirmed by the user, and then
    offers to open the download folder. The DOWNLOADS section in the
    steps script stays the single place where the list is maintained.
    """
    text = read_steps(path)
    if not text:
        return []
    entries = []
    inside = False
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("DOWNLOADS=("):
            inside = True
            continue
        if not inside:
            continue
        if ")" in line and (line.endswith(")") or line == ")"):
            inside = False
            continue
        entry = line.strip('"\'').strip()
        if not entry or entry.startswith("#"):
            continue
        if "|" in entry:
            name, url = entry.split("|", 1)
            if name.strip() and url.strip():
                entries.append((name.strip(), url.strip()))
    return entries


def validate_steps(text=None, path=None):
    target = path or config.STEPS_FILE
    temp = None
    if text is not None:
        import tempfile
        fd, temp = tempfile.mkstemp(prefix="linuxupdater-steps-", suffix=".sh")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write(text)
            target = temp
        except OSError:
            return False, "Cannot write a temporary file for validation."
    try:
        result = subprocess.run(
            ["bash", "-n", target],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
    except OSError as exc:
        return False, "bash is required to validate the steps script: %s" % exc
    if temp:
        try:
            os.unlink(temp)
        except OSError:
            pass
    return result.returncode == 0, (result.stdout or "").strip()
