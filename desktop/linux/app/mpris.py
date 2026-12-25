"""Opt-in MPRIS session-bus adapter for the packaged GTK Media fixtures."""

from math import isfinite
import os

from gi.repository import Gio, GLib

from playback import FIXTURES

BASE = "org.mpris.MediaPlayer2"
PLAYER = BASE + ".Player"
PATH = "/org/mpris/MediaPlayer2"
PROPERTIES = "org.freedesktop.DBus.Properties"
DBUS = "org.freedesktop.DBus"
VARIANT = GLib.Variant

XML = f"""<node>
  <interface name='{BASE}'>
    <method name='Raise'/>
    <method name='Quit'/>
    <property name='CanQuit' type='b' access='read'/>
    <property name='CanRaise' type='b' access='read'/>
    <property name='HasTrackList' type='b' access='read'/>
    <property name='Identity' type='s' access='read'/>
    <property name='SupportedUriSchemes' type='as' access='read'/>
    <property name='SupportedMimeTypes' type='as' access='read'/>
  </interface>
  <interface name='{PLAYER}'>
    <method name='Next'/>
    <method name='Previous'/>
    <method name='Pause'/>
    <method name='PlayPause'/>
    <method name='Stop'/>
    <method name='Play'/>
    <method name='Seek'><arg name='Offset' type='x' direction='in'/></method>
    <method name='SetPosition'>
      <arg name='TrackId' type='o' direction='in'/><arg name='Position' type='x' direction='in'/>
    </method>
    <method name='OpenUri'><arg name='Uri' type='s' direction='in'/></method>
    <signal name='Seeked'><arg name='Position' type='x'/></signal>
    <property name='PlaybackStatus' type='s' access='read'/>
    <property name='Rate' type='d' access='readwrite'/>
    <property name='Metadata' type='a{{sv}}' access='read'/>
    <property name='Volume' type='d' access='readwrite'/>
    <property name='Position' type='x' access='read'>
      <annotation name='org.freedesktop.DBus.Property.EmitsChangedSignal' value='false'/>
    </property>
    <property name='MinimumRate' type='d' access='read'/>
    <property name='MaximumRate' type='d' access='read'/>
    <property name='CanGoNext' type='b' access='read'/>
    <property name='CanGoPrevious' type='b' access='read'/>
    <property name='CanPlay' type='b' access='read'/>
    <property name='CanPause' type='b' access='read'/>
    <property name='CanSeek' type='b' access='read'/>
    <property name='CanControl' type='b' access='read'>
      <annotation name='org.freedesktop.DBus.Property.EmitsChangedSignal' value='false'/>
    </property>
  </interface>
</node>"""


