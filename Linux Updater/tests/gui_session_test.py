#!/usr/bin/env python3
# Made with Open Code (AI) for the world
"""GUI verification for the Linux Updater GTK window (1.1.3 + 1.1.4 fixes).

Runs the real GTK window (ALLOW_NONROOT, sandboxed paths) and checks the
reported bugs directly:
1. "Software sources" dialog: after the analysis, ALL SIX tabs are
   visible and filled - before, pages appended after show_all() were
   never shown (empty area below the counts line, "Own updater" tab
   seemed missing) and the data was collected AGAIN on the GUI thread.
2. Docker maintenance runs in the background (GUI thread stays free).
3. Programs and folders open AS THE DESKTOP USER (runuser), never as
   root - and Own-updater commands with arguments are shell-split.
4. The session environment is adopted after sudo/pkexec and the
   pkexec relaunch exists.
5. (1.1.4) The post-run phases (Docker, self-updating programs, manual
   downloads) appear in the step list, drive the progress bar (the
   steps own the first 60 %) and land in the final report - the run is
   only "finished" when EVERYTHING has run. Folders open through the
   FileManager1 D-Bus interface (the old xdg-open call failed on KDE).
Prints PASS/FAIL lines.
"""

import os
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

SANDBOX = "/tmp/opencode/lu-gui-113"
for sub in ("etc", "var", "log", "defaults", "systemd", "downloads"):
    os.makedirs(os.path.join(SANDBOX, sub), exist_ok=True)

# A minimal steps file so the window can start without /usr/share/... .
STEPS = os.path.join(SANDBOX, "defaults", "steps.sh")
with open(STEPS, "w") as handle:
    handle.write("#!/bin/bash\n# test steps\nexit 0\n")

os.environ["LINUXUPDATER_ETC"] = os.path.join(SANDBOX, "etc")
os.environ["LINUXUPDATER_VAR"] = os.path.join(SANDBOX, "var")
os.environ["LINUXUPDATER_LOG"] = os.path.join(SANDBOX, "log")
os.environ["LINUXUPDATER_TOOLS"] = os.path.join(SANDBOX, "tools")
os.environ["LINUXUPDATER_SYSTEMD"] = os.path.join(SANDBOX, "systemd")
os.environ["LINUXUPDATER_DOWNLOAD_DIR"] = os.path.join(SANDBOX, "downloads")
os.environ["LINUXUPDATER_DEFAULT_STEPS"] = STEPS
os.environ["LINUXUPDATER_ALLOW_NONROOT"] = "1"

import gi  # noqa: E402

gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk  # noqa: E402

RESULTS = []


def check(name, condition, detail=""):
    RESULTS.append((name, bool(condition), detail))
    print(("PASS " if condition else "FAIL ") + name + ((" - " + detail) if detail else ""))


from linuxupdater import gui  # noqa: E402

FAKE_SOURCES = {
    "system": ["firefox 128.0 [repo]", "vim 9.1 [repo]"],
    "flatpak": ["org.mozilla.firefox [flathub]"],
    "snap": [],
    "appimage": ["/opt/tool.AppImage"],
    "other": ["python-something (pip)"],
}
gui.sources.collect = lambda: dict(FAKE_SOURCES)

# ---- 1. window + software sources dialog -------------------------------
window = gui.LinuxUpdaterWindow()
window.show_all()

CAPTURED = {}
ORIGINAL_RUN = Gtk.Dialog.run


def probe_run(self):
    state = {"tries": 0}

    def verify(_):
        state["tries"] += 1
        notebook = None
        for child in self.get_content_area().get_children():
            if isinstance(child, Gtk.Notebook):
                notebook = child
        ready = notebook is not None and notebook.get_n_pages() == 6
        if ready or state["tries"] >= 12:  # up to ~6 s
            # Everything is captured NOW - on_sources destroys the
            # dialog after run() returns, which empties the notebook.
            if notebook is not None:
                pages = [notebook.get_nth_page(i)
                         for i in range(notebook.get_n_pages())]
                CAPTURED["count"] = notebook.get_n_pages()
                CAPTURED["labels"] = [notebook.get_tab_label_text(p) for p in pages]
                CAPTURED["visible"] = [p.get_visible() for p in pages]
                buffer_text = ""
                for child in (pages[0].get_children() if pages else []):
                    if isinstance(child, Gtk.ScrolledWindow):
                        view = child.get_child()
                        buffer_text = view.get_buffer().get_text(
                            *view.get_buffer().get_bounds(),
                            include_hidden_chars=False)
                CAPTURED["first_text"] = buffer_text
            self.response(Gtk.ResponseType.CLOSE)
            return False
        return True  # try again in 500 ms

    GLib.timeout_add(500, verify, None)
    return ORIGINAL_RUN(self)


