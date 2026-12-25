# Makaw Engineering Rules

**Project:** Makaw (Hybrid Browser, Creative Studio & Media Platform)  
**Owner:** Hexadigitall  
**Governing PRD:** Build-Ready PRD v1.0 (Nov 14, 2026)

---

## 1. Storage & Machine Constraints

- **Primary Disk:** Use the project drive for build caches, outputs and artifacts. On the reference Windows development machine this is `D:\`.
- **Package & Build Caches:** Keep `PUB_CACHE` and `GRADLE_USER_HOME` on the development drive (`D:\develop\pub_cache`, `D:\develop\.gradle` on the reference machine).
- **Terminal Execution:** When running `flutter test` or `flutter analyze`, use `--no-pub` where applicable to avoid redundant network re-fetching.
- **Generated files:** Never commit build outputs, logs, caches, IDE state, APKs or local tool configuration.

---

## 2. Architecture & Design Principles

### A. One App, Five Systems
Makaw consists strictly of five core systems. Never create or resurrect intermediate Hub launcher screens:
1. **Home**: Dashboard showing real **Continue** and **Recent** activity, global search, and quick actions.
2. **Browser**: Direct session restore / New Tab Page, Omnibox, tabs, native streaming AI assistant (`ai_chat_page.dart`), ad blocker.
3. **Media**: Single unified **Media Library** (Music | Video | Photos) with docked Mini-Player and full-screen players.
4. **Documents**: Universal **Document Reader** contract for PDF, EPUB, DOCX, TXT, and Spreadsheets.
5. **Studio**: Unified IDE workspace with Editor, native Terminal (PowerShell/CMD on Windows), and Git integration.

### B. Native Desktop Is Mandatory
- **Desktop Layout:** Sidebar + Main Content + Inspector (3 panes), resizable splitters, and top menu bar. Never stretch mobile cards to fill desktop space.
- **Keyboard-First:** Mandatory global shortcuts: `Ctrl+P` (Quick Open), `Ctrl+T` (New Tab), `Ctrl+W` (Close Tab), `Ctrl+\`` (Toggle Terminal), `Ctrl+S` (Save).
- **Mouse Complete:** Full mouse right-click context menus across files, tabs, and code editor.
- **Window State:** Window dimensions, position, and maximize state must persist across restarts.
- **Persistence:** Progress (video watch positions, reading pages, open tabs, active editor files) must be autosaved and resumed on next launch.
- **Single database:** Use the single unified `makaw.db` schema; do not duplicate databases.

### C. Clean Architecture
- `Presentation`: UI widgets and platform shells (Mobile / Desktop).
- `Application`: Use cases and business orchestrations.
- `Domain`: Pure entities and repository contracts (zero Flutter UI dependencies).
- `Data`: SQLite (`makaw.db`), indexer, tags, network adapters.

### D. Security & Privacy
- **File Exclusion:** Always route file scanning and recent history through `FileExclusionFilter` to exclude OS metadata (`desktop.ini`, `thumbs.db`, `.DS_Store`) and credentials (`*password*.csv`, `.env`, `.pem`, `.key`).
- **No secrets in source:** Never commit keys, tokens, keystores or credentials. Keep signing material in CI secrets or local ignored files.

---

## 3. Sprint & Task Tracking
- Track overall roadmap and work packages in [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md).
- Track active sprint status, Definition of Done, test verification, and device sign-offs in [SPRINT_TRACKER.md](SPRINT_TRACKER.md).
- When a task or sprint is finished, update both tracking documents immediately.
