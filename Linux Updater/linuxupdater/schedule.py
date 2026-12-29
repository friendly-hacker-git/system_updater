# Made with Open Code (AI) for the world
"""Scheduled automatic updates.

Schedules are stored in config.json under the "schedule" key. Execution is
driven by a systemd timer (fixed mode) that calls "linuxupdater schedule-tick"
every minute, or by the existing boot oneshot service (boot mode).
"""

import json
import os
import shutil
import subprocess
import time
from datetime import datetime

from . import config

SCHEDULE_TIMER = os.path.join(config.SYSTEMD_DIR, "linuxupdater-schedule.timer")
SCHEDULE_SERVICE = os.path.join(config.SYSTEMD_DIR, "linuxupdater-schedule.service")
BOOT_UNIT = config.AUTOSTART_UNIT
STATE_FILE = os.path.join(config.VAR, "schedule-state.json")
SCHEDULE_LOG = os.path.join(config.LOG_DIR, "schedule.log")

WEEKDAY_NAMES = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
MONTH_NAMES = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
               "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


def _clean(value):
    return "" if value is None else str(value).strip()


def clean_days(values):
    out = []
    for value in values or []:
        try:
            day = int(value)
        except (TypeError, ValueError):
            continue
        if 1 <= day <= 7 and day not in out:
            out.append(day)
    return sorted(out)


def clean_weeks(values):
    out = []
    for value in values or []:
        try:
            week = int(value)
        except (TypeError, ValueError):
            continue
        if 1 <= week <= 5 and week not in out:
            out.append(week)
    return sorted(out)


def clean_months(values):
    out = []
    for value in values or []:
        try:
            month = int(value)
        except (TypeError, ValueError):
            continue
        if 1 <= month <= 12 and month not in out:
            out.append(month)
    return sorted(out)


def clean_time(value, default="03:00"):
    text = _clean(value)
    if len(text) == 5 and text[2] == ":":
        try:
            hour = int(text[:2])
            minute = int(text[3:])
        except ValueError:
            return default
        if 0 <= hour <= 23 and 0 <= minute <= 59:
            return "%02d:%02d" % (hour, minute)
    return default


def default_entry():
    return {
        "id": new_id(),
        "enabled": True,
        "time": "03:00",
        "days": list(range(1, 8)),
        "weeks": list(range(1, 6)),
        "months": list(range(1, 13)),
    }


def normalize_entry(entry):
    if not isinstance(entry, dict):
        entry = {}
    result = {
        "id": _clean(entry.get("id")) or new_id(),
        "enabled": bool(entry.get("enabled", True)),
        "time": clean_time(entry.get("time", "03:00")),
        "days": clean_days(entry.get("days", list(range(1, 8)))),
        "weeks": clean_weeks(entry.get("weeks", list(range(1, 6)))),
        "months": clean_months(entry.get("months", list(range(1, 13)))),
    }
    if not result["days"]:
        result["days"] = list(range(1, 8))
    if not result["weeks"]:
        result["weeks"] = list(range(1, 6))
    if not result["months"]:
        result["months"] = list(range(1, 13))
    return result


def normalize_schedule(raw):
    if not isinstance(raw, dict):
        raw = {}
    mode = _clean(raw.get("mode") or "boot").lower()
    if mode not in ("boot", "fixed"):
        mode = "boot"
    entries = raw.get("entries")
    if not isinstance(entries, list):
        entries = []
    clean_entries = [normalize_entry(e) for e in entries]
    try:
        boot_delay = max(0, int(raw.get("boot_delay", config.DEFAULT_AUTOSTART_DELAY)))
    except (TypeError, ValueError):
        boot_delay = config.DEFAULT_AUTOSTART_DELAY
    enabled = bool(raw.get("enabled", False))
    reboot_after = bool(raw.get("reboot_after", False))
    # Running after system start must NEVER reboot automatically: the reboot
    # would start the update again at the next boot (endless loop).
    if enabled and mode == "boot":
        reboot_after = False
    return {
        "enabled": enabled,
        "mode": mode,
        "boot_delay": boot_delay,
        "reboot_after": reboot_after,
        "entries": clean_entries,
    }


def new_id():
    return "s-%s-%s" % (int(time.time() * 1000), os.getpid())


def week_of_month(dt):
    # 1-based week of month: day 1-7 => 1, 8-14 => 2, ..., 29-31 => 5
    return (dt.day - 1) // 7 + 1


def entry_matches(entry, dt):
    if not entry.get("enabled", True):
        return False
    if dt.strftime("%H:%M") != clean_time(entry.get("time")):
        return False
    weekday = dt.isoweekday()  # 1=Mon..7=Sun
    if weekday not in clean_days(entry.get("days")):
        return False
    if week_of_month(dt) not in clean_weeks(entry.get("weeks")):
        return False
    if dt.month not in clean_months(entry.get("months")):
        return False
    return True


def schedule_matches(schedule, dt):
    sched = normalize_schedule(schedule)
    if not sched.get("enabled"):
        return False
    if sched.get("mode") != "fixed":
        return False
    for entry in sched.get("entries", []):
        if entry_matches(entry, dt):
            return True
    return False


def _load_state():
    try:
        with open(STATE_FILE, "r", encoding="utf-8") as handle:
            data = json.load(handle)
        if isinstance(data, dict):
            return data
    except (OSError, ValueError):
        pass
    return {}


def _save_state(state):
    os.makedirs(os.path.dirname(STATE_FILE), exist_ok=True)
    fd, temp = __import__("tempfile").mkstemp(prefix=".sched-state-", dir=os.path.dirname(STATE_FILE))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(state, handle, indent=2, ensure_ascii=False)
            handle.write("\n")
        os.chmod(temp, 0o600)
        os.replace(temp, STATE_FILE)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


