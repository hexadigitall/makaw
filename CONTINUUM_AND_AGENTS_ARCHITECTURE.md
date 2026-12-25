# Makaw Continuum 2.0, Shell CLI Agents & Anvil Coding Agents Architecture

**Checkpoint:** December 22, 2026  
**Workspace Root:** `D:\projects\makaw`  
**Scope:** Windows Desktop (`WinUI 3`) + Android (`Flutter` / Hexadigitall Parity) + shared contracts (`Perch`, `Compass`, `Lounge → Echo / Cinema`, `Folio → Docs Pro / Sheets / Slides / TeX / PDF / Shelf / Jot`, `Anvil → Shell`, `Iris`)  
**Related Specs:** [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md) · [CROSS_PLATFORM_PARITY_AUDIT.md](CROSS_PLATFORM_PARITY_AUDIT.md) · [ANVIL_IDE_ARCHITECTURE.md](ANVIL_IDE_ARCHITECTURE.md) · [FOLIO_DOCS_PRO_ARCHITECTURE.md](FOLIO_DOCS_PRO_ARCHITECTURE.md) · [SPRINT_TRACKER.md](SPRINT_TRACKER.md)

---

## 1. Executive Summary & Honest Baseline

Makaw already ships native foundations across three strategic capabilities, yet key seams keep them from delivering seamless everyday agent workflows and cross-device continuation:

| Workstream | Current Ground Truth in Codebase | Critical Missing Seams |
| --- | --- | --- |
| **Track A · Shell CLI Agents & Local Models (`Shell`)** | Windows ConPTY + `xterm.js` ([ConPtySession.cs](desktop/windows/Makaw.Desktop/Platform/ConPtySession.cs), [terminal.js](desktop/windows/Makaw.Desktop/Assets/Terminal/terminal.js)); 21 detected tools + DPAPI AI vault + `.gguf` registry ([TerminalEcosystem.cs](desktop/windows/Makaw.Desktop/Platform/TerminalEcosystem.cs)). Standalone Full-Canvas Shell shipped in `3.14.0`. | DPAPI keys are **not injected** into spawned `ConPtySession` child env; `agy` (Antigravity CLI), `ollama`, `llama-server`, `gh copilot`, `aider` & OAuth/device-login checks are missing; `.gguf` models are stored but not served via loopback OpenAI-compatible server; no 1-click Agent Tab profiles; `xterm.js` alternate-screen TUI scroll polish. |
| **Track B · Anvil IDE Coding Agents (`Anvil`)** | Pure-.NET JSON-RPC 2.0 stdio client ([LspClientHost.cs](desktop/windows/Makaw.Desktop/Platform/Ide/LspClientHost.cs)), Monaco `#diff-editor` (`MainWindow.StudioGit.cs`), `FileExclusionFilter`, DPAPI vault. | No Monaco `registerInlineCompletionsProvider` ghost text (`Copilot LSP` / Gemini / Antigravity / Local FIM); no **ACP** (Agent Client Protocol) or **MCP** (Model Context Protocol) native clients; no collapsible `Agent` sidebar or `Ctrl+I` inline diff edit flow. |
| **Track C · Makaw Continuum 2.0 & Unified Sync** | Android has `makaw-pair://` + `/v1/shell`, `/v1/fs/*`, `/v1/continuum` ([workstation_companion_service.dart](D:\tmp\makaw-android-131-integrated\lib\features\terminal\data\workstation_companion_service.dart), [continuum_sync_service.dart](D:\tmp\makaw-android-131-integrated\lib\features\terminal\data\continuum_sync_service.dart)); Windows `3.7.0` has separate `/ping` + `/handoff` (`LanContinuumHost`). Docs Pro shares canonical OOXML (`WD-DOCS-PRO-3140`). Phase 19 `CN0`–`CN2` queued. | No unified TLS 1.3 + Ed25519 mutual pairing (`makaw-pair://v2`); no **PtySessionBroker** for live detach/reattach of running `opencode`/`agy`/`claude` sessions across devices; no Anvil remote dirty-tab/cursor/LSP mount; no Docs Pro `makaw-state.xml` cursor continuity; no E2EE `makaw.db` op-log sync (`CN1`) or BYO Cloud / off-LAN WebRTC tunnel (`CN2`). |

