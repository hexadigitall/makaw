# Makaw Lounge & Iris Craft 2.0 — Visual, Aesthetic & Interaction Design Specification

**Version:** 1.1 (December 21, 2026)  
**Target Windows Release:** `Makaw 3.12.5` (`WD-MEDIA-UX-3125` · Phases 3, 8, 17, 18)  
**Cross-Platform Android Counterpart:** `AN-PARITY-MEDIAUX` (`CROSS_PLATFORM_PARITY_AUDIT.md`)  
**Governing Specs:** [ENGINEERING_RULES.md](ENGINEERING_RULES.md) · [CONTENT.md](CONTENT.md#universal-brand-architecture) · [DESKTOP_BUILD_SPEC.md](DESKTOP_BUILD_SPEC.md)

---

## 1. Executive Summary & Architectural Contract

Makaw's **Media (`Lounge → Echo Music | Cinema Video`)** and **Photos (`Iris`)** already deliver substantial technical power — WinRT `AudioGraph` 5-band hardware DSP EQ, Windows SMTC hardware media keys, `MediaColorSampler` artwork sampling, synced `.lrc` lyrics + creator, online `.srt` subtitles + web sniffer, series episode continuity, and a non-destructive 30-step `PhotoEditorEngine` (`3.8.1`).

However, inspecting the current presentation layer ([MainWindow.xaml](desktop/windows/Makaw.Desktop/MainWindow.xaml) lines `3900–4385` and `5055–5170`) shows that **presentation craft lags far behind engine capability**. This specification establishes the **Lounge & Iris Craft 2.0** visual/UX standard so Echo, MusicDock, Cinema, and Iris feel like a purpose-built flagship studio — calm, atmospheric, media-first, instant, and keyboard/mouse-complete — without sacrificing WinUI 3 native performance (`ColdStartP95Ms < 2000 ms`) or breaking any existing `AutomationId`.

---

## 2. Concrete UI/UX Diagnosis of Current Baseline (`3.12.0`)

| Surface | Current XAML Reality (`3.12.0`) | UX / Aesthetic Failure |
| :--- | :--- | :--- |
| **Echo Music Library** (`MusicSectionView`) | Single-line jammed toolbar (`Folder \| Message \| Search \| Combo \| + Playlist \| + To Playlist \| Lyrics \| Edit Tags \| EQ \| Refresh \| Play`) above a flat 3-column `ListView` (`Title \| Artist \| Duration`). | Zero album artwork in rows; no `Album` column, audio format pill (`FLAC` / `MP3` / `WAV`), or active-playing row highlight / mini equalizer; no visual Smart Mix hero shelf; no Up-Next Queue drawer; no Sleep Timer. |
| **Docked Mini-Player** (`MusicDock`) | 14 disparate controls squeezed into 1 row (`40×40` art, 5-bar viz, plain text buttons `Shuffle`, `Repeat: Off`, `−10 s`, `Play`, `+10 s`, `Stop`, tiny `136 px` slider, `MusicClock`, volume). | Visually noisy and cramped at `1280 px`; tiny `136 px` scrub slider feels cheap and imprecise; mixed plain-text labels vs Fluent icons; clicking `MusicDock` cannot expand into an atmospheric **Full-Canvas Echo Now-Playing Stage**. |
| **Cinema Video Library** (`VideoSectionView`) | Uniform `228 px` cards with stunted `112 px` (`~2:1`) thumbnail boxes, plain text metadata below, and a top toolbar hiding series filters inside a `ComboBox`. | Awkward `2:1` crop slices standard `16:9` frames; no **Continue Watching Hero Shelf** with cyan progress bars; no stacked **Series Poster Cards**; no hover Play affordance, duration badge, or watched checkmark; no Details/Grid toggle (`Details` table vs `16:9` cards). |
| **Cinema Video Player** (`VideoPlayerStage`) | Permanently visible opaque control bar (`Background="#D81A1B1E"`) containing plain text buttons (`−10 s`, `+10 s`, `1.0x`, `CC`, `Load .srt…`, `Online Sub…`, `Sub 0.0s`) and zero top overlay. | Control bar occludes the bottom 15% of every frame forever; missing pointer-idle auto-hide (`2.5 s`), double-click fullscreen toggle, center Play/Pause/Seek OSD flash, scrub hover timestamp, top title + `CompactOverlay` PiP + `Play as Audio` bar, A-B loop & clip trimmer, `Skip Intro` pill, and 5 s cancellable `Up Next` card. |
| **Iris Photo Gallery & Lightbox** (`GalleryPage`, `PhotoLightboxStage`) | Stunted `204×96 px` (`2.1:1`) horizontal cards; Lightbox floats plain text buttons (`Prev \| Fit \| Edit \| Save Copy… \| Next`) over the bottom center with zero filmstrip and zero EXIF flyout. | `2.1:1` rectangles brutally crop portrait/square photography; no quick thumbnail strip at the bottom of Lightbox for rapid culling; no camera EXIF / resolution / histogram inspector; no split-curtain Before/After compare slider in Iris Photo Studio. |

---

## 3. Lounge & Iris Craft 2.0 Visual Design System

### 3.1 Core Aesthetic Principles
1. **Atmospheric Minimalism (Dark-First Cinema/Iris Stages, Theme-Adaptive Libraries):** Libraries (`Echo`, `Cinema`, `Iris` grid) honor Windows Light/Dark Fluent 2 Mica materials; full-canvas playback/viewing stages (`EchoNowPlayingStage`, `VideoPlayerStage`, `PhotoLightboxStage`) enter calibrated dark-canvas surfaces (`#0B0C10`–`#12141A`) so video contrast, album art glow, and color grading remain accurate.
2. **Ambient Chromatic Continuity (`>= 4.5:1` WCAG AA):** Reuse `MediaColorSampler` (Windows) and `MakawColorUtils.normalizeNowPlayingPalette` (Android) to sample dominant artwork colors and paint subtle `14–22%` radial backdrop glows behind `MusicDock` and `EchoNowPlayingStage` — strictly clamped so foreground text always achieves `>= 4.5:1` contrast.
3. **Typography & Tabular Numerals:** Use Windows `Segoe UI Variable Display` / `Segoe UI Variable Text` (Android `Roboto`/`Inter` equivalents) with `Typography.NumeralAlignment="Tabular"` (`tnum`) on every clock, duration, seek preview, bitrate, and photo resolution badge so numbers never jitter during playback.
4. **Fluent Iconography Over Text Clutter:** Replace raw button strings (`−10 s`, `+10 s`, `Load .srt…`, `Prev`, `Fit`, `Next`, `Shuffle`, `Repeat: Off`) with crisp `Segoe Fluent Icons` glyphs + `ToolTipService.ToolTip` + exact `AutomationProperties.Name` / `AutomationProperties.AutomationId`. Use structured flyout menus (`SplitButton` / `MenuFlyout`) for secondary tools.
6. **Dedicated Player & Title-Bar Isolation (Zero Mixed Title-Bar Clutter):**
   - Never force `[Echo | Cinema]` switchers or mixed Music+Video menus together inside the `42 px` window title bar.
   - Each view owns dedicated, single-purpose title-bar menus: **`EchoLibraryTitleBar`** (`EchoMenuBar`: `File | Playback | Audio | Playlists | Lyrics | View`), **`EchoPlayerTitleBar`** (`← Echo` + `EchoPlayerMenuBar`), **`CinemaLibraryTitleBar`** (`CinemaMenuBar`: `File | Organize | View`), and **`MediaAppTitleBar`** (`← Cinema` + `VideoAppMenuBar`).
   - The `Echo | Cinema` segment lives cleanly inside the in-canvas library header (`LoungeLibraryBar`) and **collapses completely** whenever the user enters the **Echo Music Player** (`EchoNowPlayingStage`) or **Cinema Video Player** (`VideoPlayerStage`). Both full-canvas players also hide `ShellStatusBar` and enforce strict **Music ↔ Video mutual exclusion** (`OpenVideo` stops active music playback; `PlaySelectedTrack` / `SetEchoNowPlayingStage` closes active video; `MusicDock` stays hidden in Cinema Video Library, Cinema Video Player, and full-screen Echo Player).

### 3.2 Spatial Proportions & Elevation Tokens

| Element | Windows Fluent 2 Specification | Android Material 3 Equivalent |
| :--- | :--- | :--- |
| **Cinema Card Aspect Ratio** | True **`16:9` (`272 × 153 px` thumbnail inside `272 px` card)** | `16:9` card in Grid mode; `96 × 54 dp` (`16:9`) thumbnail in Details mode |
| **Iris Photo Tile Aspect Ratio** | **`1:1` (`184 × 184 px` adaptive tile, `8 px` gutter, max 2-line caption optional)** | `1:1` adaptive grid (`3` columns portrait, `5–6` landscape) |
| **3-Tier Surface Elevation** | Tier 0 Canvas (`Transparent` Mica) · Tier 1 Elevated Card (`CardBackgroundFillColorSecondaryBrush`, `10 px` radius) · Tier 2 Floating Glass HUD (`#CC14161C` Acrylic/tint, `12–20 px` radius, `#28FFFFFF` 1px rim) | `surface` · `surfaceContainer` (`12 dp`) · Frosted pill dark HUD (`#CC14161C`, `20 dp` pill) |
| **Media Duration / Progress Overlay** | Bottom-right `#CC0B0C10` pill (`01:42:10`), bottom edge `3 px` accent progress track (`0%–100%`) | Identical bottom-right time pill + `3 dp` edge progress bar |

---

## 4. Surface-by-Surface Target Architecture & Userflows

### 4.1 Echo Music Library & `EchoNowPlayingStage`
1. **Curated Header & Smart Mix Hero Shelf:**
   - Replace the crowded single-line toolbar with a clean **2-zone Header**: Left (`Folder badge + Search + Quick Pills: All | Mixes | Queue | Needs Attention`); Right (`Folder…`, `Create .lrc…`, `Edit Tags…`, `EQ / DSP`, `↻`, primary `▶ Play`).
   - Horizontal **Smart Mixes & Playlists Shelf** (max `132 px` tall, collapsible if user prefers pure table density): tactile gradient mix cards (*All Tracks*, *Recently Added*, *Lossless / Hi-Res*, *Most Played*, *Never Played*, *Forgotten Favorites*, plus user playlists).
2. **Rich Track List (`MusicList`):**
   - Each row displays: **`36×36 px` Rounded Cover Thumbnail** (with animated Play/EQ overlay on the active track!), **Title + Subtitle (`Artist · Album`)**, **Format/Source Pill** (`FLAC` / `WAV` / `M4A` / `MP3` + optional synced `.lrc` indicator), **`PlayCount` subtle cue**, and **Tabular Duration**.
   - **Row Context Menu & Quick Hover Actions:** Play Now, **Play Next**, **Add to Queue**, Edit Tags…, Add to Playlist, View/Create `.lrc`, Reveal in Explorer.
3. **Full-Canvas Dedicated Echo Music Player (`EchoNowPlayingStage`):**
   - Clicking `MusicDock` artwork/title or **Expand Stage** switches cleanly to a full-canvas (`Grid.Row="0" Grid.RowSpan="2"`) dark atmospheric Music Player with **`EchoPlayerTitleBar`** (`← Echo` + dedicated `EchoPlayerMenuBar`), hides `LoungeLibraryBar` and `MusicDock` (zero duplicate bars!), and renders:
     - **Main 2-Column Stage:** `264×264 px` (`CornerRadius 16`) cover artwork + sampled ambient gradient + Track Title/Artist/Album/Spec chip on the left; **Tabbed `Synced Lyrics | Up Next Queue`** card on the right.
     - **Dedicated Stage Transport Deck:** Full-width `EchoStageSeekSlider` + tabular clock, circular `44×44 px` Play/Pause, Prev/Rewind/Forward/Next/Shuffle/Repeat, Sleep Timer, EQ/DSP, and Volume.

### 4.2 Redesigned 3-Zone `MusicDock` Mini-Player
Height `68 px` (cleanly anchored above `ShellStatusBar`):
- **Top Edge (`4 px` interactive zone):** Full-width flush **Hairline Seek Bar** (`MusicSeekSlider` restyled with `3 px` track, hover expansion to `6 px`, instant hover timestamp tooltip — precision scrubbing across 1,000+ px instead of `136 px`!).
- **Left Zone (`30%`, Clickable to Expand Stage):** `44×44 px` album artwork + 5-bar Visualizer + Title (semi-bold) / Artist + elapsed/total tabular clock (`01:24 / 04:12`).
- **Center Zone (Auto, Balanced):** Iconic Shuffle, Prev Track, Rewind `10s`, elevated circular **Play/Pause** (`38×38 px`), Forward `10s`, Next Track, Repeat (`Off | All | One` glyph badge), Stop.
- **Right Zone (`30%`):** **Queue** toggle, **Lyrics** toggle, **Sleep Timer** (`15m / 30m / 60m / End of Track` with `10 s` fade-out), **EQ / DSP** indicator badge (shows active preset e.g. `Cinema` + Loudness boost), **Volume** icon + compact slider, **Expand Stage** button.

### 4.3 Cinema Video Library (`VideoSectionView`)
1. **Quick-Filter Pill Strip + View Mode Toggle:**
   - Replace hidden-only filtering with tactile segmented pills: **`All | Continue | Movies | Series | Watch History`**, accompanied by a **Grid (`16:9`) | Details (Dense Table)** view toggle (persisted per profile).
2. **`Continue Watching` Horizontal Hero Shelf (Visible when active resumes exist):**
   - Larger `300×168 px` (`16:9`) cards showing resume timestamp (`Resume 24:18`), cyan progress bar (`3 px`), hovering centered translucent Play button, and `✕ Remove from Continue`.
3. **Series Stack Cards & True `16:9` Cards:**
   - Grouped TV Series display stacked poster card styling (`3 px` fanned top layer) + badge **`Season 1 · 12 Ep`** + **`Missing S01E03`** warning dot when gaps are detected (`VideoSeriesContinuity`) + hover quick-action **`Clean watched`** or **`Resume Next`**.
   - Every video card renders true `16:9` thumbnail (`272×153`), hover translucent Play circle, top-left extension/resolution badge (`MKV`), bottom-right tabular duration (`1:54:20`), and bottom progress hairline.

### 4.4 Cinema Hardware Video Player (`VideoPlayerStage`)
1. **Unobstructed Top Frame & Auto-Hiding Floating Cinematic HUD (`2.5 s` Pointer Idle Fade):**
   - Pointer movement or keypress reveals a **minimal top-left fading Title Pill (`VideoTopTitlePill`)** + **Bottom Floating Glass HUD** (`Margin 20,0,20,16`, `CornerRadius 14`, `#CC12151C`) with zero multi-button top overlay occluding the upper video edge.
   - Idle `2.5 s` smoothly fades both overlays out (unless paused or dialog open), leaving 100% unobstructed cinema frame with subtitles safely positioned above the HUD.
2. **Pro Playback Ergonomics:**
   - **Double-click video surface:** toggle fullscreen (`F11`) cleanly without pausing playback.
   - **Center Transient OSD Flash (`950 ms`):** visual glyph feedback on `PiP`, `Intro Marked`, `A-B Loop`, `Fullscreen`.
   - **Clean Bottom HUD Grouping:** Wide scrub slider + tabular clock on row 1; Row 2 Left (`Rewind 10s`, circular `Play/Pause`, `Forward 10s`, `Next Ep`, `Speed`, `CC`); Row 2 Right (`Subtitles ▾` flyout [`Load .srt…`, `Online Sub…`, `Sub Offset`], `Tools ⋯` flyout [`A-B Loop`, `Mark Intro`, `Extract .m4a…`, `Play as Audio in Echo`], `PiP`, `Mute`, `Volume`) — zero music-note clutter on the video player bar. All player commands are also first-class items in `VideoAppMenuBar`.
3. **Overlay In-Playback Flows:**
   - **Floating `Skip Intro` Pill (`bottom-right` above HUD):** appears when playback enters user-marked intro range.
   - **5-Second Cancellable `Up Next` Card:** slides in at end-of-episode with thumbnail, `Episode Title`, `Play Now` primary button, `Cancel` secondary button, and radial/linear 5 s countdown.

### 4.5 Iris Photo Gallery & Lightbox (`GalleryPage`, `PhotoLightboxStage`)
1. **`1:1` Crisp Gallery Grid (`PhotoList`):**
   - Adaptive `184×184 px` square tiles with centered artwork + crisp `CornerRadius 8` clipping (portrait & landscape balanced without slicing heads off!), hover overlay showing resolution pill (`4000×3000`) & quick Rotate/Open/Info icon, plus **Date / Folder Header** option.
2. **Pro Photo Lightbox (`PhotoLightboxStage`):**
   - **Bottom Interactive Filmstrip Scrubber (`64 px` height, toggleable):** horizontal scrollable row of sibling photo thumbnails directly above/integrated with the floating toolbar, highlighting the active image so users can jump cleanly across a shoot without exiting Lightbox.
   - **Compact Floating Pill Toolbar:** Iconic `Prev`, `Zoom Out`, `100% / Fit`, `Zoom In`, `Rotate 90°`, `Compare (Split)`, `Info / EXIF`, `Edit (Studio)`, `Save Copy…`, `Next`.
   - **Interactive Before/After Split Curtain & EXIF Flyout (`x:Load`):** When editing in **Iris Photo Studio**, Compare toggle splits the canvas with a draggable divider (`Original` left | `Edited` right) alongside subtle pixel-luma/RGB histogram & camera EXIF (`Dimensions`, `Color Space`, `File Size`, `Format`, `Modified`).

---

## 5. Parity Functional Upgrades Included in `WD-MEDIA-UX-3125`

In addition to the visual/UX redesign, `WD-MEDIA-UX-3125` closes **5 media parity gaps** discovered in the Android ↔ Windows audit:
1. **`WD-PARITY-SLEEPFADE`:** Cancellable Sleep Timer with smooth `10 s` volume fade-out + pause & volume restore, persisted play counts (`Most Played` / `Never Played` / `Forgotten Favorites` Smart Mixes), and interactive Up-Next Queue drawer in Echo.
2. **`WD-PARITY-VIDEOAUDIO`:** Cinema **Play as Audio** (handoff to Echo + `MusicDock` background playback), non-destructive **Video → `.m4a` lossless extraction** (`ffmpeg.exe` / Windows MediaFoundation `MediaTranscoder` to sibling/picked folder via `FileExclusionFilter`), **A-B Loop & Clip Trimmer**, per-series `Mark Intro End` / `Skip Intro`, `Missing SxxExx` gap detection + `Clean watched`, and **5 s cancellable `Up Next`** card.
3. **`WD-PARITY-PIP`:** True Windows **Always-on-Top Compact Picture-in-Picture** via WinUI 3 `AppWindow.SetPresenter(AppWindowPresenterKind.CompactOverlay)` with compact Play/Pause/Restore controls.
4. **`WD-PARITY-LOUDNESS`:** **Echo Loudness Boost / Limiter** + curated `Afrobeats` & `Cinema` DSP presets + per-output device profile persistence (`Speaker | Headphones | Bluetooth`) + optional crossfade (`0–8 s`).
5. **`WD-PARITY-MEDIAHUB`:** Integrated **Lyrics Manager** & **Subtitles Manager** popouts/views plus **Unified Cross-System History Search** access inside Perch/Compass/Lounge.

---

## 6. Performance, Accessibility & QA Contract (Non-Negotiable)

| Constraint | Requirement |
| :--- | :--- |
| **Cold-Start Budget** | New heavy panels (`EchoNowPlayingStage`, Queue drawer, EXIF/Histogram flyout, Cinema HUD flyouts) MUST use `x:Load="False"` / lazy realization so `Makaw-Perf-Lifecycle` cold-start stays `< 2000 ms` P95 and idle RSS `< 400 MB`. |
| **Zero `AutomationId` Breakage** | Every existing `AutomationId` (`MusicSectionView`, `MusicTracks`, `MusicDock`, `MusicSeekSlider`, `MusicEqButton`, `VideoSectionView`, `VideoGrid`, `VideoPlayerStage`, `VideoScrubSlider`, `GalleryWorkspace`, `PhotoGrid`, `PhotoLightboxStage`, `PhotoEditPanel`, etc.) MUST remain intact or cleanly aliased so `probe-media-340.ps1`, `probe-iris-eq-380.ps1`, and `probe-parity-370.ps1` stay 100% green. |
| **Bounded Thumbnail Memory** | Async thumbnail decoding capped at `3` concurrent workers + bounded `120`-item LRU memory cache + immediate cancel on folder change/teardown. |
| **Full Keyboard & Narrator Parity** | Video/Music/Iris support `Space` (Play/Pause), `J`/`K`/`L` (`-10s`/`Pause`/`+10s`), `←`/`→`, `↑`/`↓` (Volume), `M` (Mute), `S` (Subtitles), `F`/`F11` (Fullscreen), `P` (CompactOverlay PiP), `Q` (Queue), `I` (EXIF/Info), `R` (Rotate), `0`/`1` (Fit/100%). Every glyph-only button has `ToolTip` + `AutomationProperties.Name`. |

---

## 7. Android Alignment (`AN-PARITY-MEDIAUX`)

To ensure neither mobile nor desktop feels left behind, **Hexadigitall** tracks **`AN-PARITY-MEDIAUX`** in [CROSS_PLATFORM_PARITY_AUDIT.md](CROSS_PLATFORM_PARITY_AUDIT.md) and [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md) to align Android's Material 3 Lounge & Iris surfaces with the same visual polish standard *(noting that Android already provides isolated full-screen player routes, `MusicPlayerService` pause on video open, configurable `_autoHideSeconds` HUD auto-hide in `video_player_page.dart`, and `InteractiveViewer` + `BoxFit.contain` fit-to-viewport in `image_viewer_page.dart`)*:
- True `16:9` Continue Watching hero shelf with cyan progress hairlines and `Skip Intro` / `Up Next` visual polish.
- Echo track-row artwork, format chips (`FLAC`/`MP3`/`M4A`), active row equalizer indicator, and visual Smart Mix hero shelf.
- Iris `1:1` adaptive gallery tiles, interactive bottom Lightbox filmstrip scrubber, and EXIF/Before-After split compare curtain alongside `AN-PARITY-PHOTOSTUDIO`.

---

## 8. Echo Discover, Curated Charts & Offline MP3 Playlist Manager (`WD-ECHO-DISCOVER-3127` · `AN-PARITY-ECHODISCOVER`)

**Status:** **Windows Delivered (`Makaw 3.12.7` · `3.12.7.0`, verified `2026-12-22`)** (`Platform/EchoDiscoverService.cs`, `Platform/AudioTagEditor.cs`, `MainWindow.EchoDiscover.cs`); **Android Queued (`AN-PARITY-ECHODISCOVER`)**.

To evolve **Echo** from a local-folder player into a full discovery + offline-collection music platform across both **Windows (`3.12.7`)** and **Android (`AN-PARITY-ECHODISCOVER`)**, curated charts, trending mixes, track-by-track MP3 saving, and one-click whole-playlist MP3 downloading follow one shared cross-platform contract built for legal/store-compliant operation, clean library integration, and reliable offline playback.

### 8.1 Three-Tier Curated Source & Licensing Architecture (No Bundled DRM Bypass)

| Tier | Primary Public / Open Sources | What Echo Gets | Store & Copyright Compliance |
|---|---|---|---|
| **Tier 1 · Live Charts, Trending & 30 s Previews** | **Apple Music / iTunes Marketing RSS** (`rss.marketingtools.apple.com`), **Deezer Public Charts & Editorial API** (`api.deezer.com/chart`, `/editorial`, `/playlist/{id}`), **Last.fm** (`chart` / `geo` / `tag.getTopTracks`), **ListenBrainz** (`api.listenbrainz.org`) + **Cover Art Archive** | Real-time Global & Country Top 100 charts, Rising/Trending feeds, Mood & Genre playlists, cover artwork, BPM/rank metadata, and unauthenticated 30 s preview streams | Public unauthenticated/developer chart feeds with official preview clips; zero scraping of paywalled streams |
| **Tier 2 · Native Full MP3 Track & Playlist Downloads (DRM-Free)** | **Jamendo CC Catalog** (`api.jamendo.com/v3.0`, `audiodownload_allowed`), **Internet Archive Audio / Netlabels** (`archive.org`), **Audius Open Discovery API** (`api.audius.co`, `is_downloadable == true`), **Podcast / DJ Mix RSS Feeds** (Podcast Index), and **User Self-Hosted Libraries** (**OpenSubsonic / Navidrome / Jellyfin / Plex / WebDAV**) | Instant track-by-track and whole-playlist **full `.mp3` / transcodable audio downloads** with Creative Commons, free indie download, or user-owned server rights | 100% legal, store-safe (Microsoft Store & Google Play compliant), full offline ownership |
| **Tier 3 · Major-Label Commercial Charts (Billboard Hot 100, Spotify, YouTube Music)** | **Chart-to-Library Auto-Resolver** + **Exportable Chart Manifests** (`.m3u8` / `.xspf`) + opt-in **`IEchoCatalogProvider` Plugin Contract** | Shows real Billboard / trending chart positions, matches tracks already present in the user's **local Echo folders or connected Navidrome/OpenSubsonic/Jellyfin library** (`In Library ✓` badge), and lets power users configure their own custom endpoint | Never bundles YouTube/Spotify ripping scrapers in Makaw core binaries; protects distribution integrity and user trust |

### 8.2 Offline MP3 Download Queue, Tagging & Playlist Output Pipeline
1. **Shared Provider Contract (`IEchoCatalogProvider` / Dart `EchoCatalogProvider`):** Normalized models (`EchoCuratedChart`, `EchoCuratedPlaylist`, `EchoCatalogTrack`) carrying `AvailabilityState` (`FreeMp3Download`, `TranscodeToMp3`, `InLocalLibrary`, `Preview30sOnly`), `ArtworkUrl`, `LicenseLabel`, and optional `SourceAudioUrl`.
2. **Bounded Worker Queue (Track-by-Track & Whole Playlist):**
   - `2–3` concurrent workers max; per-track and per-playlist `Pause / Resume / Retry / Cancel`; persistent queue journal so interrupted playlist downloads survive restarts.
   - Atomic `.part` download staging inside user-selected folder (`Music/Makaw Downloads/<PlaylistName>/` default; per-user storage — never hardcoded to `D:\`), validated with **`FileExclusionFilter`** and safe filename sanitization.
   - Resume via HTTP `Range` (`Accept-Ranges` + `ETag`) where supported, skipping already-downloaded tracks cleanly (`Skip Existing` default on re-download).
3. **Uniform MP3 Encoding & Automatic ID3v2.3 Metadata:**
   - **Direct `.mp3` sources (Tier 2):** Saved byte-for-byte cleanly.
   - **Non-MP3 sources (FLAC/OGG/M4A/WAV from Jamendo/Internet Archive/OpenSubsonic):** Transcoded locally via user-available `ffmpeg.exe` (`-vn -c:a libmp3lame -b:a 192k` default, user selectable `128 / 192 / 256 / 320 kbps` or `V0 VBR`); if FFmpeg is absent, saves native lossless/AAC cleanly with an explicit banner notice (or prompts once to use native format).
   - **Auto-Tagging & Art Embedding:** Automatically writes **`TIT2` (Title), `TPE1` (Artist), `TALB` (Album/Playlist), `TRCK` (Track #), `TCON` (Genre), `TYER` (Year)** and **embedded `APIC` cover JPEG** using **Windows `AudioTagEditor`** and **Android `AudioTagEditorService`**, generates a portable sibling `<PlaylistName>.m3u8` file, registers it immediately inside **Echo's Playlists shelf**, and optionally fetches sibling `.lrc` lyrics via `LRCLIB`.

### 8.3 UX Layout & Controls (Title-Bar Cleanliness Preserved)
- **Zero Title-Bar Clutter:** Windows keeps the dedicated `EchoLibraryTitleBar` / `EchoMenuBar` intact. Inside the **Echo** canvas, a compact segmented pill bar switches cleanly between **`Library | Discover & Charts | Downloads`**.
- **Discover & Charts View:** Country/Region selector (`Global`, `Nigeria`, `US`, `UK`, etc.), Editorial & Trending Chart carousel, Genre/Mood pills (`Afrobeats`, `Hip-Hop`, `Lo-Fi`, `Electronic`, `Classical`, `Indie`, `Netlabels`, `Self-Hosted`), and per-playlist sheet with track badges (`In Library`, `Free MP3`, `30s Preview`, `Downloaded ✓`), **per-track Save MP3** action, and **one-click `Download Playlist (MP3)`** header CTA (showing track count + resolvable count before queueing).
- **Downloads Drawer / View:** Live playlist progress cards, aggregate speed, active bitrate target (`192 kbps MP3`), Pause/Resume All, and instant `Play in Echo` once the first track completes.
- **Offline Caching:** Persists the last fetched chart index locally (6 h TTL + instant `Offline Mode` switch in **Unified Settings**) so browsing charts works offline without network stalls.

### 8.4 Iris Pro Zoom & Pan Polishing Addendum (`MainWindow.Media.cs` Follow-On)
High-resolution photos already open **Fit-to-Canvas** (`UpdatePhotoViewportFit()`). To complete **Iris Pro Zoom/Pan** across Windows & Android:
- Multiplicative zoom curve (`25%–800%`, crisp `25%`, `50%`, `75%`, `Fit`, `125%`, `150%`, `200%`, `300%`, `400%`, `600%`, `800%`) with live percentage readout on the `Fit` button (`150%`, `200%`, …).
- Double-click toggles `Fit ↔ 200%`; click-and-drag hand panning active whenever `ZoomFactor > 1.02×`.
- `90°`/`270°` rotation swaps viewport `MaxWidth`/`MaxHeight` cleanly; zooming past `150%` upgrades from `2048 px` fast preview to higher-resolution detail while keeping lossless export untouched.

### 8.5 Android Implementation Blueprint (`AN-PARITY-ECHODISCOVER` · Hexadigitall)
Because **Echo Discover, Curated Charts & Offline MP3 Playlists** is equally core to mobile usage, Hexadigitall implements the full contract on Android (`1.0.32+` / `1.1.0+`) aligned to Windows `Makaw 3.12.7`:
1. **Clean Navigation & Tabs:** Keep the top `AppBar` focused on navigation/actions and place a segmented in-canvas switcher (**`Library | Discover & Charts | Downloads`**) inside **Echo** (`music_player_page.dart`). Never add an `Echo | Cinema` bar inside full-screen Now Playing.
2. **Unified 6-Provider `EchoCatalogProvider` Contract:**
   - **Chart & Discovery Feeds:** `DeezerChartCatalogProvider` (Global/Country Top Charts & Editorial playlists w/ 30 s preview clips) + `AppleRssChartProvider` (Apple Music / iTunes RSS feeds).
   - **Full Legal Free MP3 Downloads:** `AudiusDownloadableProvider` (`is_downloadable == true`), `InternetArchiveAudioProvider` (Creative Commons & Netlabels), plus `Podcast / DJ Mix RSS`.
   - **Self-Hosted & Offline Built-In:** `CustomAndSelfHostedProvider` (OpenSubsonic / Navidrome / Jellyfin / custom JSON playlist URLs, with credentials/tokens stored in encrypted `flutter_secure_storage` / Android Keystore) + `BuiltInOfflineCuratedCatalog` (zero-network sample curated collections).
3. **`EchoLibraryResolver` Chart-to-Library Matcher:** Normalize Title + Artist across Billboard / Apple RSS / Deezer charts against local scanned Echo & connected Navidrome/Jellyfin tracks. Tracks matched locally display `In Library ✓`; tracks with a downloadable MP3 source stay enabled for one-tap offline download (`Free MP3 · In Library ✓` when both apply).
4. **Track-by-Track & Whole-Playlist Offline MP3 Downloader (`EchoPlaylistDownloadManager`):**
   - Bounded **2-worker** queue backed by a persistent JSON journal (`echo-discover-queue.json`), reusable `DownloadTransfer` staging (`.part` files inside user-selected `Music/Makaw Downloads/<PlaylistName>/` validated by `FileExclusionFilter` & safe filename sanitization).
   - HTTP **`206` Partial Content Range resume**, **`SkipExisting` default**, Pause / Resume / Retry / Cancel per-track and whole-playlist actions, country/region selector (`Global`, `Nigeria`, `US`, `UK`, etc.), **6-hour chart cache**, and **Offline Mode** switch in Unified Settings.
   - **Optional FFmpegKit `libmp3lame` + Graceful `.m4a` Fallback:** Save `.mp3` direct sources byte-for-byte; transcode FLAC/OGG/M4A via optional `FFmpegKit` (`128 / 192 / 256 / 320 kbps` or `V0`) when available, or cleanly save native `.m4a` / `.flac` with a clear status label (never failing silently when FFmpeg is absent).
5. **Auto-Tagging, `.m3u8` Sync & `.lrc` Lyrics:** Write `ID3v2.3` metadata (`TIT2`, `TPE1`, `TALB`, `TRCK`, `TCON`, `TYER`) and embedded `APIC` cover artwork via Android `AudioTagEditorService`, generate a portable `#EXTM3U` `<Playlist>.m3u8`, register it immediately inside Echo's **Playlists** view, and optionally fetch synced `.lrc` lyrics via non-loopback `LRCLIB`.
6. **Android Verification Exit:** Host unit/integration tests on real multi-MB audio + cover art (HTTP `206` Range resume SHA-256 verification, `ID3v2.3` + `APIC` header check, `.m3u8` registration, graceful `.m4a` fallback) plus dual-phone walkthrough (`TECNO CG8h` & `Redmi 14C`: browse cached charts offline, download single MP3 track, download entire playlist, verify artwork/tags & Echo background playback).