def due_now(schedule, now=None):
    """Return True if a fixed schedule should fire at this minute."""
    sched = normalize_schedule(schedule)
    if not sched.get("enabled") or sched.get("mode") != "fixed":
        return False
    now = now or datetime.now()
    minute_key = now.strftime("%Y-%m-%d %H:%M")
    state = _load_state()
    if state.get("last_minute") == minute_key:
        return False
    if not schedule_matches(sched, now):
        return False
    return True


def mark_ran(now=None):
    now = now or datetime.now()
    state = _load_state()
    state["last_minute"] = now.strftime("%Y-%m-%d %H:%M")
    state["last_run_ts"] = int(now.timestamp())
    _save_state(state)


def describe_entry(entry):
    entry = normalize_entry(entry)
    days = entry["days"]
    weeks = entry["weeks"]
    months = entry["months"]
    day_text = "every day" if len(days) == 7 else ",".join(WEEKDAY_NAMES[d - 1] for d in days)
    week_text = "every week" if len(weeks) == 5 else "weeks " + ",".join(str(w) for w in weeks)
    month_text = "every month" if len(months) == 12 else ",".join(MONTH_NAMES[m - 1] for m in months)
    return "%s  %s  %s  %s" % (entry["time"], day_text, week_text, month_text)


def _systemctl(*args):
    if config.DRY_RUN:
        print("[dry-run] systemctl " + " ".join(args))
        return 0, "dry-run"
    if not shutil.which("systemctl"):
        return 0, "systemctl not available"
    result = subprocess.run(
        ["systemctl"] + list(args),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    return result.returncode, (result.stdout or "").strip()


def _binary():
    return os.environ.get("LINUXUPDATER_BIN") or shutil.which(config.APP_COMMAND) or "/usr/bin/linuxupdater"


def boot_unit_content(sched):
    binary = _binary()
    delay = max(0, int(sched.get("boot_delay", config.DEFAULT_AUTOSTART_DELAY)))
    # No --reboot-after here on purpose: a boot-time run must never reboot,
    # otherwise the next boot would run the update again (endless loop).
    return """[Unit]
Description=Linux Updater automatic update (boot schedule)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStartPre=/bin/sleep %(delay)s
ExecStart=%(bin)s update --scheduled
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=0

[Install]
WantedBy=multi-user.target
""" % {"delay": delay, "bin": binary}


def timer_unit_content():
    binary = _binary()
    service = """[Unit]
Description=Linux Updater scheduled update tick

[Service]
Type=oneshot
ExecStart=%(bin)s schedule-tick
Nice=10
IOSchedulingClass=idle
""" % {"bin": binary}
    timer = """[Unit]
Description=Linux Updater schedule timer

[Timer]
OnCalendar=*:*:00
Persistent=true
AccuracySec=30s
Unit=linuxupdater-schedule.service

[Install]
WantedBy=timers.target
"""
    return service, timer


def _remove(path):
    try:
        if os.path.exists(path):
            os.unlink(path)
    except OSError:
        pass


def apply(schedule):
    """Apply schedule config to systemd (boot service or fixed timer)."""
    sched = normalize_schedule(schedule)
    if not config.require_root():
        return False, "Root permissions are required to change the schedule."

    boot_name = os.path.basename(BOOT_UNIT)
    timer_name = os.path.basename(SCHEDULE_TIMER)
    service_name = os.path.basename(SCHEDULE_SERVICE)

    if not sched.get("enabled"):
        _remove(BOOT_UNIT)
        _remove(SCHEDULE_TIMER)
        _remove(SCHEDULE_SERVICE)
        _systemctl("disable", "--now", boot_name)
        _systemctl("disable", "--now", timer_name)
        _systemctl("daemon-reload")
        return True, "Automatic schedule disabled."

    if sched.get("mode") == "boot":
        _remove(SCHEDULE_TIMER)
        _remove(SCHEDULE_SERVICE)
        _systemctl("disable", "--now", timer_name)
        try:
            config.write_text(BOOT_UNIT, boot_unit_content(sched), 0o644)
        except OSError as exc:
            return False, "Cannot write boot schedule unit: %s" % exc
        _systemctl("daemon-reload")
        _systemctl("enable", boot_name)
        return True, "Boot schedule enabled (%s s delay)." % sched.get("boot_delay", 300)

    # fixed mode
    _remove(BOOT_UNIT)
    _systemctl("disable", "--now", boot_name)
    service_content, timer_content = timer_unit_content()
    try:
        config.write_text(SCHEDULE_SERVICE, service_content, 0o644)
        config.write_text(SCHEDULE_TIMER, timer_content, 0o644)
    except OSError as exc:
        return False, "Cannot write schedule timer: %s" % exc
    _systemctl("daemon-reload")
    _systemctl("enable", "--now", timer_name)
    return True, "Fixed schedule enabled (%d entr%s)." % (
        len(sched.get("entries", [])),
        "y" if len(sched.get("entries", [])) == 1 else "ies",
    )


def reboot_system():
    if config.DRY_RUN:
        print("[dry-run] reboot")
        return True
    cmd = None
    for candidate in (["/usr/bin/systemctl", "reboot"], ["/bin/systemctl", "reboot"],
                      ["/sbin/reboot"], ["/usr/sbin/reboot"], ["/sbin/shutdown", "-r", "now"]):
        if os.path.exists(candidate[0]):
            cmd = candidate
            break
    if not cmd:
        return False
    try:
        subprocess.Popen(cmd)
        return True
    except OSError:
        return False