All three tracks strictly preserve Makaw’s core guarantees:
- **Zero Electron / Zero Node UI Host Bloat:** Pure-.NET WinUI 3 on Windows and Flutter/Dart on Android; `< 2000 ms` cold-start P95 and `< 400 MB` idle RSS remain mandatory.
- **Privacy & Fail-Closed Guardrails:** `FileExclusionFilter` (`.env`, `.pem`, `.key`, `*password*.csv`, OS metadata), Private Vault (`VR1`), and InPrivate state never leak into cloud agent contexts, remote directory listings, or unencrypted telemetry.
- **Cross-Platform Symmetry:** Every capability carries matched Windows (`WD-*`) and Android (`AN-*`) contracts mapped cleanly into Phases **5, 11, 13, 14, 15, and 19** of [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md).

---

## 2. Track A — First-Class CLI Agents & Local Models in Shell (`WD-SHELL-AGENTS` / `AN-PARITY-SHELL-AGENTS`)

**Owning Phases:** Phase 11 & Phase 13 (`Shell 2.0` + `N14` Local Model Ecosystem)

### A.1 Windows Implementation Contract (`Makaw.Desktop`)

1. **Silent DPAPI Key Injection & Truecolor TUI Environment ([ConPtySession.cs](desktop/windows/Makaw.Desktop/Platform/ConPtySession.cs)):**
   - Extend `ConPtySession.Start(..., IReadOnlyDictionary<string, string>? extraEnvironment = null)` and `MakeEnvironment(scratch, extraEnvironment)`.
   - Populate `extraEnvironment` from unlocked DPAPI vault entries (`ANTHROPIC_API_KEY`, `OPENCODE_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, `GOOGLE_API_KEY`, plus active local model `OPENAI_BASE_URL` / `OLLAMA_HOST` when a local server is running) **exclusively in child process environment memory**—never echoed to stdout, transcripts, or PowerShell `PSReadLine` history.
   - Inject standard truecolor & Unicode capability vars into PTY child environments: `TERM=xterm-256color`, `COLORTERM=truecolor`, `FORCE_COLOR=1`, `TERM_PROGRAM=MakawShell`.
2. **Expanded AI CLI & Local Runtime Catalog + OAuth-Aware Doctor ([TerminalEcosystem.cs](desktop/windows/Makaw.Desktop/Platform/TerminalEcosystem.cs)):**
   - Expand `ToolCatalog` and `AiProviders` cleanly with:
     - `agy` — **Antigravity CLI** (`GOOGLE_API_KEY` / OAuth browser session)
     - `copilot` — **GitHub Copilot CLI** (`gh copilot` extension detection + GitHub CLI auth status)
     - `aider` — **Aider** (`OPENAI_API_KEY` / `ANTHROPIC_API_KEY` / local endpoint)
     - `ollama` — **Ollama CLI / Daemon** (`OLLAMA_HOST`)
     - `llama-server` — **llama.cpp OpenAI-Compatible Server**
     - `lms` — **LM Studio CLI**
   - Upgrade `AiDoctorResult` & `RunAiDoctorAsync` with an `AuthMode` classification (`OAuthOrKey`, `ApiKey`, `LocalRuntime`) so browser/device-authenticated CLIs (`agy`, `claude`, `gemini`, `gh copilot`) report **"Installed · ready via account sign-in or saved key"** rather than falsely appearing broken when API keys are blank, alongside 1-click **Sign In in Shell** and **Copy Install Command** buttons.
3. **One-Click Agent Tab Profiles (Docked & Standalone Shell):**
   - Add an **Agents** menu item / profile picker alongside `PowerShell | CMD | Git Bash` in `TerminalShellCombo` / `TerminalNew` flyout so users launch dedicated Agent tabs (`Antigravity (agy)`, `Claude Code (claude)`, `OpenCode (opencode)`, `Gemini CLI (gemini)`, `Codex (codex)`, `Local Model Chat`) in one click directly in the active Anvil project directory (or user-selected working folder in Standalone `Shell`).
4. **Live Local `.gguf` Model Server Launcher (`LocalModelServerHost`):**
   - Wire Makaw’s existing SHA-256 verified `.gguf` `ModelRegistryDocument` entries to a Job-Object-bound background process manager supporting **`llama-server`** (`--host 127.0.0.1 --port <free> --model <managedPath> -ngl auto`) and **`ollama serve`**.
   - Guarantees: loopback bind only (`127.0.0.1`), zero orphans via Win32 Job Object (`KILL_ON_JOB_CLOSE`), live status/port pill in Shell & Ecosystem Hub, and automatic `OPENAI_BASE_URL=http://127.0.0.1:<port>/v1` injection into newly launched Shell tabs (`opencode`, `codex`, `aider`, and Anvil agents run offline seamlessly).
5. **`xterm.js` Alternate-Screen TUI Polish ([terminal.js](desktop/windows/Makaw.Desktop/Assets/Terminal/terminal.js)):**
   - Guard `scrollToBottom()` via `term.buffer.active.type === 'normal'` so alternate-screen TUIs (`opencode`, `agy`, `claude`, `vim`, `htop`) handle internal scrolling without fighting viewport snaps.
   - Add explicit bracketed-paste sanitization for multi-line prompts (`\x1b[200~...\x1b[201~`) and a clickable `file:line:col` regex link provider that opens the referenced workspace file directly inside Anvil Monaco.

### A.2 Android Parity Counterpart (`AN-PARITY-SHELL-AGENTS`)
- Mirror expanded tool/OAuth detection (`agy`, `claude`, `opencode`, `gemini`, `codex`, `ollama`) in `ai_tool_vault_service.dart` / `shell_discovery.dart`, 1-click Agent Tab presets in `terminal_page.dart` (`local makaw-sh` + **Remote Workstation Companion SSH/WebSocket Shell**), silent vault env injection for Termux/local shells and paired remote runs, and local/remote Ollama endpoint binding inside Android’s existing GGUF Model Registry.

---

## 3. Track B — VS Code–Grade Coding Agents Inside Anvil (`WD-ANVIL-AGENTS` / `AN-PARITY-ANVIL-AGENTS`)

**Owning Phases:** Phase 5, Phase 11 & Phase 14 (pairs directly with [ANVIL_IDE_ARCHITECTURE.md](ANVIL_IDE_ARCHITECTURE.md) `WD-ANVIL-3140`..`3160`)

Modern native IDEs (**Zed, JetBrains, Neovim, VS Code**) integrate coding agents through open, headless protocols rather than embedding Electron’s renderer. Anvil adopts **four clean native host pillars**:

### B.1 Four Host Pillars in `Platform/Ide/` & `MainWindow.StudioAgents.cs`

1. **Inline Ghost-Text Completions (`AnvilInlineCompletionHost.cs` + `Assets/Monaco/`):**
   - Register Monaco’s native `monaco.languages.registerInlineCompletionsProvider('*', ...)` with debounced cursor prefix/suffix context (`250 ms` idle threshold + immediate `CancellationTokenSource` cancel on next keystroke), accepting via `Tab`, word-accepting via `Ctrl+→`, and dismissing via `Esc`.
   - **Pluggable Ghost-Text Backends:**
     - **GitHub Copilot:** Spawn official **`@github/copilot-language-server`** over JSON-RPC stdio (reusing [LspClientHost.cs](desktop/windows/Makaw.Desktop/Platform/Ide/LspClientHost.cs) `Content-Length` stdio framing) with native GitHub Device-Flow OAuth (`github.com/login/device`) stored in DPAPI.
     - **Gemini / Antigravity / Claude / OpenAI / Local FIM:** Pure-.NET `HttpClient` Fill-in-the-Middle requests against Google Gemini, Anthropic, OpenAI-compatible endpoints, or local `http://127.0.0.1:<port>/v1` `llama-server`/Ollama.
2. **ACP Client (`AcpClientHost.cs` — Agent Client Protocol over JSON-RPC stdio):**
   - Implements the open **Agent Client Protocol (ACP)** used across `opencode`, `agy` (Antigravity), `claude`, `gemini`, and `codex` adapters.
   - Gives Anvil structured multi-turn conversations, streaming thought/progress updates, explicit **Tool Permission Prompts** (`Approve Read`, `Approve Edit`, `Approve Shell Command`), and structured workspace diffs inside native WinUI 3—zero fragile PTY regex scraping.
3. **MCP Client (`McpClientHost.cs` — Model Context Protocol, stdio & Streamable HTTP/SSE):**
   - Reads standard project/user `.mcp.json` and `.vscode/mcp.json` tool definitions (with explicit user trust confirmation per workspace before spawning stdio MCP servers).
   - Exposes external MCP tools (GitHub issues/PRs, database inspection, docs lookup, project build/test servers) uniformly to Anvil’s embedded Agent Sidebar and Inline Edit workflows.
4. **Collapsible `Agent` Dock + `Ctrl+I` Inline Edit (Reusing Monaco Diff `#diff-editor`):**
   - Add an **`Agent`** toggle alongside `Files | Search | Outline | Problems` in Anvil’s compact sidebar/dock switcher plus a **`Ctrl+I`** inline prompt widget over the active Monaco selection.
   - **Structured Context Pills:** `@file`, `@selection`, `@problems` (live diagnostics from `LspClientHost` & build matchers), `@gitdiff` (`StudioGit.GetHeadContentAsync`), and `@terminal` (bounded last output tail).
   - **Zero Blind Overwrites:** Every proposed multi-file or inline edit renders in Anvil’s existing **Monaco Side-by-Side Diff (`#diff-editor`)** with per-file / per-hunk **Accept / Reject** and dirty-buffer rollback protection.

### B.2 Security & Privacy Boundary (Mandatory)
- Every context collector (`@file`, `@search`, ACP workspace read tools, FIM prefix/suffix) MUST enforce **`FileExclusionFilter` + project-root canonical path containment**. Any `.env`, `.pem`, `.key`, `*password*.csv`, or file outside the open workspace is fail-closed before leaving the process.
- Users can toggle **100% Local Offline Agent Mode** (routes completions, `Ctrl+I`, and ACP chat exclusively to local Ollama/`llama-server` `.gguf` models—zero external packets).

### B.3 Android Parity Counterpart (`AN-PARITY-ANVIL-AGENTS`)
- Add **Mobile Anvil AI Assistant** sheet (`Ctrl+I` / Sparkle action + `@file` / `@selection` / `@problems` / `@gitdiff` pills) backed by Gemini/OpenAI/Anthropic/local-GGUF HTTP + **Remote Continuum Proxy** (delegating MCP tools and heavy ACP turns to a paired Windows `Anvil` workstation when connected) with unified diff preview cards in `makaw_ide_workspace.dart`.

---

## 4. Track C — Makaw Continuum 2.0 & Unified Cross-Device Sync Fabric (`WD-CONTINUUM-SYNC` / `AN-CONTINUUM-SYNC`)

**Owning Phase:** Phase 19 (`CN0`–`CN2` Upgrade across Windows Desktop, Android, and future Linux/macOS)

Continuing work seamlessly between Windows and Android requires separating **four fundamentally different workloads** rather than forcing everything through plain file copies:

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                 MAKAW CONTINUUM 2.0 & SYNC FABRIC (4 WORKLOADS)              │
├──────────────────┬──────────────────┬──────────────────┬─────────────────────┤
│ 1. Live Compute  │ 2. Code Repos    │ 3. Folio Docs &  │ 4. App State & DB   │
│ (Shell + Anvil)  │ (Anvil + Git)    │ Binary Files     │ (All 5 Systems)     │
├──────────────────┼──────────────────┼──────────────────┼─────────────────────┤
│ PtySessionBroker │ Git Commit/Patch │ Content-Addressed│ <5 KB HLC/CRDT      │
│ 256 KB VT Ring   │ + WIP Patch Sync │ Block Manifest   │ E2EE Op-Log Deltas  │
│ + Remote /v2/fs, │ (Never sync raw  │ + HLC Conflict   │ Synced into SQLite  │
│   /v2/lsp, /tabs │  .git/ objects!) │   Branching      │ makaw.db            │
├──────────────────┴──────────────────┴──────────────────┴─────────────────────┤
│   Transport 1: TLS 1.3 + Pinned Ed25519 LAN / Tailscale Direct (makaw-pair v2│
│   Transport 2: BYO Cloud Vault (OneDrive / Google Drive / WebDAV / S3 + E2EE)│
│   Transport 3: Off-LAN WebRTC / Lightweight E2EE Relay (Cellular -> Home PC) │
└──────────────────────────────────────────────────────────────────────────────┘
```

### C.1 Unified Security & Pairing Baseline (`makaw-pair://v2`)
Reconciles Android `WorkstationCompanionHost` (`/v1/*`) and Windows `LanContinuumHost` (`/ping`, `/handoff`) under **one shared `/v2/` protocol** (preserving temporary `/v1/` compatibility during migration):
1. **TLS 1.3 + Pinned Ed25519 Mutual Auth:** Replace plaintext HTTP + query bearer tokens with self-signed TLS 1.3 + SPKI/Ed25519 public-key pinning inside the `makaw-pair://v2?<host>&<port>&<fp>&<pairToken>` QR / deep-link URI.
2. **Paired Device Registry & Instant Revoke:** Track trusted devices (`DeviceId`, `DeviceName`, `OS`, `Ed25519PublicKey`, `LastSeenUtc`, `Scopes`) in encrypted local storage with 1-click revocation.
3. **Fail-Closed `FileExclusionFilter` & Vault Guard:** Remote `/v2/fs/*`, Continuum snapshots, and sync manifests strictly exclude `.env`, `.pem`, `.key`, `*password*.csv`, `VR1` Private Vault, and InPrivate sessions by default (DPAPI/Keystore secrets sync **only** under opt-in E2EE Vault Sync protected by a user passphrase / passkey).

### C.2 Stage 1 (`CN0-v2`) — Live Shell Attach, Remote Anvil & Instant Docs Pro Handoff
- **Targets:** `WD-PARITY-WORKSTATION` (`3.15.5` baseline) → `WD-CONTINUUM-SYNC` Stage 1 / Android `CN0-v2`
1. **Windows Shell ↔ Android Shell (`PtySessionBroker`):**
   - Decouple `ConPtySession` ownership from individual WinUI `TabView` items into a long-lived in-process **`PtySessionBroker`** keeping a bounded **`256 KB` VT scrollback ring buffer** and active `cwd` / foreground process metadata (`"agy · D:\projects\makaw"`).
   - Over authenticated WebSocket `/v2/shell?sessionId=<id>`, Android Shell lists live Windows Shell tabs, **attaches mid-session**, receives the exact VT state, and sends real-time keystrokes + `Resize` frames while Windows stays synced in lockstep (and vice-versa on reconnect—never killing long-running agents or builds).
2. **Windows Anvil ↔ Android Anvil (Remote Workspace & Dirty-State Mount):**
   - Expose `/v2/anvil/state` (open files, **unsaved dirty buffer text/hashes**, cursor `Ln:Col`, active Git branch, open LSP diagnostics summary), `/v2/fs/*`, `/v2/git/*`, and `/v2/lsp/forward` over the paired companion link.
   - Users can open Android Anvil directly against their live Windows workspace (**Remote Host Mode**—edits save safely to Windows PC with Windows IntelliSense/builds/agents) **OR** pull a snapshot + dirty WIP patch offline onto Android and push back cleanly later.
3. **Windows Docs Pro ↔ Android Docs Pro (`CN0-v2` + `customXml/makaw-state.xml`):**
   - Both platforms read/write the identical OOXML schema defined in [FOLIO_DOCS_PRO_ARCHITECTURE.md](FOLIO_DOCS_PRO_ARCHITECTURE.md) (`word/document.xml`, `word/styles.xml`, `word/media/*`, `<m:oMath>`, `word/footnotes.xml`, headers/footers).
   - Embed a tiny canonical custom OOXML state file (`customXml/makaw-state.xml`: `{ lastDevice, cursorAnchor, scrollRatio, zoom, pageSetupPreset, bibIds }`) inside `.docx` packages **plus** push instant `/v2/docs/handoff` events over Continuum so opening the document on Android/Windows restores **exact cursor, zoom, and page**.

### C.3 Stage 2 (`CN1`) — Zero-Knowledge E2EE State Sync Across All 5 Makaw Systems
- Client-side `XChaCha20-Poly1305` encrypted `< 5 KB` HLC/CRDT op-log stored in SQLite (`sync_oplog` table inside `makaw.db`) synced across Windows & Android:
  - **Perch (`Home`):** Live **"Continue from `<Device>`"** action cards (open active `.docx` page on Docs Pro, reattach live Shell tab, resume Cinema timestamp, reopen Compass tab group).
  - **Compass (`Browser`):** Tab groups (optional sync vs local tabs), Bookmarks, Speed Dial tiles, sanitized non-private History, and **Zero-Knowledge E2EE Password Vault** (explicit Argon2id/Passkey unlock, opt-in).
  - **Lounge (`Echo` & `Cinema`):** Playlists, smart-mix stats, `Echo Discover` subscriptions, `.lrc` timing offsets, Cinema watch progress, Series continuity & intro markers, and downloaded subtitle/lyric sidecar metadata.
  - **Folio:** Reading positions (PDF/EPUB/Docs), PDF sticky notes, EPUB chapter notes, JSON Todo lists, `.bib` citation libraries, and document presets.
  - **Anvil & Shell:** Project runbooks (`.makaw/runbooks.json`), saved SSH host definitions (non-secret metadata), `.mcp.json` templates, AI chat threads, and editor layout/keybindings preferences.

### C.4 Stage 3 (`CN2`) — Offline-First Multi-Transport File Sync, Conflict Merge & Off-LAN E2EE Tunnel
1. **BYO Cloud Vault (Zero Central Media Hosting Cost):**
   - Pluggable `IMakawCloudFileTransport` supporting **OneDrive**, **Google Drive**, **WebDAV (Nextcloud/OwnCloud)**, and **S3/R2-compatible buckets**, using chunked content-addressed manifests + optional client-side E2EE before upload.
   - **Anvil Code Exclusion Rule:** Code projects in Anvil sync via **Git fetch/push + lightweight Continuum WIP stash/patch handoff** rather than cloud folder replication, preventing `.git/` lock/pack corruption and `node_modules`/`bin`/`obj` sync storms.
2. **HLC + SHA-256 Conflict Resolution (Zero Silent Overwrite):**
   - Every synced document stores `(baseSha256, hlcTimestamp, deviceId)`.
   - Clean non-overlapping edits auto-advance; concurrent offline edits on Windows + Android preserve the remote version alongside as `Name (Conflict - <DeviceName>).docx` and display an instant **Compare & Merge** banner (**Monaco Diff** in Anvil; visual side-by-side paragraph compare in Docs Pro).
3. **Off-LAN Encrypted Tunnel (WebRTC DataChannel + Minimal Relay):**
   - Lightweight opt-in signaling + NAT traversal (ICE/TURN fallback or Tailscale subnet support) establishes a peer-to-peer **end-to-end encrypted DataChannel** between your Android phone on cellular 5G and your home Windows Makaw host, carrying `/v2/shell`, `/v2/anvil/*`, and `/v2/docs/*` with zero open router ports and zero plaintext relay visibility.

---

## 5. Verification Gates Across Tracks A, B & C

| Track | Required Host / Unit Proof | Required Installed Device / Desktop Proof |
| --- | --- | --- |
| **`WD-SHELL-AGENTS`** | Env-block unit tests proving DPAPI keys appear in child process env without leaking into transcript/log files; OAuth Doctor classification; local `.gguf` server start/stop w/ zero orphans. | Installed Windows UIA + real `ConPtySession` test running an AI CLI/local mock server with truecolor ANSI output, alternate-screen scroll, and clean zero-orphan exit. |
| **`WD-ANVIL-AGENTS`** | Mock ACP & MCP stdio server suite; `FileExclusionFilter` red-team blocking `.env`/`.pem`/`.key`; FIM cancellation on rapid typing; Monaco diff patch apply/reject. | Installed UIA end-to-end walkthrough triggering inline ghost text (`Tab` accept), `Ctrl+I` diff preview -> Accept -> disk save, and ACP/MCP tool approval dialog. |
| **`WD-CONTINUUM-SYNC` / `AN-CONTINUUM-SYNC`** | TLS/Ed25519 pinning & revoked-device reject (`401`); `PtySessionBroker` detach/reattach ring buffer byte fidelity; OOXML `makaw-state.xml` round-trip; HLC conflict branch creation (`no-clobber`). | Cross-device Windows ↔ Android live walkthrough (Wi-Fi + off-LAN): continue `agi`/`opencode` Shell tab mid-output, edit dirty file in Anvil remote mode, and resume Docs Pro `.docx` at exact cursor/page. |
