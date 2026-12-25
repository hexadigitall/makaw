# Makaw Desktop — native product and build specification

**Product promise:** Open Makaw and pick up the exact document page, media position, project, or browser tab you left. Work with the keyboard, pointer, windows, and system tools you already know. The advantage to earn is a faster, more reliable route through real work across the five workspaces.

**Status:** Native delivery is mandatory. The [first WinUI Reader QA slice](SPRINT_TRACKER.md#da1-winui-reader-proof) has installed development-package evidence; full platform qualification is tracked separately. The [Windows PRD](Makaw-Desktop-Windows-PRD-Build-Ready-Handoff.pdf) supplies §§3, 6–15 and AC1–AC12; this spec records Hexadigitall's stricter shell requirement, resolves shortcut conflicts, and defines how to prove acceptance.

[Windows per-tool design and sprint exits](WINDOWS_TOOL_DELIVERY.md) · [Engineering rules](ENGINEERING_RULES.md#b-native-desktop-is-mandatory) · [Content and UI language](CONTENT.md) · [Universal brand names](CONTENT.md#universal-brand-architecture) · [Build order](PHASES_AND_TASKS.md#desktop-architecture-decision) · [Current evidence](SPRINT_TRACKER.md#desktop-architecture-queue) · [Windows acceptance audit](WINDOWS_DESKTOP_AUDIT.md)

## 1. Platform and ownership decisions

| Target | Host and engines to qualify | Native integration and release boundary |
|---|---|---|
| **Windows first** | **C#/.NET + Windows App SDK / WinUI 3**, pinned supported versions. Use `AppWindow`/Win32 for window and shell integrations, WebView2 for site content, a text-capable PDF adapter (qualify PDFium), `MediaPlayer`/Media Foundation for playback, WIC for image decoding, and ConPTY for PowerShell/CMD. Qualify WSL, Git Bash, codecs, printing and editor accessibility with real fixtures. **WPF** is a Windows-native fallback only if DA1 shows a blocking WinUI gap and the same gates pass. | Windows 11 x64 first. Use packaged activation with the correct owning window for picker, Explorer Open With, drag/drop in both directions, Recycle Bin, Jump List, opt-in tray player, system media controls, toasts, Narrator/UI Automation, contrast, Snap and mixed DPI. Qualify signed MSIX install, upgrade, diagnostics, associations via Default Apps and rollback before public release. |
| **Linux second** | **GTK 4** with GNOME conventions on the first target, **WebKitGTK 6.0**, **GStreamer** and **POSIX PTY**. Start with a clean Ubuntu 24.04 LTS x64 GNOME/Wayland proof. Qualify Qt 6/Qt WebEngine against the same evidence only if a required workflow has a blocking gap. | Use XDG directories, GIO/portals, MIME/Open With, desktop keyring, MPRIS, notifications and Orca. Prove installed runtime and codec ownership plus the packaging choice with a usable local shell. Test X11 separately for any advertised support. Wayland owns window positioning; honor supported size/maximize restoration. |
| **macOS later** | **SwiftUI + AppKit** for platform-native controls, commands, menus and window lifecycle; **WKWebView, PDFKit, AVFoundation** and Keychain. Prove PTY/child-process and file access against the selected sandbox and distribution model. | Start on Apple silicon hardware. Prove Finder Open With, regrant of stale security-scoped bookmarks, app menu/Cmd behavior, native window restoration, media controls, VoiceOver, codesigning and notarization. Qualify each supported macOS version/architecture. |
| **Android** | Touch-first Flutter app. Share typed behavior, fixtures and data formats through versioned contracts. | Independently built, tested and released for Android. |

The host must own the window, menus, focus, controls, commands and accessibility tree. Hexadigitall's native-only decision supersedes the Windows PRD’s allowance for Electron. Flutter desktop runners are retained as comparative QA; Flutter, Electron, Tauri/web chrome, and a shared mobile widget tree cannot be the release shell. Specialized surfaces such as a web page, PDF renderer or terminal canvas run inside the native frame and have an explicit input, accessibility and lifecycle contract.

```text
Native presentation       menu / shortcuts / context menus / shell / focused workspace
          |
Application               command dispatcher / session coordinator / use cases
          |
Domain                    stable file refs / selection / capabilities / bookmarks / results
          ^
Data and OS adapters      makaw.db / index / vault / reader / browser / media / PTY / Git
```

- **Delivery boundaries:** put production shells under `desktop/windows/`, `desktop/linux/` and `desktop/macos/` as each is built. Start with `desktop/contracts/` for versioned schemas/golden fixtures consumed by native adapters and Flutter tests. The first commands are `OpenFile`, `FindInDocument`, `SetBookmark`, `ResumeItem` and `SwitchWorkspace`. Share a compiled component when a second consumer demonstrates the benefit. A desktop host must launch without a mobile or web app runtime for its UI.
- **Platform adapters own permissions:** `FileRef` distinguishes provider identity, an opaque local resolver token, access, privacy, and source vs managed copy. Each command resolves a target from the focused context and revalidates it before writing. Results distinguish completed, cancelled, denied, missing, conflicting and partially completed operations. Apply `FileExclusionFilter` policy to traversal, indexing, thumbnails, Quick Open, Continue, Recents and shell history. Web content cannot invoke privileged app, file, vault or process commands.
- **Durable and portable state:** use one logical `makaw.db` per product profile with transactional, fixture-tested migrations. Use native per-user storage and protected secret stores; keep device-only pane/monitor state, provider locators and grants out of cross-device sync. Never persist private browsing into the regular profile. Rehearse export/import and a verified backup-based rollback; never run two products as writers in the same profile. QA uses disposable profiles; installation cannot assume `D:`.
- **Own the full lifetime:** scope readers, WebViews, decoders, downloads, indexing and PTYs to explicit owners. Cancel and join work before releasing native handles; drain engine callbacks while the needed thread/queue is alive. Flush durable state during ordinary close. If an app-owned job or dirty file needs attention, show its real outcome and recovery; retry, cancel, or keep the job active only through a supported path.
- **Universal workspace naming:** Windows, Linux, macOS, and Android share Hexadigitall-approved **Craft & Horizon + Crisp Plain** user-facing names defined in [CONTENT.md](CONTENT.md#universal-brand-architecture) (**Perch**, **Lounge → Echo / Cinema**, **Folio → Docs / Sheets / Slides / TeX / PDF / Shelf / Jot**, **Compass**, **Anvil → Shell**, and **Iris**). Keep internal command IDs and schemas pillar-based, and retain plain-name aliases in Command Palettes and accessibility labels.

## 2. Persistent shell and responsive contract

```text
+ Makaw - [<- Documents] [Home|Media|Docs|Browser|Studio] [Command Palette] --- [_ [] X] +
| File   Edit   View   Go   Window   Help                                                |
+-----------------------------------------------------+----------------------------------+
| Documents / Reader (100% full-canvas on Home-away   | Outline / Notes (optional)       |
| tools; left rail reserved for Home overview only)   | Bookmark p. 2                    |
+-----------------------------------------------------+----------------------------------+
| Now Playing (when active)     title / transport / seek / volume                        |
| Status / telemetry / zoom / workspace hints                                            |
+----------------------------------------------------------------------------------------+
```

- **Native title bar/system menu**; use the platform’s window buttons, menu conventions and window management. One workspace frame per window. Settings and Help live in the app menu; Downloads and Vault are Browser tools, and Terminal and Git are Studio tools. Explicit secondary windows and player pop-out each have an owner, focus, and restore behavior.
- **First run:** center 1280 × 800 logical pixels if the monitor fits. Restore normal bounds, last valid monitor, maximized state, workspace and allowed tab/session state. Clamp to the available work area after display removal; use native DPI. Resize, Snap and sidebar visibility preserve the item, selection and focus. Support compact desktop at 700 px; a hard minimum must not prevent a supported Snap region.
- **Width controls panes only.** Below 1000 logical px: 56 px labeled-for-accessibility rail, no pinned inspector. 1000–1400 inclusive: sidebar + main. Above 1400: optional inspector, restores the user's last visibility and width. Defaults: sidebar 240 (180–320); inspector 280 (240–360). Splitters work by drag and keyboard and have reset actions. Details stay reachable by a named in-workspace control when the inspector is unpinned. Test at **700 / 1280 / 1600** and 125%/150% scaling; never turn into a phone page when narrow.
- **Density and feedback:** system theme, text scale, contrast, reduced motion, native typography and visible focus; 48 px comfortable and 32 px compact rows at default text scale, growing when needed. Virtualize tables with visible headers, sort state and selection counts. Use the 24 px status bar for scans/sync, and dock the PRD’s 72 px transport only while a media session is active. Preserve usable cached rows during refresh and name empty, waiting, denied and failed states using [the content contract](CONTENT.md#work-and-recovery-states).

```text
700 logical px, snapped: same document, keyboard context and menu
+ Makaw - Documents - Field notes.pdf ------ [_ [] X] +
| File  Edit  View  Go  Window  Help                  |
+----+-----------------------------------------------+
|[H] | Documents > Research                          |
|[B] | [Find] [Page 2/4] [Zoom] [Outline / Notes]      |
|[M] |                                               |
|[D]*| Same document page; no navigation reset        |
|[S] |                                               |
+----+-----------------------------------------------+
| Status; optional transport still has reserved space |
+----------------------------------------------------+
```

## 3. Workspace wireframes

Each line shows **sidebar | main | inspector**; shared menu, native frame and status bar are the same. Labels and data below are illustrative fixtures, not placeholders to ship. The [Windows tool designs](WINDOWS_TOOL_DELIVERY.md) add subtool layouts, command routing, owned state and installed fixture requirements; they are not completed visual or accessibility reviews.

```text
HOME
  Workspaces           | [Open File] [Open Folder] [Quick Open]     | Selected activity
                      | CONTINUE   Report.pdf    p. 2 of 4        | Page 2 / original file
                      | RECENT     Project       yesterday         | [Resume] [Reveal]

BROWSER
  Workspaces           | [Docs site x] [New Tab x] [+]              | Assistant / Site info
  Bookmarks / History  | [Back] [Forward] [Reload] [Omnibox] [...]  | [Permissions]
                      | Website or new-tab page                     | [Downloads]

MEDIA
  Music / Video /      | [Music | Video | Photos]   [Filter]       | Selection / Queue
  Photos filters       | Name ^       Duration    Date     Size     | Details / Lyrics
  Playlists / Folders  | [row]        [row]       [row]             | [Play Next] [Reveal]
    Dock: art + title  | [Prev] [Play/Pause] [Next]  seek            | Volume / queue / pop-out

DOCUMENTS
  Library / Folders /  | [breadcrumb] [Search]  [Sort]              | Preview / Details
  Downloads            | Name ^       Type    Modified    Progress  | [Open] [Open With]
                      | Open row -> Reader in same main surface    | Outline / Notes in reader

STUDIO
  Explorer / Search /  | [main.cs *] [README.md x] [+]               | Diff / Preview
  Git changes          | Editor, line numbers, diagnostics          | Stage selected changes
  Project tree         | ----- resizable terminal splitter -----    | Contextual file details
                      | [PowerShell] [+]  real session output      |
```

| Workspace | Interaction acceptance |
|---|---|
| **Home** | Restore the real item and reading/playback/editor/tab anchor from up to five Continue types; show up to 12 genuine Recent items. Reopen, Reveal, and Remove from Recent act on the selected item. Missing/revoked items have Locate, Grant access or Remove from Recent; empty Home offers direct Open File/Folder. |
| **Browser** | Top tabs and omnibox → navigate a test site → find/bookmark → download → reveal/open actual bytes → close/reopen the correct regular tab. Back, profile/permission state and contextual tab actions stay visible. Test TLS failure, blocked permission, broken download, renderer exit and offline retry. Private windows have separate cookies/storage and no restore, public recents or AI. The streaming assistant is a native side tool with explicit site context and a Stop action; web pages cannot drive it. |
| **Media** | Last authorized rows paint first. Index tagged Music, Video and Photos; multi-select and create a playlist from actual items; play/seek/resume, seek with subtitles or lyrics and use OS media keys while in another workspace. Dock/popup/full player control one playback session. Validate codec missing, device disconnect, changed files and partial actions. Show real duration/art or Needs Attention as defined by the PRD; measure the artwork gate on the declared corpus. |
| **Documents** | Explorer/Finder/file-manager Open With or Drop → preview → open in the common Reader → find, outline, zoom, bookmark, annotate where supported, print and restore the same source anchor. Back returns to original folder/query/selection. PDF first; separately qualify EPUB, DOCX, TXT, sheets and any additional advertised format, including corrupt, protected and revoked inputs. Cover Listen and accessible text for each advertised format/capability. |
| **Studio** | Open a real repository → Quick Open → edit and save exact bytes → run in the correct named PTY/cwd → inspect diff → stage only the selected changes → commit → close/reopen. Test external edit conflict, lost write grant, cancelled dirty close, PTY resize/signals/exit, and Git authentication/conflict. Preserve buffers and use the same terminal session when hiding its dock. HTML preview has a visible local URL and Start/Stop. |

## 4. Commands, focus and file actions

| Command | Dispatch rule |
|---|---|
| `Ctrl+P` · Quick Open | Global, filtered file/project results. `Ctrl+K` retains global search; `Ctrl+L` is Browser address focus. In the conflicting PRD menu entry, Print stays under File and does not bind `Ctrl+P`. Document the conflict at release. |
| `Ctrl+T` / `Ctrl+W` · New / Close Tab | In Browser, act in the active regular/private profile. In Studio, New Tab opens Quick Open; Close Tab targets the focused editor or terminal tab and respects dirty work or running jobs. Else New Tab enters Browser and Close Tab is disabled until a target exists. |
| `Ctrl+S` · Save | Save the focused Studio buffer or supported reader edits; not a browser download, rename, or implicit export. Dirty-state prompts preserve the active target. |
| `` Ctrl+` `` · Terminal | In Studio, show/hide the existing terminal and restore focus when hidden. From elsewhere, activate Studio and reveal the real dock with the originating workspace retained for Back. No extra view stack and no duplicate shell. |
| `Ctrl+B` / `Ctrl+I` · Sidebar / Inspector | Toggle the pane or open accessible details if the width cannot support a pinned inspector. Restore preference and focus after resize/dismissal. Reader Bookmark uses `Ctrl+D`, in the Reader scope. |
| `Ctrl+N` / `Ctrl+Shift+N` · New Window / New Private Window | New Window opens a native window. New Private Window opens Browser in a separate private context; ordinary new tabs use `Ctrl+T`. |
| `F1` / `Ctrl+/` · Shortcuts / Editor comment | `F1` always opens Shortcuts. `Ctrl+/` opens Shortcuts except in the Studio editor, where it comments the selection. Visible in the respective menus. |

Menu, toolbar, shortcut and context action invoke one enabled command on the active selection/focus. Native modal dialogs and IME composition own their input; after that, app-reserved chords such as `Ctrl+P` and `Ctrl+W` route before WebView/editor/terminal input. Scoped typing, text editing and shell signals keep their expected behavior (`Ctrl+C` interrupts a foreground terminal job when there is no text selection). Use the full PRD menu, shortcut and context lists; record the above conflict resolutions and native Mac mappings in Help and the changelog. On macOS reserve `Cmd+P` for Print, use `Cmd+Shift+P` for Quick Open, and verify the separate Mac command map.

Keyboard context menu (`Shift+F10` where appropriate) and secondary-click use the same actions. A right-click on a selected row preserves multi-selection; clicking another row selects it first. Drag/drop previews copy/move/link and revalidates recipients. Native pickers, clipboard and Open With use scoped adapters. A reversible Trash action cannot silently become permanent delete. Settings and command descriptions must say which source or managed copy an action affects.

## 5. Implementation and acceptance order

| Gate | Concrete deliverable | Not enough to mark done |
|---|---|---|
| **DA1 / WD1 · Windows proof** | Pin .NET/SDK and build an installable WinUI x64 QA package with a separate profile. Cold and already-running Explorer PDF open → find a known phrase → bookmark page 2 → real Snap → switch to Home and back → ordinary close → relaunch and Continue at page 2. Verify original file hash, action through menu/keyboard/context, retained focus, Narrator, and window restore. Probe WebView2 private/regular separation, one download, and ConPTY resize/cancel/exit. | An optimized build or screenshot, automated resizing, or the legacy close test. |
| **DA2 / DA3 · platform decision** | On a clean native Linux desktop, install GTK/WebKit/GStreamer proof and browse privately/regularly, save a file, use a native picker, seek audio and video, and shut down. For each adopted platform record runtime/packaging ownership, blockers, fixture evidence, baseline timings and migration/rollback. | External-browser handoff in place of the embedded Browser or OS tests run only in WSL. |
| **WD2 → WD3 · production slices** | Finish the native shell, Home and Documents contracts for production while delivering independent previews: Files then Browser, Media and Studio. Production integration still requires Windows DA1/DA3. See the [tool-level sprint exits](WINDOWS_TOOL_DELIVERY.md). Complete each tool’s primary and failure journeys, data and source correctness, OS actions, input/accessibility and traces on the installed package. | Stub tools, a capability turned off solely to pass QA, or the first PDF pilot counted as a five-workspace release. |
| **WD4 / N18 / N19 · release** | Pass the installed-package gates below independently for Windows and Linux. Start macOS only with its own native proof and hardware. | Windows success used to claim another OS or a build-only green check. |

<a id="desktop-performance-budgets"></a>

## 6. Performance and comparative quality

**Measure on the release package.** Declare a reference machine (OS build, CPU, memory, GPU/driver, SSD, power mode and refresh rate) and a second supported hardware configuration for Windows. Use versioned fixtures: 1,000 allowed scan files plus deliberate exclusions, a larger indexed library, fixed documents, known media, an owned Browser origin, and a disposable repository. Run cold and warm trials separately with a recorded cache/reset procedure; take at least 20 samples per timing scenario for the release candidate, and report sample count, median and p95. Include first use of each lazily initialized tool. Retain slow runs in the results.

| Budget | Measurement and implementation leverage |
|---|---|
| **Cold start <2 s** | Process creation to Home that accepts keyboard input and has real cached rows or an actionable empty state. Exclude network from the local path; initialize Browser, Media, Git and indexing on demand. Report first launch and warm resume separately. |
| **Local search <200 ms; scan 1,000 files <10 s** | From query submission to visible, navigable results; from Scan to committed, usable index. Use indexed SQLite queries and async cancellation, batch transactions, incremental watchers and deduplication; keep selection and scrolling responsive during a scan. |
| **60 fps scrolling on 60 Hz** | Record frame times and missed frames while scrolling the fixed library, resizing/snap and switching panes; target p95 at or below the frame interval in the scripted scroll. Verify focus and playback during background work. Virtualize rows, budget thumbnail decode/texture caches, cancel offscreen work, and avoid rebuilding whole panes. |
| **Idle memory <400 MB** | App and attributable process tree after 30 seconds of settled Home on the fixture; record active Browser/Media/Studio memory separately. Check growth and leaked handles across reopen, tab close and playback/PTY teardown. |
| **Open PDF/EPUB <3 s** | Start at Open command, end at readable content that accepts input, or an actionable result for a deliberately invalid file. Record large/multi-column cases separately; prioritize the current page over speculative pre-rendering. |

Apply timing limits to p95 per scenario and report observed peak settled idle memory with the process-tree measurement method. Start Linux and future Mac with the same product budgets and measure within each platform. Use Windows ETW/WPR/WPA and GPU/frame traces, Linux Sysprof/perf, or macOS Instruments. Capture before/after traces for any reported performance win. Time representative continuation journeys against the platform’s familiar tools on the same hardware: PDF bookmark-to-resume, download-to-open, and project reopen-to-working terminal. Track time, input steps, errors and lost context; publish comparative claims only after user task evidence supports them.

<a id="desktop-release-gates"></a>

## 7. Definition of done and release evidence

- **Product:** map every applicable Windows PRD AC1–AC12 and the full menu, shortcut and context inventory in the release evidence: `PRD clause | command ID | focused target | expected durable result | failure/recovery | test | result`. Each platform proves the five journeys above with real files, sessions and processes, including at least one denial/failure and resume case per tool. A mandatory workflow with a gap blocks that platform.
- **Input and accessibility:** keyboard-only, pointer-only and screen-reader walkthroughs on installed packages. Verify menus, virtualized table sort/selection, restored focus, web/editor/terminal input handoff, readable status updates, large text and light/dark/high contrast. Meet 4.5:1 contrast for normal text and convey state without relying on color. Windows tests at 100%, 125%, 150% and 200% DPI include physical Snap and mixed-DPI display removal, real Open With and drag/drop. Use UI Automation/Narrator, AT-SPI/Orca or Accessibility/VoiceOver on the target OS.
- **Lifecycle and storage:** verify clean install on a standard account, warm/cold activation, upgrade from each supported schema, interrupted operation, suspend/resume, ordinary close and reopen (at least 20 cycles for a release candidate), crash recovery and uninstall/rollback. Include completion/close with Browser, playback and Studio jobs active. Assert no new correlated crashes, stale lock, data loss, cross-profile leak or orphaned app-owned process. Compare document identity/page, download bytes, Git status and source-file hashes. Run on separate clean and upgraded disposable profiles.
- **Operating system and distribution:** qualify associations without hijacking defaults, picker/clipboard/drag-and-drop, safe Trash/undo, registered notifications, media keys, and the platform integrations in §1. Attach source SHA and signed artifact digest, package/runtime versions, install/upgrade/rollback and clean teardown records. Release only the named OS/version/architecture with complete results.
- **Cadence:** PRs run build, contract/command/data tests and packaged workflow smoke for affected hosts; scheduled runs exercise the larger corpus, repeated lifecycle and performance; RC verification uses the signed installer, hands-on accessibility/OS behavior, and user journey review. Hexadigitall owns implementation; QA owns the evidence, Hexadigitall verifies provenance/signing, and product accepts the demonstrated workflows. Record blockers and the next test in the [sprint ledger](SPRINT_TRACKER.md#desktop-architecture-queue).

Current Flutter desktop CI produces manual, read-only comparison artifacts. The future native release path must promote the exact tested package from its own protected platform release lane with a matching source tag and recorded evidence; native code, versions and packages are qualified separately per OS.
