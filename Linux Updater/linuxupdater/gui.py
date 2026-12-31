# Made with Open Code (AI) for the world
"""GTK 3 desktop interface for Linux Updater."""

import os
import pwd
import queue
import shlex
import shutil
import subprocess
import sys
import threading
import urllib.parse

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gio, GLib, Gtk, Pango  # noqa: E402

from . import sources  # noqa: E402
from .sessionenv import adopt_desktop_session, desktop_user  # noqa: E402

from . import autostart, config, runner, schedule, steps  # noqa: E402

# Names of the post-run phases. They appear as steps in the step list,
# drive the progress bar (the steps script owns the first 60 %, these
# phases the rest) and land in the final report - the run is only
# "finished" when EVERYTHING has run (user report 2026-12-31: the
# progress bar and the final report claimed completion right after the
# last step while Docker and the rest were still pending).
POST_STEP_DOCKER = "Docker container maintenance"
POST_STEP_SELF = "Self-updating programs"
POST_STEP_DOWNLOADS = "Manual downloads"


def _run_on_desktop(argv):
    """Runs a command in the DESKTOP user's session (never as root)."""
    argv = [str(part) for part in argv]
    info = desktop_user() if os.geteuid() == 0 else None
    if info is None:
        return subprocess.Popen(argv)
    name, uid = info
    command = ["runuser", "-u", name, "--", "env",
               "XDG_RUNTIME_DIR=/run/user/%d" % uid,
               "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/%d/bus" % uid]
    for var in ("DISPLAY", "WAYLAND_DISPLAY", "XDG_SESSION_TYPE",
                "XDG_CURRENT_DESKTOP", "XDG_DATA_DIRS", "XDG_SESSION_DESKTOP",
                "KDE_FULL_SESSION", "KDE_SESSION_VERSION",
                "KDE_APPLICATIONS_AS_SCOPE"):
        value = os.environ.get(var)
        if value:
            command.append("%s=%s" % (var, value))
    command.extend(argv)
    return subprocess.Popen(command)


def _relaunch_elevated():
    """Re-launches the GUI as root through pkexec, handing the display
    over (pkexec resets the environment). Returns the exit code, or
    None when that is not possible - same pattern as the whole tool
    family (Autostart Manager, DriveMounter)."""
    if shutil.which("pkexec") is None or not sys.argv or not sys.argv[0]:
        return None
    program = os.path.abspath(sys.argv[0])
    if not os.path.isfile(program) or not os.access(program, os.X_OK):
        return None
    if not any(os.environ.get(var) for var in ("DISPLAY", "WAYLAND_DISPLAY")):
        return None
    command = ["pkexec", "env"]
    for var in ("DISPLAY", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR",
                "XAUTHORITY", "XDG_SESSION_TYPE"):
        value = os.environ.get(var, "")
        if value:
            command.append("%s=%s" % (var, value))
    command.append(program)
    command.extend([part for part in sys.argv[1:] if part not in ("--sudo-ok",)])
    try:
        return subprocess.call(command)
    except OSError:
        return None


class StepsEditorDialog(Gtk.Dialog):
    def __init__(self, parent):
        Gtk.Dialog.__init__(self, title="Edit update steps", transient_for=parent, modal=True)
        self.set_default_size(920, 680)
        self.add_button("Reset to default", 1)
        self.add_button("Cancel", Gtk.ResponseType.CANCEL)
        self.add_button("Save", Gtk.ResponseType.OK)
        self.saved = False

        box = self.get_content_area()
        box.set_spacing(8)
        box.set_margin_start(12)
        box.set_margin_end(12)
        box.set_margin_top(12)
        box.set_margin_bottom(12)

        info = Gtk.Label(xalign=0)
        info.set_markup(
            "<b>Editable update steps</b>\n"
            "Every step is independent. Errors are recorded and the remaining steps still run."
        )
        box.pack_start(info, False, False, 0)

        scroller = Gtk.ScrolledWindow()
        scroller.set_hexpand(True)
        scroller.set_vexpand(True)
        self.view = Gtk.TextView()
        self.view.set_monospace(True)
        self.view.get_buffer().set_text(steps.read_steps())
        scroller.add(self.view)
        box.pack_start(scroller, True, True, 0)

        self.connect("response", self.on_response)
        self.show_all()

    def on_response(self, dialog, response_id):
        if response_id == 1:
            self.view.get_buffer().set_text(steps.read_default())
            self.stop_emission_by_name("response")
            return
        if response_id != Gtk.ResponseType.OK:
            return
        buffer = self.view.get_buffer()
        text = buffer.get_text(buffer.get_start_iter(), buffer.get_end_iter(), True)
        ok, message = steps.validate_steps(text)
        if not ok:
            error = Gtk.MessageDialog(
                transient_for=self,
                flags=0,
                message_type=Gtk.MessageType.ERROR,
                buttons=Gtk.ButtonsType.OK,
                text="The steps script contains a syntax error.",
            )
            error.format_secondary_text(message or "bash -n reported an error.")
            error.run()
            error.destroy()
            self.stop_emission_by_name("response")
            return
        try:
            steps.write_steps(text)
        except OSError as exc:
            error = Gtk.MessageDialog(
                transient_for=self,
                flags=0,
                message_type=Gtk.MessageType.ERROR,
                buttons=Gtk.ButtonsType.OK,
                text="The steps file could not be saved.",
            )
            error.format_secondary_text(str(exc))
            error.run()
            error.destroy()
            self.stop_emission_by_name("response")
            return
        self.saved = True