Gtk.Dialog.run = probe_run
try:
    window.on_sources()
finally:
    Gtk.Dialog.run = ORIGINAL_RUN

check("sources-tabs-count", CAPTURED.get("count") == 6,
      "%s pages" % CAPTURED.get("count"))
if CAPTURED.get("count"):
    check("sources-pages-visible", all(CAPTURED["visible"]),
          str(CAPTURED["visible"]))
    check("own-updater-tab-present", "Own updater" in CAPTURED["labels"],
          str(CAPTURED["labels"]))
    # The list below the counts line must have CONTENT (was empty before).
    check("sources-list-filled", "firefox 128.0" in CAPTURED.get("first_text", ""),
          CAPTURED.get("first_text", "")[:60])

# ---- 2. docker maintenance in the background ---------------------------
check("docker-background-thread",
      "threading.Thread(target=work" in open(os.path.join(ROOT, "linuxupdater", "gui.py")).read())

# ---- 3. helper functions (simulated root) ------------------------------
SAVED_GETEUID = gui.os.geteuid
CAPTURED_POPEN = []
SAVED_POPEN = gui.subprocess.Popen


def fake_popen(argv, *_a, **_k):
    CAPTURED_POPEN.append(list(argv))

    class _Fake:
        pass

    return _Fake()


gui.subprocess.Popen = fake_popen
gui.os.geteuid = lambda: 0
os.environ["SUDO_USER"] = "admin"
os.environ.pop("PKEXEC_UID", None)
try:
    info = gui.desktop_user()
    check("desktop-user-detected", info is not None and info[0] == "admin", str(info))

    gui._run_on_desktop(["xdg-open", "/tmp"])
    argv = CAPTURED_POPEN[-1]
    check("xdg-open-as-user", argv[:6] == ["runuser", "-u", "admin", "--", "env",
          "XDG_RUNTIME_DIR=/run/user/1000"], str(argv[:6]))
    check("session-bus-forwarded",
          any(a.startswith("DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000")
              for a in argv), "bus var found")

    # Own-updater commands are shell-split and open as the user.
    window.cfg.self_updaters = [["Tool X", "tool --update"]]
    ORIGINAL_MESSAGE = Gtk.MessageDialog

    class _AutoMessage(Gtk.MessageDialog):
        def run(self):
            return Gtk.ResponseType.OK

    gui.Gtk.MessageDialog = _AutoMessage
    try:
        window.open_self_updaters()
    finally:
        gui.Gtk.MessageDialog = ORIGINAL_MESSAGE
    check("self-updater-command-split",
          CAPTURED_POPEN and CAPTURED_POPEN[-1][-2:] == ["tool", "--update"],
          str(CAPTURED_POPEN[-1] if CAPTURED_POPEN else []))
    check("self-updater-opens-as-user",
          CAPTURED_POPEN and CAPTURED_POPEN[-1][0] == "runuser",
          str(CAPTURED_POPEN[-1][:2] if CAPTURED_POPEN else []))
finally:
    gui.os.geteuid = SAVED_GETEUID
    gui.subprocess.Popen = SAVED_POPEN
    os.environ.pop("SUDO_USER", None)

# ---- 4. session adoption + relaunch -------------------------------------
saved = {k: os.environ.get(k) for k in
         ("XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS", "WAYLAND_DISPLAY", "DISPLAY")}
gui.os.geteuid = lambda: 0
os.environ["PKEXEC_UID"] = "1000"
for key in saved:
    os.environ.pop(key, None)
try:
    gui.adopt_desktop_session()
    check("session-adopted",
          os.environ.get("XDG_RUNTIME_DIR") == "/run/user/1000"
          and os.environ.get("DBUS_SESSION_BUS_ADDRESS", "").endswith("/run/user/1000/bus")
          and os.environ.get("WAYLAND_DISPLAY") == "wayland-0",
          str((os.environ.get("XDG_RUNTIME_DIR"),
               os.environ.get("DBUS_SESSION_BUS_ADDRESS"),
               os.environ.get("WAYLAND_DISPLAY"))))
