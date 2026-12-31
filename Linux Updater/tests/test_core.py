# Made with Open Code (AI) for the world
import os
import sys
import tempfile
import unittest

ROOT = tempfile.mkdtemp(prefix="linuxupdater-test-")
DEFAULTS = os.path.join(ROOT, "defaults")
os.makedirs(DEFAULTS)
with open(os.path.join(DEFAULTS, "steps.sh"), "w", encoding="utf-8") as handle:
    handle.write("#!/usr/bin/env bash\necho default\n")
os.environ["LINUXUPDATER_ETC"] = os.path.join(ROOT, "etc")
os.environ["LINUXUPDATER_VAR"] = os.path.join(ROOT, "var")
os.environ["LINUXUPDATER_LOG"] = os.path.join(ROOT, "log")
os.environ["LINUXUPDATER_TOOLS"] = os.path.join(ROOT, "tools")
os.environ["LINUXUPDATER_SYSTEMD"] = os.path.join(ROOT, "systemd")
os.environ["LINUXUPDATER_DEFAULT_STEPS"] = os.path.join(DEFAULTS, "steps.sh")
os.environ["LINUXUPDATER_DOWNLOAD_DIR"] = os.path.join(ROOT, "downloads")
os.environ["LINUXUPDATER_DRY_RUN"] = "1"
os.environ["LINUXUPDATER_ALLOW_NONROOT"] = "1"

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from linuxupdater import autostart, config, runner, schedule, steps  # noqa: E402


class ConfigTests(unittest.TestCase):
    def test_roundtrip(self):
        path = os.path.join(ROOT, "config.json")
        cfg = config.Config(path=path)
        cfg.download_dir = "/tmp/downloads"
        cfg.autostart = True
        cfg.autostart_delay = 120
        cfg.notify = False
        cfg.save()
        loaded = config.Config.load(path)
        self.assertEqual(loaded.download_dir, "/tmp/downloads")
        self.assertTrue(loaded.autostart)
        self.assertEqual(loaded.autostart_delay, 120)
        self.assertFalse(loaded.notify)

    def test_defaults(self):
        cfg = config.Config(path=os.path.join(ROOT, "missing.json"))
        self.assertFalse(cfg.autostart)
        self.assertTrue(cfg.notify)
        self.assertFalse(cfg.schedule["enabled"])
        self.assertEqual(cfg.schedule["mode"], "boot")
        self.assertEqual(cfg.schedule["reboot_after"], False)


class StepsTests(unittest.TestCase):
    def test_seed_and_read(self):
        path = os.path.join(ROOT, "etc", "steps.sh")
        steps.ensure_steps(path)
        self.assertTrue(os.path.exists(path))
        self.assertIn("echo default", steps.read_steps(path))

    def test_write_and_validate(self):
        path = os.path.join(ROOT, "etc", "valid.sh")
        steps.write_steps("#!/usr/bin/env bash\necho ok\n", path)
        ok, message = steps.validate_steps(path=path)
        self.assertTrue(ok, message)
        ok, message = steps.validate_steps("#!/usr/bin/env bash\nif [\n")
        self.assertFalse(ok)
        self.assertTrue(message)

    def test_reset(self):
        path = os.path.join(ROOT, "etc", "reset.sh")
        steps.write_steps("#!/usr/bin/env bash\necho changed\n", path)
        steps.reset_steps(path)
        self.assertIn("echo default", steps.read_steps(path))


class RunnerTests(unittest.TestCase):
    def test_markers(self):
        path = os.path.join(ROOT, "markers.sh")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("""#!/usr/bin/env bash
printf '@@TOTAL|2\\n'
printf '@@STEP_BEGIN|One\\n'
echo hello
printf '@@STEP_END|One|ok\\n'
printf '@@PROGRESS|50\\n'
printf '@@STEP_BEGIN|Two\\n'
printf '@@STEP_END|Two|failed\\n'
printf '@@PROGRESS|100\\n'
printf '@@SUMMARY|1|1|0|0\\n'
printf '@@DONE|finished\\n'
exit 0
""")
        events = []
        update = runner.UpdateRunner(steps_path=path, callback=lambda kind, payload: events.append((kind, payload)))
        result = update.run()
        self.assertEqual(result["summary"], {"ok": 1, "failed": 1, "skipped": 0, "info": 0})
        self.assertEqual(result["done"], "finished")
        self.assertIn(("output", "hello"), events)
        self.assertIn(("step_begin", "One"), events)
        self.assertIn(("step_end", {"name": "Two", "status": "failed"}), events)
        self.assertIn(("progress", 50), events)
        self.assertIn(("progress", 100), events)

    def test_cancel_does_not_crash(self):
        path = os.path.join(ROOT, "sleep.sh")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("#!/usr/bin/env bash\nsleep 5\n")
        update = runner.UpdateRunner(steps_path=path)
        import threading
        import time
        thread = threading.Thread(target=update.run)
        thread.start()
        time.sleep(0.2)
        update.cancel()
        thread.join(timeout=10)
        self.assertFalse(thread.is_alive())