class ScheduleEntryDialog(Gtk.Dialog):
    DAY_NAMES = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    MONTH_NAMES = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    def __init__(self, parent, entry=None):
        Gtk.Dialog.__init__(self, title="Schedule entry", transient_for=parent, modal=True)
        self.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Save", Gtk.ResponseType.OK)
        self.set_default_size(520, 320)
        entry = schedule.normalize_entry(entry or schedule.default_entry())
        box = self.get_content_area()
        box.set_spacing(8)
        box.set_border_width(12)

        time_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        time_row.pack_start(Gtk.Label(label="Time (HH:MM)", xalign=0), False, False, 0)
        self.time_entry = Gtk.Entry()
        self.time_entry.set_text(entry["time"])
        self.time_entry.set_width_chars(8)
        time_row.pack_start(self.time_entry, False, False, 0)
        self.enabled_check = Gtk.CheckButton(label="Enabled")
        self.enabled_check.set_active(bool(entry.get("enabled", True)))
        time_row.pack_start(self.enabled_check, False, False, 8)
        box.pack_start(time_row, False, False, 0)

        box.pack_start(Gtk.Label(label="Weekdays", xalign=0), False, False, 0)
        day_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
        self.day_checks = []
        for i, name in enumerate(self.DAY_NAMES, start=1):
            cb = Gtk.CheckButton(label=name)
            cb.set_active(i in entry["days"])
            self.day_checks.append((i, cb))
            day_row.pack_start(cb, False, False, 0)
        box.pack_start(day_row, False, False, 0)

        box.pack_start(Gtk.Label(label="Weeks of month", xalign=0), False, False, 0)
        week_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
        self.week_checks = []
        for i in range(1, 6):
            cb = Gtk.CheckButton(label=str(i))
            cb.set_active(i in entry["weeks"])
            self.week_checks.append((i, cb))
            week_row.pack_start(cb, False, False, 0)
        box.pack_start(week_row, False, False, 0)

        box.pack_start(Gtk.Label(label="Months", xalign=0), False, False, 0)
        month_grid = Gtk.Grid(column_spacing=6, row_spacing=2)
        self.month_checks = []
        for idx, name in enumerate(self.MONTH_NAMES, start=1):
            cb = Gtk.CheckButton(label=name)
            cb.set_active(idx in entry["months"])
            self.month_checks.append((idx, cb))
            month_grid.attach(cb, (idx - 1) % 6, (idx - 1) // 6, 1, 1)
        box.pack_start(month_grid, False, False, 0)
        self.show_all()

    def value(self):
        days = [i for i, cb in self.day_checks if cb.get_active()] or list(range(1, 8))
        weeks = [i for i, cb in self.week_checks if cb.get_active()] or list(range(1, 6))
        months = [i for i, cb in self.month_checks if cb.get_active()] or list(range(1, 13))
        return schedule.normalize_entry({
            "enabled": self.enabled_check.get_active(),
            "time": schedule.clean_time(self.time_entry.get_text()),
            "days": days,
            "weeks": weeks,
            "months": months,
        })


class SettingsDialog(Gtk.Dialog):
    def __init__(self, parent, cfg):
        Gtk.Dialog.__init__(self, title="Settings", transient_for=parent, modal=True)
        self.set_default_size(760, 520)
        self.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Save", Gtk.ResponseType.OK)
        self.cfg = cfg
        self.sched = schedule.normalize_schedule(getattr(cfg, "schedule", None))

        outer = self.get_content_area()
        outer.set_spacing(8)
        outer.set_border_width(12)

        grid = Gtk.Grid(column_spacing=12, row_spacing=8)
        outer.pack_start(grid, False, False, 0)

        grid.attach(Gtk.Label(label="Download folder", xalign=0), 0, 0, 1, 1)
        self.folder_button = Gtk.FileChooserButton.new("Select download folder", Gtk.FileChooserAction.SELECT_FOLDER)
        self.folder_button.set_current_folder(cfg.download_dir)
        grid.attach(self.folder_button, 1, 0, 1, 1)

        self.notify_check = Gtk.CheckButton(label="Send desktop notifications for manual downloads")
        self.notify_check.set_active(cfg.notify)
        grid.attach(self.notify_check, 0, 1, 2, 1)

        outer.pack_start(Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL), False, False, 4)
        outer.pack_start(Gtk.Label(label="<b>Automatic updates</b>", use_markup=True, xalign=0), False, False, 0)

        self.schedule_enabled = Gtk.CheckButton(label="Enable automatic updates")
        self.schedule_enabled.set_active(bool(self.sched.get("enabled")))
        outer.pack_start(self.schedule_enabled, False, False, 0)

        mode_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        self.mode_boot = Gtk.RadioButton.new_with_label_from_widget(None, "Run after system start")
        self.mode_fixed = Gtk.RadioButton.new_with_label_from_widget(self.mode_boot, "Run at fixed times")
        if self.sched.get("mode") == "fixed":
            self.mode_fixed.set_active(True)
        else:
            self.mode_boot.set_active(True)
        mode_box.pack_start(self.mode_boot, False, False, 0)
        mode_box.pack_start(self.mode_fixed, False, False, 0)
        outer.pack_start(mode_box, False, False, 0)

        delay_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        delay_box.pack_start(Gtk.Label(label="Delay after boot (seconds)", xalign=0), False, False, 0)
        self.delay_spin = Gtk.SpinButton.new_with_range(0, 3600, 30)
        self.delay_spin.set_value(int(self.sched.get("boot_delay", cfg.autostart_delay)))
        delay_box.pack_start(self.delay_spin, False, False, 0)
        outer.pack_start(delay_box, False, False, 0)

        self.reboot_check = Gtk.CheckButton(label="Reboot automatically after a successful automatic update")
        self.reboot_check.set_active(bool(self.sched.get("reboot_after")))
        self.reboot_check.set_tooltip_text(
            "Not available with 'Run after system start': the reboot would "
            "start the update again at the next boot (endless loop)."
        )
        outer.pack_start(self.reboot_check, False, False, 0)
        self.mode_boot.connect("toggled", self.on_mode_changed)
        self.mode_fixed.connect("toggled", self.on_mode_changed)
        self.on_mode_changed()

        outer.pack_start(Gtk.Label(label="Fixed schedule entries (weekday, week of month, month, time)", xalign=0), False, False, 0)
        self.entry_store = Gtk.ListStore(str, str)
        self.entry_view = Gtk.TreeView(model=self.entry_store)
        for i, title in enumerate(("Enabled", "Schedule")):
            col = Gtk.TreeViewColumn(title, Gtk.CellRendererText(), text=i)
            col.set_resizable(True)
            self.entry_view.append_column(col)
        scroller = Gtk.ScrolledWindow()
        scroller.set_min_content_height(160)
        scroller.set_vexpand(True)
        scroller.add(self.entry_view)
        outer.pack_start(scroller, True, True, 0)
        self._reload_entries()

        btns = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        add_btn = Gtk.Button(label="Add")
        add_btn.connect("clicked", self.on_add_entry)
        edit_btn = Gtk.Button(label="Edit")
        edit_btn.connect("clicked", self.on_edit_entry)
        rm_btn = Gtk.Button(label="Remove")
        rm_btn.connect("clicked", self.on_remove_entry)
        btns.pack_start(add_btn, False, False, 0)
        btns.pack_start(edit_btn, False, False, 0)
        btns.pack_start(rm_btn, False, False, 0)
        outer.pack_start(btns, False, False, 0)

        note = Gtk.Label(xalign=0)
        note.set_markup("<small>Fixed schedules use a systemd timer. Boot mode uses the boot service. Automatic runs execute only the standard update routine.</small>")
        note.set_line_wrap(True)
        outer.pack_start(note, False, False, 0)
        self.show_all()

    def on_mode_changed(self, *_args):
        # Reboot after an automatic update is only safe for fixed schedules.
        # With "Run after system start" it would cause a reboot loop.
        boot = self.mode_boot.get_active()
        if boot:
            self.reboot_check.set_active(False)
        self.reboot_check.set_sensitive(not boot)

    def _reload_entries(self):
        self.entry_store.clear()
        for entry in self.sched.get("entries", []):
            self.entry_store.append(["yes" if entry.get("enabled", True) else "no", schedule.describe_entry(entry)])

    def _selected_index(self):
        model, it = self.entry_view.get_selection().get_selected()
        if it is None:
            return -1
        path = model.get_path(it)
        return path.get_indices()[0] if path else -1

    def on_add_entry(self, *_args):
        dlg = ScheduleEntryDialog(self)
        if dlg.run() == Gtk.ResponseType.OK:
            self.sched.setdefault("entries", []).append(dlg.value())
            self._reload_entries()
        dlg.destroy()

    def on_edit_entry(self, *_args):
        idx = self._selected_index()
        if idx < 0:
            return
        dlg = ScheduleEntryDialog(self, self.sched["entries"][idx])
        if dlg.run() == Gtk.ResponseType.OK:
            self.sched["entries"][idx] = dlg.value()
            self._reload_entries()
        dlg.destroy()

    def on_remove_entry(self, *_args):
        idx = self._selected_index()
        if idx < 0:
            return
        self.sched["entries"].pop(idx)
        self._reload_entries()

    def values(self):
        sched = schedule.normalize_schedule(self.sched)
        sched["enabled"] = self.schedule_enabled.get_active()
        sched["mode"] = "fixed" if self.mode_fixed.get_active() else "boot"
        sched["boot_delay"] = int(self.delay_spin.get_value())
        if sched["mode"] == "boot":
            sched["reboot_after"] = False
        else:
            sched["reboot_after"] = self.reboot_check.get_active()
        return {
            "download_dir": self.folder_button.get_filename() or self.cfg.download_dir,
            "notify": self.notify_check.get_active(),
            "schedule": sched,
        }


