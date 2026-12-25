# WD3B-MUSIC-LOCAL — native Windows Music preview

Open **Makaw Media QA** from Start on the reference laptop. Use **Media → Music** (`Ctrl+2`), **Choose Folder…**, and `D:\Makaw-QA\WD3B-music-operator-002\fixture` for the retained disposable sample. Select **Quiet Pulse**, then **Play selected**. Start at a comfortable system volume: the synthetic clip is a quiet tone. The app uses your current Windows output route. **Pause**, **−10 s / +10 s**, the Volume slider and **Stop** are in the Now Playing dock. Use **Home** or `Ctrl+1` and return to **Media**: the same dock remains available and the selection should be unchanged. Nothing plays from just selecting a folder or row. `Ctrl+F` focuses **Filter Music**; Enter in the track list or double-click plays the selected row. Native shortcuts/keyboard and physical output still require the operator check below.

The preview reads MP3/WAV candidates in **one explicitly chosen local folder**. If Windows exposes tags, use title/artist/duration; otherwise use the filename and show unavailable metadata as a dash. It excludes protected names, hidden/system items and reparse points; it does not discover personal folders, scan subfolders, write tags/files or persist a library/play queue. The installed playback proof covers **MP3**, not generalized WAV or codec/device support. No Lyrics, Video, Photos, playlist, hardware media keys, tray or restart playback claims. Home, Documents/Files and Browser use the same native frame; the separately tested Files/Browser builds retain their own receipts. No file associations are registered.

## Physical review still needed

- **Layout and input:** at 700 / 1280 / 1600 logical px, then at ≥150% and enlarged text, test focus order from rail → picker → filter → table → dock. Only a real selected row can play; cancel chooser returns to the initiating control and retains the old folder/session. Use keyboard-only (Tab, arrows, Enter, native slider keys) and pointer (select, double-click, move/drag the volume slider). Check the toolbar, column headers, long names and usable width after Snap and mixed-DPI moves. Width/UIA checks at 96 DPI are not visual sign-off.
- **Narrator:** read the heading, path, row title/artist/duration and selected state; reach Play, Pause, seek, Stop and named Volume by keyboard. Confirm state/error announcements without repeated clock speech. Mark any missing role or order failure in WD3B, not as accessible by inference.
- **Output and recovery:** hear the known pulse on speakers/headset, confirm Pause and Stop silence it and seek actually resumes on the same track; test at least one valid WAV separately. Try the supplied `Broken.wav`; recover on the MP3. For stale/permission cases use only the disposable fixture. New default route and hardware key behavior have separate WD3B/WD3D acceptance. No signed release claim from this preview.

## Reproduce it

PowerShell 7.3+, Windows Developer Mode, a pinned .NET SDK and D: caches/temp. Use new directories; the registration script will not replace an existing QA identity. Leave the window closed when running scripted QA. If changing the stage, review and unregister only the exact Media QA development identity first.

```powershell
.\desktop\windows\Build-QA.ps1 -MusicPreview -TempDirectory 'D:\Makaw-QA\tmp' `
    -OutputDirectory 'D:\Makaw-QA\WD3B-music-preview-next'
.\tool\qa\windows_music\Register-MusicPreview.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD3B-music-preview-next' `
    -OperatorProfile 'D:\Makaw-QA\WD3B-music-operator-next\profile'
.\tool\qa\windows_music\Test-InstalledMusic.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD3B-music-preview-next' `
    -RunDirectory 'D:\Makaw-QA\WD3B-music-proof-next' `
    -EncoderPath 'D:\Jellyfin\Server\ffmpeg.exe'
```

`-EncoderPath` is an existing trusted D: FFmpeg with `libmp3lame`, used only to generate the fixture, not by the application. The script scopes UI Automation and the native picker to the exact registered app. It checks tags, elapsed time, Pause, seek, volume control, Home ↔ Music, sizes, stale/corrupt recovery, released file handles, unchanged source hashes, SQLite and other identities/defaults. See [the actual result](../../../SPRINT_TRACKER.md#wd3b-music-preview) and [the rest of WD3B](../../../WINDOWS_TOOL_DELIVERY.md#wd3b-media). Playback clock is engine evidence, not a microphone or audio-route measurement.
