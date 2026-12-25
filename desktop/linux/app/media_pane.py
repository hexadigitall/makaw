"""GTK transport and shared playback commands for the DA2 Media fixtures."""

from time import monotonic

from gi.repository import Gdk, GLib, Gtk

from playback import FIXTURES, FIXTURE_SEEK_US, HEIGHT, Gst, LocalPlayback, PlaybackError, WIDTH

MEDIA_COMMANDS = (
    ("media-audio", "Play Audio Fixture", "audio"),
    ("media-video", "Play Video Fixture", "video"),
    ("media-corrupt", "Open Corrupt Fixture", "corrupt"),
    ("media-toggle", "Play/Pause", None),
    ("media-seek", "Seek to 00:05", None),
    ("media-stop", "Stop", None),
)


def elapsed_text(us):
    if us is None:
        return "—"
    minutes, seconds = divmod(us // 1_000_000, 60)
    return f"{minutes:02d}:{seconds:02d}"


class MediaPane(Gtk.Box):
    def __init__(self, trace, updated, on_seek, *, monitor_audio=False):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=10,
                         margin_top=12, margin_bottom=12, margin_start=12, margin_end=12)
        self.trace, self.updated, self.on_seek = trace, updated, on_seek
        self.monitor_audio = monitor_audio
        self.player = self.sample = self.position_us = self.duration_us = None
        self.seek_pending = self.transition_at = self.error = None
        self.selected = self.track_id = None
        self.track_serial = 0
        self.timer = 0
        self.status = self.target = "Stopped"
        self.volume = 1.0
        self.append(Gtk.Label(label="Media · Local QA fixtures", xalign=0))
        fixtures = Gtk.Box(spacing=6)
        transport = Gtk.Box(spacing=6)
        for action, label, kind in MEDIA_COMMANDS:
            button = Gtk.Button(label=label)
            if action == "media-seek":
                button.set_action_target_value(GLib.Variant("x", FIXTURE_SEEK_US))
            if action == "media-toggle":
                self.play_button = button
                button.set_label("Play")
            button.set_action_name("win." + action)
            (fixtures if kind else transport).append(button)
        self.append(fixtures)
        self.append(transport)
        self.picture = Gtk.Picture(alternative_text="Synthetic video fixture", can_shrink=True,
                                   content_fit=Gtk.ContentFit.CONTAIN, vexpand=True)
        self.append(self.picture)
        self.clock = Gtk.Label(label="— / —", xalign=0)
        self.append(self.clock)
        self.message = Gtk.Label(label="Choose an audio or video fixture to start playback.", xalign=0, wrap=True)
        self.append(self.message)

    @property
    def playing(self):
        return self.status == "Playing"

    @property
    def position_ms(self):
        return None if self.position_us is None else self.position_us // 1000

    @property
    def duration_ms(self):
        return None if self.duration_us is None else self.duration_us // 1000

    @property
    def can_play(self):
        return self.selected is not None and self.status == self.target

    @property
    def can_seek(self):
        return (self.status in ("Playing", "Paused") and self.status == self.target and
                self.seek_pending is None and self.position_us is not None and self.duration_us is not None)

    def refresh(self):
        label = "Pause" if self.playing else "Play"
        if self.play_button.get_label() != label:
            self.play_button.set_label(label)
        self.updated()

    def open(self, kind):
        if not self.shutdown("fixture-switch", forget=True):
            return
        self.begin(kind, new_track=True)

    def begin(self, kind, *, new_track=False):
        self.error = None
        self.picture.set_paintable(None)
        self.message.set_text(f"Opening {FIXTURES[kind]}…")
        self.trace("media-open", kind=kind, file=FIXTURES[kind])
        try:
            self.player = LocalPlayback(kind, monitor_audio=self.monitor_audio and kind == "audio")
            if new_track and kind != "corrupt":
                self.track_serial += 1
                self.track_id = f"/com/hexadigitall/MakawQA/Track/{self.track_serial}"
                self.selected = kind
            self.player.set_volume(self.volume)
            self.change_state("Playing")
            if self.player is not None:
                self.timer = GLib.timeout_add(25, self.poll)
        except (GLib.Error, PlaybackError) as ex:
            self.failed(kind, ex)

    def change_state(self, status):
        try:
            self.player.set_playing(status == "Playing")
            self.target = status
            self.transition_at = monotonic()
            self.refresh()
        except (GLib.Error, PlaybackError) as ex:
            self.failed(self.player.kind, ex)

    def play(self):
        if self.can_play and self.status == "Paused":
            self.change_state("Playing")
        elif self.can_play and self.player is None:
            self.begin(self.selected)

    def pause(self):
        if self.can_play and self.playing:
            self.change_state("Paused")

    def toggle(self):
        (self.pause if self.playing else self.play)()

    def seek(self, target_us):
        if not self.can_seek or not 0 <= target_us < self.duration_us:
            return
        accepted = self.player.seek(target_us)
        self.trace("media-seek-request", kind=self.player.kind, from_ms=self.position_ms,
                   target_ms=target_us // 1000, target_us=target_us, accepted=accepted)
        if accepted:
            self.seek_pending = (target_us, monotonic() + 4)
            self.sample = None
            self.refresh()
            self.message.set_text(f"Seeking to {elapsed_text(target_us)}…")
        else:
            self.message.set_text("Couldn’t seek in this fixture. Open it again to restart playback.")

    def finish_seek(self, stable):
        target_us, deadline = self.seek_pending
        low, high = max(0, target_us - 100_000), target_us + (650_000 if self.playing else 100_000)
        if (stable and self.position_us is not None and low <= self.position_us <= high and
                (self.player.kind != "video" or (self.sample and low <= self.sample.pts_ms * 1000 <= high))):
            frame = {}
            if self.player.kind == "video":
                offset = ((HEIGHT // 2) * WIDTH + WIDTH // 2) * 4
                frame = {"frame_pts_ms": self.sample.pts_ms, "center_rgba": list(self.sample.data[offset:offset + 4]),
                         "picture_mapped": self.picture.get_mapped()}
            self.seek_pending = None
            self.show_status()
            self.trace("media-seek-settled", kind=self.player.kind, status=self.status, target_us=target_us,
                       position_ms=self.position_ms, position_us=self.position_us, **frame)
            self.on_seek(self.position_us)
            self.refresh()
        elif monotonic() > deadline:
            raise PlaybackError(f"The seek didn’t settle near {elapsed_text(target_us)}.")

    def show_status(self):
        self.message.set_text(f"{self.status} {FIXTURES[self.player.kind]}.")

    def poll(self):
        p = self.player
        try:
            if p.check_bus():
                self.timer = 0
                self.shutdown("end-of-stream")
                self.message.set_text(f"Finished {FIXTURES[p.kind]}.")
                return False
            result, state, pending = p.pipeline.get_state(0)
            stable = result == Gst.StateChangeReturn.SUCCESS and pending == Gst.State.VOID_PENDING
            pos, duration = p.time_us()
            self.position_us = pos
            if duration is not None:
                self.duration_us = duration
            clock = f"{elapsed_text(pos)} / {elapsed_text(self.duration_us)}"
            if self.clock.get_text() != clock:
                self.clock.set_text(clock)
            sample = None
            if state == Gst.State.PLAYING:
                sample = p.pull_sample()
            elif stable and state == Gst.State.PAUSED and self.seek_pending is not None:
                sample = p.pull_sample(paused=True)
            if sample is not None:
                self.sample = sample
                if p.kind == "video":
                    self.picture.set_paintable(Gdk.MemoryTexture.new(
                        WIDTH, HEIGHT, Gdk.MemoryFormat.R8G8B8A8, GLib.Bytes.new(sample.data), WIDTH * 4))
            expected = Gst.State.PLAYING if self.target == "Playing" else Gst.State.PAUSED
            if self.status != self.target:
                if stable and state == expected:
                    self.status = self.target
                    self.show_status()
                    self.trace("media-" + self.status.lower(), kind=p.kind, position_us=pos, duration_ms=self.duration_ms)
                elif monotonic() - self.transition_at > 6:
                    raise PlaybackError(f"The fixture didn’t enter {self.target.lower()} within six seconds.")
            if self.seek_pending is not None:
                self.finish_seek(stable and self.status == self.target)
            self.refresh()
            return True
        except (GLib.Error, PlaybackError) as ex:
            self.timer = 0
            self.failed(p.kind, ex)
            return False

    def set_volume(self, value):
        self.volume = max(0.0, min(value, 1.0))
        if self.player:
            self.player.set_volume(self.volume)
        self.refresh()

    def failed(self, kind, error):
        self.error = error
        self.trace("media-error", kind=kind, domain=error.domain, code=error.code, message=str(error))
        self.shutdown("error", forget=True)
        message = error.message if isinstance(error, GLib.Error) else str(error)
        self.message.set_text(f"Couldn’t play {FIXTURES[kind]}. {message} Choose another fixture to continue.")

    def stop(self):
        if self.shutdown("stop"):
            self.picture.set_paintable(None)
            self.message.set_text("Playback stopped. Play again or choose another fixture.")

    def shutdown(self, reason, *, forget=False):
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0
        clean = True
        if self.player:
            outcome = self.player.close()
            self.trace("media-pipeline-null", kind=self.player.kind, reason=reason, **outcome)
            clean = outcome["clean"]
        self.player = self.sample = self.seek_pending = self.position_us = None
        if forget or not clean:
            self.selected = self.track_id = self.duration_us = None
        self.status = self.target = "Stopped"
        self.clock.set_text("— / —")
        self.refresh()
        if not clean:
            self.message.set_text("Playback did not shut down cleanly. Close the QA window.")
        return clean