def _apply_system_theme():
    """Adapts the window colours to the system colour scheme.

    GTK alone does not follow the desktop's dark mode on every
    distribution (e.g. KDE without a configured GTK style shows a
    light window even in a dark session). The preference is therefore
    read explicitly:

      1. an already dark GTK theme name wins (nothing to do),
      2. the freedesktop portal colour scheme (KDE, GNOME, ...),
      3. KDE's kdeglobals colour scheme as a fallback,
      4. no information at all -> dark (the project's fallback design).

    An explicit GTK_THEME environment variable is always respected.
    """
    if os.environ.get("GTK_THEME"):
        return
    settings = Gtk.Settings.get_default()
    if settings is None:
        # No display connection (headless start / GTK could not
        # initialize): nothing to adapt - creating the window later
        # reports display problems with a clear message of its own.
        return
    theme = (settings.get_property("gtk-theme-name") or "").lower()
    if "dark" in theme or "black" in theme:
        return
    dark = None  # None = unknown, True/False = clear answer
    try:
        bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        reply = bus.call_sync(
            "org.freedesktop.portal.Desktop",
            "/org/freedesktop/portal/desktop",
            "org.freedesktop.portal.Settings",
            "Read",
            GLib.Variant("(ss)", ("org.freedesktop.appearance", "color-scheme")),
            GLib.VariantType("(v)"),
            Gio.DBusCallFlags.NONE,
            2000,
            None,
        )
        value = reply.unpack()[0].unpack()
        if value == 1:
            dark = True
        elif value == 2:
            dark = False
    except Exception:  # noqa: BLE001 - detection is best effort
        dark = None
    if dark is None:
        # KDE fallback: the colour scheme name in the invoking user's
        # kdeglobals (the GUI often runs as root via pkexec).
        try:
            uid = int(os.environ.get("PKEXEC_UID") or os.environ.get("SUDO_UID") or os.getuid())
            home = pwd.getpwuid(uid).pw_dir
        except (KeyError, ValueError):
            home = os.path.expanduser("~")
        try:
            with open(os.path.join(home, ".config", "kdeglobals"), "r", encoding="utf-8", errors="replace") as handle:
                text = handle.read()
        except OSError:
            text = ""
        scheme = ""
        in_general = False
        for line in text.splitlines():
            stripped = line.strip()
            if stripped.startswith("[") and stripped.endswith("]"):
                in_general = stripped == "[General]"
                continue
            if in_general and stripped.lower().startswith("colorscheme="):
                scheme = stripped.split("=", 1)[1].strip().lower()
                break
        if scheme:
            dark = "dark" in scheme or "black" in scheme
    if dark is None or dark:
        settings.set_property("gtk-application-prefer-dark-theme", True)


