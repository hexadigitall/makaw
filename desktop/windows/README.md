# Makaw Desktop QA · Windows

This WinUI 3 host is the first **DA1 Home → Documents → Continue** slice. It opens real PDFs via the native file picker, a drop, or the registered Windows **Open With** handler. Windows renders the pages; PdfPig searches the document text. Resume and bookmarks are stored in a separate SQLite profile and tied to the source digest.

## Try the separately installed product previews

- **Makaw Files QA:** [Documents → Files](../../tool/qa/windows_files/README.md) with the native folder picker, read-only navigation and PDF handoff.
- **Makaw Browser QA:** [Browser](../../tool/qa/windows_browser/README.md) with a native tab strip, address/search, Back/Forward and Reload.
- **Makaw Media QA:** [Media Library → Music](../../tool/qa/windows_music/README.md) with a selectable local table, tagged MP3 playback and one Now Playing dock.

- **Makaw Studio QA:** [Studio → Open Project → guarded edit/save](../../tool/qa/windows_studio/README.md) with a real folder picker and native text editor.

These are unsigned, separate development registrations, not feature-complete or the default app. [Tool design and pending scope](../../WINDOWS_TOOL_DELIVERY.md) · [Installed results](../../SPRINT_TRACKER.md#current-delivery-evidence).

## Build and run the proof

Reference platform: Windows 11 24H2 x64, .NET SDK **10.0.405** (see `global.json`), Windows App SDK **2.7.2**, Windows SDK **10.0.26100.0** packaging tools, and Python 3 for the deterministic fixture. The package contains its own .NET and Windows App SDK runtimes. The build script uses the lock file and sends the caches, staging files and logs to D: on this dev machine.

From this directory, use fresh output paths under the existing `D:\Makaw-QA` directory:

```powershell
.\Build-QA.ps1 -OutputDirectory 'D:\Makaw-QA\DA1-winui-next'
.\qa\Test-Reader.ps1 -ArtifactDirectory 'D:\Makaw-QA\DA1-winui-next' -RunDirectory 'D:\Makaw-QA\DA1-winui-next\proof' -DesktopInput
```

The smoke test uses Windows Developer Mode to register the staged app by its QA identity. Use `-DesktopInput` for the focused accelerator, Snap, and window capture checks in an interactive session. It exercises the registered PDF handler without changing the default PDF app. If a prior QA package is registered from another stage, close it and unregister that exact `Hexadigitall.Makaw.DesktopQA` package before registering the new one.

For the retained association-enabled December 9 build, use Explorer’s **Open With → Makaw Desktop QA** for a disposable PDF. Use the separate **Makaw Reader Picker QA** from Start for the verified **Open File…** repair. Try `Ctrl+F` to find text, `Ctrl+D` to bookmark the displayed page, and `Ctrl+I` to show Details, bookmarks, and selectable page text. Close Makaw normally, then reopen it and choose **Continue**. `Ctrl+P` focuses the filtered Recent PDF list during this slice.

For the next installed Reader gate, use the [hands-on checklist and matching isolated profile](qa/READER_HANDS_ON.md#pick-the-installed-artifact). The automated smoke does not count for Narrator, physical input or mixed-DPI/undock.

## Evidence and scope

- The script produces `build-evidence.json` (source hashes, executable, assembly and MSIX digests), `makeappx.log`, and a staging directory. The smoke test produces `reader-proof.json` and a disposable profile. A focused interactive run can capture `reader-page-2.png`.
- The generated MSIX is unsigned; current installed evidence is for a development registration of the staged payload. Signed MSIX install/upgrade is a separate release gate. The QA profile marker is added at test time and is absent from the MSIX.
- [DA1 evidence and remaining gates](../../SPRINT_TRACKER.md#da1-winui-reader-proof) · [Native specification](../../DESKTOP_BUILD_SPEC.md) · [Next work packages](../../PHASES_AND_TASKS.md#desktop-architecture-decision)

## Run the Reader permission-recovery proof

Use the separate **Makaw Reader Recovery QA** development identity to keep an open Reader session, its marker and its PDF association unchanged. No desktop input is injected. Use fresh D: paths on an NTFS volume:

```powershell
.\Build-QA.ps1 -ReaderRecoveryProof -OutputDirectory 'D:\Makaw-QA\DA1-reader-recovery-next'
.\qa\Test-Reader.ps1 -PermissionRecovery -ArtifactDirectory 'D:\Makaw-QA\DA1-reader-recovery-next' -RunDirectory 'D:\Makaw-QA\DA1-reader-recovery-next\proof'
```

Packaged launch arguments address only generated PDFs; there is no Open With registration for this identity. The harness saves a page-2 bookmark, closes, denies reads of that one fixture for the running user, and proves the deny with an OS read. **Continue** must show an actionable error without losing the page-2 anchor. After the harness restores the file's original access rules, **Continue** must render the bookmarked page in the same window. `reader-proof.json` records both ordinary exits and source SHA-256 preservation. This is not native picker/drop, physical input, Narrator or mixed-DPI evidence.

## Run the Reader file picker proof

Use the separate **Makaw Reader Picker QA** development identity. It has no PDF association and must not replace **Makaw Desktop QA** or **Makaw Reader Recovery QA**. On this laptop the artifact already registered at `D:\Makaw-QA\DA1-winui-reader-picker-001\app` can be opened from Start to try the repair on a synthetic PDF. Leave it closed when running automated QA.

For a fresh instance of this identity (Windows Developer Mode, PowerShell 7.3+, fresh D: directories):

```powershell
$stage = 'D:\Makaw-QA\DA1-reader-picker-next'
if (Get-AppxPackage -Name 'Hexadigitall.Makaw.DesktopReaderPickerQA') {
    throw 'Use the already registered Picker QA stage, or close it and unregister only that QA identity before staging a new one.'
}
.\Build-QA.ps1 -ReaderPickerProof -OutputDirectory $stage
[IO.File]::WriteAllText((Join-Path $stage 'app\qa-profile.txt'), (Join-Path $stage 'idle-profile'))
Add-AppxPackage -Register (Join-Path $stage 'app\AppxManifest.xml')
.\qa\Test-ReaderPicker.ps1 -ArtifactDirectory $stage -RunDirectory 'D:\Makaw-QA\DA1-reader-picker-next-proof'
```

The runner accepts only the recorded association-free payload, uses generated PDFs and a disposable profile, and validates ownership before sending input to a native picker control. It verifies Home selection, Documents Cancel with page and bookmark intact, different selection in the same window, SQLite/source integrity and ordinary close. It is not the [physical input and accessibility walkthrough](qa/READER_HANDS_ON.md) or a signed install. For current hands-on picker and focus work, use **Makaw Picker Focus QA** (see below); the association-enabled **Makaw Desktop QA** is still the artifact for Explorer **Open With**.

### Verify Cancel focus

The association-free **Makaw Picker Focus QA** adds focus restoration on Cancel or picker failure. Run this from a normal, non-elevated interactive PowerShell with the matching QA window closed:

```powershell
.\qa\Test-ReaderPicker.ps1 -ArtifactDirectory 'D:\Makaw-QA\DA1-winui-reader-picker-focus-001' `
    -RunDirectory 'D:\Makaw-QA\DA1-reader-picker-focus-next-proof' -FocusProof -VerifyFocusReturn -RequireMediumIntegrity
```

Build a fresh stage with `-ReaderPickerFocusProof` instead of `-ReaderPickerProof` if restarting on another machine; register that identity separately and use a fresh D: run directory. The runner requires the exact QA window to be foreground before it invokes its controls and aborts if Windows does not activate it. The longer launch wait is not a performance threshold. For physical Enter/Escape, File menu, Explorer drop and Narrator, use the [two-build hands-on checklist](qa/READER_HANDS_ON.md#pick-the-installed-artifact).

## Measure the development Reader

Use PowerShell 7.3+ on the Windows desktop and the already registered **Makaw Reader Recovery QA** identity from the permission proof. Leave that identity closed. The benchmark refuses the regular Reader identity and restores the recovery package's existing profile marker. It does not register a package, send keyboard/mouse input, or change the PDF association. Use a fresh D: run directory.

```powershell
.\qa\Measure-Reader.ps1 `
  -ArtifactDirectory 'D:\Makaw-QA\DA1-winui-reader-recovery-001' `
  -RunDirectory 'D:\Makaw-QA\DA1-winui-reader-measure-next' -Samples 5 -EmptyProfileSamples 5
```

`reader-measurements.json` separates new-process starts in unused profiles from new-process starts with saved reading activity. `-EmptyProfileSamples` selects how many separate empty profiles to time (default 1); `-Samples` sets the number of saved-state trials. The harness seeds one synthetic page-2 bookmark, waits at least 30 seconds on Home in each restored run, snapshots process-tree working set and private bytes, invokes **Continue**, and waits for the decoded page and an enabled Reader. It records ordinary `WM_CLOSE` exit codes, associated crash records, the fixture digest, and SQLite integrity. Timing endpoints are observed by UI Automation; caches are not reset. Empty-profile repeats isolate unused app state, **not** cold OS caches. This is a development baseline, not hands-on accessibility/input or signed release-budget evidence.

For a startup trace on this test host, run the same command in elevated PowerShell with a fresh run directory and `-TraceFirstEmptyHome -EmptyProfileSamples 2 -Samples 1`. It records the first unused-profile startup only, from before activation until the enabled-Home check, into a named WPR memory session with 64 MiB of buffers. It refuses to start if the default WPR session is recording and stops only its own session. The ETL and scratch paths are on D:. The second empty-profile sample is untraced, and the traced result is kept out of its timing summary. Keep the ETL local: system-wide ETW can include process/image names and paths even though this profile does not collect app content, input or network activity.

Use `xperf -i <trace.etl> -a tracestats -timespan actual` to check capture duration and losses, and `xperf -i <trace.etl> -a process` to correlate the process ID in `reader-measurements.json`. A short development trace does not establish a cold-start release budget or explain a previously unobserved delay. See [the retained trace and open diagnosis](../../SPRINT_TRACKER.md#da1-winui-reader-startup-trace).

## Run the ConPTY lifecycle proof

Use the separate **Makaw ConPTY QA** identity; it has no PDF association and does not replace the Reader package. Developer Mode is required. Use new stage/run paths on D:. If a prior **ConPTY QA** build is registered from another stage, close it and unregister only that development package before re-running the new stage.

```powershell
.\Build-QA.ps1 -ConPtyProof -OutputDirectory 'D:\Makaw-QA\DA1-terminal-next'
.\qa\Test-ConPty.ps1 -ArtifactDirectory 'D:\Makaw-QA\DA1-terminal-next' -RunDirectory 'D:\Makaw-QA\DA1-terminal-next\proof'
```

The test opts in through a package launch argument and a disposable-profile marker. The Windows-native pipes run fixed Windows PowerShell fixtures, not user commands. The harness checks startup failure and retry, the observed working directory (including spaces and Unicode), an actual `80×24 → 113×37` viewport change, input and exit status, Ctrl+C during a long sleep, and normal WinUI close with the owned shell and its child still running. `conpty-proof.json`, the app trace and three UTF-8 VT transcripts provide the evidence. This is an adapter/lifecycle check, not a shipping Studio terminal or a CMD/WSL/Git Bash sign-off.

## Try the native Windows tool previews

- **Makaw Files QA:** Home → Open Folder or Documents → Files. Open bounded, filtered local folders and hand off PDFs to Reader. [Exact installed workflow and physical checklist](../../tool/qa/windows_files/README.md).
- **Makaw Browser QA:** Real native tabs, address/search, navigation and reload in the same frame. [Try the installed preview and the owned website fixture](../../tool/qa/windows_browser/README.md). Downloads and session restore are not part of this build.

These previews and the Media and Studio previews above are separate from the original Reader and engine-only QA packages. See the [Windows tool delivery plan](../../WINDOWS_TOOL_DELIVERY.md) and [exact results](../../SPRINT_TRACKER.md#current-delivery-evidence).

## Run the WebView2 profile and download proof

**Makaw WebView2 QA** has its own development identity and no file associations. It uses the installed x64 Microsoft Edge WebView2 Runtime. Developer Mode and Python 3 are required. Use fresh D: paths; if an earlier **WebView2 QA** stage is registered, close it and unregister only that development identity before testing a new stage.

```powershell
.\Build-QA.ps1 -WebView2Proof -OutputDirectory 'D:\Makaw-QA\DA1-browser-next'
.\qa\Test-WebView2.ps1 -ArtifactDirectory 'D:\Makaw-QA\DA1-browser-next' -RunDirectory 'D:\Makaw-QA\DA1-browser-next\proof'
```

The harness hosts one synthetic origin on loopback and keeps it stable across two package activations. Regular and InPrivate WebViews use the same named profile and user-data folder. The fixture writes and reads a cookie (verified over HTTP) and local storage in each view, then confirms that only regular state survives ordinary window close and process restart. It saves one regular attachment to an app-selected file under the disposable profile and compares bytes independently with SHA-256. Both activations close with live WebViews; the harness checks the normal browser-exit event, app exit code, and outstanding engine processes. Evidence: `webview2-proof.json`, app-side profile traces, and `fixture-http.log`. This is not a shipping Browser workspace, a signed-install test, or a claim about all InPrivate data types.