class AutostartTests(unittest.TestCase):
    def test_unit_content(self):
        cfg = config.Config()
        cfg.autostart_delay = 120
        text = autostart.unit_content(cfg)
        self.assertIn("ExecStartPre=/bin/sleep 120", text)
        self.assertIn("linuxupdater update --scheduled", text)
        self.assertIn("network-online.target", text)

    def test_apply_and_disable(self):
        cfg = config.Config()
        cfg.autostart = True
        cfg.autostart_delay = 60
        cfg.schedule["enabled"] = True
        cfg.schedule["mode"] = "boot"
        cfg.schedule["boot_delay"] = 60
        ok, message = autostart.apply(cfg)
        self.assertTrue(ok, message)
        self.assertTrue(os.path.exists(config.AUTOSTART_UNIT))
        cfg.autostart = False
        cfg.schedule["enabled"] = False
        ok, message = autostart.apply(cfg)
        self.assertTrue(ok, message)
        self.assertFalse(os.path.exists(config.AUTOSTART_UNIT))



class ScheduleTests(unittest.TestCase):
    def test_normalize_and_match(self):
        from datetime import datetime
        sched = schedule.normalize_schedule({
            "enabled": True, "mode": "fixed", "reboot_after": True,
            "entries": [{"enabled": True, "time": "03:30", "days": [1], "weeks": [1], "months": [1]}]
        })
        self.assertTrue(sched["reboot_after"])
        dt = datetime(2027, 1, 4, 3, 30)  # Monday, week 1 of Jan
        self.assertTrue(schedule.schedule_matches(sched, dt))
        self.assertFalse(schedule.schedule_matches(sched, datetime(2027, 1, 11, 3, 30)))  # week 2

    def test_boot_mode_never_reboots(self):
        # Autostart (boot mode) must refuse reboot_after: otherwise the reboot
        # starts the update again at the next boot (endless loop).
        sched = schedule.normalize_schedule({
            "enabled": True, "mode": "boot", "reboot_after": True,
        })
        self.assertFalse(sched["reboot_after"])
        text = schedule.boot_unit_content(sched)
        self.assertNotIn("--reboot-after", text)
        # Fixed schedules keep the option.
        fixed = schedule.normalize_schedule({
            "enabled": True, "mode": "fixed", "reboot_after": True,
        })
        self.assertTrue(fixed["reboot_after"])

    def test_due_now_uses_state(self):
        from datetime import datetime
        sched = schedule.normalize_schedule({
            "enabled": True, "mode": "fixed",
            "entries": [{"enabled": True, "time": "03:30", "days": [1], "weeks": [1,2,3,4,5], "months": [1]}]
        })
        dt = datetime(2027, 1, 4, 3, 30)
        state_path = config.SCHEDULE_STATE
        try:
            if os.path.exists(state_path):
                os.unlink(state_path)
        except OSError:
            pass
        self.assertTrue(schedule.due_now(sched, dt))
        schedule.mark_ran(dt)
        self.assertFalse(schedule.due_now(sched, dt))

    def test_apply_fixed_creates_timer(self):
        sched = schedule.normalize_schedule({
            "enabled": True, "mode": "fixed", "boot_delay": 300, "reboot_after": False,
            "entries": [schedule.default_entry()]
        })
        ok, msg = schedule.apply(sched)
        self.assertTrue(ok, msg)
        self.assertTrue(os.path.exists(config.SCHEDULE_TIMER))
        self.assertTrue(os.path.exists(config.SCHEDULE_SERVICE))
        sched["enabled"] = False
        ok, msg = schedule.apply(sched)
        self.assertTrue(ok)
        self.assertFalse(os.path.exists(config.SCHEDULE_TIMER))

if __name__ == "__main__":
    unittest.main()


class DownloadListTest(unittest.TestCase):
    """read_downloads(): the manual download list moves from the run to the
    GUI post-flow (task 7, 2026-11-28)."""

    def test_read_downloads_parses_entries(self):
        import tempfile, os
        from linuxupdater import steps
        sample = "#!/bin/bash\nDOWNLOADS=(\n    # a comment\n    \"Example Tool|https://example.com/Example-Tool.AppImage\"\n    'Second Tool|https://example.org/second.deb'\n)\n"
        with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as fh:
            fh.write(sample)
            path = fh.name
        try:
            entries = steps.read_downloads(path)
        finally:
            os.unlink(path)
        self.assertEqual(
            entries,
            [
                ("Example Tool", "https://example.com/Example-Tool.AppImage"),
                ("Second Tool", "https://example.org/second.deb"),
            ],
        )

    def test_read_downloads_empty_when_no_section(self):
        import tempfile, os
        from linuxupdater import steps
        with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as fh:
            fh.write("#!/bin/bash\necho hi\n")
            path = fh.name
        try:
            self.assertEqual(steps.read_downloads(path), [])
        finally:
            os.unlink(path)


