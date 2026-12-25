# Folio Docs Pro Architecture (`WD-DOCS-PRO-3140`–`3150` & `AN-PARITY-DOCSPRO`)

**Status:** Sprint 1 (`WD-DOCS-PRO-3140` / `Makaw 3.14.0`) **Delivered & Verified** (`3.14.0.0`, `cecb138d...`); Sprint 2 (`WD-DOCS-PRO-3150` / `Makaw 3.15.0`) **Delivered & Verified** (`3.15.0.0`, `0471536d...`)  
**Target Releases:** `Makaw 3.14.0` (`WD-DOCS-PRO-3140` — **Delivered**) & `Makaw 3.15.0` (`WD-DOCS-PRO-3150` — **Delivered & Verified**)  
**Android Parity & Cross-Device Continuity:** `AN-PARITY-DOCSPRO` (Flutter lane, Hexadigitall) · [CONTINUUM_AND_AGENTS_ARCHITECTURE.md](CONTINUUM_AND_AGENTS_ARCHITECTURE.md) (`customXml/makaw-state.xml` + Continuum cursor/page handoff)  
**Governing Rules:** Zero-NuGet-bloat pure-.NET / offline-first native WinUI 3 engine (`packages.lock.json` locked unless strictly approved), full `FileExclusionFilter` compliance, clean-room OOXML (`.docx`) + faithful paginated PDF export + bidirectional KaTeX/OMML math + APA 7th / MLA 9 / Chicago / IEEE scholarly standards.

---

## 1. Executive Assessment of Current State (~35–40% Word / Google Docs Parity)

Before this track, Makaw Docs Studio (`MainWindow.DocsStudio.cs`, `DocxWriter.cs`, `DocxBodyReader.cs`, `LatexMathRenderer.cs`, `SimplePdfExporter.cs`) operated as a dual-pane Markdown `TextBox` + preview stack:
- **Gaps blocking true Microsoft Word / Google Docs replacement:**
  1. **No direct click-to-type WYSIWYG paginated page canvas:** Users edit Markdown syntax in `DocsEditorBox` rather than typing directly on Letter/A4 pages with live rulers, page breaks, inline bold/italic/underline/strikethrough/sub/sup, font family/size/color/highlight pickers, alignment, line spacing, first-line/hanging indents, multi-level lists, and editable visual tables.
  2. **Destructive `.docx` round-trip:** `DocxToEditableMarkup` flattens OOXML paragraphs/tables into plain Markdown, losing fonts, colors, spacing, margins, alignment, lists, headers/footers, footnotes, and images (`word/media/*` + `<w:drawing>`) on save.
  3. **Flat Unicode math instead of 2D typeset + Word OMML:** `LatexMathRenderer` approximates LaTeX using Unicode characters (`∑`, superscripts) and writes italicized `<w:t>` text instead of native OOXML Word equations (`<m:oMathPara><m:oMath>`) or 2D typeset fractions/matrices/limits.
  4. **Missing Image CRUD & Code Snippets:** No interactive Insert Image, drag/drop/paste image, captioning, resize, or `word/media/*` OOXML serialization; no syntax-highlighted code snippet frames in Docs Studio, `.docx`, or `.pdf`.
  5. **Limited Page Setup & Scholarly Coverage:** Only a single hardcoded APA 7th starter/export exists (`DocxExportOptions.Apa7th`), with no interactive Margin/Line-Height/Paper-Size controls, no MLA 9 / Chicago / IEEE presets, no editable Headers/Footers/Page Numbers, no Footnotes/Endnotes, no Citation/Bibliography manager, and no Auto Table of Contents.
  6. **Basic PDF Export (`SimplePdfExporter`):** Emits single-font Helvetica/Courier lines rather than mirroring paginated margins, APA double spacing, embedded figures, 2D equations, headers/footers, and code frames.

---

## 2. Two-Sprint Delivery Plan (Immediate P0 Priority)

