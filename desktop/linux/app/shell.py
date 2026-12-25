"""GTK owns the frame and commands; WebKit and GStreamer are workspace adapters."""

import json
import os
from time import monotonic
import traceback

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("WebKit", "6.0")
from gi.repository import Gio, GLib, Gtk, WebKit

from fixture import ATTACHMENT, PAYLOAD, PAYLOAD_HASH, PICKER_BYTES, PICKER_FILE, owned_directory, verified_file
from media_pane import MEDIA_COMMANDS, MediaPane
from media_probe import MediaProbe
from mpris import MprisService
from playback import FIXTURE_SEEK_US
from probe import ProfileProbe


class QAWindow(Gtk.ApplicationWindow):
    def __init__(self, app, root, origin, trace, *, monitor_audio=False):
        super().__init__(application=app, title="Makaw Linux Desktop QA", default_width=930, default_height=580)
        self.root, self.origin, self.trace = root, origin, trace
        self.download_uri = origin + "download"
        self.transfer = self.picker = self.probe = self.mpris = None
        self.download_requested = self.closing = False
        data, cache, downloads = [self.subdir(name) for name in ("regular-data", "regular-cache", "downloads")]
        self.destination = downloads / ATTACHMENT
        regular = WebKit.NetworkSession.new(str(data), str(cache))
        regular.get_cookie_manager().set_persistent_storage(str(data / "cookies.sqlite"), WebKit.CookiePersistentStorage.SQLITE)
        private = WebKit.NetworkSession.new_ephemeral()
        if regular.is_ephemeral() or not private.is_ephemeral():
            raise ValueError("The runtime did not create the requested network sessions.")
        self.sessions = {"regular": regular, "private": private}
        self.trace("sessions-created", regular_ephemeral=False, private_ephemeral=True)
        self.views = {}
        self.stack = Gtk.Stack(hexpand=True, vexpand=True)
        for name, session in self.sessions.items():
            session.set_proxy_settings(WebKit.NetworkProxyMode.NO_PROXY, None)
            session.connect("download-started", self.download_started, name)
            view = WebKit.WebView(network_session=session)
            view.connect("decide-policy", self.decide_policy)
            view.connect("permission-request", self.reject_permission)
            view.connect("load-failed", self.load_failed)
            view.connect("web-process-terminated", self.web_process_terminated)
            self.views[name] = view
            self.stack.add_titled(view, name, name.capitalize())
        # Keep profile selection inside Browser and switch systems in the same frame.
        browser = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        browser.append(Gtk.StackSwitcher(stack=self.stack, halign=Gtk.Align.CENTER, margin_top=4))
        browser.append(self.stack)
        self.media = MediaPane(trace, self.update_media_actions, self.media_seeked, monitor_audio=monitor_audio)
        self.workspaces = Gtk.Stack(hexpand=True, vexpand=True)
        self.workspaces.add_titled(browser, "browser", "Browser")
        self.workspaces.add_titled(self.media, "media", "Media")

        self.actions = {}
        for name, shortcuts, handler in (
            ("open", ["<Control>o"], self.choose_fixture),
            ("reload", ["<Control>r"], self.reload),
            ("save", [], self.start_download),
            ("close", ["<Control>q"], self.close),
        ):
            self.add_command(name, handler)
            app.set_accels_for_action("win." + name, shortcuts)
        self.add_command("media-play", self.media.play)
        self.add_command("media-pause", self.media.pause)
        self.add_command("media-toggle", self.media.toggle)
        self.add_command("media-seek", self.media.seek, "x")
        self.add_command("media-stop", self.media.stop)
        media_menu = Gio.Menu()
        for action, label, kind in MEDIA_COMMANDS:
            if kind:
                self.add_command(action, lambda kind=kind: self.open_media(kind))
            if action == "media-seek":
                item = Gio.MenuItem.new(label, None)
                item.set_action_and_target_value("win." + action, GLib.Variant("x", FIXTURE_SEEK_US))
                media_menu.append_item(item)
            else:
                media_menu.append(label, "win." + action)
        self.update_media_actions()
        file_menu, browser_menu, menu = Gio.Menu(), Gio.Menu(), Gio.Menu()
        for label, action in (("Open File…", "open"), ("Close", "close")):
            file_menu.append(label, "win." + action)
        for label, action in (("Reload fixture", "reload"), ("Save test download", "save")):
            browser_menu.append(label, "win." + action)
        menu.append_submenu("File", file_menu)
        menu.append_submenu("Browser", browser_menu)
        menu.append_submenu("Media", media_menu)
        sidebar = Gtk.StackSidebar(stack=self.workspaces)
        sidebar.set_size_request(145, -1)
        pane = Gtk.Paned(wide_handle=True, vexpand=True)
        pane.set_start_child(sidebar)
        pane.set_resize_start_child(False)
        pane.set_end_child(self.workspaces)
        self.status = Gtk.Label(label="Regular · Local QA fixture only", xalign=0, wrap=True)
        self.status.set_margin_start(10)
        self.status.set_margin_end(10)
        self.status.set_margin_top(6)
        self.status.set_margin_bottom(6)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        box.append(Gtk.PopoverMenuBar.new_from_model(menu))
        box.append(pane)
        box.append(self.status)
        self.set_child(box)
        self.stack.connect("notify::visible-child-name", self.change_context)
        self.workspaces.connect("notify::visible-child-name", self.change_context)
        self.change_context()
        self.connect("close-request", self.close_requested)

    def add_command(self, name, handler, signature=None):
        action = Gio.SimpleAction.new(name, GLib.VariantType.new(signature) if signature else None)
        action.connect("activate", lambda _, value: handler(value.unpack()) if signature else handler())
        self.add_action(action)
        self.actions[name] = action

    def dispatch(self, name, parameter=None):
        action = self.actions[name]
        if not self.closing and action.get_enabled():
            action.activate(parameter)

    def open_media(self, kind):
        self.workspaces.set_visible_child_name("media")
        self.media.open(kind)

    def update_media_actions(self):
        media = self.media
        self.actions["media-play"].set_enabled(media.can_play and not media.playing)
        self.actions["media-pause"].set_enabled(media.can_play and media.playing)
        self.actions["media-toggle"].set_enabled(media.can_play)
        self.actions["media-seek"].set_enabled(media.can_seek)
        self.actions["media-stop"].set_enabled(media.player is not None)
        if self.mpris:
            self.mpris.publish()

    def media_seeked(self, position_us):
        if self.mpris:
            self.mpris.seeked(position_us)

    def subdir(self, name):
        path = self.root / name
        path.mkdir(mode=0o700, exist_ok=True)
        return owned_directory(path)

    def select_session(self, name):
        self.workspaces.set_visible_child_name("browser")
        self.stack.set_visible_child_name(name)

    def change_context(self, *_args):
        browser = self.workspaces.get_visible_child_name() == "browser"
        name = self.stack.get_visible_child_name()
        self.actions["reload"].set_enabled(browser)
        self.actions["save"].set_enabled(browser and name == "regular")
        context = f"Browser · {name.capitalize()}" if browser else "Media"
        self.set_title(f"{context} · Makaw Linux Desktop QA")
        self.status.set_text(f"{context} · Local QA fixtures only")

    def reload(self):
        self.stack.get_visible_child().load_uri(self.origin)

    def decide_policy(self, _view, decision, decision_type):
        if decision_type == WebKit.PolicyDecisionType.NAVIGATION_ACTION:
            if decision.get_navigation_action().get_request().get_uri() == self.origin:
                return False  # Normal WebKit navigation, only on the owned origin.
        elif decision_type == WebKit.PolicyDecisionType.RESPONSE:
            if decision.get_request().get_uri() == self.origin:
                return False
        decision.ignore()
        return True

    def reject_permission(self, _view, request):
        request.deny()
        return True

    def load_failed(self, _view, _event, _uri, error):
        if not self.closing:
            self.note("load-failed", "Couldn’t load the local fixture. Verify it is running and reload.", error=str(error))
            if self.probe:
                self.probe.fail(str(error))
        return True

    def web_process_terminated(self, _view, reason):
        self.note("web-process-terminated", "The WebKit process stopped. Reload the fixture.", reason=str(reason))
        if self.probe:
            self.probe.fail(str(reason))

    def note(self, event, message, **fields):
        self.status.set_text(message)
        self.trace(event, **fields)

    def choose_fixture(self):
        if self.picker or self.closing:
            return
        self.picker = Gio.Cancellable()
        dialog = Gtk.FileDialog(title="Open File…", modal=True, initial_folder=Gio.File.new_for_path(str(self.root)))
        self.trace("picker-opened")
        dialog.open(self, self.picker, self.picked)

    def picked(self, dialog, result, *_args):
        self.picker = None
        if self.closing:
            return
        try:
            chosen = dialog.open_finish(result)
        except GLib.Error as ex:
            if any(ex.matches(Gtk.dialog_error_quark(), code) for code in (Gtk.DialogError.DISMISSED, Gtk.DialogError.CANCELLED)):
                self.note("picker-cancelled", "No file opened.")
            else:
                self.note("picker-failed", "Couldn’t open the picker. Try Open File… again.", error=str(ex))
            return
        expected = self.root / PICKER_FILE
        if chosen.equal(Gio.File.new_for_path(str(expected))) and verified_file(expected, PICKER_BYTES):
            self.note("picker-verified", "Opened and verified picker-fixture.txt.")
        else:
            self.note("picker-rejected", "Choose picker-fixture.txt from this QA directory.")

    def start_download(self):
        if self.workspaces.get_visible_child_name() != "browser":
            return False
        if self.stack.get_visible_child_name() != "regular":
            self.note("download-blocked", "Test downloads are unavailable in Private.", reason="private")
            return False
        if self.closing or self.transfer or self.download_requested:
            return False
        if self.destination.exists() or self.destination.is_symlink():
            self.note("download-blocked", "The saved fixture already exists. Nothing was replaced.", reason="existing")
            return False
        self.download_requested = True
        self.views["regular"].download_uri(self.download_uri)
        return True

    def download_started(self, _session, download, name):
        if (name != "regular" or self.closing or self.transfer or not self.download_requested
                or download.get_request().get_uri() != self.download_uri):
            download.cancel()
            return
        self.download_requested = False
        self.transfer = download
        self.download_failed = False
        download.set_allow_overwrite(False)
        download.connect("decide-destination", self.decide_destination)
        download.connect("failed", self.transfer_failed)
        download.connect("finished", self.transfer_finished)

    def decide_destination(self, download, _suggested):
        download.set_destination(str(self.destination))
        return True

    def transfer_failed(self, _download, error):
        self.download_failed = True
        if not self.closing:
            self.note("download-failed", "Couldn’t save the fixture. Check the disposable directory.", error=str(error))

    def transfer_finished(self, _download):
        self.transfer = None
        if self.closing:
            return
        verified = not self.download_failed and verified_file(self.destination, PAYLOAD)
        if verified:
            self.note("download-verified", "Saved verified-fixture.bin in the QA Downloads directory.",
                      sha256=PAYLOAD_HASH, bytes=len(PAYLOAD))
        elif not self.download_failed:
            self.note("download-invalid", "The attachment did not match the fixture. Inspect the QA Downloads directory.")
        if self.probe:
            self.probe.download_finished(verified)

    def close_requested(self, _window):
        self.closing = True
        self.trace("window-close", pending_download=bool(self.transfer), pending_picker=bool(self.picker),
                   pending_media=self.media.player is not None)
        if self.mpris:
            self.mpris.close()
            self.mpris = None
        if not self.media.shutdown("window-close", forget=True):
            self.get_application().result = 1
        if self.transfer:
            self.transfer.cancel()
        if self.picker:
            self.picker.cancel()
        return False


