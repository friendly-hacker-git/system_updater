# Made with Open Code (AI) for the world
"""Autostart/schedule service management.

The legacy boot-autostart unit is kept for backward compatibility, but
scheduling is now managed by linuxupdater.schedule. This module delegates
to schedule.apply() and exposes the old API used by packaging/CLI.
"""

import os

from . import config, schedule


def unit_content(cfg):
    # Legacy helper kept for tests/compatibility.
    sched = getattr(cfg, "schedule", None) or config.default_schedule()
    sched = dict(sched)
    sched["enabled"] = True
    sched["mode"] = "boot"
    sched["boot_delay"] = int(getattr(cfg, "autostart_delay", config.DEFAULT_AUTOSTART_DELAY))
    return schedule.boot_unit_content(sched)


def apply(cfg):
    # Ensure legacy fields and schedule are coherent.
    sched = getattr(cfg, "schedule", None) or config.default_schedule()
    sched = schedule.normalize_schedule(sched)
    if getattr(cfg, "autostart", False):
        sched["enabled"] = True
        sched["mode"] = "boot"
        sched["boot_delay"] = max(0, int(getattr(cfg, "autostart_delay", config.DEFAULT_AUTOSTART_DELAY)))
    elif sched.get("mode") == "boot":
        sched["enabled"] = False
    cfg.schedule = sched
    cfg.autostart = bool(sched.get("enabled")) and sched.get("mode") == "boot"
    cfg.autostart_delay = int(sched.get("boot_delay", config.DEFAULT_AUTOSTART_DELAY))
    return schedule.apply(sched)


def is_enabled():
    return os.path.exists(config.AUTOSTART_UNIT) or os.path.exists(config.SCHEDULE_TIMER)
