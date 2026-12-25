# Makaw Anvil — Universal Multi-Language IDE & Extension Ecosystem Architecture (`3.13.0`–`3.16.0`)

**Checkpoint:** December 22, 2026  
**Workspace Root:** `D:\projects\makaw`  
**Status:** Sprint 1 (`WD-ANVIL-3130` / `Makaw 3.13.0`) + **Anvil Space-Maximization Overhaul & Standalone Full-Canvas Shell (`Makaw 3.14.0`)** **Delivered & Verified**; Sprints 2–4 (`WD-ANVIL-3140`..`3160`) + IDE/Shell Agent & Continuum Sync tracks ([CONTINUUM_AND_AGENTS_ARCHITECTURE.md](CONTINUUM_AND_AGENTS_ARCHITECTURE.md)) queued after P0 **Folio Docs Pro Sprint 2 (`WD-DOCS-PRO-3150`)**  
**Related Specs:** [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md) · [CROSS_PLATFORM_PARITY_AUDIT.md](CROSS_PLATFORM_PARITY_AUDIT.md) · [SPRINT_TRACKER.md](SPRINT_TRACKER.md) · [FOLIO_DOCS_PRO_ARCHITECTURE.md](FOLIO_DOCS_PRO_ARCHITECTURE.md) · [DOCUMENTS_SUITE_ARCHITECTURE.md](DOCUMENTS_SUITE_ARCHITECTURE.md) · [FOLIO_UNIVERSAL_FORMAT_MATRIX.md](FOLIO_UNIVERSAL_FORMAT_MATRIX.md) · [CONTINUUM_AND_AGENTS_ARCHITECTURE.md](CONTINUUM_AND_AGENTS_ARCHITECTURE.md)

---

## 1. Purpose & Ground-Truth Baseline (`Makaw 3.9.0`)

Today (`Makaw 3.9.0`), **Anvil** (`Anvil → Code Editor & Shell Terminal`) is a capable fast native editor + multi-tab PTY terminal + Git/GitHub/SFTP client, **not yet a complete end-to-end multi-language IDE**:

| Capability Layer | Current `3.9.0` Ground Truth | Evidence in Desktop Codebase |
| --- | --- | --- |
| **File CRUD & Multi-Tab Editing** | **62 extensions (~30 formats)**; capped at **`256 KB`** (`StudioText.ByteLimit`) and strict UTF-8 | [StudioText.cs](desktop/windows/Makaw.Desktop/Domain/StudioText.cs) + Git/GitHub (`MainWindow.StudioGit.cs`) + Find-in-Files (`ProjectSearch.cs`) + SFTP (`MainWindow.Sftp.cs`) |
| **Syntax Highlighting** | **34 languages mapped** in UI/Monaco (`80` grammars already bundled in `Assets/Monaco/vs/basic-languages/`) | [StudioCodeLanguage.cs](desktop/windows/Makaw.Desktop/Platform/StudioCodeLanguage.cs) |
| **Semantic Diagnostics & IntelliSense** | **4 worker families** (TS/JS, JSON, HTML, CSS/SCSS/Less) + host XML `XDocument` + conservative bracket balance for 9 languages | `StudioDiagnostics.Analyze` in `StudioCodeLanguage.cs` + Monaco built-in workers (`vs/language/{css,html,json,typescript}`) |
| **One-Click Run (`F5`)** | **5 script types** (`.ps1`, `.py`, `.js`, `.bat`/`.cmd`, `.sh`) + live HTML/CSS/JS preview server | [MainWindow.Terminal.cs](desktop/windows/Makaw.Desktop/MainWindow.Terminal.cs) (`IsRunnableScript`, `BuildRunScriptCommand`) + `StudioPreviewServer.cs` |
| **CLI Compile / Test (Manual)** | **21 tools detected** on `PATH` + `.makaw/runbooks.json` run inside multi-tab `xterm.js` + `ConPtySession` | [TerminalEcosystem.cs](desktop/windows/Makaw.Desktop/Platform/TerminalEcosystem.cs) (`ToolCatalog`, AI CLI vault, SSH hosts) |
| **Full-Loop Support** *(Edit + Semantic LSP + Build + Interactive Debug + Test Explorer)* | **0 languages** completely integrated end-to-end | No LSP client, no DAP debugger host, and no structured Test Explorer yet |

**Design Goal:** Upgrade **Anvil** from a lightweight editor+terminal into a **true full-loop native multi-language IDE** (15+ Tier-1 full-loop languages + 80–100+ grammar/LSP languages) using **4 open native protocol engines**, while preserving Makaw’s strict desktop budgets (`ColdStartP95Ms < 2000`, `IdleWorkingSet10sMb < 400`, zero cold-start sockets or language servers, `FileExclusionFilter` everywhere).