class QAApplication(Gtk.Application):
    def __init__(self, root, origin, phase, trace, *, mpris=False, start_media=None):
        super().__init__(application_id="com.hexadigitall.MakawLinuxBrowserQA", flags=Gio.ApplicationFlags.NON_UNIQUE)
        self.root, self.origin, self.phase, self.trace = root, origin, phase, trace
        self.mpris, self.start_media = mpris, start_media
        self.result = 1 if phase else 0

    def do_activate(self):
        window = None
        try:
            window = QAWindow(self, self.root, self.origin, self.trace, monitor_audio=self.phase == "media")
            window.present()
            if self.mpris:
                window.mpris = MprisService(window)
            if self.start_media:
                window.dispatch("media-" + self.start_media)
            elif self.phase == "media":
                MediaProbe(window)
            elif self.phase:
                window.probe = ProfileProbe(window, self.phase)
                GLib.idle_add(window.probe.advance)
            else:
                for view in window.views.values():
                    view.load_uri(self.origin)
        except Exception as ex:
            self.result = 1
            self.trace("startup-failed", error=str(ex))
            traceback.print_exc()
            if window:
                window.close()
            self.quit()


def run_window(root, origin, phase, *, mpris=False, start_media=None):
    start = monotonic()
    with (root / f"app-{os.getpid()}.jsonl").open("x", encoding="utf-8", buffering=1) as log:
        def trace(event, **fields):
            log.write(json.dumps({"event": event, "elapsed_ms": round((monotonic() - start) * 1000), **fields}) + "\n")

        trace("app-start", phase=phase, origin=origin, pid=os.getpid(), mpris=mpris, start_media=start_media,
              gtk=".".join(map(str, (Gtk.get_major_version(), Gtk.get_minor_version(), Gtk.get_micro_version()))),
              webkit=".".join(map(str, (WebKit.get_major_version(), WebKit.get_minor_version(), WebKit.get_micro_version()))))
        app = QAApplication(root, origin, phase, trace, mpris=mpris, start_media=start_media)
        status = app.run([]) or app.result
        trace("app-exit", status=status)
        return status
