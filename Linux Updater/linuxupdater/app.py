# Made with Open Code (AI) for the world
"""Command line entry point for Linux Updater."""

import argparse
import os
import shutil
import sys

from . import autostart, config, runner, schedule, steps


def _env_for(cfg):
    return {
        "LINUXUPDATER_DOWNLOAD_DIR": cfg.download_dir,
        "LINUXUPDATER_TOOLS": config.TOOLS_DIR,
        "LINUXUPDATER_NOTIFY": "1" if cfg.notify else "0",
        "LINUXUPDATER_CONFIG": cfg.path,
    }


def _print_config(cfg):
    sched = schedule.normalize_schedule(getattr(cfg, "schedule", None))
    print("Configuration: %s" % cfg.path)
    print("  download_dir     = %s" % cfg.download_dir)
    print("  notify           = %s" % ("true" if cfg.notify else "false"))
    print("  steps            = %s" % config.STEPS_FILE)
    print("  schedule.enabled = %s" % ("true" if sched.get("enabled") else "false"))
    print("  schedule.mode    = %s" % sched.get("mode"))
    print("  schedule.boot_delay = %s seconds" % sched.get("boot_delay"))
    print("  schedule.reboot_after = %s" % ("true" if sched.get("reboot_after") else "false"))
    print("  schedule.entries = %d" % len(sched.get("entries", [])))
    for idx, entry in enumerate(sched.get("entries", []), start=1):
        status = "on" if entry.get("enabled", True) else "off"
        print("    [%d] %s (%s)" % (idx, schedule.describe_entry(entry), status))


def _set_config(cfg, key, value):
    sched = schedule.normalize_schedule(getattr(cfg, "schedule", None))
    if key == "download_dir":
        cfg.download_dir = os.path.abspath(os.path.expanduser(value))
        try:
            os.makedirs(cfg.download_dir, exist_ok=True)
        except OSError as exc:
            print("The download folder could not be created: %s" % exc)
            return False
    elif key in ("autostart", "schedule_enabled"):
        enabled = value.strip().lower() in ("1", "true", "yes", "on", "ja")
        sched["enabled"] = enabled
        if key == "autostart":
            sched["mode"] = "boot"
    elif key in ("autostart_delay", "boot_delay"):
        sched["boot_delay"] = max(0, int(value))
    elif key == "notify":
        cfg.notify = value.strip().lower() in ("1", "true", "yes", "on", "ja")
    elif key == "schedule_mode":
        mode = value.strip().lower()
        if mode not in ("boot", "fixed"):
            raise ValueError("schedule_mode must be boot or fixed")
        sched["mode"] = mode
    elif key == "reboot_after":
        if sched.get("mode") == "boot":
            print("Automatic reboot is not allowed with 'Run after system start' (reboot loop risk).")
            return False
        sched["reboot_after"] = value.strip().lower() in ("1", "true", "yes", "on", "ja")
    else:
        raise ValueError("Unknown key: %s" % key)
    if sched.get("mode") == "boot":
        sched["reboot_after"] = False
    cfg.schedule = sched
    cfg.autostart = bool(sched.get("enabled")) and sched.get("mode") == "boot"
    cfg.autostart_delay = int(sched.get("boot_delay", cfg.autostart_delay))
    try:
        cfg.save()
    except OSError as exc:
        print("The configuration could not be saved: %s" % exc)
        return False
    if key in ("autostart", "autostart_delay", "boot_delay", "schedule_enabled", "schedule_mode", "reboot_after"):
        ok, message = schedule.apply(sched)
        print(message)
        return ok
    return True


def _customise():
    if not config.require_root():
        print("Editing the steps file needs root permissions. Please run with sudo.")
        return 1
    try:
        path = steps.ensure_steps()
    except OSError as exc:
        print("The steps file could not be prepared: %s" % exc)
        return 1
    editor = os.environ.get("EDITOR") or "nano"
    if not shutil.which(editor):
        for fallback in ("nano", "vi", "vim", "ed"):
            if shutil.which(fallback):
                editor = fallback
                break
        else:
            print("No terminal editor found. The steps file is: %s" % path)
            return 1
    if not sys.stdin.isatty():
        print("The steps file is: %s" % path)
        return 1
    os.execvp(editor, [editor, path])
    return 0




def _parse_range(text, minimum, maximum):
    """Parse '1,3,5' or '1-5' or '*' into sorted unique ints in [min,max]."""
    raw = str(text).strip().lower()
    if raw in ("*", "all", ""):
        return list(range(minimum, maximum + 1))
    out = []
    for part in raw.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            a, b = part.split("-", 1)
            try:
                start = int(a.strip())
                end = int(b.strip())
            except ValueError:
                continue
            if start > end:
                start, end = end, start
            for n in range(start, end + 1):
                if minimum <= n <= maximum and n not in out:
                    out.append(n)
        else:
            try:
                n = int(part)
            except ValueError:
                continue
            if minimum <= n <= maximum and n not in out:
                out.append(n)
    return sorted(out) or list(range(minimum, maximum + 1))
