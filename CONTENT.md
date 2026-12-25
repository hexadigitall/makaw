# Makaw content and interface language

Makaw is one app for picking up real work across five core systems: **Home (`Perch`), Browser (`Compass`), Media (`Lounge`), Documents (`Folio`), Studio (`Anvil`)**, with **Iris** for standalone photo gallery views. Use these names consistently per the [Universal Brand Architecture](#universal-brand-architecture) across navigation, Help, release notes and screenshots. The [platform rules](ENGINEERING_RULES.md#b-native-desktop-is-mandatory) and [desktop specification](DESKTOP_BUILD_SPEC.md) determine layout, behavior and acceptance.

## Five systems, clear ownership

| System | What the user sees and does |
|---|---|
| **Home** | **Continue** and **Recent** contain real items. Say **Continue on page 2**, **Resume at 01:24**, or **Reopen project** when that position or state actually exists. Use **Open File…**, **Open Folder…** and **Quick Open** as direct actions. |
| **Browser** | **New Tab**, **New Private Window**, **Downloads**, **History**, **Bookmarks**, **Site permissions**, and **Assistant** are Browser surfaces. Mark **Private** in the title and tab context; explain session and download behavior accurately. Use **Reload** or **Back to safety** for the appropriate navigation failure. |
| **Media** | One **Media Library** with **Music**, **Video**, **Photos**, **Now Playing**, **Queue**, and **Needs Attention**. Display the title or basename; show location as detail. Use a dash for missing fields and explain absent metadata or codecs, rather than presenting `0:00` or placeholder art as measured data. |
| **Documents** | **Documents**, **Preview**, **Reader**, **Outline**, **Bookmarks**, and **Listen**. A preview describes the selected file without opening it. Open or resume the exact source/anchor. Name the format and action when access or rendering fails. |
| **Studio** | **Project**, **Editor**, **Terminal**, and **Git** in one workspace. Show the active file, dirty state, actual shell, working directory, running command and exit result. **Save**, **Stage**, and **Commit** name different operations; none imply the others succeeded. |

<a id="universal-brand-architecture"></a>

### Universal Brand Architecture (Craft & Horizon + Crisp Plain)

While preserving the **5 core system pillars** for architecture clarity, clean contracts, and command consistency, **all Makaw platforms** (Windows, Android, Linux, and future macOS) adopt Hexadigitall-approved **Craft & Horizon + Crisp Plain** user-facing suite names:

| System Pillar | Universal Brand Name | Desktop Shortcut | Child Tools / Surfaces |
|---|---|---|---|
| **Home** | **Perch** | `Ctrl+1` / `Cmd+1` | Dashboard, Continue cards, Recent Activity, Quick Libraries |
| **Media** | **Lounge** | `Ctrl+2` / `Cmd+2` | **Echo** (Music) & **Cinema** (Video player + library) |
| **Documents** | **Folio** | `Ctrl+3` / `Cmd+3` | **Docs** (`.docx`), **Sheets** (`.xlsx`/`.csv`), **Slides** (`.pptx`), **TeX** (`.tex`), **PDF**, **Shelf** (`.epub`), **Jot** (`.md`/`.txt`) |
| **Browser** | **Compass** | `Ctrl+4` / `Cmd+4` | Tabs, Content Shield, Private / InPrivate, Bookmarks, History, Downloads, AI Assistant |
| **Studio** | **Anvil** | `Ctrl+5` / `Cmd+5` | Project Explorer, Editor, Git Source Control, Live HTML Preview, **Shell** (Terminal / PTY) |
| **Gallery** *(Standalone Photo view / Photos surface)* | **Iris** | `Ctrl+6` / `Cmd+6` | Photo grid, zoomable Lightbox & Photo editor *(Standalone shell view on desktop; Photos tab inside Lounge or dedicated Gallery view on mobile)* |

#### Platform Adoption Status & Transition Rules

| Platform | Status | Target / Scope |
|---|---|---|
| **Windows (WinUI 3)** | **Shipped (`3.1.0+`)** | Unified native desktop frame, menus, Ribbons, Command Palette, and shortcuts |
| **Android (Flutter)** | **Approved — queued (`AN-PARITY-BRAND`)** | Hexadigitall in next post-`1.0.31` UI pass ([CROSS_PLATFORM_PARITY_AUDIT.md](CROSS_PLATFORM_PARITY_AUDIT.md)) |
| **Linux (GTK 4)** | **Approved baseline** | Required for unified 5-system desktop shell |
| **macOS (SwiftUI + AppKit)** | **Approved baseline** | Required for future macOS native shell (`Cmd+1..6` shortcuts) |

1. **Preserve the 5-pillar architecture & internal IDs:** Do not add a 6th hub or break existing SQLite tables, navigation route IDs, telemetry keys, or command IDs strictly for visual renaming.
2. **Keep dual-alias discoverability:** Keep both the brand name and plain workspace alias searchable/accessible in Command Palettes, global search, and accessibility hints during rollout (e.g., `"Perch (Home)"`, `"Folio (Documents)"`, `"Anvil Shell (Terminal)"`).
3. **Keep OS-native file verbs:** Always use platform conventions (**Show in Explorer** / **Show in Finder** / **Show in File Manager**, **Recycle Bin** / **Trash**).
4. **Honest release-note claims:** Never claim an already-published or older build displays the new names until that build actually ships and verifies them.

Settings and Help are application commands. Tools live in their owning workspace; do not use launcher tiles or a new top-level destination to explain what a command does. Use labelled, disposable sample content in demos and screenshots.

<a id="work-and-recovery-states"></a>

## Work and recovery states

| State | Content rule | Examples |
|---|---|---|
| Empty / first use | Explain the missing input and offer one useful path. | “Open a file to start reading” · **Open File…** |
| Working | Name the work and its scope, report progress only when measured, keep available content usable. | “Indexing 430 of 1,000 files” · **Cancel scan** |
| Missing or denied | Name what changed and keep the current selection or draft. | “Makaw can’t access this folder. Choose it again to restore access.” · **Choose Folder…** |
| Failed / cancelled | Describe the real outcome and the next useful action. | “Couldn’t save notes.txt. Your draft is still open.” · **Retry** / **Save As…** |
| Partial success | Give counts, destinations and any unchanged originals. | “Moved 3 of 4 files to the Recycle Bin. 1 file was in use.” · **View details** |
| Completed | Say what actually changed and where it can be found. | “Saved report.pdf in Downloads.” · **Show in Explorer** |

- Use localized resource strings; put accelerator text, accessible names and labels behind the same command IDs. Use plain verbs and the OS vocabulary: **Show in Explorer**, **Show in Finder**, or **Show in File Manager**. Keep shortcuts accurate for the installed platform. Localize dates, sizes, counts and plural forms; verify long labels, text scaling, contrast and screen-reader output.
- Distinguish **Remove from Recent**, **Remove from Library**, **Remove from Playlist**, **Move to Recycle Bin/Trash**, and **Delete Permanently**. Name the selection and consequence before a destructive action; expose Undo only when available. **Copy** and **Move** name the source and destination. Preserve an original or draft unless a real operation explicitly changes it.
- Promise a capability only when the handler, state change, feedback and failure path work. A contextually disabled action may explain its prerequisite; a demo or unsupported capability cannot appear as a working production action. Private or excluded items do not surface in public activity, search suggestions, diagnostics, notifications or shell history.

## Publishing and evidence language

- **Makaw for Windows** means a qualified Windows-native package. **Makaw for Linux** and **Makaw for macOS** have independent native qualifications. Use **legacy Flutter desktop QA** for comparative builds. Call a prototype a prototype and state the demonstrated workflow and platform.
- Release notes name the supported OS/version and architecture, changed work, known limitations, install/update steps and the tested package. Report **built**, **installed**, **workflow passed** and **released** only when the corresponding evidence exists. For downloads, keep each architecture-specific file and its checksum on the same release, including offline/cached fallbacks. Label untested architectures and keep QA artifacts out of release recommendations. UI and Help text follow the [native acceptance gates](DESKTOP_BUILD_SPEC.md#desktop-release-gates); current status comes from the [sprint tracker](SPRINT_TRACKER.md#current-delivery-evidence).