class MprisService:
    def __init__(self, window):
        self.window, self.media = window, window.media
        self.name = f"{BASE}.makawqa.instance{os.getpid()}"
        self.connection = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        self.node = Gio.DBusNodeInfo.new_for_xml(XML)
        self.registrations = []
        self.owned = False
        self.state = self.player_properties()
        try:
            for interface in self.node.interfaces:
                handle = self.connection.register_object(
                    PATH, interface, self.call_method, self.get_property, self.set_property)
                if not handle:
                    raise ValueError(f"Couldn’t register the {interface.name} interface.")
                self.registrations.append(handle)
            # Do not replace or queue behind an existing bus name.
            reply = self.bus_call("RequestName", VARIANT("(su)", (self.name, 4)))
            if reply != 1:
                raise ValueError("Couldn’t own the QA media service name.")
            self.owned = True
            self.window.trace("mpris-exported", name=self.name)
        except (GLib.Error, ValueError):
            self.close()
            raise

    def bus_call(self, method, args):
        return self.connection.call_sync(DBUS, "/org/freedesktop/DBus", DBUS, method, args,
                                         GLib.VariantType.new("(u)"), Gio.DBusCallFlags.NONE, 2000, None).unpack()[0]

    def close(self):
        owned, self.owned = self.owned, False
        for handle in self.registrations:
            self.connection.unregister_object(handle)
        self.registrations.clear()
        if owned:
            try:
                released = self.bus_call("ReleaseName", VARIANT("(s)", (self.name,))) == 1
            except GLib.Error:
                released = False
            self.window.trace("mpris-unexported", name=self.name, released=released)

    def player_properties(self):
        media = self.media
        metadata = {}
        if media.track_id is not None:
            metadata = {"mpris:trackid": VARIANT("o", media.track_id),
                        "xesam:title": VARIANT("s", FIXTURES[media.selected])}
            if media.duration_us is not None:
                metadata["mpris:length"] = VARIANT("x", media.duration_us)
        return {"PlaybackStatus": VARIANT("s", media.status), "Rate": VARIANT("d", 1.0),
                "Metadata": VARIANT("a{sv}", metadata), "Volume": VARIANT("d", media.volume),
                "MinimumRate": VARIANT("d", 1.0), "MaximumRate": VARIANT("d", 1.0),
                "CanGoNext": VARIANT("b", False), "CanGoPrevious": VARIANT("b", False),
                "CanPlay": VARIANT("b", media.can_play), "CanPause": VARIANT("b", media.can_play),
                "CanSeek": VARIANT("b", media.can_seek), "CanControl": VARIANT("b", True)}

    def get_property(self, _conn, _sender, _path, interface, name):
        if interface == BASE:
            return {"CanQuit": VARIANT("b", True), "CanRaise": VARIANT("b", False),
                    "HasTrackList": VARIANT("b", False), "Identity": VARIANT("s", "Makaw Linux Desktop QA"),
                    "SupportedUriSchemes": VARIANT("as", []), "SupportedMimeTypes": VARIANT("as", [])}[name]
        return VARIANT("x", self.media.position_us or 0) if name == "Position" else self.state[name]

    def set_property(self, _conn, _sender, _path, interface, name, value):
        if interface != PLAYER or not self.owned or self.window.closing:
            return False
        number = value.unpack()
        if name == "Volume" and isfinite(number):
            self.media.set_volume(number)
            return True
        if name == "Rate" and number in (0.0, 1.0):
            if number == 0.0:
                self.window.dispatch("media-pause")
            return True
        return False

    def emit(self, interface, signal, body):
        if not self.owned:
            return
        try:
            self.connection.emit_signal(None, PATH, interface, signal, body)
        except GLib.Error as ex:
            self.window.trace("mpris-bus-error", error=ex.message)
            self.close()

    def publish(self):
        state = self.player_properties()
        changes = {key: value for key, value in state.items() if not value.equal(self.state[key])}
        self.state = state
        if changes:
            self.emit(PROPERTIES, "PropertiesChanged", VARIANT("(sa{sv}as)", (PLAYER, changes, [])))

    def seeked(self, position_us):
        self.emit(PLAYER, "Seeked", VARIANT("(x)", (position_us,)))

    def call_method(self, _conn, _sender, _path, interface, method, parameters, invocation):
        if not self.owned or self.window.closing:
            invocation.return_dbus_error(DBUS + ".Error.Failed", "The QA player is closing.")
            return
        if interface == BASE:
            invocation.return_value(None)
            if method == "Quit":
                def close_window():
                    self.window.dispatch("close")
                    return GLib.SOURCE_REMOVE

                GLib.idle_add(close_window)
            return
        commands = {"Play": "media-play", "Pause": "media-pause", "PlayPause": "media-toggle", "Stop": "media-stop"}
        if method in commands:
            self.window.dispatch(commands[method])
        elif method == "OpenUri":
            invocation.return_dbus_error(DBUS + ".Error.NotSupported", "Select a packaged fixture in Makaw instead.")
            return
        elif method in ("Seek", "SetPosition") and self.media.can_seek:
            if method == "Seek":
                offset, = parameters.unpack()
                target = max(0, self.media.position_us + offset)
            else:
                track, target = parameters.unpack()
                if track != self.media.track_id:
                    invocation.return_value(None)
                    return
            # With no next track, seeking past the end has no effect.
            if 0 <= target < self.media.duration_us:
                self.window.dispatch("media-seek", VARIANT("x", target))
        # Next/Previous (no track list) and out-of-range/stale seeks are no-ops.
        invocation.return_value(None)