---

## 2. Third-Party Extension & Plugin Ecosystem Compatibility Matrix

Modern native IDEs (**Zed, Lapce, Helix, VS Code**) scale across languages through **open protocols and declarative asset formats**, avoiding embedding proprietary JVM/OSGi/Node UI hosts inside the shell.

| Ecosystem | Can Makaw Use It? | Supported Assets / Servers in Anvil | Deliberate Boundaries (Do NOT Embed) |
| --- | --- | --- | --- |
| **VS Code (`.vsix` / Open VSX)** | **Declarative Yes (`80%` value) · Proprietary Host No (Default)** | Extract `.vsix` (ZIP `extension/package.json`): TextMate grammars (`.tmLanguage.json` via `vscode-textmate` + `oniguruma` WASM in Monaco), color themes, file icon packs, snippets, `language-configuration.json`, and existing `.vscode/tasks.json` + `.vscode/launch.json`. Pull legally from **Open VSX (`open-vsx.org`)** + user local `.vsix` import. | Do **not** query Microsoft’s proprietary Marketplace API or ship proprietary MS-locked extensions (`C# Dev Kit`, `Pylance`, `ms-vscode.cpptools`). Defer any optional out-of-process Node.js `vscode.*` JS shim behind pure-.NET LSP/DAP + sandboxed WASM plugins so idle RAM stays `< 400 MB`. |
| **Sublime Text (`.sublime-package`)** | **Declarative Yes** | Import `.tmLanguage`, `.tmTheme`, and `.sublime-snippet` from `.sublime-package` ZIPs into Monaco + Anvil themes. | Do not run legacy Python `sublime_plugin` scripts (zero ecosystem need once Open VSX + WASM exist). |
| **Eclipse (OSGi / `.jar`)** | **Language Servers Yes · UI Plugins No** | Consume Eclipse’s MIT/EPL headless language servers directly over LSP stdio: **`eclipse.jdt.ls`** (full Java IDE engine) and **`eclipse.lemminx`** (XML/XSD/Maven). | Do not embed Eclipse OSGi/SWT UI `.jar` bundles. |
| **JetBrains (`IntelliJ`/`Rider`/`PyCharm`)** | **Themes / Keymaps Yes · JVM Plugins No** | Import **`.icls`** editor color schemes, **keymap `.xml`**, and Live Templates so JetBrains developers keep familiar shortcuts and palettes. | Never embed JVM/Swing/IntelliJ PSI plugin containers. |
| **Xcode (`.appex` / `.dvtcolortheme`)** | **Swift/LLVM Servers Yes · `.appex` No** | Consume Apple/LLVM native Windows binaries directly over open protocols: **`sourcekit-lsp`** (Swift/C/C++) and **`lldb-dap`** (C/C++/Rust/Swift debugging), plus `.dvtcolortheme` import. | macOS `.appex` XPC extensions cannot execute on Windows. |

---