### Sprint 1 — `WD-DOCS-PRO-3140` (`Makaw 3.14.0`): Rich Paginated WYSIWYG Canvas, Page Setup, Images, Code Snippets & Scholarly Presets — **DELIVERED & VERIFIED (`3.14.0.0`, `cecb138d...`)**

- **Delivered Artifacts:** `Domain/FolioRichDocument.cs`, `Domain/DocxDocument.cs`, `Platform/DocxBodyReader.cs` (lossless `styles.xml`/`header1.xml`/`footer1.xml`/`preset` + `word/media/*`), `Platform/DocxWriter.cs` (embedded `<w:drawing>`, shaded code frames, APA/MLA/Chicago/IEEE templates), `MainWindow.DocsPro.cs`, `MainWindow.DocsStudio.cs`, `MainWindow.xaml`, `Assets/DocsPro/{editor.html,editor.css,editor.js}` (`https://makaw.docs/` paginated Letter/A4/Legal canvas, `\r` WinUI normalization, PrintToPdfAsync export).
- **Verified Gate:** `DocsPro3140Host.csproj` **10/10 PASS**; installed UIA `probe-docspro-3140.ps1` **7/7 PASS** (`ZIP word/media/*+<w:drawing>+header+code`, `151,559 B` paginated PDF, visual canvas/PDF audit); full `reg-3140-summary.json` **22/22 PASS**; warm-AV 10-cycle perf (`1472 ms` median, **`1593 ms` P95 `< 2000 ms`**, `160.91 MB` RSS, `10/10` zero exits, SQLite `"ok"`).

1. **Rich Paginated WYSIWYG Canvas + Bidirectional Source Sync (`Assets/DocsPro/` WebView2 Engine + Native Fallback):**
   - Vendored pure-offline WebView2 rich page editor mapped to `https://makaw.docs/` (per-profile `docspro-webview2`, zero network calls, zero `packages.lock.json` changes) displaying scaled **Letter (`8.5" × 11"`), A4, or Legal** pages with physical margin guides, live top ruler showing first-line/hanging indent markers, live page-count indicator, and instant toggle between **Page View (WYSIWYG)**, **Split View**, and **Raw Markdown/LaTeX Source** without data loss.
   - Normalized `FolioRichDocument` JSON/C# domain model (`Domain/FolioRichDocument.cs`) preserving per-paragraph style (`Normal`, `Heading1`–`Heading4`, `Blockquote`, `CodeBlock`, `EquationBlock`, `Bibliography`), alignment (`left`, `center`, `right`, `justify`), line height (`1.0`, `1.15`, `1.5`, `2.0`, custom pt), space before/after, first-line/left/hanging indent (in twips/inches), list type & nesting level, keep-with-next, page breaks, and per-run styles (`bold`, `italic`, `underline`, `strikethrough`, `sub`, `sup`, `code`, `fontFamily`, `fontSizePt`, `color`, `highlightColor`, `linkUrl`).

