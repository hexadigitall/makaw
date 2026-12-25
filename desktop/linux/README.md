# Makaw Linux Desktop QA · DA2

This **development package** tests GTK 4 on the target **Ubuntu 24.04 LTS x64, GNOME on Wayland**. GTK owns the frame, menus, controls and `Gtk.FileDialog`. Browser uses WebKitGTK 6.0 on an owned loopback origin; Media uses GStreamer in the same window for packaged fixtures only, with an opt-in MPRIS session service. This is not the five-system app, a general browser/player, or Linux platform qualification.

## Build and install

Use a clean Ubuntu desktop or disposable VM. On the Windows development machine, keep the guest disk, downloads and evidence on D:. Use Ubuntu's GTK, WebKitGTK and GStreamer packages (including base/good plugins) and leave the WebKit sandbox enabled. Ubuntu provides the engine and decoder updates; the `.deb` ships the QA app and synthetic fixtures, not engine binaries.

```sh
out=$(mktemp -d)
bash desktop/linux/Build-QA.sh "$out"
package="$out/makaw-linux-browser-qa_0.3.0_all.deb"
sudo apt install "$package"
```

`0.3.0` upgrades the earlier `0.1.0` and `0.2.0` QA archives under the same package name. Run as a normal user. There is no default-browser registration, file association, personal profile migration or post-install script. To remove the proof, `sudo apt remove makaw-linux-browser-qa`; the disposable profile directories remain for evidence. `gstreamer1.0-tools` is needed for the Media test harness and fixture generator, not to run the app.

## Verify the installed Browser

On a fresh Linux filesystem directory owned only by your user, run the fixture in one terminal:

```sh
run=$(mktemp -d)
printf 'Run directory: %s\n' "$run"
makaw-linux-browser-qa serve "$run"
```

Leave the server running. In a second terminal, set `run` to the printed path, then `makaw-linux-browser-qa open "$run"`. Both Browser profiles use the same origin and separate WebKit network sessions. Only Regular has a disk-backed data/cache directory and SQLite cookie store.

1. **Regular:** Both values start empty. Select **Write regular value** and confirm the HTTP cookie echo and local storage both show `regular-fixture`.
2. **Private:** Both values start empty. Choose **Write private value**; both show `private-fixture`. Switch back to Regular and verify the regular values didn't change. Saving the test download must be unavailable in Private.
3. **Download:** In Regular, use **Browser → Save test download**. Confirm `downloads/verified-fixture.bin` has the same bytes as the fixture response (`fixture.json` records the hash). Trying again must not replace the output. No real download directory or file is modified.
4. **Native picker:** Use **File → Open File…** (`Ctrl+O`), choose `picker-fixture.txt` and confirm the app verifies its bytes. Reopen and dismiss the picker, then check focus and unchanged Browser state. A different or modified file must be rejected without opening unrelated file content.
5. **Restart:** Close using the title-bar control or **File → Close**. Reopen with the same command and keep the fixture at the same origin. Verify only the Regular pair survived. Record app and engine shutdown separately.

## Verify the installed Media

Use the same `serve` and `open` commands with a fresh QA directory. Select **Media** in the sidebar or use the **Media** menu. Buttons and menu items use the same window commands. Only the three named, read-only package fixtures can be opened; the player does not access personal files or claim a Media Library.

1. **Play Audio Fixture** opens `tone.flac`. In a session with a working PulseAudio-compatible output, listen for the quiet low tone. Before `00:04`, activate **Seek to 00:05**. Check that the time jumps and the tone becomes higher. Record what you actually hear and the audio route used.
2. **Open Corrupt Fixture** must name `corrupt.webm`, explain that playback failed, and leave seek unavailable. No app restart or source edits are needed to recover.
3. **Play Video Fixture** opens `marker.webm`. Verify motion in the red frame, then use **Seek to 00:05** before the natural red-to-blue cut at `00:04`. The player should show the blue frames and continue. Close during playback with the title bar or **File → Close**. Check that the app exits and audio/video teardown completes.

The audio fixture contains 400 Hz then 800 Hz square waves at 16 kHz; the 160 × 96, 10 fps video has a moving marker with a cut from red to blue. Both run eight seconds. The [canonical inputs and digests](qa/fixtures/SHA256SUMS) are installed read-only. [Generate-MediaFixtures.sh](qa/Generate-MediaFixtures.sh) recreates the content in an empty directory using GStreamer tools; encoder/muxer metadata can change the encoded bytes. The package always uses the checked-in encodings.

## Verify MPRIS and desktop media controls

For the desktop check, use a dedicated **GNOME/Wayland login session** with no other active players. Start the loopback fixture as above and run `makaw-linux-browser-qa open "$run" --mpris` on that session’s normal bus. Without `--mpris`, the QA app does not export the media service. The service allows transport on the selected packaged fixture, not arbitrary URI opening or queue editing; metadata lists the fixture title, track ID and duration, not a local file URL.

1. From **Media**, start the audio fixture. Check whether GNOME exposes **Makaw Linux Desktop QA** in its media controls. Use the physical Play/Pause media key or desktop controls to pause and resume; compare the desktop indication, app clock and audible output. Use seek if the desktop offers it.
2. Select **Browser** without stopping playback. Verify the media key still controls the same session and does not disrupt Browser state or focus. Repeat with the appropriate physical headset control if that device will be supported.
3. Close the QA window while playing. Verify GNOME stops listing the player and playback stops. Record the actual devices and desktop outcomes; do not substitute D-Bus calls for a physical input test.

## Repeatable smoke and evidence

Run the harnesses as a **non-root** user in an isolated graphical session, with a fresh writable evidence path per invocation. Media requires a PulseAudio-compatible server; the harness does not substitute a fake sink. Browser needs a session without other live WebKit processes. Leave the sandbox enabled.