class SessionEnvTests(unittest.TestCase):
    """sessionenv (2026-12-31): the session adoption must work BEFORE
    Gtk is imported - app.py calls it before importing the gui module."""

    def test_parse_environ(self):
        from linuxupdater import sessionenv
        blob = b"XDG_CURRENT_DESKTOP=KDE\0KDE_FULL_SESSION=true\0EMPTY=\0KDE_SESSION_VERSION=6\0"
        values = sessionenv._parse_environ(blob)
        self.assertEqual(values["XDG_CURRENT_DESKTOP"], "KDE")
        self.assertEqual(values["KDE_SESSION_VERSION"], "6")
        self.assertNotIn("EMPTY", values)  # empty values are ignored

    def test_session_vars_from_proc_filters_keys(self):
        from linuxupdater import sessionenv
        saved_listdir = sessionenv.os.listdir
        saved_stat = sessionenv.os.stat

        def fake_listdir(path):
            if str(path) == "/proc":
                return ["1", "2", "notapid"]
            raise OSError("unexpected path")

        def fake_stat(_path):
            class Result:
                st_uid = 1000
            return Result()

        def fake_open(_path, *_a, **_k):
            import io
            return io.BytesIO(
                b"XDG_CURRENT_DESKTOP=KDE\0KDE_FULL_SESSION=true\0"
                b"KDE_SESSION_VERSION=6\0PATH=/usr/bin\0HOME=/home/admin\0")

        sessionenv.os.listdir = fake_listdir
        sessionenv.os.stat = fake_stat
        # The function uses the plain open() builtin, which resolves in
        # the module globals first - so a module-level shim is enough.
        sessionenv.__dict__["open"] = fake_open
        try:
            found = sessionenv.session_vars_from_proc(1000)
        finally:
            sessionenv.os.listdir = saved_listdir
            sessionenv.os.stat = saved_stat
            sessionenv.__dict__.pop("open", None)
        self.assertEqual(found.get("XDG_CURRENT_DESKTOP"), "KDE")
        self.assertEqual(found.get("KDE_SESSION_VERSION"), "6")
        self.assertNotIn("PATH", found)   # not a session variable
        self.assertNotIn("HOME", found)   # not a session variable

    def test_adopt_desktop_session_sets_display_vars(self):
        from linuxupdater import sessionenv
        saved_env = {key: os.environ.get(key) for key in
                     ("XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS",
                      "WAYLAND_DISPLAY", "DISPLAY", "XDG_CURRENT_DESKTOP")}
        saved_user = sessionenv.desktop_user
        saved_vars = sessionenv.session_vars_from_proc
        saved_isdir = sessionenv.os.path.isdir
        saved_exists = sessionenv.os.path.exists
        for key in saved_env:
            os.environ.pop(key, None)
        sessionenv.desktop_user = lambda: ("admin", 1000)
        sessionenv.session_vars_from_proc = lambda uid: {
            "XDG_CURRENT_DESKTOP": "KDE", "KDE_FULL_SESSION": "true",
            "KDE_SESSION_VERSION": "6"}
        sessionenv.os.path.isdir = lambda path: True
        sessionenv.os.path.exists = lambda path: True
        try:
            sessionenv.adopt_desktop_session()
            self.assertEqual(os.environ.get("XDG_RUNTIME_DIR"), "/run/user/1000")
            self.assertTrue(os.environ.get("DBUS_SESSION_BUS_ADDRESS", "").endswith("/run/user/1000/bus"))
            self.assertEqual(os.environ.get("WAYLAND_DISPLAY"), "wayland-0")
            self.assertEqual(os.environ.get("DISPLAY"), ":0")
            self.assertEqual(os.environ.get("XDG_CURRENT_DESKTOP"), "KDE")
            self.assertEqual(os.environ.get("KDE_SESSION_VERSION"), "6")
        finally:
            sessionenv.desktop_user = saved_user
            sessionenv.session_vars_from_proc = saved_vars
            sessionenv.os.path.isdir = saved_isdir
            sessionenv.os.path.exists = saved_exists
            for key, value in saved_env.items():
                if value is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = value

    def test_adopt_keeps_existing_values(self):
        from linuxupdater import sessionenv
        saved_env = {key: os.environ.get(key) for key in
                     ("XDG_RUNTIME_DIR", "WAYLAND_DISPLAY", "DISPLAY")}
        saved_user = sessionenv.desktop_user
        saved_vars = sessionenv.session_vars_from_proc
        saved_isdir = sessionenv.os.path.isdir
        sessionenv.desktop_user = lambda: ("admin", 1000)
        sessionenv.session_vars_from_proc = lambda uid: {}
        sessionenv.os.path.isdir = lambda path: True
        os.environ["XDG_RUNTIME_DIR"] = "/custom/runtime"
        os.environ["WAYLAND_DISPLAY"] = "wayland-7"
        try:
            sessionenv.adopt_desktop_session()
            self.assertEqual(os.environ.get("XDG_RUNTIME_DIR"), "/custom/runtime")
            self.assertEqual(os.environ.get("WAYLAND_DISPLAY"), "wayland-7")
        finally:
            sessionenv.desktop_user = saved_user
            sessionenv.session_vars_from_proc = saved_vars
            sessionenv.os.path.isdir = saved_isdir
            for key, value in saved_env.items():
                if value is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = value