def build_parser():
    parser = argparse.ArgumentParser(
        prog=config.APP_COMMAND,
        description="%s - %s" % (config.APP_NAME, config.APP_TAGLINE),
    )
    parser.add_argument("--config", help="Alternative configuration file")
    parser.add_argument("--version", action="version", version="%s %s" % (config.APP_NAME, config.APP_VERSION))
    parser.add_argument("--gui", action="store_true", help="Open the GTK desktop interface")
    sub = parser.add_subparsers(dest="command")

    sub.add_parser("gui", help="Open the GTK desktop interface")

    update = sub.add_parser("update", help="Run the update steps")
    update.add_argument("--autostart", action="store_true", help="Run as the boot autostart job")
    update.add_argument("--scheduled", action="store_true", help="Run as a scheduled job")
    update.add_argument("--reboot-after", action="store_true", help="Reboot after a successful scheduled update")
    update.add_argument("--quiet", action="store_true", help="Only write to the log file")

    sub.add_parser("customise", help="Edit the steps script in nano")
    sub.add_parser("reset-steps", help="Restore the default steps script")
    sub.add_parser("apply", help="Apply the autostart/schedule configuration")
    sub.add_parser("schedule-tick", help="Internal: check fixed schedule and run when due")

    sched = sub.add_parser("schedule", help="Show or change the automatic schedule")
    sched_sub = sched.add_subparsers(dest="schedule_command")
    sched_sub.add_parser("show", help="Show the schedule")
    sched_sub.add_parser("apply", help="Apply the schedule to systemd")
    sset = sched_sub.add_parser("set", help="Set schedule options")
    sset.add_argument("key", choices=("enabled", "mode", "boot_delay", "reboot_after"))
    sset.add_argument("value")
    sadd = sched_sub.add_parser("add", help="Add a fixed schedule entry")
    sadd.add_argument("--time", required=True, help="HH:MM")
    sadd.add_argument("--days", default="1-7", help="Weekdays 1-7 Mon-Sun, e.g. 1,3,5 or 1-5")
    sadd.add_argument("--weeks", default="1-5", help="Weeks of month 1-5, e.g. 1,3 or 1-4")
    sadd.add_argument("--months", default="1-12", help="Months 1-12, e.g. 1,4,7,10 or 1-12")
    sadd.add_argument("--disabled", action="store_true", help="Create entry disabled")
    srm = sched_sub.add_parser("remove", help="Remove a fixed schedule entry by index")
    srm.add_argument("index", type=int)
    sclear = sched_sub.add_parser("clear", help="Remove all fixed schedule entries")

    config_parser = sub.add_parser("config", help="Show or change configuration")
    config_sub = config_parser.add_subparsers(dest="config_command")
    config_sub.add_parser("show", help="Show the current configuration")
    config_sub.add_parser("apply", help="Apply the autostart/schedule configuration")
    set_parser = config_sub.add_parser("set", help="Set a configuration value")
    set_parser.add_argument("key", choices=("download_dir", "autostart", "autostart_delay", "notify",
                                            "schedule_enabled", "schedule_mode", "boot_delay", "reboot_after"))
    set_parser.add_argument("value")
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.gui:
        args.command = "gui"

    if args.command == "gui":
        if not config.require_root():
            print("Linux Updater needs root permissions. Please run with sudo or pkexec.")
            return 1
        # The session environment MUST be restored BEFORE the gui module
        # is imported: GTK opens its display connection at import time,
        # and after pkexec (stripped environment) every later attempt
        # comes too late - the window could never open from the
        # application menu entry (fixed 2026-12-31, user report).
        from .sessionenv import adopt_desktop_session
        adopt_desktop_session()
        try:
            from . import gui
        except ImportError:
            print("GTK 3 is not available. Install python3-gi and gir1.2-gtk-3.0.")
            return 1
        return gui.main(args.config)

    if args.command == "update":
        if not config.require_root():
            print("Running updates needs root permissions. Please run with sudo.")
            return 1
        cfg = config.Config.load(args.config)
        cfg.ensure_dirs()
        scheduled = bool(getattr(args, "scheduled", False) or args.autostart)
        log_path = config.SCHEDULE_LOG if scheduled else None
        rc = runner.run_cli(
            steps_path=config.STEPS_FILE,
            quiet=args.quiet or scheduled,
            env=_env_for(cfg),
            log_path=log_path,
        )
        sched = schedule.normalize_schedule(getattr(cfg, "schedule", None))
        do_reboot = bool(getattr(args, "reboot_after", False)) or bool(sched.get("reboot_after"))
        if scheduled and do_reboot and rc == 0:
            schedule.reboot_system()
        return rc

    if args.command == "customise":
        return _customise()

    if args.command == "reset-steps":
        if not config.require_root():
            print("Resetting the steps file needs root permissions. Please run with sudo.")
            return 1
        try:
            path = steps.reset_steps()
        except OSError as exc:
            print("The steps file could not be reset: %s" % exc)
            return 1
        print("Default steps restored: %s" % path)
        return 0

    if args.command == "apply":
        if not config.require_root():
            print("Applying the schedule configuration needs root permissions. Please run with sudo.")
            return 1
        cfg = config.Config.load(args.config)
        ok, message = schedule.apply(schedule.normalize_schedule(getattr(cfg, "schedule", None)))
        print(message)
        return 0 if ok else 1

    if args.command == "schedule-tick":
        if not config.require_root():
            return 0
        cfg = config.Config.load(args.config)
        sched = schedule.normalize_schedule(getattr(cfg, "schedule", None))
        if not schedule.due_now(sched):
            return 0
        schedule.mark_ran()
        cfg.ensure_dirs()
        rc = runner.run_cli(
            steps_path=config.STEPS_FILE,
            quiet=True,
            env=_env_for(cfg),
            log_path=config.SCHEDULE_LOG,
        )
        if rc == 0 and sched.get("reboot_after"):
            schedule.reboot_system()
        return rc

    if args.command == "schedule":
        cfg = config.Config.load(args.config)
        sched = schedule.normalize_schedule(getattr(cfg, "schedule", None))
        if args.schedule_command in (None, "show"):
            _print_config(cfg)
            return 0
        if args.schedule_command == "apply":
            if not config.require_root():
                print("Applying the schedule configuration needs root permissions. Please run with sudo.")
                return 1
            ok, message = schedule.apply(sched)
            print(message)
            return 0 if ok else 1
        if args.schedule_command == "set":
            if not config.require_root():
                print("Changing the schedule needs root permissions. Please run with sudo.")
                return 1
            return 0 if _set_config(cfg, args.key, args.value) else 1
        if args.schedule_command == "add":
            if not config.require_root():
                print("Changing the schedule needs root permissions. Please run with sudo.")
                return 1
            entry = schedule.default_entry()
            entry["enabled"] = not bool(args.disabled)
            entry["time"] = schedule.clean_time(args.time)
            entry["days"] = _parse_range(args.days, 1, 7)
            entry["weeks"] = _parse_range(args.weeks, 1, 5)
            entry["months"] = _parse_range(args.months, 1, 12)
            sched.setdefault("entries", []).append(schedule.normalize_entry(entry))
            if not args.disabled:
                sched["enabled"] = True
                sched["mode"] = "fixed"
            cfg.schedule = sched
            cfg.save()
            ok, message = schedule.apply(sched)
            print(message)
            return 0 if ok else 1
        if args.schedule_command == "remove":
            if not config.require_root():
                print("Changing the schedule needs root permissions. Please run with sudo.")
                return 1
            idx = args.index - 1
            entries = sched.get("entries", [])
            if idx < 0 or idx >= len(entries):
                print("Invalid schedule index: %s" % args.index)
                return 1
            entries.pop(idx)
            sched["entries"] = entries
            cfg.schedule = sched
            cfg.save()
            ok, message = schedule.apply(sched)
            print(message)
            return 0 if ok else 1
        if args.schedule_command == "clear":
            if not config.require_root():
                print("Changing the schedule needs root permissions. Please run with sudo.")
                return 1
            sched["entries"] = []
            cfg.schedule = sched
            cfg.save()
            ok, message = schedule.apply(sched)
            print(message)
            return 0 if ok else 1

    if args.command == "config":
        cfg = config.Config.load(args.config)
        if args.config_command in (None, "show"):
            _print_config(cfg)
            return 0
        if args.config_command == "apply":
            if not config.require_root():
                print("Applying the schedule configuration needs root permissions. Please run with sudo.")
                return 1
            ok, message = schedule.apply(schedule.normalize_schedule(getattr(cfg, "schedule", None)))
            print(message)
            return 0 if ok else 1
        if args.config_command == "set":
            if not config.require_root():
                print("Changing the configuration needs root permissions. Please run with sudo.")
                return 1
            try:
                ok = _set_config(cfg, args.key, args.value)
            except ValueError as exc:
                print(str(exc))
                return 1
            if not ok:
                return 1
            print("Saved: %s = %s" % (args.key, getattr(cfg, args.key)))
            return 0

    if args.command is None:
        if (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")) and config.require_root():
            # Same as above: adopt the session BEFORE importing GTK.
            from .sessionenv import adopt_desktop_session
            adopt_desktop_session()
            try:
                from . import gui
                return gui.main(args.config)
            except ImportError:
                pass
        parser.print_help()
        return 1

    parser.print_help()
    return 1