## 3. Core 4-Protocol Native IDE Architecture (`desktop/windows/Makaw.Desktop/`)

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                 Makaw Anvil Native WinUI 3 Workbench (C#)                    │
│  Monaco (Edit/Split/Diff) │ Outline │ Problems │ Test Explorer │ Debug Dock  │
└──────────────┬───────────────┬────────────┬──────────┬──────────────┬────────┘
               │               │            │          │              │
    ┌──────────▼──────┐ ┌──────▼──────┐ ┌───▼────────┐ ┌▼─────────────▼──────┐
    │ 1.LspClientHost │ │ 2.DapHost   │ │3.Task/Test │ │4.Extension & LangPkg│
    │ Pure .NET JSON- │ │ Pure .NET   │ │ Auto-Detect│ │ Open VSX .vsix      │
    │ RPC 2.0 / stdio │ │ DAP / stdio │ │ + Problems │ │ TextMate+Oniguruma  │
    │                 │ │             │ │ Matchers   │ │ Sublime/JetBrains   │
    │ Lazy spawn on   │ │ .vscode/    │ │ TRX/JUnit/ │ │ + Sandboxed WASM    │
    │ file open; idle │ │ launch.json │ │ Cargo/Go/  │ │   Plugin Host       │
    │ reap & WSL/SSH  │ │ conditional │ │ Pytest/    │ │ + One-Click Tool    │
    │ stdio tunneling │ │ breakpoints │ │ Flutter    │ │   Installer Bridge  │
    └─────────────────┘ └─────────────┘ └────────────┘ └─────────────────────┘
```

### Pillar 1: Pure-.NET Universal LSP Client (`Platform/Ide/LspClientHost.cs`)
- **Zero-overhead JSON-RPC 2.0 (`Content-Length` framed stdio)** in pure `.NET` managed per `(workspaceRoot, serverKey)` and started **strictly lazily** when a matching code file is opened in Anvil (never on app startup or idle).
- **Capabilities bridged into Monaco (`MainWindow.StudioMonaco.cs`):**
  - `textDocument/publishDiagnostics` → **Problems Panel** (`StudioProblemsButton`) + inline squiggles.
  - `textDocument/completion`, `signatureHelp`, `hover` → IntelliSense popup & parameter docs.
  - `textDocument/definition`, `typeDefinition`, `implementation`, `references` → Go-to / Peek Definition (`F12`, `Shift+F12`).
  - `textDocument/rename`, `codeAction` → Cross-file Rename (`F2`) & Quick Fixes (`Ctrl+.`).
  - `textDocument/formatting`, `rangeFormatting`, `documentSymbol` → Format Document (`Shift+Alt+F`), Format-on-Save, and clickable **Symbol Outline**.
  - `textDocument/semanticTokens/full` → True semantic colorization (types, interfaces, lifetimes, macros, unused locals).
- **Safety:** Never pass or index files matched by `FileExclusionFilter` (`.env`, `.pem`, `.key`, `*password*.csv`, `.vdat`, Windows metadata); shut down idle language servers automatically on project switch or `BeginClose()` (with bounded WaitForExit + kill fallback so exit latency stays `< 1 s`).

### Pillar 2: Pure-.NET Universal DAP Debugger (`Platform/Ide/DapClientHost.cs` + `MainWindow.StudioDebug.cs`)
- **Debug Adapter Protocol (JSON-RPC `Content-Length` over stdio/TCP)** + **`.vscode/launch.json`** loader + Anvil quick-launch presets.
- **UI Surface (`StudioDebugDock` + Monaco Gutter):**
  - Gutter click/toggle breakpoints (`F9`), conditional breakpoints (`condition`, `hitCondition`, `logMessage` logpoints), and highlighted execution frame line.
  - Collapsible Debug Dock: **Threads & Call Stack**, **Variables** (Locals / Closure / Globals expandable tree), **Watch Expressions**, **Hover Evaluation**, **Debug Console REPL**, and toolbar controls (**Start/Continue `F5`**, **Step Over `F10`**, **Step Into `F11`**, **Step Out `Shift+F11`**, **Restart `Ctrl+Shift+F5`**, **Stop `Shift+F5`**).
- **100% Open-Source / MIT Adapters (Zero Microsoft License Restrictions):**
  - C#/.NET: `netcoredbg` (Samsung MIT) · Python: `debugpy` · JS/TS/Node: `js-debug` (MIT) · C/C++/Rust/Swift: `lldb-dap` / `gdb -i=dap` · Go: `dlv dap` · Java: `java-debug` (via `jdtls`) · Dart/Flutter: `dart debug_adapter` · PowerShell: `PowerShellEditorServices`.

### Pillar 3: Zero-Config Build, Problem Matchers & Structured Test Explorer (`Platform/Ide/ProjectTaskEngine.cs`)
- **Project Manifest Auto-Detection:** `*.sln`/`*.csproj`, `package.json`, `pyproject.toml`/`requirements.txt`, `Cargo.toml`, `go.mod`, `pom.xml`/`build.gradle*`, `pubspec.yaml`, `CMakeLists.txt`, `Makefile`, `Package.swift`, plus `.makaw/tasks.json` and `.vscode/tasks.json`.
- **Compiler Problem Matchers:** Stream terminal build output through regex/JSON problem matchers (`msbuild`/`dotnet`, `tsc`, `rustc`, `gcc`/`clang`, `go build`, `javac`/`gradle`, `dart analyze`, `mypy`/`ruff`) directly into clickable **Problems Panel** diagnostics.
- **Structured Anvil Test Explorer (`StudioTestPanel`):** Native machine-readable result parsers (`dotnet test --logger trx`, `pytest --junitxml`, `cargo test --format json`, `go test -json`, `jest`/`vitest --json`, `flutter test --machine`, Maven/Gradle JUnit XML) displaying Test Tree (Pass / Fail / Skip / Duration), **Run / Debug Single Test**, and clickable failure stack frames.

### Pillar 4: Declarative `.vsix` (Open VSX), Asset Importers & Sandboxed WASM Extensions (`Platform/Ide/ExtensionRegistry.cs`)
- **Declarative `.vsix` + Open VSX Catalog Browser:** Validates ZIP traversal (`ZipArchiveService` patterns, canonical containment, size caps, SHA-256 receipt), extracts `package.json` `contributes.{languages,grammars,themes,iconThemes,snippets}`, loads TextMate grammars in Monaco via `vscode-textmate` + `oniguruma.wasm` (**unlocks 100+ additional syntax/colorizations**).
- **One-Click Language Packs in Shell Ecosystem Hub:** Guided install/verification (`winget` / `dotnet tool` / `npm` / `pip` / `cargo` / `rustup` / `go install`) for LSP + DAP toolchains, stored in `%LOCALAPPDATA%\Makaw\Desktop\extensions\language-packs\`.
- **Cross-IDE Importers:** Parse Sublime `.sublime-package` (`.tmLanguage`/`.tmTheme`/`.sublime-snippet`), JetBrains `.icls`/keymap `.xml`, and Xcode `.dvtcolortheme`.
- **Sandboxed WASM Plugin Host (`WD-ANVIL-3160`):** Host-capability-gated WASM extensions (e.g., `wasmtime-dotnet`) allowed only declared capabilities (workspace read under `FileExclusionFilter`, formatter/linter output, diagnostics, custom panels) — zero ambient network/filesystem access or crash propagation into the WinUI UI thread.

### Pillar 5: Core Workbench Upgrades (`WD-ANVIL-3130`)
- **Remove the `256 KB` cap in `StudioText.cs`:** Chunked/streamed file reading up to **`16 MB`** (`256 KB–2 MB` normal mode; `> 2 MB` large-file mode disabling heavy diagnostics while preserving fast editing), plus encoding detection/round-trip (`UTF-8`, `UTF-8 BOM`, `UTF-16 LE/BE`, `Windows-1252`).
- **Monaco Side-by-Side Git Diff Editor:** Expose Monaco’s already-bundled `createDiffEditor` inside `MainWindow.StudioGit.cs` so unstaged/staged changes open inline or side-by-side diffs cleanly.
- **Split Editor Panes & Breadcrumbs:** Side-by-side document groups + symbol breadcrumbs in the Anvil header.

---

## 4. Tier-1 Full-Loop Language Coverage Target (15+ Complete Languages)

| Language / Stack | Extensions | LSP Server | MIT/Open DAP Debugger | Build & Test Runner |
| --- | --- | --- | --- | --- |
| **C# / .NET** | `.cs`, `.csx`, `.csproj`, `.sln`, `.xaml` | `csharp-ls` / `omnisharp` | `netcoredbg` | `dotnet build`, `dotnet test --logger trx` |
| **TypeScript / JavaScript / Node** | `.ts`, `.tsx`, `.js`, `.jsx`, `.mjs`, `.cjs` | Monaco `tsWorker` / `typescript-language-server` | `js-debug` (MIT) | `npm/pnpm/bun`, `tsc`, `vitest`/`jest --json` |
| **Python** | `.py`, `.pyw`, `.pyi` | `basedpyright` / `ruff` | `debugpy` | `python`, `pytest --junitxml` |
| **Rust** | `.rs`, `Cargo.toml` | `rust-analyzer` | `lldb-dap` / `codelldb` | `cargo build/run`, `cargo test --format json` |
| **Go** | `.go`, `go.mod` | `gopls` | `dlv dap` (Delve) | `go build/run`, `go test -json` |
| **C / C++** | `.c`, `.h`, `.cpp`, `.cc`, `.hpp`, `CMakeLists.txt` | `clangd` | `lldb-dap` / `gdb -i=dap` | `cmake --build` / `clang` / `gcc` + `ctest` |
| **Java** | `.java`, `.gradle`, `pom.xml` | `eclipse.jdt.ls` | `java-debug` | `mvn` / `gradle` + JUnit XML |
| **Dart / Flutter** | `.dart`, `pubspec.yaml` | `dart language-server` | `dart debug_adapter` | `dart run` / `flutter test --machine` |
| **Kotlin** | `.kt`, `.kts` | `kotlin-language-server` | `kotlin-debug-adapter` | `gradle test` (JUnit XML) |
| **Swift** | `.swift`, `Package.swift` | `sourcekit-lsp` | `lldb-dap` | `swift build/test` |
| **PowerShell** | `.ps1`, `.psm1`, `.psd1` | `PowerShellEditorServices` | `PowerShellEditorServices` DAP | `pwsh` + `Pester` JSON/NUnit |
| **Web / Data / Config** | `.html`, `.css`, `.scss`, `.less`, `.json`, `.xml`, `.yaml`, `.toml`, `.sql`, `.graphql` | Monaco workers + `eclipse.lemminx` + `yaml-ls` + `taplo` | Browser/Node preview + SQL runner | `StudioPreviewServer` + linters |
| **PHP / Ruby / Lua / Bash** | `.php`, `.rb`, `.lua`, `.sh` | `phpactor`/`intelephense-cli`, `solargraph`/`ruby-lsp`, `lua-language-server`, `bash-language-server` | `xdebug`/`rdbg`/`local-lua-debugger`/`bashdb` | `phpunit`, `rspec`, `busted`, `bats` |
| **Tier-2 (`80+` Bundled + `100+` `.vsix` Languages)** | `Dockerfile`, `Makefile`, `Perl`, `R`, `Julia`, `Zig`, `Elixir`, `Scala`, `Haskell`, etc. | On-demand Language Pack or TextMate grammar | ConPTY CLI / Runbook | ConPTY CLI / Runbook |

---

## 5. Sprint Breakdown Mapped to Existing Phases (`WD-ANVIL-3130`–`3.16.0`)

All 4 Anvil IDE sprints reuse the repository’s existing **Phase 5**, **Phase 11**, **Phase 13**, **Phase 14**, and **Phase 19** definitions in [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md) after the 168-Format Folio sequence (`3.9.0`–`3.12.0`). *(They can also be pulled ahead if Hexadigitall prioritizes Anvil IDE ahead of Folio `3.11.0`/`3.12.0`.)*

### Sprint `3.13.0` (`WD-ANVIL-3130` · Phases 5 & 14) — **DELIVERED & VERIFIED** (`3.13.0.0`, `d919572c...`)
- Lifted `StudioText` `256 KB` cap to `16 MiB` (with virtualized `>= 2 MiB` Monaco fast path & 5 encodings `UTF-8`/`UTF-8 BOM`/`UTF-16 LE`/`UTF-16 BE`/`Windows-1252`, NUL binary reject, extensionless dev files).
- Mapped all **80** bundled `Assets/Monaco/vs/basic-languages/` grammars inside `StudioCodeLanguage.cs` (`.sln` -> `plaintext`) and added `StudioOutlineParser` + `StudioGit.GetHeadContentAsync`.
- Wired Monaco **Git Side-by-Side Diff Editor** (`#diff-editor`), **Split Editor** (`#split-editor`), **Symbol Outline**, clickable **Problems Panel**, Command Palette shortcuts (`Ctrl+G`, `Shift+Alt+F`, `F12`, `F2`), pure-.NET **`LspClientHost`** (JSON-RPC 2.0 stdio, 14 Language Pack specs + `MAKAW_LSP_QA_SERVER`, `FileExclusionFilter` enforcement, zero-orphan teardown), and Shell Ecosystem Language Packs tab (`EcoLangPackList`).
- **Verification Gate Passed:** Host `Anvil3130Host` **10/10 PASS**; installed real-file UIA `probe-anvil-3130.ps1` **7/7 PASS** (`2.25 MiB` file + UTF-16 LE BOM, C# Outline, live stdio `MockLspServer` diagnostics & Format Document, Split + `Ctrl+G`, Monaco Git Diff, Shell Language Packs, `0` orphans, visual shots clean); **20/20 regressions PASS** (`reg-3130-summary.json`); 10-cycle perf (`-r3` confirmation: `1625 ms` median, **`1859 ms` P95 `< 2000 ms`**, `159.85 MB` RSS, `10/10` zero exits, SQLite `"ok"`).

*(Note: Per Hexadigitall direction, **Folio Docs Pro** [`WD-DOCS-PRO-3140`..`3150`, targets `3.14.0`–`3.15.0`] runs next before Anvil IDE Sprints 2–4 [`WD-ANVIL-3140`..`3160`, targets `3.16.0`–`3.18.0`].)*

### Sprint `3.16.0` (`WD-ANVIL-3140` · Phases 5, 11 & 14) — Project Manifests, Build Tasks & Structured Test Explorer
- Implement **`ProjectTaskEngine`** auto-detecting `.sln`/`.csproj`, `package.json`, `pyproject.toml`, `Cargo.toml`, `go.mod`, `pom.xml`/`gradle`, `pubspec.yaml`, `CMakeLists.txt`, plus `.makaw/tasks.json` and `.vscode/tasks.json`.
- Upgrade `F5` (`TerminalRunFile`) from 5 scripts to build/run project targets with **Compiler Problem Matchers** streaming clickable diagnostics into the **Problems Panel**.
- Build **Anvil Test Explorer** (`StudioTestPanel`) parsing `trx`, `junitxml`, `cargo test --format json`, `go test -json`, `jest/vitest --json`, and `flutter test --machine` with Run/Re-run Failed/Jump-to-Source actions.
- **Verification Gate:** Host `AnvilTasksTestHost` + UIA Test Explorer & build matcher probe (`probe-anvil-3140.ps1`) + regressions + perf/lifecycle.

### Sprint `3.17.0` (`WD-ANVIL-3150` · Phases 5 & 14) — Universal DAP Debugger & `.vscode/launch.json`
- Implement pure-.NET **`DapClientHost`** (stdio/TCP JSON-RPC) + `.vscode/launch.json` parser/generator.
- Add Monaco gutter breakpoints (`F9`), conditional/hit-count breakpoints, logpoints, current-line execution decoration, and hover expression evaluation.
- Add WinUI 3 **Debug Dock** (`Call Stack`, `Variables` Locals/Globals, `Watch`, `Debug Console` REPL, `F5`/`F10`/`F11`/`Shift+F11`/`Shift+F5`).
- Qualify open-source adapters (`netcoredbg`, `debugpy`, `js-debug`, `lldb-dap`, `dlv dap`, `dart debug_adapter`, `java-debug`).
- **Verification Gate:** Host `AnvilDapHost` + live stepping breakpoint UIA probe (`probe-anvil-3150.ps1`, at least Python `debugpy` + .NET `netcoredbg` or Node `js-debug`) + regressions + perf (`0` orphan debug processes).

### Sprint `3.18.0` (`WD-ANVIL-3160` · Phases 11, 13, 14 & 19) — Declarative `.vsix` (Open VSX), Importers, Remote WSL/SSH LSP & WASM Plugins
- Build **`ExtensionRegistry.cs`** + **Anvil Extensions Browser** supporting **Open VSX** & local `.vsix` extraction (TextMate grammars via `vscode-textmate` + `oniguruma.wasm` in Monaco, color themes, file icons, snippets, language-configuration) using `ZipArchiveService` traversal/hash verification.
- Add **Sublime (`.sublime-package`), JetBrains (`.icls` / keymap `.xml`), and Xcode (`.dvtcolortheme`)** asset importers.
- Wire **Remote WSL / SSH stdio tunneling** for `LspClientHost` and `DapClientHost` over saved Shell Ecosystem SSH hosts (`Ctrl+Shift+R` / WSL distros) — unlocking full remote IntelliSense & debugging.
- Add capability-gated **WASM Plugin Host** (sandboxed formatters/linters/panels) and optional opt-in Node extension worker toggle (strictly off by default).
- **Verification Gate:** Host `AnvilExtHost` (Zip-Slip/hash/grammar/importer/tunnel arg validation + capability sandbox tests) + UIA `.vsix` install/theme/grammar & extension test (`probe-anvil-3160.ps1`) + full regressions + 10-cycle perf/lifecycle (`ColdStartP95Ms < 2000`, `IdleWorkingSet10sMb < 400`, SQLite `"ok"`).

---

## 6. Android Gap Handoff (Hexadigitall · `AN-PARITY-*`)

To maintain cross-platform architectural parity in [CROSS_PLATFORM_PARITY_AUDIT.md](CROSS_PLATFORM_PARITY_AUDIT.md), 4 matching items are registered for **Hexadigitall Android**:

1. **`AN-PARITY-LSP` (Phase 5 / 14):** Remove small editor file-size assumptions, add Diff view, Problems list, Symbol outline, and stdio/local/SSH LSP client bridge (`dart`, `python`, `clangd`, `tsserver` on Termux/chroot/remote SSH) inside `makaw_ide_workspace.dart`.
2. **`AN-PARITY-TASKS` (Phase 5 / 14):** Parse `.vscode/tasks.json` + project manifests (`pubspec.yaml`, `package.json`, `pyproject.toml`, `Cargo.toml`) into structured Run/Build actions & Test Pass/Fail drawer.
3. **`AN-PARITY-DAP` (Phase 5 / 14):** Add lightweight DAP debugging (`debugpy`, `dlv dap`, remote SSH `netcoredbg`/`lldb-dap`) with breakpoint gutter, stack/variables sheet, and step controls.
4. **`AN-PARITY-VSIX` (Phase 14):** Declarative Open VSX `.vsix` + Sublime `.tmLanguage`/`.tmTheme` + JetBrains `.icls` importer for mobile editor themes, snippets, and TextMate grammars (never embedding Node/JVM).

---

## 7. Anvil Workbench & Terminal Ergonomics 2.0 — Comprehensive Gap Audit & Optimization Strategy

*(Added December 21 after real-world IDE everyday-use audit alongside `Makaw 3.12.5` delivery.)*

### 7.1 Delivered Immediately in `Makaw 3.12.5`
- **Fixed `xterm.js` + `ConPtySession` Everyday CLI Usability (`Assets/Terminal/terminal.js`, `terminal.html`, `MainWindow.Terminal.cs`):**
  - Eliminated the hidden `display: none` initialization trap that locked `xterm` at 24 rows inside shorter containers; deferred `term.open` until visible with multi-pass `FitAddon` + `ResizeObserver` + font-load fitting.
  - Added stick-to-bottom auto-scroll on output writes and keystrokes so running long commands (`ls`, `Get-ChildItem`, build logs) always keeps the active `PS >` prompt in view, plus direct click-to-focus, `Ctrl+C` smart copy-vs-SIGINT, `Ctrl+V` clipboard paste, and bottom-scroll sync in plain `Text View`.
  - Compacted shell chrome (widened `TerminalShellCombo` to `136 px` so `"PowerShell"` never truncates to `"PowerShe"`, combined status/path row, raised default height to `340 px`, draggable `140 px` up to `82%` height).
- **Full Dockable IDE Panes (`MainWindow.xaml`, `MainWindow.Studio.cs`, `MainWindow.Terminal.cs`):**
  - All 3 Studio panes (**Workspace Explorer**, **Git / Live Preview**, **Terminal Dock**) use tactile visual splitters with native resize cursors (`SizeWestEast` / `SizeNorthSouth`), pointer hover/drag accent highlights, double-click width/height reset, and generous drag bounds (`160..640 px` Explorer, `240..760 px` Git/Preview, `260..780 px` side Terminal, `140 px..82%` bottom Terminal).
  - Workspace repositions **Left ↔ Right** and collapses/closes cleanly (`Ctrl+B` / `✕`); Terminal repositions **Bottom → Right → Left → Bottom** without disconnecting ConPTY or reloading WebView2, alongside **Maximize (`Ctrl+Shift+M`)** and **Hide (`✕` / `Ctrl+\``)**; Git Drawer has explicit close (`✕`).
  - Layout state persists across restarts in `%PROFILE%\anvil-layout.json`.
  - Added Explorer **Multi-Select (`Extended` ↔ `Multiple` toggle, `Ctrl+A`, `Esc`) + Batch Recycle-Bin Delete (`Del`)** in `MainWindow.FileSelection.cs` + `PromptDeleteStudioItemAsync`.

### 7.2 Remaining High-Value IDE Workbench Gaps (Target: `3.13.0`–`3.16.0`)

| Area | Current Gap Today | Optimization / Engineering Strategy | Target Sprint |
| --- | --- | --- | --- |
| **Explorer Tree & File CRUD** | Flat single-folder listing (`StudioProjectList`); no inline nested tree expand/collapse, no Duplicate, Cut/Copy/Paste, or drag-drop move | Hierarchical virtualized **TreeView** with lazy directory expansion, file-type icons, inline rename, `Copy/Cut/Paste/Duplicate` (`FileOperations`), and `FileSystemWatcher` debounced auto-refresh (`FileExclusionFilter`-guarded) | `3.13.0` (`WD-ANVIL-3130`) |
| **Quick Open (`Ctrl+P`) & Breadcrumbs** | `Ctrl+P` opens global cross-app Command Palette rather than project-scoped fuzzy file finder; no breadcrumb symbol/folder bar above editor | Scoped **Project Quick Open (`Ctrl+P`)** fuzzy-ranking relative workspace paths + clickable **Breadcrumb Bar** (`folder > subfolder > file.cs > Class.Method`) above Monaco | `3.13.0` (`WD-ANVIL-3130`) |
| **Editor Multi-Group Splits & Navigation** | Single Monaco WebView instance (`1` active file visible at a time); no Go-to-Line (`Ctrl+G`), no Markdown preview split, no Cursor Position clickable switcher | **2-Pane Side-by-Side Split Editor** (reusing two synced tabs or split container), **Monaco Diff Viewer**, `Ctrl+G` Go-to-Line/Symbol (`@` / `:`), **Dirty-dot tab indicators**, and clickable encoding/EOL/indent status pills (`UTF-8`, `CRLF/LF`, `Spaces: 4`) | `3.13.0` (`WD-ANVIL-3130`) |
| **Bottom Dock Tabbed Panel & Overflow** | Bottom dock hosts Terminal only (`Problems` opens a side drawer; narrow Right Dock clips trailing header buttons) | Promote bottom/right dock into a **Multi-Tab Tool Panel (`Shell | Problems | Output | Test Explorer | Debug Console`)** with badge counters + horizontally scrollable compact header bar so Right-Docked `400 px` width never clips controls | `3.13.0`–`3.14.0` (`WD-ANVIL-3130`/`3140`) |
| **Terminal Power Features** | Single buffer search missing; no clickable file:line links (`src/App.cs:42:9`); no split panes inside a single Shell tab | Add `xterm-addon-search` (`Ctrl+Shift+F` find inside shell output), `xterm` link provider jumping directly to file:line in Monaco, and side-by-side ConPTY split panes | `3.13.0`–`3.14.0` |
| **IntelliSense, Tasks, Test & Debug** | 4 Monaco workers + regex brackets; `F5` limited to 5 script extensions; 0 DAP adapters; 0 Test Explorer UI | Full 4-Pillar rollout (`LspClientHost` -> `ProjectTaskEngine` -> `DapClientHost` -> Open VSX `.vsix` & WASM host) per Sections 3–5 above | `3.13.0`–`3.16.0` |
| **Android Mobile IDE Alignment** | Same flat explorer/no LSP/DAP gaps in `makaw_ide_workspace.dart` | Sync **`AN-PARITY-LSP` / `TASKS` / `DAP` / `VSIX`** + responsive bottom-sheet / collapsible pane layout on tablets in [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md) | Post-`1.0.32` (Hexadigitall) |

---

## 8. `Makaw 3.14.0` Workbench Space Overhaul, Standalone Shell, Agents & Continuum Architecture

- **Delivered in `Makaw 3.14.0` (`3.14.0.0`, `cecb138d...`):**
  - **Anvil Space-Maximization Overhaul (`MainWindow.xaml`, `MainWindow.Studio.cs`, `MainWindow.Terminal.cs`):** Fixed the ~170 px empty sidebar header trap, collapsed the 2-row explorer toolbar into one `26 px` Fluent icon bar, compacted right-side editor buttons to `26×26` icon controls, moved the `28 px` mid-window `StudioMessage` strip into `StatusStudioStrip`, collapsed 4 stacked Terminal header bars into one `30 px` row (`TerminalShellCombo` widened to `112 px` so `PowerShell` never truncates; `StudioExLeftCol` set to `264 px` so `Files | Search | Outline | Problems` never clips), and hid `TerminalCommandRow` when `xterm.js` is active (restoring cleanly in `Text View`).
  - **Standalone Full-Canvas Terminal (`Shell` Outside Code Studio):** Added `OpenStandaloneShell` reachable from Perch Left Nav Rail (`ShellNavigation`), `ToolSwitcherFlyout` (`ToolSwitchShell`), Perch Home (`HomeOpenShell`), Command Palette (`Shell: Open Standalone Terminal`), and `Ctrl+\`` outside Anvil. Runs full-canvas (`TerminalH=735` verified in `probe-standalone-shell-3140.ps1`), shows `Shell` in `ToolSwitcherPill`, hides IDE-only menus while keeping `Shell` + `Open Code Studio`, and transitions cleanly back to the origin system or into Anvil (`Ctrl+5`). Also hardened `Assets/Monaco/editor.js` + `MainWindow.StudioMonaco.cs` against non-fatal `ResizeObserver loop` notifications and fixed WinUI `TextBox` `\r` line/column counting in `UpdateStudioEditorState()`.
- **Queued Agents & Cross-Device Continuity Extensions ([CONTINUUM_AND_AGENTS_ARCHITECTURE.md](CONTINUUM_AND_AGENTS_ARCHITECTURE.md)):**
  - **`WD-SHELL-AGENTS` / `AN-PARITY-SHELL-AGENTS`:** Silent DPAPI env injection into `ConPtySession`, `agy` (Antigravity CLI) / `gh copilot` / `aider` / `ollama` / `llama-server` + OAuth-aware Doctor, 1-click Agent Tab profiles, Job-Object local `.gguf` server launcher, and `xterm.js` alternate-screen TUI scrolling.
  - **`WD-ANVIL-AGENTS` / `AN-PARITY-ANVIL-AGENTS`:** Monaco ghost-text (`@github/copilot-language-server` + Gemini/Antigravity/Local FIM), pure-.NET **ACP** + **MCP** stdio/HTTP clients, collapsible `Agent` dock + `Ctrl+I` inline diff editing over `#diff-editor`, and `FileExclusionFilter` cloud secret gating.
  - **`WD-CONTINUUM-SYNC` / `AN-CONTINUUM-SYNC`:** TLS 1.3 + Pinned Ed25519 `makaw-pair://v2`, **`PtySessionBroker`** (live detach/reattach of running Windows Shell sessions from Android), Anvil Remote Workspace + dirty-tab handoff, E2EE `makaw.db` op-log across all 5 systems, BYO Cloud Vault (`OneDrive`/`Google Drive`/`WebDAV`/`S3` + Git WIP patch sync), and off-LAN WebRTC/Relay tunnel.