class LinuxUpdaterWindow(Gtk.Window):
    def __init__(self, cfg_path=None):
        Gtk.Window.__init__(self, title="Linux Updater")
        self.cfg_path = cfg_path
        self.cfg = config.Config.load(cfg_path)
        self.set_default_size(1040, 720)
        self.connect("destroy", Gtk.main_quit)

        self.queue = queue.Queue()
        self.runner = None
        self.thread = None
        self.running = False
        self.finished = False
        self.steps = []
        self.summary = {"ok": 0, "failed": 0, "skipped": 0, "info": 0}
        self.done_text = ""
        self.result = {}
        self.post_result = {}

        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        self.add(outer)

        header = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
        header.set_border_width(14)
        title = Gtk.Label(xalign=0)
        title.set_markup("<span size='x-large' weight='bold'>Linux Updater</span>")
        subtitle = Gtk.Label(xalign=0, label=config.APP_TAGLINE)
        header.pack_start(title, False, False, 0)
        header.pack_start(subtitle, False, False, 0)
        outer.pack_start(header, False, False, 0)

        toolbar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        toolbar.set_border_width(10)
        self.start_button = Gtk.Button(label="Start update")
        self.start_button.connect("clicked", self.on_start)
        self.cancel_button = Gtk.Button(label="Cancel")
        self.cancel_button.set_sensitive(False)
        self.cancel_button.connect("clicked", self.on_cancel)
        self.edit_button = Gtk.Button(label="Edit steps")
        self.edit_button.connect("clicked", self.on_edit)
        self.settings_button = Gtk.Button(label="Settings")
        self.settings_button.connect("clicked", self.on_settings)
        self.log_button = Gtk.Button(label="Open log folder")
        self.log_button.connect("clicked", self.on_open_log)
        self.sources_button = Gtk.Button(label="Identify software sources")
        self.sources_button.connect("clicked", self.on_sources)
        for button in (self.start_button, self.cancel_button, self.edit_button,
                       self.settings_button, self.sources_button, self.log_button):
            toolbar.pack_start(button, False, False, 0)
        outer.pack_start(toolbar, False, False, 0)

        self.progress = Gtk.ProgressBar()
        self.progress.set_show_text(True)
        self.progress.set_text("Ready")
        self.progress.set_margin_start(12)
        self.progress.set_margin_end(12)
        outer.pack_start(self.progress, False, False, 0)

        self.step_store = Gtk.ListStore(str, str)
        self.step_tree = Gtk.TreeView(model=self.step_store)
        for index, title_text in enumerate(("Step", "Status")):
            renderer = Gtk.CellRendererText()
            column = Gtk.TreeViewColumn(title_text, renderer, text=index)
            column.set_resizable(True)
            self.step_tree.append_column(column)
        step_scroller = Gtk.ScrolledWindow()
        step_scroller.set_min_content_height(150)
        step_scroller.set_hexpand(True)
        step_scroller.add(self.step_tree)
        step_scroller.set_margin_start(12)
        step_scroller.set_margin_end(12)
        step_scroller.set_margin_top(8)
        outer.pack_start(step_scroller, False, False, 0)

        self.output_expander = Gtk.Expander(label="Command output (click to open)")
        self.output_expander.set_expanded(False)
        self.output_expander.set_margin_start(12)
        self.output_expander.set_margin_end(12)
        self.output_expander.set_margin_top(8)
        output_scroller = Gtk.ScrolledWindow()
        output_scroller.set_min_content_height(220)
        self.output_view = Gtk.TextView()
        self.output_view.set_editable(False)
        self.output_view.set_cursor_visible(False)
        self.output_view.modify_font(Pango.FontDescription("monospace 9"))
        output_scroller.add(self.output_view)
        self.output_expander.add(output_scroller)
        outer.pack_start(self.output_expander, True, True, 0)

        self.status_label = Gtk.Label(xalign=0)
        self.status_label.set_margin_start(12)
        self.status_label.set_margin_end(12)
        self.status_label.set_margin_top(6)
        self.status_label.set_margin_bottom(6)
        outer.pack_start(self.status_label, False, False, 0)

        footer = Gtk.Label(xalign=0.5, label=config.BRANDING)
        footer.set_margin_start(6)
        footer.set_margin_end(6)
        footer.set_margin_top(3)
        footer.set_margin_bottom(6)
        outer.pack_start(footer, False, False, 0)

        self.refresh_status()

    def refresh_status(self):
        self.cfg = config.Config.load(self.cfg_path)
        sched = schedule.normalize_schedule(getattr(self.cfg, "schedule", None))
        if sched.get("enabled"):
            mode = "boot" if sched.get("mode") == "boot" else "fixed (%d)" % len(sched.get("entries", []))
        else:
            mode = "off"
        self.status_label.set_text(
            "Steps: %s   |   Download folder: %s   |   Schedule: %s   |   Reboot after: %s"
            % (
                config.STEPS_FILE,
                self.cfg.download_dir,
                mode,
                "yes" if sched.get("reboot_after") else "no",
            )
        )

    def append_output(self, text):
        buffer = self.output_view.get_buffer()
        end = buffer.get_end_iter()
        buffer.insert(end, text + "\n")
        mark = buffer.create_mark(None, buffer.get_end_iter(), False)
        self.output_view.scroll_to_mark(mark, 0.0, False, 0.0, 1.0)

    def refresh_step_store(self):
        self.step_store.clear()
        for step in self.steps:
            self.step_store.append([step["name"], step["status"]])

    def on_start(self, *_args):
        if self.running:
            return
        steps.ensure_steps()
        ok, message = steps.validate_steps(path=config.STEPS_FILE)
        if not ok:
            self.show_message("The steps script contains a syntax error.", message, Gtk.MessageType.ERROR)
            return
        if not self.confirm_start():
            return
        self.cfg.ensure_dirs()
        self.output_view.get_buffer().set_text("")
        self.step_store.clear()
        self.steps = []
        self.summary = {"ok": 0, "failed": 0, "skipped": 0}
        self.done_text = ""
        self.result = {}
        self.post_result = {}
        self.finished = False
        self.running = True
        self.start_button.set_sensitive(False)
        self.edit_button.set_sensitive(False)
        self.settings_button.set_sensitive(False)
        self.cancel_button.set_sensitive(True)
        self.progress.set_fraction(0.0)
        self.progress.set_text("Starting...")
        self.status_label.set_text("Update running...")
        env = {
            "LINUXUPDATER_DOWNLOAD_DIR": self.cfg.download_dir,
            "LINUXUPDATER_TOOLS": config.TOOLS_DIR,
            "LINUXUPDATER_NOTIFY": "1" if self.cfg.notify else "0",
            "LINUXUPDATER_CONFIG": self.cfg.path,
        }
        self.runner = runner.UpdateRunner(
            steps_path=config.STEPS_FILE,
            env=env,
            callback=lambda kind, payload: self.queue.put((kind, payload)),
        )
        self.thread = threading.Thread(target=self.runner.run, daemon=True)
        self.thread.start()
        GLib.timeout_add(100, self.drain)

    def confirm_start(self):
        """Pre-update notice: 'Go' / 'Abort'. Updates can restart programs,
        virtual machines and containers or even the whole computer - the
        user should close everything important BEFORE the run starts."""
        dialog = Gtk.MessageDialog(
            transient_for=self,
            modal=True,
            message_type=Gtk.MessageType.WARNING,
            buttons=Gtk.ButtonsType.NONE,
            text="Before the updates start",
        )
        dialog.format_secondary_text(
            "Updates are about to be installed.\n\n"
            "Please close virtual machines, containers and open programs NOW. "
            "Updates can restart them or the whole computer.\n\n"
            "It is also recommended to create a SYSTEM BACKUP before the "
            "updates, so no unforeseen complications can arise.\n\n"
            "Start the updates now?"
        )
        dialog.add_button("Abort", Gtk.ResponseType.CANCEL)
        dialog.add_button("Go", Gtk.ResponseType.OK)
        dialog.set_default_response(Gtk.ResponseType.CANCEL)
        response = dialog.run()
        dialog.destroy()
        return response == Gtk.ResponseType.OK

    def on_sources(self, *_args):
        """Identify software sources: where does the installed software
        come from? Opens a window with one tab per source."""
        dialog = Gtk.Dialog(
            title="Software sources", transient_for=self, modal=True
        )
        dialog.set_default_size(720, 520)
        dialog.add_button("Close", Gtk.ResponseType.CLOSE)

        status = Gtk.Label(xalign=0)
        status.set_text("Analyzing installed software...")
        box = dialog.get_content_area()
        box.set_spacing(8)
        box.set_margin_start(12)
        box.set_margin_end(12)
        box.set_margin_top(12)
        box.set_margin_bottom(12)
        box.pack_start(status, False, False, 0)

        notebook = Gtk.Notebook()
        box.pack_start(notebook, True, True, 0)

        def fill(data):
            # The data was already collected in the background thread and
            # is only RENDERED here. (Before, fill() collected everything
            # AGAIN on the GUI thread, and the tab pages - added after
            # the dialog was already shown - were never made visible:
            # the counts line appeared, the lists below stayed empty and
            # the "Own updater" tab seemed missing.)
            groups = (
                ("System software (system update)", data["system"],
                 "Packages from the online repositories (apt / dnf / pacman), "
                 "updated by the 'System packages' step:"),
                ("Via Flatpak", data["flatpak"],
                 "Apps installed as Flatpaks:"),
                ("Via Snap", data["snap"],
                 "Apps installed as Snaps:"),
                ("As AppImage", data["appimage"],
                 "AppImage files in /opt, /usr/local/bin and the home folder:"),
                ("Other sources", data["other"],
                 "Foreign packages (e.g. AUR builds) and user-installed "
                 "Python packages (pipx / pip --user):"),
            )
            for title, entries, note in groups:
                page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
                page.set_margin_start(10)
                page.set_margin_end(10)
                page.set_margin_top(8)
                page.set_margin_bottom(8)
                head = Gtk.Label(xalign=0)
                head.set_text(note)
                head.set_line_wrap(True)
                page.pack_start(head, False, False, 0)
                scroller = Gtk.ScrolledWindow()
                scroller.set_hexpand(True)
                scroller.set_vexpand(True)
                view = Gtk.TextView()
                view.set_monospace(True)
                view.set_editable(False)
                view.set_cursor_visible(False)
                view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
                if entries:
                    text = "\n".join(entries)
                else:
                    text = "(nothing found)"
                view.get_buffer().set_text(text)
                scroller.add(view)
                page.pack_start(scroller, True, True, 0)
                page.show_all()
                notebook.append_page(page, Gtk.Label(label=title))
            status.set_text(
                "Done: %d system packages, %d Flatpaks, %d Snaps, "
                "%d AppImages, %d other entries." % (
                    len(data["system"]), len(data["flatpak"]),
                    len(data["snap"]), len(data["appimage"]),
                    len(data["other"]),
                )
            )

            # ---- interactive tab: software with its OWN update function ----
            self_page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
            self_page.set_margin_start(10)
            self_page.set_margin_end(10)
            self_page.set_margin_top(8)
            self_page.set_margin_bottom(8)

            self_intro = Gtk.Label(xalign=0)
            self_intro.set_line_wrap(True)
            self_intro.set_text(
                "Software that updates ITSELF (its own update function in "
                "the program). After an update run these programs can be "
                "opened one by one - every opening is confirmed "
                "individually, so the computer is never overloaded."
            )
            self_page.pack_start(self_intro, False, False, 0)

            store = Gtk.ListStore(str, str)
            for entry in list(getattr(self.cfg, "self_updaters", []) or []):
                store.append([str(entry[0]), str(entry[1])])
            view = Gtk.TreeView(model=store)
            view.set_hexpand(True)
            view.set_vexpand(True)
            view.append_column(Gtk.TreeViewColumn(
                "Name", Gtk.CellRendererText(), text=0))
            view.append_column(Gtk.TreeViewColumn(
                "Open command", Gtk.CellRendererText(), text=1))
            scroll = Gtk.ScrolledWindow()
            scroll.set_hexpand(True)
            scroll.set_vexpand(True)
            scroll.add(view)
            self_page.pack_start(scroll, True, True, 0)

            name_entry = Gtk.Entry()
            name_entry.set_placeholder_text("Name")
            name_entry.set_hexpand(True)
            cmd_entry = Gtk.Entry()
            cmd_entry.set_placeholder_text("Open command (e.g. /usr/bin/tool)")
            cmd_entry.set_hexpand(True)

            def _selected_row():
                model, tree_iter = view.get_selection().get_selected()
                return (model, tree_iter) if tree_iter is not None else (None, None)

            def _add_entry(*_a):
                name = name_entry.get_text().strip()
                command = cmd_entry.get_text().strip()
                if not name or not command:
                    return
                store.append([name, command])
                name_entry.set_text("")
                cmd_entry.set_text("")

            def _remove_entry(*_a):
                model, tree_iter = _selected_row()
                if tree_iter is not None:
                    store.remove(tree_iter)

            def _save_entries(*_a):
                entries = []
                for row in store:
                    entries.append([row[0], row[1]])
                self.cfg.self_updaters = entries
                self.cfg.save()
                status.set_text("Own-updater list saved.")

            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
            row.pack_start(name_entry, False, False, 0)
            row.pack_start(cmd_entry, True, True, 0)
            add_btn = Gtk.Button(label="Add")
            add_btn.connect("clicked", _add_entry)
            remove_btn = Gtk.Button(label="Remove selected")
            remove_btn.connect("clicked", _remove_entry)
            save_btn = Gtk.Button(label="Save list")
            save_btn.connect("clicked", _save_entries)
            row.pack_start(add_btn, False, False, 0)
            row.pack_start(remove_btn, False, False, 0)
            row.pack_start(save_btn, False, False, 0)
            self_page.pack_start(row, False, False, 0)

            self_page.show_all()
            notebook.append_page(self_page, Gtk.Label(label="Own updater"))

        def worker():
            data = sources.collect()
            GLib.idle_add(fill, data)

        import threading
        threading.Thread(target=worker, daemon=True).start()
        dialog.show_all()
        dialog.run()
        dialog.destroy()

    def on_cancel(self, *_args):
        if self.runner and self.running:
            self.cancel_button.set_sensitive(False)
            self.status_label.set_text("Cancelling...")
            self.runner.cancel()

    def drain(self):
        done = False
        while True:
            try:
                kind, payload = self.queue.get_nowait()
            except queue.Empty:
                break
            if kind == "total":
                continue
            if kind == "step_begin":
                self.steps.append({"name": payload, "status": "running"})
                self.refresh_step_store()
                self.status_label.set_text("Running: %s" % payload)
            elif kind == "step_end":
                for step in reversed(self.steps):
                    if step["name"] == payload["name"] and step["status"] == "running":
                        step["status"] = payload["status"]
                        break
                self.refresh_step_store()
            elif kind == "progress":
                # The steps script owns the first 60 % of the bar - the
                # post-run phases (Docker, self-updating programs,
                # manual downloads) drive it to 100 %.
                self.progress.set_fraction(
                    max(0.0, min(1.0, payload / 100.0)) * 0.6)
                self.progress.set_text("Steps: %d%%" % payload)
            elif kind == "note":
                self.append_output("Note: " + payload)
            elif kind == "output":
                self.append_output(payload)
            elif kind == "summary":
                self.summary = payload
            elif kind == "done_text":
                self.done_text = payload
            elif kind == "error":
                self.append_output("Error: " + payload)
            elif kind == "done":
                self.result = payload
                done = True
        if done or self.finished:
            if done and not self.result.get("cancelled"):
                self._post_run_flow()
            else:
                self.finish()
            return False
        return True

    def finish(self):
        if not self.running:
            return
        self.running = False
        self.finished = True
        self.start_button.set_sensitive(True)
        self.edit_button.set_sensitive(True)
        self.settings_button.set_sensitive(True)
        self.cancel_button.set_sensitive(False)
        self.progress.set_fraction(1.0)
        summary = self.summary or (self.result.get("summary") if self.result else {}) or {}
        text = "Finished: %s ok, %s failed, %s skipped, %s info." % (
            summary.get("ok", 0),
            summary.get("failed", 0),
            summary.get("skipped", 0),
            summary.get("info", 0),
        )
        if self.result.get("cancelled"):
            text = "Cancelled. " + text
        # The post-run phases (Docker, self-updating programs, manual
        # downloads) are part of the final report: the run is only done
        # when EVERYTHING has run (user report 2026-12-31: the report
        # used to claim completion right after the last step).
        post_lines = self._post_report_lines()
        self.progress.set_text("Finished")
        self.status_label.set_text(
            text if not post_lines
            else "%s | Post-processing (Docker, own updater, downloads) complete." % text)
        if post_lines:
            text += "\n" + "\n".join(post_lines)
        details = "\n".join("%-28s %s" % (step["name"], step["status"]) for step in self.steps)
        # Final report additions: restart recommendation, the reminder
        # that ONLY the user-defined updates were applied, and the
        # responsibility note for software with its own updater or manual
        # updates (reference to the corresponding tab).
        advice = (
            "\n\nRecommended: restart the system now so every update "
            "takes full effect."
            "\nOnly the updates you defined were applied."
            "\nPlease check yourself that no software was forgotten: "
            "programs with their own updater or manual updates must be "
            "updated by you (see the \"Own updater\" tab and the "
            "manual download list in the steps script)."
        )
        self.show_message(
            "Update finished",
            text + advice + ("\n\n" + details if details else ""),
            Gtk.MessageType.WARNING if summary.get("failed", 0) else Gtk.MessageType.INFO,
        )

    def _post_report_lines(self):
        """Result lines of the post-run phases for the final report."""
        lines = []
        docker_result = self.post_result.get("docker")
        if isinstance(docker_result, dict):
            if docker_result.get("error"):
                lines.append("Docker containers: maintenance failed - %s"
                             % docker_result["error"])
            elif docker_result.get("images"):
                lines.append(
                    "Docker containers: %d of %d image(s) updated, "
                    "%d of %d container(s) restarted."
                    % (docker_result.get("updated", 0), docker_result.get("images", 0),
                       docker_result.get("restarted", 0), docker_result.get("active", 0)))
            else:
                lines.append("Docker containers: no containers present.")
        elif docker_result:
            lines.append(str(docker_result))
        self_result = self.post_result.get("self")
        if self_result is not None:
            lines.append("Self-updating programs: %d of %d opened."
                         % (self_result.get("opened", 0), self_result.get("total", 0)))
        downloads_result = self.post_result.get("downloads")
        if self.post_result:
            if downloads_result is None:
                lines.append("Manual downloads: none (empty list or aborted).")
            else:
                lines.append("Manual downloads: %d ok, %d failed."
                             % (downloads_result.get("ok", 0),
                                downloads_result.get("failed", 0)))
        return lines

    def _set_step_status(self, name, status):
        """Updates the LAST step with the given name and redraws the list."""
        for step in reversed(self.steps):
            if step["name"] == name:
                step["status"] = status
                break
        self.refresh_step_store()

    def _post_progress(self, fraction, text):
        self.progress.set_fraction(max(0.0, min(1.0, fraction)))
        self.progress.set_text(text)
        return False

    def _post_run_flow(self):
        """Everything that follows AFTER the steps script: Docker
        maintenance, the self-updating programs and the manual downloads.
        They appear as steps in the step list, drive the progress bar
        and land in the final report - the run is only "finished" when
        EVERYTHING is done. (Before, these phases ran invisibly AFTER
        the report had already claimed completion.)"""
        self.cancel_button.set_sensitive(False)
        self.post_result = {}
        for name in (POST_STEP_DOCKER, POST_STEP_SELF, POST_STEP_DOWNLOADS):
            self.steps.append({"name": name, "status": "pending"})
        self.refresh_step_store()
        self.progress.set_fraction(0.6)
        self.progress.set_text("Steps complete - continuing ...")
        self.status_label.set_text("Docker container maintenance ...")
        self._set_step_status(POST_STEP_DOCKER, "running")
        self._docker_phase()

    def _docker_phase(self):
        """Docker maintenance as a POST-RUN PHASE (before: a loose
        background thread that no status bar and no report mentioned).
        Stops ALL active containers, pulls fresh images for every
        container (stopped ones too) and restarts exactly the previously
        ACTIVE ones - in a background thread so the window stays alive;
        the step list and the progress bar follow along.

        NOTE (by design): "docker start" keeps a container's
        configuration. When the containers are managed with docker
        compose, the new image takes full effect at the next
        "docker compose up -d" recreation; the output says so."""
        if not shutil.which("docker"):
            self.append_output("Docker: not installed - no containers to handle.")
            self.post_result["docker"] = "Docker containers: not installed."
            self._set_step_status(POST_STEP_DOCKER, "info")
            self._self_updaters_phase()
            return

        def out(text):
            GLib.idle_add(self.append_output, text)

        def docker(args):
            return subprocess.run(["docker"] + list(args), capture_output=True,
                                  text=True, timeout=900)

        def work():
            result = {"active": 0, "images": 0, "updated": 0,
                      "restarted": 0, "error": ""}
            try:
                active = [n for n in docker(["ps", "--format", "{{.Names}}"]).stdout.split() if n]
                result["active"] = len(active)
                if not active:
                    out("Docker: no active containers - nothing to stop.")
                else:
                    out("Docker: stopping all active containers ...")
                    for name in active:
                        docker(["stop", name])
                    out("Docker: stopped %d container(s)." % len(active))

                # Update the images of ALL containers (stopped ones too).
                names = [n for n in docker(["ps", "-a", "--format", "{{.Names}}"]).stdout.split() if n]
                result["images"] = len(names)
                for index, name in enumerate(names, start=1):
                    image = docker(["inspect", "-f", "{{.Config.Image}}", name]).stdout.strip()
                    if image:
                        pull = docker(["pull", image])
                        if pull.returncode == 0:
                            result["updated"] += 1
                            out("Docker: image updated: %s" % image)
                        else:
                            out(
                                "Docker: could not update image %s: %s"
                                % (image, (pull.stderr or pull.stdout).strip()[:120])
                            )
                    GLib.idle_add(self._post_progress,
                                  0.6 + 0.2 * index / max(1, len(names)),
                                  "Docker: image %d/%d" % (index, len(names)))
                if names:
                    out("Docker: %d of %d image(s) updated." % (result["updated"], len(names)))

                # Restart exactly the containers that were active before.
                for name in active:
                    if docker(["start", name]).returncode == 0:
                        result["restarted"] += 1
                        out("Docker: restarted: %s" % name)
                    else:
                        out("Docker: could NOT restart: %s" % name)
                if active:
                    out(
                        "Docker: %d of %d previously active container(s) restarted. "
                        "(With docker compose the new image takes full effect at the "
                        "next 'docker compose up -d' recreation.)"
                        % (result["restarted"], len(active))
                    )
            except subprocess.TimeoutExpired:
                result["error"] = ("a docker command did not answer for 15 "
                                   "minutes - the container maintenance was stopped.")
                out("Docker: " + result["error"])
            except OSError as exc:
                result["error"] = str(exc)
                out("Docker maintenance failed: %s" % exc)
            GLib.idle_add(self._docker_done, result)

        threading.Thread(target=work, daemon=True).start()

    def _docker_done(self, result):
        self.post_result["docker"] = result
        if result.get("error"):
            self._set_step_status(POST_STEP_DOCKER, "failed")
        elif result.get("images"):
            self._set_step_status(POST_STEP_DOCKER, "ok")
        else:
            self._set_step_status(POST_STEP_DOCKER, "info")
        self.progress.set_fraction(0.8)
        self.progress.set_text("Docker done")
        self._self_updaters_phase()
        return False

    def _self_updaters_phase(self):
        """Second post-run phase: the self-updating programs, each one
        confirmed individually (see the "Own updater" tab)."""
        self._set_step_status(POST_STEP_SELF, "running")
        self.status_label.set_text("Self-updating programs ...")
        opened, total = self.open_self_updaters()
        self.post_result["self"] = {"opened": opened, "total": total}
        self._set_step_status(POST_STEP_SELF, "ok" if opened else "skipped")
        self.progress.set_fraction(0.9)
        self.progress.set_text("Own updater done")
        self._manual_downloads_phase()

    def _manual_downloads_phase(self):
        """LAST post-run phase: downloads the manually updatable software
        titles one by one (the DOWNLOADS list from the steps script),
        after the user confirmed the batch."""
        self._set_step_status(POST_STEP_DOWNLOADS, "running")
        self.status_label.set_text("Manual downloads ...")
        entries = steps.read_downloads(config.STEPS_FILE)
        if not entries:
            self.append_output("Manual downloads: list is empty - nothing to download.")
            self.post_result["downloads"] = None
            self._set_step_status(POST_STEP_DOWNLOADS, "skipped")
            self.finish()
            return

        dialog = Gtk.MessageDialog(
            transient_for=self, modal=True,
            message_type=Gtk.MessageType.QUESTION, buttons=Gtk.ButtonsType.NONE,
            text="Download the manually updatable programs now?",
        )
        dialog.format_secondary_text(
            "Every entry of the manual download list is downloaded one by "
            "one into the download folder: %s" % self.cfg.download_dir
        )
        dialog.add_button("Abort", Gtk.ResponseType.CANCEL)
        dialog.add_button("Go", Gtk.ResponseType.OK)
        dialog.set_default_response(Gtk.ResponseType.CANCEL)
        response = dialog.run()
        dialog.destroy()
        if response != Gtk.ResponseType.OK:
            self.post_result["downloads"] = None
            self._set_step_status(POST_STEP_DOWNLOADS, "skipped")
            self.finish()
            return

        target_dir = self.cfg.download_dir
        try:
            os.makedirs(target_dir, exist_ok=True)
        except OSError as exc:
            self.append_output("Could not create the download folder: %s" % exc)
            self.post_result["downloads"] = {"ok": 0, "failed": len(entries)}
            self._set_step_status(POST_STEP_DOWNLOADS, "failed")
            self.finish()
            return

        import urllib.request

        def work():
            ok = 0
            failed = 0
            folders = set()
            for index, (name, url) in enumerate(entries, start=1):
                GLib.idle_add(self._post_progress,
                              0.9 + 0.1 * index / len(entries),
                              "Downloads: %d/%d" % (index, len(entries)))
                filename = url.split("?")[0].split("/")[-1] or "download"
                destination = os.path.join(target_dir, filename)
                GLib.idle_add(self.append_output, "Downloading %s ..." % name)
                error = ""
                try:
                    request = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
                    with urllib.request.urlopen(request, timeout=60) as response, open(destination, "wb") as out:
                        while True:
                            chunk = response.read(1024 * 512)
                            if not chunk:
                                break
                            out.write(chunk)
                    ok += 1
                    folders.add(target_dir)
                except Exception as exc:  # noqa: BLE001 - every failure is reported
                    failed += 1
                    error = str(exc)
                GLib.idle_add(
                    self.append_output,
                    "Download %s: %s%s" % (name, "OK" if not error else "FAILED", (" - " + error) if error else ""),
                )
            GLib.idle_add(self._manual_downloads_done, ok, failed, folders)

        threading.Thread(target=work, daemon=True).start()

    def _manual_downloads_done(self, ok, failed, folders):
        """Called after the manual downloads finished: marks the phase,
        offers to open the download folder and THEN closes the run with
        the final report."""
        self.post_result["downloads"] = {"ok": ok, "failed": failed}
        self._set_step_status(
            POST_STEP_DOWNLOADS, "failed" if not ok and failed else "ok")
        self.append_output(
            "Manual downloads: %d ok, %d failed." % (ok, failed)
        )
        if folders:
            dialog = Gtk.MessageDialog(
                transient_for=self, modal=True,
                message_type=Gtk.MessageType.QUESTION, buttons=Gtk.ButtonsType.NONE,
                text="Open the download folder now?",
            )
            dialog.add_button("No", Gtk.ResponseType.CANCEL)
            dialog.add_button("Yes", Gtk.ResponseType.OK)
            dialog.set_default_response(Gtk.ResponseType.OK)
            response = dialog.run()
            dialog.destroy()
            if response == Gtk.ResponseType.OK:
                for folder in sorted(folders):
                    if not self._open_folder(folder):
                        self.append_output("Could not open: %s" % folder)
        self.finish()
        return False

    def open_self_updaters(self):
        """Opens the configured self-updating programs one by one, each
        one confirmed separately (see the "Own updater" tab). Returns
        (opened, configured) so the phase report knows what happened."""
        entries = list(getattr(self.cfg, "self_updaters", []) or [])
        if not entries:
            self.append_output("Self-updating programs: none configured.")
            return 0, 0
        dialog = Gtk.MessageDialog(
            transient_for=self, modal=True,
            message_type=Gtk.MessageType.QUESTION, buttons=Gtk.ButtonsType.NONE,
            text="Open the self-updating programs now?",
        )
        dialog.format_secondary_text(
            "Every program asks again before it opens, "
            "so the computer is not overloaded."
        )
        dialog.add_button("Abort", Gtk.ResponseType.CANCEL)
        dialog.add_button("Go", Gtk.ResponseType.OK)
        dialog.set_default_response(Gtk.ResponseType.CANCEL)
        response = dialog.run()
        dialog.destroy()
        if response != Gtk.ResponseType.OK:
            return 0, len(entries)
        opened = 0
        for name, command in entries:
            one = Gtk.MessageDialog(
                transient_for=self, modal=True,
                message_type=Gtk.MessageType.QUESTION, buttons=Gtk.ButtonsType.NONE,
                text='Open "%s" now so it can update itself?' % name,
            )
            one.add_button("No", Gtk.ResponseType.CANCEL)
            one.add_button("Yes", Gtk.ResponseType.OK)
            one.set_default_response(Gtk.ResponseType.CANCEL)
            yes = one.run()
            one.destroy()
            if yes != Gtk.ResponseType.OK:
                continue
            try:
                if isinstance(command, (list, tuple)):
                    argv = [str(part) for part in command]
                else:
                    # Commands are entered WITH arguments ("tool --update")
                    # in the Own-updater tab - they are split like a shell
                    # would (before: the whole line was ONE argument and
                    # every call failed with ENOENT).
                    argv = shlex.split(str(command))
                # Never as root: the program must patch ITSELF in the
                # desktop user's session, not with admin rights.
                _run_on_desktop(argv)
                self.append_output("Opened: %s" % name)
                opened += 1
            except (OSError, ValueError) as exc:
                self.append_output("Could not open %s: %s" % (name, exc))
        return opened, len(entries)

    def _open_folder(self, path):
        """Opens a folder in the DESKTOP USER's file manager.

        xdg-open alone proved unreliable on current KDE (it picks the
        legacy kfmclient path or hangs inside kde-open - the "Open log
        folder" button failed exactly because of that). The freedesktop
        FileManager1 D-Bus interface opens the folder directly in the
        running file manager (Dolphin, Nautilus, ...); gio and xdg-open
        stay as fallbacks for desktops without that service. Everything
        runs AS THE DESKTOP USER, never as root (a root file manager
        refuses or fails without the user's session bus)."""
        attempts = []
        if shutil.which("dbus-send"):
            attempts.append((["dbus-send", "--session", "--print-reply",
                              "--dest=org.freedesktop.FileManager1",
                              "/org/freedesktop/FileManager1",
                              "org.freedesktop.FileManager1.ShowFolders",
                              'array:string:"file://%s"' % urllib.parse.quote(path),
                              'string:"'], True))
        if shutil.which("gio"):
            attempts.append((["gio", "open", path], False))
        attempts.append((["xdg-open", path], False))
        for argv, wait in attempts:
            try:
                process = _run_on_desktop(argv)
            except OSError as exc:
                self.append_output("Could not open %s: %s" % (path, exc))
                continue
            if not wait:
                # gio/xdg-open may keep running with the file manager:
                # fire and forget, the start alone counts as success.
                self.append_output("Opened: %s" % path)
                return True
            try:
                if process.wait(timeout=20) == 0:
                    self.append_output("Opened: %s" % path)
                    return True
            except subprocess.TimeoutExpired:
                continue
        return False

    def show_message(self, text, secondary="", kind=Gtk.MessageType.INFO):
        dialog = Gtk.MessageDialog(
            transient_for=self,
            flags=0,
            message_type=kind,
            buttons=Gtk.ButtonsType.OK,
            text=text,
        )
        if secondary:
            dialog.format_secondary_text(secondary)
        dialog.run()
        dialog.destroy()

    def on_edit(self, *_args):
        dialog = StepsEditorDialog(self)
        response = dialog.run()
        dialog.destroy()
        if response == Gtk.ResponseType.OK:
            self.refresh_status()
            self.status_label.set_text("Steps saved.")

    def on_settings(self, *_args):
        dialog = SettingsDialog(self, self.cfg)
        response = dialog.run()
        values = dialog.values()
        dialog.destroy()
        if response != Gtk.ResponseType.OK:
            return
        try:
            self.cfg.download_dir = values["download_dir"]
            self.cfg.notify = values["notify"]
            self.cfg.schedule = values["schedule"]
            self.cfg.autostart = bool(self.cfg.schedule.get("enabled")) and self.cfg.schedule.get("mode") == "boot"
            self.cfg.autostart_delay = int(self.cfg.schedule.get("boot_delay", config.DEFAULT_AUTOSTART_DELAY))
            self.cfg.ensure_dirs()
            self.cfg.save()
        except OSError as exc:
            self.show_message("Settings could not be saved.", str(exc), Gtk.MessageType.ERROR)
            return
        ok, message = schedule.apply(self.cfg.schedule)
        self.refresh_status()
        if not ok:
            self.show_message("Schedule could not be changed.", message, Gtk.MessageType.ERROR)
        else:
            self.status_label.set_text(message)

    def on_open_log(self, *_args):
        self.cfg.ensure_dirs()
        # Opens the folder AS THE DESKTOP USER through the FileManager1
        # interface (see _open_folder): as root, file managers refuse or
        # fail without the user's session bus.
        if self._open_folder(config.LOG_DIR):
            return
        self.show_message(
            "Log folder could not be opened",
            "No file manager answered the open request.\n\nPath: %s" % config.LOG_DIR,
            Gtk.MessageType.WARNING)


def main(cfg_path=None):
    if not config.require_root():
        # Not root: elevate through pkexec (menu entry, terminal without
        # sudo). The display is handed over explicitly, so the elevated
        # window opens reliably on X11 AND Wayland desktops.
        code = _relaunch_elevated()
        if code is None:
            print("Linux Updater needs root permissions and pkexec is not")
            print("available. Please run it with sudo or pkexec.")
            return 1
        return code
    adopt_desktop_session()
    _apply_system_theme()
    try:
        window = LinuxUpdaterWindow(cfg_path)
        window.show_all()
        Gtk.main()
    except Exception as exc:  # noqa: BLE001 - Gtk aborts on display errors
        print("The GTK window could not be opened: %s" % exc)
        print("Hand the display over when starting as root, for example:")
        print("  sudo env DISPLAY=$DISPLAY WAYLAND_DISPLAY=$WAYLAND_DISPLAY \\")
        print("    XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR linuxupdater --gui")
        return 1
    return 0