```sh
bash desktop/linux/qa/Test-Browser.sh "$package" /path/to/fresh-browser-evidence
bash desktop/linux/qa/Test-Media.sh "$package" /path/to/fresh-media-evidence
dbus-run-session -- bash desktop/linux/qa/Test-Mpris.sh "$package" /path/to/fresh-mpris-evidence
python3 -B -m unittest discover -s desktop/linux/qa -v
```

- **Browser** compares installed app files against the archive. Two app processes prove test-state isolation and restart persistence, the independently verified attachment and normal close with no live WebKit processes left in that user session.
- **Media** compares installed files and fixtures against the archive and hashes the fixtures before and after. It verifies decoded FLAC PCM alongside a playing `pulsesink` branch and decoded VP8 frames delivered to a mapped GTK picture. The five-second seek checks advancing timestamps **and** different decoded content. The trace must show a real GStreamer error for the corrupt input, successful recovery in the same window, and a pipeline returned to `NULL` on ordinary GTK Close while playing. `plugin-owners.txt` records the distro ownership of the tested decoders, demuxer and sinks used by the proof.

- **MPRIS** starts the installed GTK window with `--mpris --start-media video` in an isolated session bus, then calls it from a separate process. It checks same-process bus ownership, state notifications, a frozen paused clock, absolute/relative seek and matching decoded GTK frames, rejected external/stale requests, stop/restart, and `Quit` through ordinary GTK close with bus-name release. It checks fixture integrity independently. This is a D-Bus protocol smoke, not a GNOME or physical media-key test.

Record the `.deb` digest, distro/runtime versions, session, portal/backend, fixture hashes and observed results. Use the clean GNOME/Wayland baseline for real picker selection/dismissal, focus and keyboard/pointer, actual audio output and presentation, desktop media controls and Orca. **WSL/Xvfb, nested sessions and the automated command probes do not close DA2 or qualify a release or a performance budget.**

### Isolated Media fault recovery

Use a disposable Linux guest and a fresh graphical/D-Bus session with working PulseAudio-compatible output. The external QA driver selects the video and audio through the installed GTK commands; it substitutes only the opt-in test driver, not the installed window, playback adapter, or package files.

```sh
bash desktop/linux/qa/Test-MediaFault.sh "$package" missing-vp8 /path/to/new-codec-evidence
```

- **Missing VP8:** The harness starts with a fresh registry and a process-local plugin directory that omits the distro's `libgstvpx.so`. Preflight confirms that `marker.webm` is readable, no concrete VP8 decoder is registered, and the FLAC decoder and PulseAudio sink remain available. No system plugin or shared registry is changed.
- **Denied read:** In the disposable guest, an operator can start a private mount namespace (`unshare --mount --propagation private`) and bind a byte-identical, root-owned `000` copy over the packaged `marker.webm` path **read-only inside that namespace**. Record the overlay hash as root and run `Test-MediaFault.sh "$package" denied-read /path/to/new-permission-evidence` as the ordinary user in that same namespace. Preflight requires a real `EACCES` and the ordinary VP8 decoder. After exit, verify the unbound package file still matches the archive and is readable. Do not chmod or replace the installed file globally. The [recorded WSL suite](../../SPRINT_TRACKER.md#da2-media-fault-proof) includes the exact launcher and checks.

Both cases require a real GStreamer error, a mapped GTK label instructing the user to choose another fixture, disabled failed transport, decoded FLAC PCM on the same GTK surface with a playing `pulsesink`, and ordinary GTK Close while the audio is still playing. Keep the preflight, app log/trace, before/after hashes, and proof summary for each case. These tests do not exercise portal access, physical input, or device disconnect.

### Verify recovery after private audio-server shutdown

In a disposable Ubuntu x64 guest, stage the matching distro `pulseaudio` and `pulseaudio-utils` archives and required libraries in a private prefix (extract with `dpkg-deb -x`; do not install or start a system service). The prefix must contain `usr/bin/{pulseaudio,pactl,parec}` and its matching modules. Use a fresh QA display and a short, local `TMPDIR` for the private Unix socket.

```sh
bash desktop/linux/qa/Test-AudioLoss.sh "$package" "$pulse_prefix" /path/to/new-audio-loss-evidence
```

The external test driver opens the installed GTK Media window and starts FLAC. An independent PulseAudio client records the virtual sink monitor and confirms the stream belongs to the app. The test stops only its foreground server, verifies the now-unreachable socket and the GStreamer error shown in GTK, restarts the server, then explicitly retries **Play Audio Fixture** in the same window. It requires another verified tone at the sink, an ordinary close that returns the pipeline to `NULL`, and no remaining sink input. The installed files are compared to the archive before and after.

This is a **virtual audio-server outage**, not an unplug, device-switch or audible-output test. The desktop sound server is left alone; never stop a login PulseAudio/PipeWire server or WSLg to reproduce this test. The [recorded WSL run](../../SPRINT_TRACKER.md#da2-audio-loss-proof) retains the staged tools and exact launcher.

[Native acceptance criteria](../../DESKTOP_BUILD_SPEC.md#5-implementation-and-acceptance-order) · [Browser 0.1.0 evidence](../../SPRINT_TRACKER.md#da2-gtk-browser-proof) · [Browser + Media 0.2.0 evidence](../../SPRINT_TRACKER.md#da2-gtk-media-proof) · [MPRIS 0.3.0 evidence](../../SPRINT_TRACKER.md#da2-mpris-proof) · [Media fault evidence](../../SPRINT_TRACKER.md#da2-media-fault-proof) · [Audio-server recovery](../../SPRINT_TRACKER.md#da2-audio-loss-proof)
