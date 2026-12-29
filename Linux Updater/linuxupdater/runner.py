# Made with Open Code (AI) for the world
"""Run the editable steps script and translate its progress markers."""

import os
import signal
import subprocess
import time

from . import config, steps

MARKERS = ("@@TOTAL|", "@@STEP_BEGIN|", "@@STEP_END|", "@@PROGRESS|", "@@NOTE|", "@@SUMMARY|", "@@DONE|")


class UpdateRunner(object):
    def __init__(self, steps_path=None, env=None, callback=None):
        self.steps_path = steps.ensure_steps(steps_path)
        self.env = env or {}
        self.callback = callback or (lambda kind, payload: None)
        self.process = None
        self.cancelled = False
        self.summary = {"ok": 0, "failed": 0, "skipped": 0, "info": 0}
        self.done_text = ""

    def _emit(self, kind, payload=None):
        try:
            self.callback(kind, payload)
        except Exception:
            pass

    def _handle(self, line):
        if line.startswith("@@TOTAL|"):
            try:
                self._emit("total", int(line.split("|", 1)[1]))
            except ValueError:
                pass
            return
        if line.startswith("@@STEP_BEGIN|"):
            self._emit("step_begin", line.split("|", 1)[1])
            return
        if line.startswith("@@STEP_END|"):
            parts = line.split("|", 2)
            if len(parts) == 3:
                self._emit("step_end", {"name": parts[1], "status": parts[2]})
            return
        if line.startswith("@@PROGRESS|"):
            try:
                self._emit("progress", int(line.split("|", 1)[1]))
            except ValueError:
                pass
            return
        if line.startswith("@@NOTE|"):
            self._emit("note", line.split("|", 1)[1])
            return
        if line.startswith("@@SUMMARY|"):
            parts = line.split("|", 4)
            if len(parts) >= 4:
                try:
                    self.summary = {
                        "ok": int(parts[1]),
                        "failed": int(parts[2]),
                        "skipped": int(parts[3]),
                        "info": int(parts[4]) if len(parts) >= 5 else 0,
                    }
                except ValueError:
                    pass
                self._emit("summary", dict(self.summary))
            return
        if line.startswith("@@DONE|"):
            self.done_text = line.split("|", 1)[1]
            self._emit("done_text", self.done_text)
            return
        self._emit("output", line)

    def run(self):
        env = os.environ.copy()
        env.update(self.env)
        env.setdefault("PYTHONUNBUFFERED", "1")
        env["LINUXUPDATER_STEPS"] = self.steps_path
        try:
            self.process = subprocess.Popen(
                [os.environ.get("LINUXUPDATER_BASH", "bash"), self.steps_path],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL,
                text=True,
                bufsize=1,
                start_new_session=True,
                env=env,
            )
        except OSError as exc:
            self._emit("error", str(exc))
            self._emit("done", {"returncode": 127, "summary": self.summary, "done": str(exc), "cancelled": False})
            return {"returncode": 127, "summary": self.summary, "done": str(exc), "cancelled": False}
        stdout = self.process.stdout
        try:
            for line in stdout:
                self._handle(line.rstrip("\n"))
        finally:
            if stdout is not None:
                stdout.close()
        returncode = self.process.wait()
        result = {
            "returncode": returncode,
            "summary": dict(self.summary),
            "done": self.done_text,
            "cancelled": self.cancelled,
        }
        self._emit("done", result)
        return result

    def cancel(self):
        if not self.process or self.process.poll() is not None:
            return
        self.cancelled = True
        try:
            os.killpg(os.getpgid(self.process.pid), signal.SIGTERM)
        except OSError:
            try:
                self.process.terminate()
            except OSError:
                pass
        deadline = time.time() + 5
        while self.process.poll() is None and time.time() < deadline:
            time.sleep(0.1)
        if self.process.poll() is None:
            try:
                os.killpg(os.getpgid(self.process.pid), signal.SIGKILL)
            except OSError:
                pass


def run_cli(steps_path=None, quiet=False, env=None, log_path=None):
    log_dir = config.LOG_DIR
    os.makedirs(log_dir, exist_ok=True)
    log_path = log_path or os.path.join(log_dir, "last-run.log")
    os.makedirs(os.path.dirname(log_path), exist_ok=True)
    log_handle = open(log_path, "w", encoding="utf-8")

    def callback(kind, payload):
        if kind == "output":
            log_handle.write(payload + "\n")
            log_handle.flush()
            if not quiet:
                print(payload, flush=True)
        elif kind == "step_begin":
            log_handle.write("== %s ==\n" % payload)
            log_handle.flush()
            if not quiet:
                print("== %s ==" % payload, flush=True)
        elif kind == "step_end":
            line = "[%s] %s" % (payload["status"], payload["name"])
            log_handle.write(line + "\n")
            log_handle.flush()
            if not quiet:
                print(line, flush=True)
        elif kind == "note":
            log_handle.write("Note: %s\n" % payload)
            log_handle.flush()
            if not quiet:
                print("Note: %s" % payload, flush=True)
        elif kind == "done":
            summary = payload.get("summary") or {}
            line = "Finished: %s ok, %s failed, %s skipped, %s info." % (
                summary.get("ok", 0),
                summary.get("failed", 0),
                summary.get("skipped", 0),
                summary.get("info", 0),
            )
            log_handle.write(line + "\n")
            log_handle.flush()
            if not quiet:
                print(line, flush=True)
    try:
        runner = UpdateRunner(steps_path=steps_path, env=env, callback=callback)
        result = runner.run()
        return 0 if result.get("returncode") == 0 else result.get("returncode", 1)
    finally:
        log_handle.close()
