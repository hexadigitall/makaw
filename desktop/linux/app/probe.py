"""Opt-in, bounded automation. All reads and writes are on the owned fixture."""

from collections import deque
import json

from gi.repository import GLib, WebKit


class ProfileProbe:
    def __init__(self, window, phase):
        self.window = window
        self.phase = phase
        self.done = False
        self.handler = self.view = None
        self.steps = deque((
            ("regular", "", None), ("private", "", None),
            ("regular", "", "regular-fixture"), ("regular", "regular-fixture", None),
            ("private", "", "private-fixture"), ("private", "private-fixture", None),
            ("regular", "regular-fixture", None),
        ) if phase == "seed" else (
            ("regular", "regular-fixture", None), ("private", "", None),
        ))
        GLib.timeout_add_seconds(35, self.timeout)

    def advance(self):
        if self.done:
            return False
        if not self.steps:
            if self.phase == "reopen":
                self.finish()
            else:
                self.window.select_session("private")
                if self.window.actions["save"].get_enabled() or self.window.start_download():
                    self.fail("Private accepted a download command.")
                    return False
                self.window.select_session("regular")
                if not self.window.actions["save"].get_enabled() or not self.window.start_download():
                    self.fail("The expected download was not started.")
            return False
        name, expected, write = self.steps.popleft()
        self.window.select_session(name)
        view = self.window.views[name]
        self.view = view
        self.handler = view.connect("load-changed", self.loaded, name, expected, write)
        view.load_uri(self.window.origin)
        return False

    def loaded(self, view, event, name, expected, write):
        if self.done or event != WebKit.LoadEvent.FINISHED:
            return
        view.disconnect(self.handler)
        self.handler = None
        if view.get_uri() != self.window.origin:
            self.fail("WebKit did not load the expected origin.")
            return
        script = """JSON.stringify([document.querySelector('#cookie').dataset.value,
                                    localStorage.getItem('makaw_da2') || ''])"""

        def checked(current, result, *_args):
            try:
                values = json.loads(current.evaluate_javascript_finish(result).to_string())
                if values != [expected, expected]:
                    raise ValueError(f"{name}: expected {expected!r} twice; observed {values!r}")
                self.window.trace("profile-state", session=name, cookie=values[0], local_storage=values[1])
                if write:
                    assignment = json.dumps(write)
                    update = (f"document.cookie = 'makaw_da2=' + {assignment} + '; Max-Age=86400; Path=/; SameSite=Strict';"
                              f"localStorage.setItem('makaw_da2', {assignment}); true")
                    current.evaluate_javascript(update, -1, None, None, None, self.written)
                else:
                    GLib.idle_add(self.advance)
            except (GLib.Error, ValueError, TypeError) as ex:
                self.fail(str(ex))

        view.evaluate_javascript(script, -1, None, None, None, checked)

    def written(self, view, result, *_args):
        try:
            view.evaluate_javascript_finish(result)
            GLib.idle_add(self.advance)
        except GLib.Error as ex:
            self.fail(str(ex))

    def download_finished(self, verified):
        if not verified:
            self.fail("The expected download did not verify.")
        elif self.window.start_download():
            self.fail("A duplicate download could replace the existing file.")
        else:
            self.finish()

    def timeout(self):
        self.fail("Timed out waiting for the owned fixture or attachment.")
        return False

    def fail(self, error):
        if not self.done:
            self.window.trace("probe-failed", error=error)
            self.finish(False)

    def finish(self, passed=True):
        if self.done:
            return
        self.done = True
        if self.handler:
            self.view.disconnect(self.handler)
            self.handler = None
        self.window.get_application().result = 0 if passed else 1
        self.window.trace("probe-complete", phase=self.phase, passed=passed)
        self.window.close()
