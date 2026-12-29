# Made with Open Code (AI) for the world
"""Configuration and paths for Linux Updater."""

import json
import os
import tempfile

APP_NAME = "Linux Updater"
APP_COMMAND = "linuxupdater"
APP_VERSION = "1.1.3"
APP_TAGLINE = "One update run for system packages, Flatpak, Snap, OpenCode and AppImages"
LICENSE_NAME = "CC0 1.0 Universal"
BRANDING = "Made with Open Code (AI) for the world"
AUTHOR = "Open Code (AI) with @FriendlyHacker"


def _env(name, default):
    value = os.environ.get(name)
    return default if value is None or value == "" else value


def _env_int(name, default):
    try:
        return int(_env(name, str(default)))
    except ValueError:
        return default


ETC = _env("LINUXUPDATER_ETC", "/etc/linuxupdater")
VAR = _env("LINUXUPDATER_VAR", "/var/lib/linuxupdater")
LOG_DIR = _env("LINUXUPDATER_LOG", "/var/log/linuxupdater")
TOOLS_DIR = _env("LINUXUPDATER_TOOLS", "/opt/linuxupdater/tools")
SYSTEMD_DIR = _env("LINUXUPDATER_SYSTEMD", "/etc/systemd/system")
CONFIG_FILE = os.path.join(ETC, "config.json")
STEPS_FILE = os.path.join(ETC, "steps.sh")
DEFAULT_STEPS_FILE = _env("LINUXUPDATER_DEFAULT_STEPS", "/usr/share/linuxupdater/defaults/steps.sh")
AUTOSTART_UNIT = os.path.join(SYSTEMD_DIR, "linuxupdater-autostart.service")
SCHEDULE_TIMER = os.path.join(SYSTEMD_DIR, "linuxupdater-schedule.timer")
SCHEDULE_SERVICE = os.path.join(SYSTEMD_DIR, "linuxupdater-schedule.service")
SCHEDULE_STATE = os.path.join(VAR, "schedule-state.json")
SCHEDULE_LOG = os.path.join(LOG_DIR, "schedule.log")
DEFAULT_DOWNLOAD_DIR = _env("LINUXUPDATER_DOWNLOAD_DIR", os.path.join(VAR, "downloads"))
DEFAULT_AUTOSTART_DELAY = _env_int("LINUXUPDATER_AUTOSTART_DELAY", 300)
DRY_RUN = _env("LINUXUPDATER_DRY_RUN", "0") == "1"
ALLOW_NONROOT = _env("LINUXUPDATER_ALLOW_NONROOT", "0") == "1"
AUTOSTART_LOG = os.path.join(LOG_DIR, "autostart.log")


def is_root():
    return os.geteuid() == 0


def require_root():
    return is_root() or ALLOW_NONROOT


def _clean(value):
    return "" if value is None else str(value).strip()


def _bool(value, default=False):
    if value is None:
        return default
    if isinstance(value, bool):
        return value
    return str(value).strip().lower() in ("1", "true", "yes", "on", "ja")


def default_schedule():
    return {
        "enabled": False,
        "mode": "boot",
        "boot_delay": DEFAULT_AUTOSTART_DELAY,
        "reboot_after": False,
        "entries": [],
    }


class Config(object):
    def __init__(self, path=None):
        self.path = path or CONFIG_FILE
        self.download_dir = DEFAULT_DOWNLOAD_DIR
        self.autostart = False
        self.autostart_delay = DEFAULT_AUTOSTART_DELAY
        self.notify = True
        self.schedule = default_schedule()
        # software with its OWN update function: list of [name, command].
        # After an update run the window can open these programs one by one
        # (each opening is confirmed separately) so they can update
        # themselves.
        self.self_updaters = []

    @classmethod
    def load(cls, path=None):
        cfg = cls(path=path)
        try:
            with open(cfg.path, "r", encoding="utf-8") as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            data = {}
        if isinstance(data, dict):
            cfg.download_dir = _clean(data.get("download_dir")) or cfg.download_dir
            cfg.autostart = _bool(data.get("autostart"), cfg.autostart)
            try:
                cfg.autostart_delay = max(0, int(data.get("autostart_delay")))
            except (TypeError, ValueError):
                pass
            cfg.notify = _bool(data.get("notify"), cfg.notify)
            raw_sched = data.get("schedule")
            if isinstance(raw_sched, dict):
                from . import schedule as _schedule
                cfg.schedule = _schedule.normalize_schedule(raw_sched)
            else:
                # Migration from old autostart-only config.
                cfg.schedule = default_schedule()
                cfg.schedule["enabled"] = bool(cfg.autostart)
                cfg.schedule["mode"] = "boot"
                cfg.schedule["boot_delay"] = cfg.autostart_delay
            # Keep legacy fields in sync for older code/CLI.
            cfg.autostart = bool(cfg.schedule.get("enabled")) and cfg.schedule.get("mode") == "boot"
            cfg.autostart_delay = int(cfg.schedule.get("boot_delay", cfg.autostart_delay))
            raw_self = data.get("self_updaters")
            if isinstance(raw_self, list):
                clean = []
                for entry in raw_self:
                    if isinstance(entry, (list, tuple)) and len(entry) >= 2:
                        name, command = _clean(entry[0]), _clean(entry[1])
                    elif isinstance(entry, dict):
                        name, command = _clean(entry.get("name")), _clean(entry.get("command"))
                    else:
                        continue
                    if name and command:
                        clean.append([name, command])
                cfg.self_updaters = clean
        return cfg

    def to_dict(self):
        # Keep legacy autostart fields for backward compatibility.
        sched = self.schedule or default_schedule()
        boot_enabled = bool(sched.get("enabled")) and sched.get("mode") == "boot"
        # If legacy autostart was set directly, reflect it.
        if self.autostart and not boot_enabled:
            sched = dict(sched)
            sched["enabled"] = True
            sched["mode"] = "boot"
            sched["boot_delay"] = int(self.autostart_delay)
            boot_enabled = True
            self.schedule = sched
        return {
            "version": 2,
            "download_dir": self.download_dir,
            "autostart": boot_enabled,
            "autostart_delay": int(sched.get("boot_delay", self.autostart_delay)),
            "notify": self.notify,
            "schedule": sched,
            "self_updaters": self.self_updaters,
        }

    def save(self):
        os.makedirs(os.path.dirname(self.path), mode=0o755, exist_ok=True)
        data = json.dumps(self.to_dict(), indent=2, ensure_ascii=False) + "\n"
        directory = os.path.dirname(self.path)
        fd, temp = tempfile.mkstemp(prefix=".config-", dir=directory)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write(data)
            os.chmod(temp, 0o600)
            os.replace(temp, self.path)
        finally:
            if os.path.exists(temp):
                os.unlink(temp)

    def ensure_dirs(self):
        for path in (ETC, VAR, LOG_DIR, TOOLS_DIR, self.download_dir):
            try:
                os.makedirs(path, mode=0o755, exist_ok=True)
            except OSError:
                pass


def write_text(path, text, mode=0o600):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, temp = tempfile.mkstemp(prefix=".lu-", dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(temp, mode)
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)