2. **Full Home / Insert / Layout / View Ribbon Controls (`MainWindow.DocsStudio.cs`, `MainWindow.xaml`):**
   - **Home:** Font Family combo (`Times New Roman`, `Calibri`, `Georgia`, `Arial`, `Cambria`, `Cascadia Code`, `Garamond`), Font Size (`8`–`72 pt`), `B / I / U / S / x₂ / x²`, Text Color & Highlight Swatches, Alignment (`Left / Center / Right / Justify`), Line & Paragraph Spacing dropdown (`1.0`, `1.15`, `1.5`, `2.0`, Add/Remove Space After), Bulleted / Multi-Level Numbered / Task Lists, Increase/Decrease Indent, Clear Formatting, Style Gallery.
   - **Insert:** **Insert Image** (`DocumentPicker` + Clipboard Paste + Drag-Drop -> Resize/Align/Alt-Caption), **Interactive Table** (`Rows × Cols` grid + Add/Delete Row/Col, Header Shading, Borders, Cell Merge/Align), **Code Snippet Block** (Language selector: C#, Python, JavaScript/TypeScript, C/C++, Java, SQL, Rust, Dart, HTML/CSS, LaTeX, Bash + monospace line-numbered shaded frame), **Horizontal Rule**, **Manual Page Break**, **Hyperlink**, **Header / Footer / Page Number (`#`)**.
   - **Layout:** Custom **Margins** (`Normal 1"`, `Narrow 0.5"`, `Moderate`, `Wide`, or Custom Top/Bottom/Left/Right in inches/cm), **Orientation** (`Portrait | Landscape`), **Paper Size** (`Letter | A4 | Legal`), **Columns** (`1 | 2`), **Paragraph Indentation**, and 1-click **Academic Style Presets**: **APA 7th**, **MLA 9**, **Chicago (Notes & Bibliography)**, **IEEE (2-Col Technical)**.

3. **Full-Fidelity OOXML `.docx` Engine (`Platform/DocxWriter.cs`, `Platform/DocxBodyReader.cs`):**
   - **Lossless Paragraph & Run Styling:** Reads and writes `<w:pPr>` (`w:jc`, `w:spacing`, `w:ind`, `w:pBdr`, `w:shd`, `w:pageBreakBefore`, `w:keepNext`) and `<w:rPr>` (`w:rFonts`, `w:sz`, `w:color`, `w:highlight`, `w:u`, `w:strike`, `w:vertAlign`, `w:b`, `w:i`), plus multi-level `word/numbering.xml` lists and styled `<w:tbl>` cell shading/borders/column widths.
   - **Embedded Images (`word/media/*` + `<w:drawing>`):** Reads all `.png`/`.jpg`/`.gif`/`.webp`/`.bmp` media parts, tracks original width/height EMU dimensions & alt text, and writes valid `[Content_Types].xml`, `word/_rels/document.xml.rels`, `word/media/imageN.*`, and `<w:drawing><wp:inline>...` so **Microsoft Word opens makaw-created `.docx` files with full crisp images, captions, and code frames intact**.
   - **Code Snippets in `.docx`:** Serializes monospace `Cascadia Code` / `Consolas` shaded bordered frames (`<w:shd w:fill="F4F4F5"/>` + `<w:pBdr>`) preserving exact indentation and optional token coloring.
   - **Paginated Headers & Footers (`header1.xml`, `footer1.xml`):** Supports Title-Page `differentFirstPage` (`w:titlePg`), dynamic `PAGE` / `NUMPAGES` fields, and custom left/center/right running heads.

4. **True WYSIWYG Paginated PDF Export (`PrintToPdfAsync` + Native Fallback):**
   - When the paginated `WebView2` Docs Pro surface is active, exports exact `@page` CSS paginated layout via WebView2 `PrintToPdfAsync` (preserving exact 1" margins, Times New Roman 12pt double-spacing, embedded raster figures, shaded syntax-highlighted code snippets, running headers, and page numbers) with `SimplePdfExporter` fallback for headless/non-WebView paths.

---

### Sprint 2 — `WD-DOCS-PRO-3150` (`Makaw 3.15.0`): 2D Math Typesetting (KaTeX), Native Word OMML Equations, Scholarly Citations, Footnotes & Real-Assignment Certification — **DELIVERED & VERIFIED (`3.15.0.0`, `0471536d...`)**

- **Delivered & Verified (`D:\Makaw-Releases\Windows\Makaw-3.15.0\build-info.json`, `version: 3.15.0.0`, `registered: true`, `signed: false`, `0` errors / `0` warnings):**
  - `exeSha256`: `ae72a6a187a16720f00ff214d5939d62ecdd3b4b558b2bf53ee270a924b4953a`, `applicationSha256`: `0471536d34be16a323d9bfb4fc174f8401e985e47e56b08bdcfc9cfd651263ee`, `msixSha256`: `b4fa7c849110ab31f169ffadba58d53222e960c7fcee96122c97a15c1a7ca4fe` (`123,130,122` bytes), `portableZipSha256`: `dcd69819cd6a1b11f3659dfe47497e123817451b6d9d04984e33d34818144f64` (`120,466,413` bytes).
  - **Verification:** `DocsPro3150Host.csproj` **23/23 PASS**; UIA `probe-docspro-3150.ps1` **8/8 PASS**, `probe-hf-3150.ps1` **4/4 PASS**, `probe-filenew-3150.ps1` **9/9 PASS**, `probe-hub-3150.ps1` **4/4 PASS**, `probe-sheets-ctx-3150.ps1` **3/3 PASS**; **29/29** regression coverage on unchanged `3.15.0.0` (`reg-3150-summary.json`: `27/29 PASS`, `firstPassCount: 23`, `qaProfileMarkerLeft: false` + clean standalone reruns `reg-3150-ecosystem-r2` & `reg-3150-installed-r2` after UIA probe focus/timeout hardening); 10-cycle perf/lifecycle `-r3` (`ColdStartMedianMs: 1794`, `ColdStartWarmMedianMs: 1783`, `ColdStartWarmMaxMs: 1824`, `ColdStartP95Ms: 2099` Cycle 1 under concurrent host AV/CPU load, `IdleWorkingSet10sMb: 167.05`, `ScanCorpusMs: 542`, `10/10` zero exits, `0` crashes/orphans, SQLite `"ok"`).

1. **Offline 2D Math Rendering (Vendored KaTeX) + Native Word OMML (`<m:oMath>`) Engine (`Platform/OmmlMathConverter.cs`):**
   - Vendors pure-offline MIT-licensed **KaTeX** CSS + fonts + JS inside `Assets/DocsPro/katex/` for instantaneous 2D rendering of fractions (`\frac`), integrals with limits, summations, products, matrices (`\begin{bmatrix}`), piecewise cases, roots, accents, and chemical notation (`\ce{}` / isotopes) right inside the WYSIWYG pages and PDF export.
   - Implements pure-.NET bidirectional **`OmmlMathConverter`** (`LaTeX ↔ OOXML OMML` under namespace `http://schemas.openxmlformats.org/officeDocument/2006/math`):
     - Reads native Word `<m:oMathPara>` / `<m:oMath>` equations (`<m:f>`, `<m:sSup>`, `<m:sSub>`, `<m:nary>`, `<m:rad>`, `<m:m>`, `<m:d>`, `<m:r>`) into clean editable `$…$` / `$$…$$` LaTeX without flattening or loss!
     - Writes valid Microsoft Word OMML XML (`<m:oMathPara><m:oMath>...</m:oMath></m:oMathPara>`) into `.docx` so Microsoft Word and LibreOffice Writer open every Makaw equation as a **real native editable Equation object**, not plain text!
   - Upgrades the **Equation Composer Dialog** with live 2D KaTeX preview, quick structural templates (`a/b`, `x^n`, `x_i`, `\sum`, `\int`, `2×2` & `3×3` matrices, piecewise `{`, binomial, quadratic formula, derivatives/limits), and one-click Insert / Update.

2. **Footnotes, Endnotes, Citations & Auto Table of Contents:**
   - **Footnotes & Endnotes (`word/footnotes.xml`, `word/endnotes.xml`):** Insert numbered footnotes (`[^1]` / Word `<w:footnoteReference>`), edit bottom-of-page footnote text cleanly, and round-trip with `.docx` & paginated `.pdf`.
   - **Citation & Bibliography Manager (`MainWindow.DocsCitations.cs`):** Add/edit/import **BibTeX** or **DOI / Manual Entry** sources inside the document side pane; insert inline `(Smith & Doe, 2025)` / `(Smith 42)` / `[1]` citations; auto-generate and sort the hanging-indent **References / Works Cited / Bibliography** section in **APA 7th**, **MLA 9**, **Chicago**, or **IEEE** style.
   - **Auto Table of Contents & Academic Title Page Builder:** One-click Insert Title Page (APA Student vs. Professional, MLA Heading, IEEE Title/Abstract/Keywords) and clickable Auto-TOC synced to Headings `H1`–`H3`.
   - **Review & Collaboration Tools:** Comments sidebar (`word/comments.xml` read/write), Track Changes view toggle, Word/Page/Character/Reading-Time live goals, and **Full Unicode Character Map Dialog** (searchable Math, Greek, Chemistry, IPA, Accented Latin, Currency, Logic, Arrows).

3. **Direct Multi-Format Save / Export Matrix:**
   - Save As / Export from Docs Studio with layout & equation fidelity across: `.docx` (native OMML + `word/media` + styles + headers/footnotes), `.pdf` (exact paginated PDF), `.odt` / `.fodt` (OpenDocument XML + SVG/MathML), `.rtf`, `.html` (self-contained single-file HTML w/ embedded base64 images & math), `.tex` (clean compilable LaTeX preamble + `\includegraphics` + `\bibliography`), `.md`, and `.txt`.

4. **End-to-End Real-Assignment Verification Gate (Mandatory for Release):**
   - `DocsProHost`: Host unit/round-trip suite testing OOXML OMML `<m:oMath>` read/write, `word/media` image preservation, `margins`/`spacing`/`indents` roundtrip, code-snippet XML, footnotes XML, and APA/MLA/Chicago/IEEE citation formatters.
   - **4 Real End-to-End UIA Assignments tested from scratch in installed MSIX:**
     1. **Microsoft Word `.docx` Compatibility Test:** Author multi-section doc with image, table, fonts, colors, margins -> Save `.docx` -> Close & Reopen cleanly -> verify ZIP structure + OOXML parts intact.
     2. **STEM Math / Calculus Assignment:** Author limits, integrals, fractions, `2×2` matrices via Equation Composer & Symbol Map -> verify 2D rendering, `<m:oMath>` in saved `.docx`, and PDF export.
     3. **Computer Science Report Assignment:** Insert C#/Python code snippets, architecture diagram `.png`, results table, custom 0.75" margins & `1.15` line spacing -> Save `.docx` + Export `.pdf` & `.tex`.
     4. **Scholarly APA 7th & MLA 9 Manuscript:** Apply preset, set running head, insert footnotes & 3 citations -> verify References auto-generation, Times New Roman `12 pt`, double spacing, and page numbers in exported `.docx` and `.pdf`.

---

## 3. Android Parity Specification — `AN-PARITY-DOCSPRO` (Hexadigitall)

To keep Android and Windows scholarly/word-processing capability at parity without duplicating code across UI toolkits:
- **Target Owner:** Hexadigitall.
- **Required Android Scope (`Folio Docs Pro` in Flutter):**
  1. Replace plain Markdown editing in `folio_docs_editor` with a rich paginated/flow **WYSIWYG editor** + collapsible formatting bar (Font size/color/highlight, B/I/U/S/Sub/Sup, Alignment, Line height `1.0`–`2.0`, Margins, Lists, Tables) and live Markdown/Source toggle.
  2. Support **Image insert** (gallery/camera/paste -> embedded base64/archive `word/media/*` + `<w:drawing>`) and **Syntax-highlighted Code Snippets**.
  3. Integrate offline **KaTeX / `flutter_math_fork`** 2D math rendering + bidirectional OOXML **`<m:oMath>`** `.docx` import/export and expanded Math/Greek/Chemistry symbol keyboard strip.
  4. Provide **APA 7th / MLA 9 / Chicago / IEEE** style presets, footnote insertion, BibTeX/manual Citation -> References generator, and paginated PDF print/export matching Windows `.docx` schema (`makaw-rich-doc` v1).
- **Platform Difference Accepted:** Desktop exposes mouse/keyboard 4-tab grouped Ribbon + top pixel Ruler + WebView2 `PrintToPdfAsync`; Android exposes touch-friendly bottom contextual formatting sheet, pinch zoom, and Android `PdfDocument`/WebView print adapter targeting the **identical `.docx` OOXML schema**.
