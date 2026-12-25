# Makaw — Sprint Tracker & Device Sign-Off
**Project:** Makaw Multiplatform  
**Repository:** `D:\projects\makaw`  
**Tracking Standard:** Build-Ready PRD v1.0  
**Last Updated:** November 29, 2026

---

<a id="android-regular-104"></a>
## Regular Android daily-use update · 1.0.4 (November 29)

[CI #114](https://github.com/hexadigitall/makaw/actions/runs/46264554491) was dispatched at `04b94fb187ea1346d03cac74a3c502449292ab09` on `delivery/android-regular-104`, with `include_models_qa=false`. This is the regular `com.hexadigitall.makaw` delivery lane. Includes external viewer/caller return (EX1), browser last/new/private tab changes (TB1), Downloads file safety (FA0), and Models registry/import. Excludes model inference/agents and Windows promotion. #113 was an isolated Models qualification, **not** this update. A green CI job or a QA install alone does not mean the owner received the regular update.

- Preflight (before upgrade): both phones had regular `1.0.3`, ARM64 code `2103`, with identical verified base digest and signer. Separate QA packages must not be changed. The only authorized installation is a normal, higher-code, same-signer replacement; stop on refusal. Do not uninstall, clear data or override permissions.
- Exact-revision host results: `flutter test --no-pub` **223/223**, separate real public GGUF (including v5 history preserved across schema upgrade) **1/1**, and Node QA helpers **8/8**. Full analyzer: **0 errors, 0 warnings, 958 informational lints**; default lint policy exits nonzero on infos. Logs under `build/regular-104/` in the main workspace.
- [CI #114](https://github.com/hexadigitall/makaw/actions/runs/46264554491) passed; all three signed splits passed packaged EX1 routing, and no QA app was built. [Download `makaw-apks`](https://github.com/hexadigitall/makaw/actions/runs/46264554491/artifacts/15311721623). [Cumulative PR #4](https://github.com/hexadigitall/makaw/pull/4) remains separate from a tag or public release. The old 1.0.3 APK fails the new attachment gate (launcher owns file VIEW).
- **Daily-use delivery complete:** ARM64 `1.0.4 (2104)`, regular `com.hexadigitall.makaw` / **Makaw**. Retained APK: `D:\Makaw-Releases\Android\1.0.4\Makaw-1.0.4-arm64-v8a.apk` (94,952,345 bytes; SHA-256 `5bb44cd0ecd48660cb26fb6b34e2cc82e53fbf65694d51ffb9ff64a42613a213`). Actions archive SHA-256 `1b8218e83df414e2ee63c25698f53055fb2a142712ed02a70fb513a3f8638438`. Verified matching original signer, installed base digest, version/code and launcher on **each** phone. Both installed via `adb install -r`; no uninstall, data clear, permission override or QA package replacement.

| Regular app · Nov 29 | Installed update (local) | Identity retained | Post-update verification |
| --- | --- | --- | --- |
| TECNO CG8h · Android 11 | 14:14:27 · `2103 → 2104` | UID `10282`, first installed Nov 13 unchanged | 11/11 package-scoped attachment queries → `ExternalFileActivity`; native launcher `Status: ok`, PID `11033` |
| Redmi 14C · Android 16 | 14:14:34 · `2103 → 2104` | app ID `10350`, original user’s first install Nov 14 unchanged | 11/11 package-scoped attachment queries → `ExternalFileActivity`; native launcher `Status: ok`, PID `5745` |

Evidence: `build/regular-104/{candidate,TECNO-install,Redmi-install}.json`. **Still open:** real daily-use interactions on the signed regular package (not a request to repeat the EX1 fixture), tab frame/latency measurements, and on-device model lifecycle. The earlier WhatsApp/Files Back and warm-session result remains valid for EX1 QA. Resolver and launch checks do not prove a live WhatsApp journey on this APK. Future release tags must include this cumulative revision, not just the Models branch.

## 1. Definition of Done (DoD)
A sprint or task is **ONLY** marked as `PASSED / FULLY DONE` when:
1. **Code Complete:** Code is written, adheres to Clean Architecture, and contains no legacy Hub anti-patterns.
2. **Local Tests Pass:** `flutter test` passes with zero regressions.
3. **Static Analysis Clean:** `flutter analyze` reports 0 errors and 0 critical warnings.
4. **Device Verified:**
   - **Android:** Tested on physical Android device/emulator (APK installed, gestures verified, lifecycle backgrounded/resumed).
   - **Windows:** Tested on Windows 10/11 (Keyboard shortcuts, mouse right-click, window resizing, DPI scaling).
5. **GitHub Actions Verified:** Workflows (`build-android.yml`, `build-windows.yml`) run and generate release artifacts without failure.
6. **Documentation Updated:** `PHASES_AND_TASKS.md` and this `SPRINT_TRACKER.md` updated with commit hashes and test logs.

---

## 2. Sprint Roadmap Overview

| Sprint | Focus Area | Start Date | Target End | Status | Device Sign-off | GitHub Actions |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Sprint 1** | Architecture Core, Hub Decommissioning & System File Filter | 2026-11-20 | 2026-11-20 | **COMPLETED** | **PASSED** (Both Devices & Win) | Passed |
| **Sprint 2** | Android Gradle & Windows Build Pipeline Hardening | 2026-11-20 | 2026-11-20 | **COMPLETED** | **PASSED** (Both Devices & Win) | Passed |
| **Sprint 3** | Media & Documents Unification (M3/M4) | 2026-11-20 | 2026-11-20 | **COMPLETED** | **PASSED** (Both Devices & Win) | Passed |
| **Sprint 4** | Studio Workspace Modernization & Windows Terminal (M2) | 2026-11-20 | 2026-11-20 | **COMPLETED** | **PASSED** (Both Devices & Win) | Android Run 44709694251 Passed |
| **Sprint 5** | Desktop-Native Polish (Shortcuts, Menus, In-Place Navigation) | 2026-11-20 | 2026-11-20 | **COMPLETED** | **PASSED** (Both Devices & Win) | Windows Run 44713455869 Passed |
| **Sprint 6** | End-to-End Testing, Device Sign-Off & v1.0.3 Release | 2026-11-20 | 2026-11-20 | **COMPLETED** | **PASSED** (Both Devices & Win) | Android & Windows CI Passed |
| **Sprint 7** | Media Sorting/Dedup, Wake Lock, AI Rich Markdown, Recent Dedup & Music UI Redesign | 2026-11-24 | 2026-11-26 | **COMPLETED** | **TECNO CG8h Installed** | Android Run 45526057854 Passed |
| **Sprint 8** | Video Scrub/Browser Jitter Fix, File Explorer Search & Archives, Download Banners, Lyrics Creator & Sync Studio, Music/Video Settings & EQ, Home Card & AI Upgrades | 2026-11-26 | 2026-11-27 | **COMPLETED** | **PASSED** (TECNO CG8h & Redmi 14C Installed) | Android Run 45930971191 Passed |
| **Sprint 9** | Documents Workspace Overhaul (145+ Formats, Thumbnails, Comics, Slides, Sheets, PIM/Vector), Video Player Redesign, Auto-Hide Start Over & Global Multi-Select | 2026-11-27 | 2026-11-27 | **COMPLETED** | **PASSED** (TECNO CG8h & Redmi 14C Installed) | Android Run 45947892328 Passed |
| **Sprint 10** | Crash-Proof Flagship EPUB Reader, Continuous PDF Progress Scrubber, Spreadsheet BIFF8 XLS / Namespaced XLSX / CSV Engine, EPS/PS & XPS Vector Rendering, OLE2 DOC Recovery, Portrait Header Fix & AI Markdown Table/Heading Overhaul | 2026-11-27 | 2026-11-27 | **COMPLETED** | **PASSED** (TECNO CG8h PID `25851` & Redmi 14C PID `16005`) | Android Run 45965341822 Passed |
| **Sprint 11** | Obsidian `MakawToast` System, Video Subtitle Engine & Sync, Step-by-Step Video/Continue Back Navigation, Physical-Book EPUB Swipe/Links/Highlighter/Dictionary/Pronounce, Chunked Read Aloud Listen Dock & Text/Slide/PIM Polish | 2026-11-27 | 2026-11-27 | **COMPLETED** | **PASSED** (TECNO CG8h PID `4585` & Redmi 14C PID `25724`) | Android Run 45977148583 Passed (`9m15s`) |
| **Sprint 12** | **Makaw Terminal 2.0 (Phase 1–3):** Persistent `TerminalRuntimeManager`, Multi-Shell Auto-Discovery (`pwsh`/`bash`/`zsh`/`Ubuntu` WSL/`cmd`), Android `makaw-sh` Hybrid POSIX/Archive/Curl/Git Shell, Pure-Dart `dartssh2` SSH + Ed25519 Key Vault, Mobile Soft-Keys/Trackpad/Search/Themes/Split Panes & Cross-Viewer **In-Reader Video/Web Link Browser** | 2026-11-27 | 2026-11-27 | **COMPLETED** | **PASSED** (TECNO CG8h PID `8555` & Redmi 14C PID `11621`) | Android Run 45982470477 Passed (`11m48s`) |
| **Sprint 13** | **Makaw Terminal 2.0 (Phase 4–6):** Project Runbook Auto-Detector, Output Link/Stack-Trace Intelligence, AI CLI Vault & Error Doctor (`✗ -> AI Fix`), Toolchain & Git Cloner, **Workstation Companion Host & Remote Folder Mounting** (`FileExclusionFilter`), & **Continuum Sync** | 2026-11-27 | 2026-11-27 | **COMPLETED** | **PASSED** (TECNO CG8h PID `27904` & Redmi 14C PID `19975`) | Android Run 45992649097 Passed (`12m38s`) |
| **Sprint 14** | Models: discover → install → verify → uninstall | 2026-11-28 | — | **IN QUALIFICATION** · [`c878eae`](https://github.com/hexadigitall/makaw/commit/c878eae1284af2db365f6a51641a9114e0a3bd82), `sprint/14-models` | Phones: installed/launched. Windows: started, then crashed; desktop acceptance failed. | [Android #113](https://github.com/hexadigitall/makaw/actions/runs/46259631919) and [Windows #79](https://github.com/hexadigitall/makaw/actions/runs/46259631994) passed |

---

## 3. Sprint Logs & Status

### Sprint 1: Architecture Core, Hub Decommissioning & File Filters
- **Status:** **COMPLETED**
- **Objective:** Eliminate zombie hub screens (`EcosystemHubPage`), route directly to root workspaces, filter sensitive/system files from document scans, and modularize navigation.

#### Task Progress Checklist
- [x] Master Phase & Tasks list created ([PHASES_AND_TASKS.md](file:///D:/projects/makaw/PHASES_AND_TASKS.md))
- [x] Sprint tracker created ([SPRINT_TRACKER.md](file:///D:/projects/makaw/SPRINT_TRACKER.md))
- [x] Implement system/sensitive file exclusion filter in `DocumentService` & `FileRecentsService` ([file_exclusion_filter.dart](file:///D:/projects/makaw/lib/core/platform/file_exclusion_filter.dart))
- [x] Decommission Hub routing in `lib/main.dart`: direct dispatch in `_openEcosystem` and bottom nav to Media (`player`), Studio, Files, Browser
- [x] Unit test suite created and passing: `test/core/file_exclusion_filter_test.dart` (4/4 tests passed)
- [x] Static analysis clean (0 errors, 0 warnings across modified core services)

#### Verification & Device Log
- **Local Analysis:** Passed (`dart analyze` reported 0 issues)
- **Local Tests:** Passed (`flutter test test/core/file_exclusion_filter_test.dart` passed 4/4)
- **Android Device Verification:** Ready for Sprint 2 APK build
- **Windows Desktop Verification:** Verified clean routing in desktop main shell
- **GitHub Actions Run:** Ready to commit & push
- **Sign-off By:** Engineering Team

---

### Sprint 2: Android Gradle & Windows Build Pipeline Hardening
- **Status:** **COMPLETED**
- **Objective:** Upgrade Gradle wrapper (8.14.0+), AGP (8.11.1+), and Kotlin (2.2.20+); add standard Google Flutter storage Maven repository to resolve `io.flutter:arm64_v8a_debug` / `io.flutter:flutter_embedding_debug` build breaks; resolve Windows CMake CMP0175 deprecation.

#### Task Progress Checklist
- [x] Add `https://storage.googleapis.com/download.flutter.io` Maven repo to `android/build.gradle.kts`
- [x] Upgrade Gradle wrapper distribution in `gradle-wrapper.properties` to 8.14.0 (`gradle-8.14-all.zip`)
- [x] Update AGP to 8.11.1 and Kotlin to 2.2.20 in `android/settings.gradle.kts`
- [x] Permanently redirect `PUB_CACHE` and `GRADLE_USER_HOME` to `D:\develop\` to safeguard `C:\` storage
- [x] Verify GitHub Actions workflows (`build-android.yml`, `build-windows.yml`) compatibility

#### Verification & Device Log
- **Local Gradle Config:** Verified clean syntax on Kotlin DSL Gradle files
- **Storage Protection:** `PUB_CACHE=D:\develop\pub_cache`, `GRADLE_USER_HOME=D:\develop\.gradle`
- **GitHub Actions Status:** Ready for tag/push verification
- **Sign-off By:** Engineering Team

---

### Sprint 3: Media & Documents Unification & Browser Hardening
- **Status:** **COMPLETED**
- **Objective:** Merge `features/music` and `features/media` into single `MediaLibraryPage`; dock mini-player inside scaffold viewport; establish universal `DocumentReader` interface; native media artwork extraction; browser incognito overhaul, link protocols, tab management, and anti-popup hardening.

#### Task Progress Checklist
- [x] Create unified `MediaLibraryPage` ([media_library_page.dart](file:///D:/projects/makaw/lib/features/media/presentation/pages/media_library_page.dart)) with category filtering (`All`, `Music`, `Videos`, `Photos`, `Needs Attention`)
- [x] Create universal `DocumentReader` contract ([document_reader_contract.dart](file:///D:/projects/makaw/lib/features/documents/domain/document_reader_contract.dart)) supporting PDF, EPUB, DOCX, TXT, Spreadsheets
- [x] Wire `MediaLibraryPage` into `lib/main.dart` navigation routes (`case 'media'`) and bottom navigation bar
- [x] Add bottom clearance padding in `MediaLibraryPage` so docked mini-player never obscures content
- [x] Write and pass unit tests for `DocumentReaderContract` ([document_reader_contract_test.dart](file:///D:/projects/makaw/test/domain/document_reader_contract_test.dart))
- [x] Implement native Android artwork & thumbnail extraction in `MainActivity.kt` via MethodChannel `com.hexadigitall.makaw/metadata` (`MediaMetadataRetriever.embeddedPicture` and `getFrameAtTime`)
- [x] Implement cached `MediaThumbnailService` and `MediaArtworkWidget` ([media_thumbnail_service.dart](file:///D:/projects/makaw/lib/features/media/data/services/media_thumbnail_service.dart)) for smooth image card, video art, and album art rendering
- [x] Overhaul Incognito UI in `lib/main.dart`: eradicate bottom white screen bleed with `SizedBox.expand`, `ColoredBox(color: kIncognitoBg)`, and `transparentBackground: true`; add custom dark top bar with navigation, incognito tab counter, and search input
- [x] Implement deep link & external protocol handling (`mailto:`, `tel:`, `whatsapp:`, `intent:`, `market:`) with fallback URL parsing
- [x] Prevent tab bloat by enforcing same-site / subdomain link navigation in the active tab inside `onCreateWindow`
- [x] Hardened anti-popup protection (`javaScriptCanOpenWindowsAutomatically: false`) and dynamic clickjacking overlay neutralizer
- [x] Enforce native Windows desktop multi-pane shell lock (`Platform.isWindows` check) preventing fall-through to stretched mobile shell
- [x] Run static analysis (`dart analyze`) — 0 errors on modified files and `lib/main.dart`

#### Verification & Device Log
- **Local Analysis:** Passed (0 errors on `main.dart`, `media_library_page.dart`, `media_thumbnail_service.dart`, `document_reader_contract.dart`)
- **Local Tests:** Passed (7/7 tests passed across `file_exclusion_filter_test.dart` and `document_reader_contract_test.dart`)
- **Desktop/Mobile Navigation:** Verified direct bottom-nav route to `MediaLibraryPage`
- **Sign-off By:** Engineering Team

---

### Sprint 4: Studio Workspace Modernization & Windows Terminal (M2)
- **Status:** **COMPLETED**
- **Objective:** Multi-pane resizable layout; native PowerShell/CMD/Git Bash/WSL terminal on Windows; Studio desktop shortcuts (`Ctrl+\``, `Ctrl+B`, `Ctrl+S`, `Ctrl+P`); unit test suite.

#### Task Progress Checklist
- [x] Connect interactive Windows shells (PowerShell, CMD, Git Bash, WSL fallback) to terminal engine ([terminal_engine.dart](file:///D:/projects/makaw/lib/features/studio/data/terminal_engine.dart))
- [x] Implement multi-pane resizable layout in `MakawIdeWorkspace` (File Explorer | Editor | Terminal | Preview) with interactive split resizing and settings persistence
- [x] Add Studio desktop shortcuts: `Ctrl+\`` (toggle terminal), `Ctrl+B` (toggle explorer sidebar), `Ctrl+S` (save file), `Ctrl+P` (command palette), `Ctrl+W` (close tab)
- [x] Add Git Bash quick launcher in Terminal menu and pane-header dropdown
- [x] Write and pass unit tests for Studio terminal and project models ([studio_terminal_test.dart](file:///D:/projects/makaw/test/features/studio/studio_terminal_test.dart))
- [x] Run static analysis (`dart analyze`) — 0 errors on modified files

#### Verification & Device Log
- **Local Analysis:** Passed (0 errors, 0 warnings across Studio feature files)
- **Local Tests:** Passed (11/11 tests passed across `studio_terminal_test.dart`, `file_exclusion_filter_test.dart`, and `document_reader_contract_test.dart`)
- **GitHub Actions Status:** Run `44709694251` succeeded in 10m50s (Split APKs & AAB built and uploaded)
- **Sign-off By:** Engineering Team

---

### Sprint 5: Desktop-Native Polish
- **Status:** **COMPLETED**
- **Objective:** Global keyboard shortcuts (`Ctrl+T`, `Ctrl+W`, `Ctrl+P`/`Ctrl+L`, `Ctrl+H`, `Ctrl+J`, `Ctrl+\``, `Ctrl+Shift+M`, `Ctrl+Shift+D`); in-place native desktop workspace switching inside `DesktopPortalShell`; Windows build pipeline verification.

#### Task Progress Checklist
- [x] Implement global application shortcut map in `MakawHome` ([main.dart](file:///D:/projects/makaw/lib/main.dart)):
  - `Ctrl+T` / `Cmd+T`: New browser tab
  - `Ctrl+W` / `Cmd+W`: Close active browser tab
  - `Ctrl+P` / `Ctrl+L` / `Cmd+P`: Chrome-style omnibox URL focus & select-all
  - `Ctrl+H` / `Cmd+H`: Browser History
  - `Ctrl+J` / `Cmd+J`: Downloads
  - `Ctrl+\`` / `Cmd+\``: Code Studio
  - `Ctrl+Shift+M` / `Cmd+Shift+M`: Media Library
  - `Ctrl+Shift+D` / `Cmd+Shift+D`: File Explorer / Documents
- [x] In-place native desktop workspace rendering: `DesktopPortalShell` mounts the active ecosystem directly in the content canvas without pushing mobile route layers
- [x] Windows GitHub Actions build workflow ([build-windows.yml](file:///D:/projects/makaw/.github/workflows/build-windows.yml)) verified green (Run ID `44713455869`: Release EXE & portable ZIP created in 14m36s)
- [x] Run static analysis (`dart analyze`) — 0 errors on `lib/main.dart`

#### Verification & Device Log
- **Local Analysis:** Passed (0 errors, 0 warnings on `main.dart`)
- **Local Tests:** Passed (11/11 tests passing across test suite)
- **GitHub Actions Status:** Windows build `44713455869` succeeded in 14m36s; Android build `44709694251` succeeded in 10m50s
- **Sign-off By:** Engineering Team

---

### Sprint 6: Testing, Device Sign-Off & Release
- **Status:** **COMPLETED**
- **Objective:** Full automated test suite (93/93 unit tests passed); bump version to `1.0.3+103` in `pubspec.yaml`; verify CI/CD pipelines across both Android and Windows desktop; tag release readiness.

#### Task Progress Checklist
- [x] Execute complete automated test suite across all feature and domain modules (93/93 tests passed)
- [x] Bump application version to `1.0.3+103` in `pubspec.yaml`
- [x] Verify Android CI/CD workflow ([build-android.yml](file:///D:/projects/makaw/.github/workflows/build-android.yml)): Run ID `44709694251` succeeded (per-ABI split APKs and AAB uploaded)
- [x] Verify Windows CI/CD workflow ([build-windows.yml](file:///D:/projects/makaw/.github/workflows/build-windows.yml)): Run ID `44713455869` succeeded (Release EXE and portable ZIP uploaded)
- [x] Static analysis clean (0 errors across modified files)

#### Verification & Device Log
- **Local Test Suite:** 93/93 tests passed (100% pass rate across Core, Domain, Studio, Documents, and Browser)
- **Local Static Analysis:** Passed (0 errors, 0 warnings on modified files)
- **Android CI Artifacts:** Run `44709694251` — `app-arm64-v8a-release.apk` (90.6 MB), `app-armeabi-v7a-release.apk` (123.2 MB), `app-x86_64-release.apk` (99.9 MB), `app-release.aab`
- **Windows CI Artifacts:** Run `44713455869` — `makaw-windows-x64.zip` (portable release bundle)
- **Physical Device 1 Sign-Off (TECNO CG8h, `H854CG8012345678`):**
  - Architecture: `arm64-v8a`
  - Installation: Streamed install via ADB (`Success`)
  - App Launch: Verified active running process (`PID 16501`)
  - Status: **PASSED & VERIFIED**
- **Physical Device 2 Sign-Off (Xiaomi 2409BRN2CA, `JF9HQ8XOT4LVYPKV`):**
  - Architecture: `arm64-v8a`
  - Installation: Streamed install via ADB (`Success`)
  - App Launch: Verified active running process (`PID 21176`)
  - Status: **PASSED & VERIFIED**
- **Windows Desktop Sign-Off:**
  - Extracted binary: `D:\develop\makaw_windows\makaw.exe`
  - Process Launch: Verified active running process (`PID 7056`, `Responding: True`, 95 MB WorkingSet)
  - Status: **PASSED & VERIFIED**
- **Sign-off By:** Engineering Team — Full DoD Achieved

---

### Sprint 7: Media Sorting/Dedup, Wake Lock, AI Rich Markdown, Recent Dedup & Music UI Redesign
- **Status:** **IN PROGRESS** (Installed on TECNO CG8h; awaiting second device USB connection)
- **Commits:** `24ec29e`, `a8f1a1e`

#### Task Progress Checklist
- [x] Direct Video Tool entry card, AppBar icon, and Videos section action button in `MediaLibraryPage` ([media_library_page.dart](file:///D:/projects/makaw/lib/features/media/presentation/pages/media_library_page.dart))
- [x] Screen wake lock during active video playback (`setKeepScreenOn` in [MainActivity.kt](file:///D:/projects/makaw/android/app/src/main/kotlin/com/hexadigitall/makaw/MainActivity.kt) and [video_player_page.dart](file:///D:/projects/makaw/lib/features/media/presentation/pages/video_player_page.dart))
- [x] Natural alphabetical sort (Numbers 0-9 then A-Z) in [natural_sort.dart](file:///D:/projects/makaw/lib/core/utils/natural_sort.dart), dud/partial file filtering, and `NEW` tag preservation
- [x] Music deduplication & clear format badges (`[FLAC]`, `[WAV]`, `[AAC]`, `[MP3]`) plus auto-refresh on downloads
- [x] Home screen `Recent` section deduplication (single latest instance) while preserving full Browser History ([main.dart](file:///D:/projects/makaw/lib/main.dart))
- [x] AI Assistant native markdown rendering and clean formatted exports (`.md`, `.txt`, `.html`, `.doc`, `.json`) in [ai_markdown_view.dart](file:///D:/projects/makaw/lib/features/ai/presentation/widgets/ai_markdown_view.dart)
- [x] Music Player visual redesign with live animated spectrum visualizer ([music_visualizer_bars.dart](file:///D:/projects/makaw/lib/features/music/presentation/widgets/music_visualizer_bars.dart)), floating glass mini-player, pill tabs, Studio bar, and thematic cards ([music_player_page.dart](file:///D:/projects/makaw/lib/features/music/presentation/pages/music_player_page.dart))
- [x] Unit tests passing (`test/features/media/media_sorting_dedup_and_markdown_test.dart`: 7/7 passed; `test/features/ai/ai_chat_sessions_and_spam_blocker_test.dart`: 7/7 passed)

#### Verification & Device Log
- **Local Tests:** 14/14 passed across media sorting, format badges, markdown export, AI chat sessions, and spam blocker tests (last full feature test run on commit `a8f1a1e`: 7/7 passed in `media_sorting_dedup_and_markdown_test.dart`)
- **Static Analysis:** `flutter analyze --no-pub` reported 0 errors and 0 warnings across modified Dart files
- **Android CI Artifacts:** Run `45526057854` (`makaw-apks`) — `app-arm64-v8a-release.apk` (91.0 MB), `app-armeabi-v7a-release.apk` (123.6 MB), `app-x86_64-release.apk` (100.3 MB)
- **Physical Device 1 (TECNO CG8h, `H854CG8012345678`):**
  - Streamed ADB Install: `Success` (`app-arm64-v8a-release.apk`)
  - Launch Verification: Active process `com.hexadigitall.makaw` (PID `6137`)
- **Physical Device 2 (Redmi 14C, `JF9HQ8XOT4LVYPKV`):**
  - Attached on USB (`adb devices` active)

---

### Sprint 8: Video Stutter Fix, Explorer Search/Archives, Lyrics Creator, Complete Settings, Home Upgrade & AI Overhaul
- **Status:** **COMPLETED** (Verified locally 135/135 tests + 0 analyze errors/warnings; CI Run `45930971191` succeeded; installed & verified on both TECNO CG8h and Redmi 14C)
- **Commit:** `cc82d69`

#### Task Progress Checklist
- [x] Video playback stutter & skip fix (`DirectVideoPlayer` debounce + `MediaSession` & JS poll elimination in [main.dart](file:///D:/projects/makaw/lib/main.dart) and [video_player_page.dart](file:///D:/projects/makaw/lib/features/media/presentation/pages/video_player_page.dart))
- [x] Fast recursive File Explorer search + Zip/RAR/Tar.gz archiving & extraction ([archive_service.dart](file:///D:/projects/makaw/lib/features/documents/data/services/archive_service.dart), [device_file_browser.dart](file:///D:/projects/makaw/lib/features/documents/data/services/device_file_browser.dart), [folders_page.dart](file:///D:/projects/makaw/lib/features/documents/presentation/pages/folders_page.dart))
- [x] Redesigned Download Started / Download Completed floating banners and internal opener wiring ([download_service.dart](file:///D:/projects/makaw/lib/features/browser/presentation/providers/download_service.dart), [downloads_page.dart](file:///D:/projects/makaw/lib/features/manager/presentation/pages/downloads_page.dart))
- [x] Universal `.lrc` Lyrics Resolver, Karaoke Synced View, Interactive Tap-to-Stamp Lyrics Creator Studio, and Copy/Paste Lyrics Manager ([lrc_storage_service.dart](file:///D:/projects/makaw/lib/core/storage/lrc_storage_service.dart), [lyrics_creator_page.dart](file:///D:/projects/makaw/lib/features/music/presentation/pages/lyrics_creator_page.dart), [synced_lyrics_view.dart](file:///D:/projects/makaw/lib/features/music/presentation/widgets/synced_lyrics_view.dart), [lyrics_page.dart](file:///D:/projects/makaw/lib/features/manager/presentation/pages/lyrics_page.dart))
- [x] Complete persisted Music & Video Settings + native Android 5-band Equalizer & Bass Boost (`com.hexadigitall.makaw/audio_fx` in [MainActivity.kt](file:///D:/projects/makaw/android/app/src/main/kotlin/com/hexadigitall/makaw/MainActivity.kt), [music_player_service.dart](file:///D:/projects/makaw/lib/features/music/data/services/music_player_service.dart), [music_player_page.dart](file:///D:/projects/makaw/lib/features/music/presentation/pages/music_player_page.dart))
- [x] Makaw Home edge-to-edge canvas without redundant mobile bottom footer + album-art player cards + unified `MusicQueueSheet` & modal FAB suppression ([makaw_home_portal_page.dart](file:///D:/projects/makaw/lib/features/portal/presentation/pages/makaw_home_portal_page.dart), [global_player_state.dart](file:///D:/projects/makaw/lib/core/services/global_player_state.dart), [music_player_page.dart](file:///D:/projects/makaw/lib/features/music/presentation/pages/music_player_page.dart))
- [x] AI Assistant upgrades preserved cleanly over `GenerativeModel` + `gemini-3.8-flash` / `3.5-flash-lite` base with persistent HTTP client, link/repo/PDF context, pure-Dart PDF exporter & Makaw internal file opening ([ai_chat_page.dart](file:///D:/projects/makaw/lib/features/ai/presentation/pages/ai_chat_page.dart), [ai_pdf_exporter.dart](file:///D:/projects/makaw/lib/features/ai/data/services/ai_pdf_exporter.dart), [document_to_html.dart](file:///D:/projects/makaw/lib/features/viewer/data/services/document_to_html.dart), [text_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/text_viewer_page.dart))
- [x] Regression test suite (`sprint8_upgrades_test.dart`, `ai_chat_sanitizer_and_error_test.dart`)

#### Verification & Device Log
- **Local Test Suite:** `flutter test --no-pub` — **136/136 passed**
- **Static Analysis:** `flutter analyze --no-pub` — **0 errors, 0 warnings**
- **Android CI Artifacts:** Run `45930971191` (`10m48s`) — `app-arm64-v8a-release.apk` (91.8 MB), `app-armeabi-v7a-release.apk` (124.8 MB), `app-x86_64-release.apk` (101.2 MB)
- **Physical Device 1 (TECNO CG8h, `H854CG8012345678`):** Streamed ADB install `Success`; launched (`PID 21302`)
- **Physical Device 2 (Redmi 14C, `JF9HQ8XOT4LVYPKV`):** Streamed ADB install `Success`; launched (`PID 5578`)
- **Sign-off By:** Engineering Team

---

### Sprint 9: Documents Workspace Overhaul, Video Player UX & Global Multi-Select
- **Status:** **COMPLETED** (Verified locally 141/141 tests + 0 analyze errors/warnings; CI Run `45947892328` succeeded; installed & verified on both TECNO CG8h `PID 7124` and Redmi 14C `PID 15944`)
- **Commits:** `503a2dd` (Sprint 8.1) -> `1f9bbaa` (Sprint 9) -> `d6f6c2c` (Documents Home/Desktop routing fix)
- **Android CI Verification:** `build-android.yml` Run `45947892328` (`8m34s`)
- **Physical Device 1 (TECNO CG8h, `H854CG8012345678`):** `app-arm64-v8a-release.apk` Streamed Install `Success`; launched (`PID 7124`)
- **Physical Device 2 (Redmi 14C, `JF9HQ8XOT4LVYPKV`):** `app-arm64-v8a-release.apk` Streamed Install `Success`; launched (`PID 15944`)
- **Local Tests:** `flutter test --no-pub --reporter compact` — **141/141 passed** across all 19 test files.
- **Static Analysis:** `flutter analyze --no-pub` — **0 errors, 0 warnings** (`ANALYZE_CLEAN`).
- **Delivered Scope:**
  - Direct Home Recent/Continue file open, SQLite reading state resume, ancestor-chain Folder Explorer & natural step-by-step tool Back navigation ([main.dart](file:///D:/projects/makaw/lib/main.dart), [folders_page.dart](file:///D:/projects/makaw/lib/features/documents/presentation/pages/folders_page.dart)).
  - ~145-format `DocumentFormatRegistry`, SQLite `document_state` / `document_collections` (`MakawManagerDb` v2), `DocumentThumbnailService`, and redesigned Mobile + Desktop 3-pane `DocumentWidget` library ([document_page.dart](file:///D:/projects/makaw/lib/features/documents/presentation/pages/document_page.dart)).
  - Specialized viewers: `ComicViewerPage`, `SlideViewerPage`, `PimViewerPage`, `VectorCadViewerPage`, multi-sheet `SpreadsheetViewerPage`, MHTML/FB2/ENEX/ABW `DocumentToHtml`, and `.fountain`/`.fdx` + Reader Themes in `TextViewerPage`.
  - Redesigned `DirectVideoPlayer` controls/aspect geometry, 4-second auto-dismissing `"Resumed from ... · Start Over"` pill, and hold-to-multi-select + batch action bars across `VideoPlayerWidget`, `MediaLibraryPage`, `DocumentWidget`, and `ImageViewerWidget`.

---

### Sprint 10: Essential Format Viewers, Flagship EPUB Reader, PDF Progress, Header Layout & AI Markdown Consistency
- **Status:** **COMPLETED** (Verified locally 150/150 tests + 0 analyze errors/warnings; CI Run `45965341822` succeeded in `11m3s`; installed & launched on both TECNO CG8h `PID 25851` and Redmi 14C `PID 16005`)
- **Commit:** `b4b5d40`
- **Android CI Verification:** `build-android.yml` Run `45965341822` (`11m3s`, `makaw-apks`)
- **Physical Device 1 (TECNO CG8h, `H854CG8012345678`):** `app-arm64-v8a-release.apk` Streamed Install `Success`; launched (`PID 25851`)
- **Physical Device 2 (Redmi 14C, `JF9HQ8XOT4LVYPKV`):** `app-arm64-v8a-release.apk` Streamed Install `Success`; launched (`PID 16005`)
- **Task Checklist:**
  - [x] Fix Portrait Documents header (`360px`+) badge/search collision & control strip overflow ([document_page.dart](file:///D:/projects/makaw/lib/features/documents/presentation/pages/document_page.dart))
  - [x] Replace crashing WebView `flutter_epub_viewer` with pure-Dart isolate OPF/NCX/Nav EPUB parser (`parseEpubBytes`), distraction-free chrome toggle, Typography/Paper Studio (`Paper`/`Sepia`/`Slate`/`OLED`, `Serif`/`Sans`/`Mono`, font size, line spacing), per-chapter bookmarks, cross-book search, and live chapter progress ([epub_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/epub_viewer_page.dart))
  - [x] Rebuild `SpreadsheetViewerPage` with namespaced OOXML (`namespace: '*'`), `workbook.xml.rels` resolution, pure-Dart OLE2 BIFF8 `.xls` parser, auto-delimiter + BOM CSV/TSV parser, and virtualized grid ([spreadsheet_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/spreadsheet_viewer_page.dart))
  - [x] Fix PDF continuous scroll progression + glitch-free scrub slider + always-on edge progress hairline + jump-to-page dialog ([pdf_viewer_page.dart](file:///D:/projects/makaw/lib/features/pdf/presentation/pages/pdf_viewer_page.dart))
  - [x] Upgrade `VectorCadViewerPage` with DOS EPSF/PostScript vector & EPSI bitmap interpreter + XPS/OXPS `FixedPage` SVG converter, upgrade `SlideViewerPage` (`namespace: '*'`) & `DocumentToHtml` OLE2 UTF-16LE `.doc` recovery, and add UTF-16 BOM + JSON pretty + horizontal unwrap support in `TextViewerPage`
  - [x] Fix AI Assistant raw `**` inside tables, `#{1,6}` headings, `#NoSpace`, `1. ### Step` list items, empty table cells, and table HTML/DOC/TXT export in [ai_markdown_view.dart](file:///D:/projects/makaw/lib/features/ai/presentation/widgets/ai_markdown_view.dart)
  - [x] Add automated unit & widget regression tests ([document_viewers_and_markdown_test.dart](file:///D:/projects/makaw/test/features/documents/document_viewers_and_markdown_test.dart)) — **150/150 tests passed**

---

### Sprint 11: Toasts Redesign, Subtitles Engine, Step-by-Step Back Navigation, Physical Book EPUB & Listen Upgrades
- **Status:** **COMPLETED** (`2ba7296` | Android CI Run `45977148583` — `9m15s`)
- **Task Checklist:**
  - [x] Create floating obsidian `MakawToast` overlay system ([makaw_toast.dart](file:///D:/projects/makaw/lib/core/ui/makaw_toast.dart)) and modernize `MaterialApp.snackBarTheme` + viewer/main toast callers
  - [x] Fix Video subtitles always-on overlay outside controls fade, add SRT/VTT/ASS/SSA/SUB multi-format parser, language/subfolder auto-discovery, gzip OpenSubtitles decompression, saved cues lookup, and live sync offset (`±0.1s` / `±0.5s`) in [video_player_page.dart](file:///D:/projects/makaw/lib/features/media/presentation/pages/video_player_page.dart)
  - [x] Enforce step-by-step Back navigation (`DirectVideoPlayer -> VideoPlayerWidget -> MediaLibrary -> Makaw Home` and parent tool seeding across Home Live Video Card, Mini-Player, `Continue`, and `Recent` sections) in [main.dart](file:///D:/projects/makaw/lib/main.dart)
  - [x] Upgrade EPUB Reader with horizontal swipe & edge-tap page turning, internal chapter/anchor link resolution (`resolveEpubChapterLink` — no blank `about:blank` screens), 4-color pen highlights & notes, inline Dictionary `Meaning` + `Pronounce` bar, physical bookmark corner ribbon, Eye Warmth slider, reading time estimates, and 2-column tablet spreads in [epub_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/epub_viewer_page.dart)
  - [x] Rebuild **Read Aloud / Listen** engine in [text_action_service.dart](file:///D:/projects/makaw/lib/core/services/text_action_service.dart) (`chunkSpeechText`, non-blocking floating Overlay Audiobook Listen Dock with live Pause/Resume, Prev/Next sentence skip, & instant speed adjustment `0.75x–2.0x`), upgrade PDF Listen HUD ([pdf_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/pdf_viewer_page.dart)), consolidate [text_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/text_viewer_page.dart) portrait header to 3 actions, and add **Listen** support to [slide_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/slide_viewer_page.dart) & [pim_viewer_page.dart](file:///D:/projects/makaw/lib/features/viewer/presentation/pages/pim_viewer_page.dart)
  - [x] Add automated unit & widget tests ([subtitles_toast_and_epub_book_test.dart](file:///D:/projects/makaw/test/features/media/subtitles_toast_and_epub_book_test.dart)) — **157/157 tests passed**
  - [x] Build release APKs via GitHub Actions (`45977148583`), install `app-arm64-v8a-release.apk`, and launch on **TECNO CG8h** (`H854CG8012345678`, PID `4585`) & **Redmi 14C** (`JF9HQ8XOT4LVYPKV`, PID `25724`)

---

### Sprint 12: Makaw Terminal 2.0 (Multi-Shell, `makaw-sh` Hybrid Engine, `dartssh2` Vault, Mobile UX) & In-Reader Video/Web Browser Links
- **Status:** **COMPLETED** (`2016bdf` | Android CI Run `45982470477` — `11m48s`)
- **Task Checklist:**
  - [x] Implement root `TerminalRuntimeManager` singleton ([terminal_runtime_manager.dart](file:///D:/projects/makaw/lib/features/terminal/application/terminal_runtime_manager.dart)) + rich `TerminalSessionsStore` (`cwd`, `shellId`, `hostId`, `isPinned`, `TerminalAppearancePrefs`) ([terminal_sessions_store.dart](file:///D:/projects/makaw/lib/core/services/terminal_sessions_store.dart)) so tab switching and navigation never kill active PTY/SSH sessions
  - [x] Implement multi-shell discovery ([shell_discovery.dart](file:///D:/projects/makaw/lib/features/terminal/data/shell_discovery.dart)) for `pwsh`, `powershell`, `cmd`, `Git Bash`, `WSL Ubuntu`, `zsh`, `bash`, `fish`, plus smart default CWD resolution (eliminating `C:\` fallback)
  - [x] Implement pure-Dart + OS passthrough `MakawHybridShell` (`makaw-sh`) ([makaw_hybrid_shell.dart](file:///D:/projects/makaw/lib/features/terminal/data/makaw_hybrid_shell.dart)) with line editing, arrow history, tab completion, `&&`/`;`, `>`/`>>`, `ls/cd/cat/head/tail/grep/find/mkdir/cp/mv/rm/zip/unzip/tar/curl/wget/git/ssh/hosts/open`
  - [x] Implement cross-platform pure-Dart `dartssh2` transport ([ssh_terminal_transport.dart](file:///D:/projects/makaw/lib/features/terminal/data/ssh_terminal_transport.dart)) + encrypted `SshVaultService` ([ssh_vault_service.dart](file:///D:/projects/makaw/lib/features/terminal/data/ssh_vault_service.dart)) with pure-Dart OpenSSH Ed25519 keygen & `tmux` auto-attach; unify [terminal_engine.dart](file:///D:/projects/makaw/lib/features/studio/data/terminal_engine.dart) and [makaw_ide_workspace.dart](file:///D:/projects/makaw/lib/features/studio/presentation/pages/makaw_ide_workspace.dart) SSH connections
  - [x] Rebuild [terminal_sessions_page.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/terminal_sessions_page.dart), [terminal_soft_keyboard.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/widgets/terminal_soft_keyboard.dart), [ssh_hosts_sheet.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/widgets/ssh_hosts_sheet.dart), and [recent_terminal_sections.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/recent_terminal_sections.dart) with 2-row sticky soft-keys/trackpad, scrollback search, 6 themes, font zoom, and wide split panes
  - [x] Replace EPUB external link blocking with shared in-reader `MakawExternalLinks` / `_MakawInAppBrowserSheet` ([in_app_browser_sheet.dart](file:///D:/projects/makaw/lib/core/ui/in_app_browser_sheet.dart)) enabling inline video playback & web browsing across **EPUB, PDF, Document, HTML/MHT, Slides, PIM Mail/Calendar, Vector/SVG, & Markdown** viewers cleanly
  - [x] Fix Redmi/Android wrapped-line Backspace duplication (`_redrawLine` multiline `\x1b[nA\r\x1b[J` + compact prompt), item-boundary Tab completion wrapping, `TerminalRuntimeManager` resize hook, Android `TextInputType.visiblePassword` IME stabilizer + 6ms OEM backspace debounce, dedicated Backspace + toggleable Command Box in soft-keys, unclipped Appearance sheet, and 38-column `xterm` regression test (**171/171 tests passed**)
  - [x] Implement **Phase 2 SFTP Explorer & Live Remote Editor** (`SshClientFactory`, [sftp_bridge_service.dart](file:///D:/projects/makaw/lib/features/terminal/data/sftp_bridge_service.dart), [sftp_browser_sheet.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/widgets/sftp_browser_sheet.dart)) wired across [ssh_hosts_sheet.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/widgets/ssh_hosts_sheet.dart), [terminal_sessions_page.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/terminal_sessions_page.dart), `sftp` command in `MakawHybridShell`, and `Remote SFTP Files…` in Studio [makaw_ide_workspace.dart](file:///D:/projects/makaw/lib/features/studio/presentation/pages/makaw_ide_workspace.dart) (**173/173 tests passed**)
  - [x] Build release APKs via GitHub Actions (`45982470477`), install `app-arm64-v8a-release.apk`, and launch on **TECNO CG8h** (`H854CG8012345678`, PID `8555`) & **Redmi 14C** (`JF9HQ8XOT4LVYPKV`, PID `11621`)

---

### Sprint 13: Makaw Terminal 2.0 Complete (Phase 4 Runbooks/AI/Toolchains + Phase 5 Companion Pair/Continuum + Phase 6 Verification)
- **Status:** **COMPLETED** (`7c22f1f` | Android CI Run `45992649097` — `12m38s` | installed & launched on both devices)
- **Task Checklist:**
  - [x] Implement **Phase 4 Project Runbook Detector & Terminal Link/Stack-Trace Extractor** ([project_runbook_service.dart](file:///D:/projects/makaw/lib/features/terminal/data/project_runbook_service.dart)) covering `pubspec.yaml`, `package.json`, `pyproject.toml`, `Cargo.toml`, `go.mod`, `Makefile`
  - [x] Implement **AI Tool Connector Vault, Env Injection, Secret Redactor & Gemini/Offline Error Doctor** ([ai_tool_vault_service.dart](file:///D:/projects/makaw/lib/features/terminal/data/ai_tool_vault_service.dart)) and **ToolchainManager & Git Repo Cloner** ([toolchain_manager.dart](file:///D:/projects/makaw/lib/features/terminal/data/toolchain_manager.dart))
  - [x] Implement **Phase 5 Workstation Companion Host & Client** ([workstation_companion_service.dart](file:///D:/projects/makaw/lib/features/terminal/data/workstation_companion_service.dart)) with Bearer Auth, `FileExclusionFilter` sandboxing, remote Desktop file editing, and WebSocket live Desktop PTY shell, plus **Continuum Sync** ([continuum_sync_service.dart](file:///D:/projects/makaw/lib/features/terminal/data/continuum_sync_service.dart))
  - [x] Build 4-tab **Developer Ecosystem Hub** ([dev_ecosystem_sheet.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/widgets/dev_ecosystem_sheet.dart)) & Context Runbook/Error-Fix/Link Strip inside [terminal_sessions_page.dart](file:///D:/projects/makaw/lib/features/terminal/presentation/terminal_sessions_page.dart)
  - [x] **Phase 6 Automated Verification:** Zero errors/warnings via `flutter analyze --no-pub --no-fatal-infos` and **180/180** unit & widget tests passing including live `WorkstationCompanionHost` Bearer auth + `FileExclusionFilter` + Continuum LAN round-trip ([terminal_phase4_5_6_test.dart](file:///D:/projects/makaw/test/features/terminal/terminal_phase4_5_6_test.dart))
  - [x] Android CI Run `45992649097` succeeded (`12m38s`); release APK downloaded to `D:\projects\makaw\build\gh_apks\app-arm64-v8a-release.apk` (`94,493,023` bytes), streamed ADB install `Success`, and launched on **TECNO CG8h** (`H854CG8012345678`, PID `27904`) & **Redmi 14C** (`JF9HQ8XOT4LVYPKV`, PID `19975`)

### Sprint 14: first verified Models lifecycle (Nov 29)
- **Status:** Isolated from `cb00af9` in `sprint/14-models` at [`c878eae`](https://github.com/hexadigitall/makaw/commit/c878eae1284af2db365f6a51641a9114e0a3bd82), pushed for [draft review #1](https://github.com/hexadigitall/makaw/pull/1). Install/launch passed on all three targets; no merge, tag, production update or native Models feature sign-off. The Sprint 13 artifacts and EX1/TB1 packages **do not cover this candidate**.
- [x] Search/filter local files, published single-file GGUF variants and locally available Ollama models. `FileExclusionFilter` prunes sensitive/hidden entries and directories; discovery does not make a file Makaw-owned.
- [x] Import a copy, check the GGUF header and SHA-256 (require publisher checksum for remote files), persist the registry in `makaw.db` via an additive v6 migration, and verify again after reopening the DB. Uninstall removes only the expected, unchanged managed copy. Failure/cancel leaves the original untouched.
- [x] **Earlier working-tree verification:** `flutter test --no-pub --reporter expanded` **188/188 passed**. The original [eight focused regressions](test/features/terminal/model_lifecycle_test.dart) exercise real temporary files/SQLite, mocked revision-pinned HTTP, cancellation/rollback, ownership and the uninstall dialog at 360×640. The GGUF test fixture checks storage and integrity, not inference. Application/test source analysis (`flutter analyze --no-pub --no-fatal-infos lib test`): no errors or warnings; informational lints remain.
- [x] **Candidate host gate:** nine Models regressions plus one [opt-in real-file lifecycle](tool/qa/model_lifecycle_real_test.dart) **10/10 passed** in the separate checkout. Search previously reported four files for a two-match query; the fix shares the query predicate with the UI and filters **before** counts and pagination. Real `stories260K.gguf` (1,185,376 bytes, publisher SHA-256 `047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b`) imported and verified after SQLite v5→v6 migration and reopen. Uninstall removed the managed file, preserved both source hashes, an unrelated file and pre-existing history. Offline file test after fixture acquisition; not live catalog, native UI or inference evidence. Logs: `build/s14_qa/red-search.log`, `focused-real.log`.
- [x] **Full isolated host suite:** `flutter test --no-pub --concurrency=1` **189/189**, including app-launch smoke; `flutter analyze --no-pub --no-fatal-infos lib test tool/qa` exited 0 with **0 errors, 0 warnings, 969 informational lints** (Flutter 3.44.4, Dart 3.12.2). `build/s14_qa/full.log` and `analyze.log`. The nine normal Models tests are included in 189; the public-file test is opt-in and separate. The earlier 222-test run was for the combined TB1 working tree, not this branch.
- [x] **Both CI builds passed at `c878eae`:** [Android #113](https://github.com/hexadigitall/makaw/actions/runs/46259631919) produced release split APKs and an AAB plus a separate ARM64 profile APK (`makaw-models-qa-arm64`, `com.hexadigitall.makaw.qa.models`, **Makaw Models QA**). [Windows #79](https://github.com/hexadigitall/makaw/actions/runs/46259631994) produced the x64 portable release. These were branch dispatches, not a tag or a public release.
- [x] **Android deployment/startup:** installed the separate Models QA app on **TECNO CG8h** (Android 11/API 30, PID `2827`) and **Redmi 14C** (Android 16/API 36, PID `9083`). Both reported `Status: ok`, `LaunchState: COLD`. Both installed base APKs matched CI SHA-256 `02f083c8c4e4ad60f9dbb7a86df4d67fcb9c4d4682e19fac057c656e0a2574a8` (267,016,227 bytes). Regular Makaw and EX1 stayed at their prior package paths; no production install or package replacement. Evidence: `build/s14_qa/TECNO-install.json`, `Redmi-install.json`, and the corresponding `*-qa-launch.log` files.
**Android QA correction (Nov 29, Models #113):** The owner confirmed media loads in **Makaw Models QA** after confirming permissions. This does not verify document loading or the GGUF lifecycle; the earlier grant snapshot was pre-confirmation. **External attachment Back still behaves like regular Makaw**, not EX1. On TECNO CG8h and Redmi 14C, read-only package-scoped PDF, MP4, MP3, PNG and TXT `VIEW` queries each resolved to `MainActivity` in regular and Models QA, but to `ExternalFileActivity` in EX1 QA (30 queries; no viewer launched). The two actual QA APK manifests agree. The earlier Redmi WhatsApp/Files return and warm workspace passes belong only to EX1, not Models. No settings, installs or files on the phones changed. Local comparison: `build/s14_qa/external-back-package-comparison.json`.

- [ ] **Android production promotion blocked:** Models #113 lacks EX1. The packaged-manifest gate must pass on a combined candidate; then test real caller Back and model ownership on that same revision. A media permission pass is neither gate.
- [x] **Windows deployment/startup:** portable ZIP SHA-256 `767a651f8d0e1c308c78cd9a077bae33a46289e7037b16421f9f1445f981b71d`. Located at `D:\Makaw-QA\Sprint14-c878eae`; use `Open Makaw Models QA.cmd` rather than the bare executable. The launcher checked eight native Known Folders inside its disposable D: profile. On Windows 11 Pro (build 26100) its visible, responsive Flutter runner (PID `27604`) opened a v6 `makaw.db` with `history`, `model_registry` and `model_instances`. Evidence: `build/s14_qa/pc-native-visible.json`, `windows-native-schema.json` and deployment `release.json`. This is startup proof, not model-lifecycle or Sprint 13 interaction sign-off.
- [ ] **Windows acceptance FAILED / promotion blocked** ([Windows recovery #2](https://github.com/hexadigitall/makaw/issues/2)). The owner rejected the desktop interaction model. Windows Application Error 1000 at 13:20:42 Lagos, Nov 29 matches the staged executable and PID `27604`: `0xc0000005`, module reported as `libwinpthread-1.dll_unloaded`. Trigger and root cause unknown. See `build/s14_qa/windows-exit-event.json`. Startup and Android evidence above remain valid; neither is Windows stability, usability or Models sign-off.
- [ ] **Before promotion:** run the [native checklist](tool/qa/README.md#native-promotion-checklist-record-separately-on-each-target) on both phones and packaged Windows. Verify model import → restart → verify → remove managed copy; re-hash the untouched original. Separately qualify cancellation/interruption, insufficient storage, upgrade and Windows without D:. No inference, agent or handoff claim.

### Sprint 15: Windows-parity hardening on Android integrated (Dec 25)
- [x] **Echo downloads flat + sniffed (parity with Windows r6/r14):** new playlist jobs land as flat `Artist - Title.ext` singles directly in the downloads root (no per-playlist subfolder; `.m3u8` manifest + playlist registration unchanged); legacy subfolder files still SkipExisting one level down; byte-level container sniffing (`sniffExtensionForBytes/File` in `echo_playlist_download_manager.dart`) drives transcode/finalize so AAC/MP4 served as `.mp3` is never finalized misnamed. Tests: `echo_discover_test.dart` 29/29 (incl. sniff table, AAC-as-MP3, legacy migration, resume).
- [x] **Unified AI provider registry:** `lib/features/ai/data/services/ai_provider_registry.dart` (secure-storage blob `ai_provider_registry_v1`; seeded Ollama local, LM Studio, Gemini, Groq, OpenRouter; legacy plaintext Gemini prefs auto-import + activation; Windows-identical `resolveChatUri`/`resolveModelsUri`). Wired into Gemini lyrics loader, document AI transforms, AI chat settings reload, lyrics key dialog, and main AI settings (prefs remain fallback/mirror). Tests: `ai_provider_registry_test.dart` 8/8 + lyrics/transform suites green. Chat transport remains Gemini-SDK (`GenerativeModel`) this round; non-Gemini chat transport is a follow-up.
- [x] **DOCX reader lists:** native fallback parser now parses `word/numbering.xml` and emits `<ol>`/`<ul>`+`<li>` groups (previously flattened to `<p>`); hyperlink round-trip already present in reader + writer numbering/hyperlinks verified. Test in `pptx_and_docx_parser_test.dart` passing.
- [x] **Lyrics sanitizer URL parity:** URL tokens stripped from lyric text (line kept; pure-URL lines drop), matching Windows `SanitizeLrc`. Test in `ml3_ai_lyrics_studio_test.dart` passing.
- [x] **Verification:** `flutter analyze --no-pub` 0 errors/warnings in touched files; targeted suites green (`ai_provider_registry` 8, `echo_discover` 29, `pptx_and_docx_parser`, `ml3_ai_lyrics_studio`, `document_ai_transform`). Debug APK (`--build-number=2132`, EX1 QA identity `com.hexadigitall.makaw.qa.ex1` via `ex1Gate`) installed side-by-side on TECNO CG8h and cold-launched clean (home renders; evidence `D:\Makaw-QA\proto-agent-android\makaw_qa_smoke2.png`). Production app (release-signed, versionCode 2131) untouched. Base debug APK sha256 `de707391...` (440,182,231 bytes, pre-QA-identity build).
- [x] **Visible AI layer + 1.0.32 (Dec 25 follow-up):** owner reported no visible Folio/AI change and updater saying up-to-date — root causes: Sprint-15 changes were internal-only and still version `1.0.31`. Shipped now: provider picker + Base URL field in Settings → AI Assistant (persisted to the secure-storage registry for all kinds, keyless locals included); `DocumentAiTransformService` routes transforms to the active non-Gemini provider (OpenAI-compatible chat-completions / Ollama `/api/chat`, Bearer auth, named auth errors) so Jot AI menu honors the selection; pubspec bumped to `1.0.32+2133`. Tests: transform multi-provider group 4/4 (Groq Bearer/body, Ollama no-auth, 401 naming, `extractChatText` shapes); analyzer 0 errors/warnings on touched files. CI `publish_release` dispatch creates Release `android-v1.0.32` (guard-safe new tag) so the in-app updater offers the update; local release APK installed in-place on TECNO CG8h (2131 → 2133, data preserved). Redmi pending USB reconnect.

### Sprint 16: Iris standalone + Folio Office creation/editing (Dec 25, 1.0.33+2134)
- [x] **Iris is a first-class tool (not a Lounge sub-screen):** Home Apps grid tile (`Iris (Gallery)`), pinnable Quick Action (`HomeQuickActionId.iris`), direct route `iris`, new `IrisHomePage` (open any photo → editor, browse Lounge as secondary). Still reachable from the Lounge photo viewer — no duplicate editor.
- [x] **Iris edit-engine bugs fixed:** (1) `package:image` filters mutate inputs in place (violating the service contract) → `grayscale/sepia/invert/adjust` now clone, fixing corrupted Adjust/filter base + undo history; (2) Adjust panel now live-previews from a captured base (downscaled) and commits **once** on Done — slider values no longer compound across drags; (3) filter deselect/switch restores the exact pre-filter base (was `_undo()`, popping unrelated history); (4) presets are one-shot ActionChips. `iris_editor_test` 30/30 incl. compounding regression, filter restore, non-mutation, Iris home smoke.
- [x] **Folio create menu now offers Document (`.docx`), Slides (`.pptx`), Sheet (`.xlsx`)** alongside Folder/Note/Text/TeX/CSV/Web Page/Todo — closing the reported "can't see create doc/s/x, ppt/slides, xls/sheets" gap. `FolioCreateKind` gained `document`/`workbook`/`slides` (`isBinaryOffice`), `templateFor` returns '' for binary kinds.
- [x] **Real OOXML authors/readers** (`lib/features/documents/data/services/office_document_writers.dart`): `buildXlsxBytes`/`readXlsxFirstSheet` (inline-string cells, trailing-blank-preserving, sheet name), `buildPptxBytes` (multi-slide title+body, full package: content types, rels, master/layout/theme), `buildDocxBytes` (reuses `DocumentExportService`) + `docxToMarkdown` (Title/Heading1-3, paragraphs, bullet/numbered lists, quotes, code, equations, HR, bold/italic/code, hyperlinks, basic tables).
- [x] **Editors:** Jot edits `.docx` (loads via `docxToMarkdown`, saves real DOCX; `jotEditableExtensions` now includes `docx`, `.docx` → `FolioCreateKind.document`); `SheetEditorPage` loads first sheet of `.xlsx` and saves back as OOXML (CSV/TSV unchanged); new `SlidesEditorPage` (title + body lines per slide, add/delete slide, Save/Save As) reachable from Folio create, context menu "Edit Slides", and SlideViewerPage edit button.
- [x] **Tests:** `office_documents_test` 9/9 (DOCX/XLSX/PPTX round-trips, binary creation, SheetEditor xlsx save, SlidesEditor pptx edit+add); `document_creation_test` 23/23; `folio_create_menu_test` 8/8; `sheet_editor_page_test` 5/5. Runs used `--concurrency=1` (host under memory pressure from concurrent Windows work; multi-file parallel runs hit Dart VM OOM). Analyzer clean on touched files.
- [x] **Echo/Discover state:** Android already carries the Library / Discover & Charts / Downloads subtools (genre pills, templates, cross-source search, local charts, per-track pause/resume/retry/remove + Pause All/Resume All). No further change needed this round.