finally:
    gui.os.geteuid = SAVED_GETEUID
    os.environ.pop("PKEXEC_UID", None)
    for key, value in saved.items():
        if value is not None:
            os.environ[key] = value

# "No display -> no relaunch": the display variables are cleared for
# this check - with a live display _relaunch_elevated would REALLY call
# pkexec (and wait for a password dialog).
SAVED_DISPLAY = {k: os.environ.get(k) for k in ("DISPLAY", "WAYLAND_DISPLAY")}
for key in SAVED_DISPLAY:
    os.environ.pop(key, None)
try:
    check("relaunch-needs-display", gui._relaunch_elevated() is None,
          "no display -> no relaunch")
finally:
    for key, value in SAVED_DISPLAY.items():
        if value is not None:
            os.environ[key] = value

# ---- 5. post-run phases: step list, progress bar, final report (1.1.4) ----
window.progress.set_fraction(0.0)
window.queue.put(("progress", 100))
window.queue.put(("progress", 50))
window.drain()
check("progress-scaled-to-steps-share",
      abs(window.progress.get_fraction() - 0.3) < 0.001,
      str(window.progress.get_fraction()))
check("progress-shows-steps-text",
      window.progress.get_text() == "Steps: 50%", window.progress.get_text())

REPORTS = []
window.show_message = lambda *a, **k: REPORTS.append(a)
window.cfg.self_updaters = []  # section 3 left entries here - real
# dialogs would block the unattended test run
SAVED_WHICH = gui.shutil.which
gui.shutil.which = lambda name: None if name == "docker" else SAVED_WHICH(name)
window.running = True  # as if a steps run had just completed
try:
    window._post_run_flow()
finally:
    gui.shutil.which = SAVED_WHICH
statuses = {step["name"]: step["status"] for step in window.steps}
check("post-steps-in-list",
      gui.POST_STEP_DOCKER in statuses and gui.POST_STEP_SELF in statuses
      and gui.POST_STEP_DOWNLOADS in statuses, str(sorted(statuses)))
check("docker-phase-info-without-docker",
      statuses.get(gui.POST_STEP_DOCKER) == "info", str(statuses))
check("self-phase-skipped-without-entries",
      statuses.get(gui.POST_STEP_SELF) == "skipped", str(statuses))
check("downloads-phase-skipped-without-list",
      statuses.get(gui.POST_STEP_DOWNLOADS) == "skipped", str(statuses))
check("finish-only-after-all-phases",
      window.finished and not window.running, "running=%s finished=%s" % (window.running, window.finished))
check("progress-full-at-finish",
      abs(window.progress.get_fraction() - 1.0) < 0.001,
      str(window.progress.get_fraction()))
report_text = " ".join(str(part) for entry in REPORTS for part in entry if isinstance(part, str))
check("report-covers-post-phases",
      "Docker containers: not installed" in report_text
      and "Self-updating programs: 0 of 0 opened" in report_text
      and "Manual downloads: none" in report_text,
      report_text[:160])
check("status-bar-mentions-post-processing",
      "Post-processing (Docker, own updater, downloads) complete"
      in window.status_label.get_text(), window.status_label.get_text()[:80])

# _open_folder prefers the freedesktop FileManager1 D-Bus interface
# (the plain xdg-open call failed on current KDE: legacy kfmclient path).
CAPTURED_OPEN = []
SAVED_RUNNER = gui._run_on_desktop


class _FakeProcess:
    def wait(self, timeout=None):
        return 0


def fake_desktop_runner(argv):
    CAPTURED_OPEN.append(list(argv))
    return _FakeProcess()


gui._run_on_desktop = fake_desktop_runner
try:
    folder_ok = window._open_folder("/var/log/linuxupdater")
finally:
    gui._run_on_desktop = SAVED_RUNNER
check("folder-via-filemanager1",
      folder_ok and CAPTURED_OPEN and CAPTURED_OPEN[0][0] == "dbus-send"
      and any(part == "array:string:file:///var/log/linuxupdater"
              for part in CAPTURED_OPEN[0]),
      str(CAPTURED_OPEN[0][:7] if CAPTURED_OPEN else []))

window.destroy()
failed = [name for name, ok, _d in RESULTS if not ok]
print()
print("GUI TEST: %d/%d checks passed" % (len(RESULTS) - len(failed), len(RESULTS)))
if failed:
    print("FAILED: " + ", ".join(failed))
sys.exit(0 if not failed else 1)
