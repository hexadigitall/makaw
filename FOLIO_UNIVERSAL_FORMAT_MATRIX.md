# Makaw Folio Universal Format Matrix & CRUD Architecture (168 Formats)

**Status:** Approved Architecture & Sprint Roadmap (`3.9.0`–`3.12.0`) · **Checkpoint:** December 21, 2026  
**Cross-References:** [ENGINEERING_RULES.md](ENGINEERING_RULES.md) · [DESKTOP_BUILD_SPEC.md](DESKTOP_BUILD_SPEC.md) · [DOCUMENTS_SUITE_ARCHITECTURE.md](DOCUMENTS_SUITE_ARCHITECTURE.md) · [CROSS_PLATFORM_PARITY_AUDIT.md](CROSS_PLATFORM_PARITY_AUDIT.md) · [PHASES_AND_TASKS.md](PHASES_AND_TASKS.md)

---

## 1. Executive Feasibility Verdict

**Yes — supporting Open & Save across all 168 listed format tokens, plus full-featured CRUD with rich toolboxes for all major formats, is 100% feasible on Makaw Desktop (`WinUI 3 / .NET 10`) without bloating startup time or memory.**

- **Why it fits Makaw's native architecture:**
  1. **Zero cold-start penalty:** `FolioFormatRegistry` is a pure static O(1) dictionary. Format parsers, ribbons, and WebView2/GDI+/XML/OLE2 adapters load strictly on demand when a file is opened, preserving Makaw's `< 1.4 s` cold start and `~155 MB` idle memory budget.
  2. **Shared Studio Engines:** Almost all 168 formats converge cleanly onto Makaw's existing **9 Folio Studios** (`PDF & Forms`, `Docs`, `Sheets`, `Slides`, `TeX`, `Shelf & Comics`, `Jot Markup & Web/XML`, `Mail & PIM`, `Vector & CAD`) plus one **Universal Binary Inspector / Recovery Studio**.
  3. **Honest Engineering Distinction (No Fake Promises):**
     - **Open & Save** for every format is achievable via an honest **4-Tier Engine Contract** (Native Round-Trip CRUD → Native Structured Open + Convert-Save → Binary Recovery Inspector + Opt-In Local Toolchain CLI Bridge → Fail-Closed DRM/Macro Guard).
     - **Major formats** (`PDF` & PDF profiles, `DOCX`/`ODT`/`RTF`, `XLSX`/`ODS`/`CSV`/`TSV`, `PPTX`/`ODP`, `TEX`/`BIB`, `MD`/`HTML`/`XML`/`XSLT`/`FDX`/`FOUNTAIN`, `EPUB`/`FB2`/`CBZ`, `EML`/`MBOX`/`VCF`/`ICS`, `SVG`/`DXF`/`VSDX`/`ODG`) receive **full multi-tab Ribbons, Menus, Toolboxes, Undo/Redo, Find/Replace, and same-format Save**.
     - **Secondary & legacy proprietary formats** (`HWP`/`HWPX`, `WPD`/`WPS`/`LWP`/`PAGES`/`NUMBERS`/`KEY`, `PUB`/`INDD`/`QXP`/`PMD`/`ONE`, `WK1`–`WK4`/`123`/`QPW`/`WB1`–`WB3`, `KFX`/`LIT`/`LRF`, `DWG`/`CDR`/`CGM`/`XAR`) open cleanly into a **Basic / Recovery Toolbox** (metadata inspector, extracted story/cells/slides, structure tree, hex/header diagnostics, optional local CLI bridge convert via `soffice`/`ebook-convert`/`gswin64c`, and **Save As** modern open format without touching original source bytes).

---

## 2. The 4-Tier Engine & Save Contract

| Tier | Scope (~Count) | Open Behavior | Edit & Toolbox Surface | Save & Export Behavior |
| :--- | :--- | :--- | :--- | :--- |
| **Tier 1 · Full Native Round-Trip CRUD** | **~58 formats** | Native pure-.NET parser (`PdfPig`, OOXML, ODF ZIP+XML, `DelimitedSheet`, `EPUB`, `FB2`, `TeX`, `Jot`, `FDX`/`Fountain`, `EML`/`MBOX`/`VCF`/`ICS`, `SVG`/`DXF`, `FDF`/`XFDF`) | **Full Studio Toolbox:** Multi-tab Fluent Ribbon, `MenuBar`, Floating Mini-Toolbar, Outline/Inspector, `DocumentUndoStack<T>`, `Ctrl+F`/`Ctrl+H` Find & Replace | **True In-Place Save + Save As** back to the exact same format (atomic temp-file + `File.Move`), plus Export (`.pdf`, `.html`, `.csv`, `.md`) |
| **Tier 2 · Structured Open + Studio Edit + Convert-Save** | **~44 formats** | Pure-.NET structured container/stream reader (OLE2 `DOC`/`XLS`/`PPT`/`MSG`/`OFT`, `%PDF-` stream inside `AI`/`AZW4`, `PalmDB` `MOBI`/`AZW`/`PDB`/`PRC`, `tar.exe`/`7z` `CBR`/`CB7`/`CBT`, GDI+ `WMF`/`EMF`, `XPS`/`OXPS`, `IDML`, `ENEX`, `SCRIV`, `CELTX`, `VSDX`/`PLT`) | **Full Owning Studio** (Docs/Sheets/Slides/Shelf/Vector/Mail) or **Structured Reader Toolbox** (page/slide/node navigation, text search, Read Aloud) | **Save / Export** cleanly to modern open equivalent (`.docx`, `.xlsx`, `.pptx`, `.epub`, `.svg`, `.pdf`, `.eml`) while keeping legacy source untouched; explicit Save As badge warns before format upgrade |
| **Tier 3 · Binary Recovery + Inspector + Toolchain Bridge** | **~52 legacy/proprietary formats** | Signature/container probe (`HWP`/`HWPX`, `WPD`/`WPS`/`WRI`/`LWP`/`KWD`/`SDW`/`SXW`/`STW`/`UOT`/`MCW`/`MWD`/`CWK`, `XLSB`/`WK1`–`WK4`/`WKS`/`123`/`SDC`/`SXC`/`STC`/`UOS`/`QPW`/`WB1`–`WB3`, `SDD`/`SXI`/`STI`/`UOP`, `PAGES`/`NUMBERS`/`KEY`, `PUB`/`INDD`/`QXP`/`PMD`/`ONE`/`ONEPKG`, `KFX`/`LIT`/`LRF`/`LRX`/`TCR`/`RB`/`SNB`, `DJVU`/`PS`/`EPS`, `DWG`/`VSD`/`CGM`/`XAR`/`CDR`) | **Basic Recovery Toolbox:** Metadata/Author/Page properties, UTF-8/UTF-16/CP1252 story/cell/slide recovery, preview extraction (e.g. `QuickLook/Preview.pdf` inside Apple iWork `.pages`/`.numbers`/`.key`), plus **Convert via Local Toolchain** button if `soffice`, `ebook-convert`, or `gswin64c` is detected by Anvil Toolchain Hub | **Save Recovered Content** (`.md`, `.txt`, `.docx`, `.csv`, `.pdf`) or **Bridge-Converted Output**; never fabricates corrupt proprietary binaries |
| **Tier 4 · Fail-Closed Safety Guard** | Cross-cutting | Detects DRM-encrypted e-books (`KFX`/`AZW`/`EPUB` DRM), password-locked OLE2/OOXML/PDFs, or macro-bearing files (`DOCM`/`XLSM`/`PPTM`/`VSDM`) | Clear Recovery Card naming exact protection/DRM state | Never strips/bypasses DRM; prompts explicitly before stripping `vbaProject.bin` macros on Save As; enforces `FileExclusionFilter` on all outputs |

---

## 3. Studio Toolboxes, Menus & Folio Categories

### Folio Library Categories (Replaces 8-pill cap with Scrollable Category Filter Bar)
1. **All Files** (`All`)
2. **PDF & Print** (`PDF`, `PDF/A`–`UA`, `FDF`/`XFDF`, `XPS`/`OXPS`, `PS`/`EPS`, `DJVU`)
3. **Docs & Writer** (`DOCX`/`DOCM`/`DOTX`/`DOC`/`ODT`/`OTT`/`FODT`/`RTF`/`PAGES`/`HWP` + legacy docs)
4. **Sheets & Data** (`XLSX`/`XLSM`/`XLSB`/`XLS`/`ODS`/`CSV`/`TSV`/`DIF`/`SYLK`/`NUMBERS`/`GNUMERIC` + legacy sheets)
5. **Slides & Decks** (`PPTX`/`PPTM`/`POTX`/`PPSX`/`PPT`/`ODP`/`KEY` + legacy decks)
6. **Markup, Web & Scripts** (`TXT`/`MD`/`HTML`/`MHTML`/`XML`/`XSLT`/`TEX`/`BIB`/`RST`/`ADOC`/`ORG`/`WIKI`/`MAN`/`DOCBOOK`/`DITA`/`FDX`/`FOUNTAIN`/`SCRIV`/`ENEX`)
7. **Books & Comics** (`EPUB`/`FB2`/`MOBI`/`AZW`–`AZW4`/`CBR`/`CBZ`/`CB7`/`CBT`/`CBA` + e-books)
8. **Mail & PIM** (`EML`/`MSG`/`MBOX`/`VCF`/`ICS`/`OFT`)
9. **Vector & CAD** (`SVG`/`DXF`/`DWG`/`VSDX`/`VSD`/`ODG`/`PLT`/`CGM`/`WMF`/`EMF`/`AI`/`CDR`/`XAR`)

### Toolbox Depth by Studio
- **PDF & Forms Studio (`PDF`, `PDF/A`, `PDF/X`, `PDF/E`, `PDF/UA`, `FDF`, `XFDF`, `XPS`, `OXPS`, `PS`, `EPS`, `DJVU`):**
  - *Full Toolbox (PDF family + FDF/XFDF):* `Home | Annotate | Forms | View` Ribbons; single/continuous scroll, thumbnail rail, jump-to-page, `90°` rotate, Page Organizer (reorder/merge/extract/delete), sticky notes, bookmarks, Read Aloud, FDF/XFDF form-field editor + import/export, PDF/A-X-E-UA conformance badge & XMP metadata inspector.
  - *Basic Toolbox (`XPS`, `OXPS`, `PS`, `EPS`, `DJVU`):* Page/SVG rasterizer, zoom, text copy, outline, Export `.pdf`/`.png` (plus optional Ghostscript `gswin64c` bridge for `PS`/`EPS`).
- **Docs Studio (`DOCX`–`DOC`, `ODT`/`OTT`/`FODT`, `RTF`, `ABW`/`ZABW`, `FDX`/`FOUNTAIN`/`CELTX`/`SCRIV`/`IDML`/`ENEX`, + legacy docs):**
  - *Full Toolbox:* `Home | Insert | Layout | View` Ribbons + floating `DocsMiniToolbar`; headings, bold/italic, tables, lists, task checkboxes, embedded images, LaTeX equations, symbols, clickable Outline, Undo/Redo (`120` levels), Find/Replace, Screenplay element switcher (`Scene`/`Action`/`Character`/`Dialogue`/`Parenthetical`) for `.fdx`/`.fountain`, and native Save (`.docx`/`.odt`/`.rtf`/`.abw`/`.fdx`/`.fountain`) + Export (`.pdf`/`.html`).
  - *Basic / Recovery Toolbox (`PAGES`, `HWP`/`HWPX`, `WPD`/`WPS`/`WRI`/`LWP`/`KWD`/`SDW`/`SXW`/`STW`/`UOT`/`MCW`/`MWD`/`CWK`, `PUB`/`INDD`/`QXP`/`PMD`/`ONE`/`ONEPKG`):* Story text + embedded preview/PDF extraction, metadata table, Save As `.docx`/`.pdf`/`.md`.
- **Sheets Studio (`XLSX`–`XLT`, `ODS`/`OTS`/`FODS`, `CSV`, `TSV`, `DIF`, `SYLK`/`SLK`, `GNUMERIC`, + legacy sheets):**
  - *Full Toolbox:* `Home | Insert | Formulas | Data | View` Ribbons + `FormulaBar` (`Name Box | Cancel | Apply | fx | READY/EDIT`), `100×32` Range Pager, frozen row/col headers, `45+` formula engine, Row/Col/Sheet CRUD, sort A→Z/Z→A, cell formatting, Save (`.xlsx`/`.ods`/`.csv`/`.tsv`/`.dif`/`.slk`/`.gnumeric`) + Export `.pdf`.
  - *Basic / Recovery Toolbox (`XLSB`, `NUMBERS`, `WK1`–`WK4`, `WKS`, `123`, `KSP`, `SDC`/`SXC`/`STC`/`UOS`/`QPW`/`WB1`–`WB3`):* Tabular record/preview extractor, sheet summary, Save As `.xlsx`/`.csv`.
- **Slides Studio (`PPTX`–`PPS`, `ODP`/`OTP`/`FODP`, `KEY`, `SDD`/`SXI`/`STI`/`UOP`):**
  - *Full Toolbox (`PPTX` family + `ODP`/`OTP`/`FODP`):* `Home | Insert | Design | View | Present` Ribbons; Filmstrip, 16:9 Fidelity Canvas (shapes, tables, images), Sorter Grid, Speaker Notes, Design Themes, `F5` Presenter Timer, Save (`.pptx`/`.odp`) + Export `.pdf`.
  - *Basic / Recovery Toolbox (`PPT`/`PPS`, `KEY`, `SDD`/`SXI`/`STI`/`UOP`):* Slide text/preview recovery, filmstrip browse, Save As `.pptx`/`.pdf`.
- **Jot Markup, Web & TeX Studio (All 29 Markup/Tech formats):**
  - *Full Toolbox:* `Edit | Split | Preview` panes, syntax-aware line/word stats, **XSLT Runner** (`XML` + `XSL`/`XSLT` → live HTML preview), **MHTML Packer/Unpacker**, **TeX Workbench** (`TEX`/`LATEX`/`BIB`, math preview, brace/env diagnostics, `pdflatex` bridge), **Wiki/DocBook/DITA/RST/AsciiDoc/Org/Man/Roff** structural previewers, Undo/Redo, Find/Replace, Save same-format + Export `.html`/`.pdf`.
- **Shelf & Comics Studio (`EPUB`, `FB2`, `MOBI`, `AZW`–`AZW4`, `KFX`, `LIT`, `LRF`, `LRX`, `PDB`, `PRC`, `TCR`, `RB`, `SNB`, `CBZ`, `CBR`, `CBT`, `CBA`, `CB7`):**
  - *Full Toolbox (`EPUB`, `FB2`, `CBZ`, `CBT`):* Chapter TOC, 4 reading themes, 3 fonts, bookmarks & notes drawer, cross-book search, Read Aloud, Metadata/Chapter editor & repacker (`EPUB`/`FB2`/`CBZ`).
  - *Basic / Recovery Toolbox:* `MOBI`/`AZW`/`AZW3`/`PDB`/`PRC` PalmDOC/LZ77 text extractor, `AZW4` PDF-wrapper extractor, `CBR`/`CB7`/`CBA` image stream browser via Windows `tar.exe`/7z bridge, DRM check on `KFX`/`LIT`/`LRF`/`LRX`.
- **Mail & PIM Studio (`EML`, `MSG`, `MBOX`, `VCF`, `ICS`, `OFT`):**
  - *Full Toolbox (`EML`, `MBOX`, `VCF`, `ICS`):* Thread/message list, MIME header/body/attachment viewer & extractor, Contact Card editor (`VCF`), Calendar Event editor (`ICS`), Compose/Reply/Save `.eml`/`.vcf`/`.ics`.
  - *Basic / Structured Toolbox (`MSG`, `OFT`):* Pure-.NET OLE2 MAPI property stream parser (Subject, From, To, Date, RTF/HTML/Text body, attachments), Save As `.eml`.
- **Vector & CAD Studio (`SVG`, `DXF`, `VSDX`, `VSDM`, `VSD`, `ODG`, `DWG`, `PLT`, `CGM`, `WMF`, `EMF`, `XAR`, `CDR`, `AI`):**
  - *Full Toolbox (`SVG`, `DXF`, `ODG`, `VSDX`/`VSDM`):* Split XML/entity editor + live WinUI Canvas/WebView2 preview, Layer toggle, Pan/Zoom, Export `.svg`/`.png`/`.pdf`, native Save.
  - *Basic / Bridge Toolbox (`PLT` HPGL plotter, `WMF`/`EMF` GDI+ `Metafile` renderer, `AI` `%PDF-` stream router, `DWG`/`VSD`/`CGM`/`XAR`/`CDR` header/thumbnail/text recovery + Save As `.svg`/`.pdf`).

---

## 4. Complete 168-Format Inventory Matrix

### Category 1: Fixed-Layout, PDF Family & Print Specs (12)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `PDF` | PDF & Forms | **Tier 1** | WinRT `PdfDocument` + `PdfPig` | Notes, Bookmarks, Page Reorder/Rotate/Merge/Extract `.pdf`, Text `.txt` | **Full** |
| `PDF/A` | PDF & Forms | **Tier 1** | `PdfPig` + PDF/A XMP conformance reader | Save edits + preserve/report PDF/A-1/2/3/4 metadata | **Full** |
| `PDF/X` | PDF & Forms | **Tier 1** | `PdfPig` + TrimBox/BleedBox/OutputIntent reader | Save edits + preflight print-box inspector | **Full** |
| `PDF/E` | PDF & Forms | **Tier 1** | `PdfPig` + engineering PDF/E metadata reader | Save edits + measurement/annotation export | **Full** |
| `PDF/UA` | PDF & Forms | **Tier 1** | `PdfPig` + Tagged Structure Tree (`StructTreeRoot`) reader | Save edits + accessibility tag tree audit | **Full** |
| `FDF` | PDF & Forms | **Tier 1** | Pure-.NET AcroForm FDF dictionary parser | Edit form key/value pairs, Save `.fdf` & Export `.xfdf`/`.json` | **Full** |
| `XFDF` | PDF & Forms | **Tier 1** | `System.Xml.Linq` XFDF parser | Edit form fields & annotations, Save `.xfdf` & Export `.fdf` | **Full** |
| `XPS` | PDF & Forms | **Tier 2** | ZIP + `FixedDocumentSequence` / `FixedPage` XML->SVG | View pages, extract text, Save As `.pdf` / `.svg` | **Basic** |
| `OXPS` | PDF & Forms | **Tier 2** | OpenXPS ECMA-388 ZIP + XML->SVG | View pages, extract text, Save As `.pdf` / `.svg` | **Basic** |
| `PS` | PDF & Forms | **Tier 3** | DSC `%!PS-Adobe` parser + optional `gswin64c` bridge | Inspect comments/text/fonts, Save As `.pdf` / `.txt` | **Basic** |
| `EPS` | PDF & Forms | **Tier 3** | EPSF header + DOS binary TIFF/WMF preview extractor | Render embedded preview, inspect BoundingBox, Save As `.png`/`.pdf` | **Basic** |
| `DJVU` | PDF & Forms | **Tier 3** | IFF `AT&TFORM` chunk/DJVM directory + `TXTz` text layer | Inspect page count/text layer, Save As `.txt` / bridge `.pdf` | **Basic** |

### Category 2: Word Processing & Rich Documents (27)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `DOCX` | Docs Studio | **Tier 1** | `DocxBodyReader` (styles, tables, images, math) | Native Save `.docx`, Export `.pdf`, `.html`, `.odt`, `.rtf` | **Full** |
| `DOCM` | Docs Studio | **Tier 1** | `DocxBodyReader` + macro-presence guard | Save `.docm` (preserving `vbaProject.bin`) or clean `.docx` | **Full** |
| `DOTX` | Docs Studio | **Tier 1** | OOXML template reader | Instantiate new `.docx` or Save `.dotx` | **Full** |
| `DOTM` | Docs Studio | **Tier 1** | OOXML macro template reader + macro guard | Instantiate `.docx` or Save `.dotm` | **Full** |
| `ODT` | Docs Studio | **Tier 1** | Pure-.NET ODF `content.xml` + `styles.xml` + `Pictures` | Native Save `.odt`, Export `.docx`, `.pdf`, `.html` | **Full** |
| `OTT` | Docs Studio | **Tier 1** | ODF template reader | Instantiate `.odt` or Save `.ott` | **Full** |
| `FODT` | Docs Studio | **Tier 1** | Flat XML OpenDocument parser | Native Save `.fodt`, Export `.odt`, `.docx`, `.pdf` | **Full** |
| `RTF` | Docs Studio | **Tier 1** | Enhanced RTF parser + `\uN` / tables / headings | Native `RtfWriter` Save `.rtf`, Export `.docx`, `.pdf` | **Full** |
| `ABW` | Docs Studio | **Tier 1** | AbiWord `<abiword>` XML reader | Native Save `.abw`, Export `.docx`, `.odt`, `.pdf` | **Full** |
| `ZABW` | Docs Studio | **Tier 1** | GZip-compressed AbiWord XML reader | Native GZip Save `.zabw`, Export `.docx`, `.pdf` | **Full** |
| `DOC` | Docs Studio | **Tier 2** | OLE2 `WordDocument` FIB/PieceTable text + metadata | Edit in Docs Studio, Save As `.docx`, `.odt`, `.rtf`, `.pdf` | **Full** |
| `DOT` | Docs Studio | **Tier 2** | OLE2 Word legacy template extractor | Edit as new document, Save As `.docx` / `.dotx` | **Full** |
| `HWPX` | Docs Studio | **Tier 2** | KS X 6101 OWPML ZIP (`Contents/section*.xml`) | View & edit extracted flow, Save As `.docx` / `.pdf` | **Basic** |
| `HWP` | Docs Studio | **Tier 3** | OLE2 `HWP Document File` (`BodyText/Section*` zlib) | Recover Unicode paragraphs & metadata, Save As `.docx`/`.txt` | **Basic** |
| `PAGES` | Docs Studio | **Tier 3** | Apple iWork ZIP (`QuickLook/Preview.pdf` + protobuf) | View embedded preview PDF/metadata, Save As `.pdf`/`.docx` | **Basic** |
| `WPD` | Docs Studio | **Tier 3** | Corel WordPerfect `\xFFWPC` prefix & character decoder | Recover document text & metadata, Save As `.docx`/`.txt` | **Basic** |
| `WPS` | Docs Studio | **Tier 3** | MS Works OLE2 `CONTENTS` / pre-OLE2 text recovery | Recover text & properties, Save As `.docx`/`.txt` | **Basic** |
| `WRI` | Docs Studio | **Tier 3** | Windows Write `0x31BE` header & CP1252 paragraph reader | Recover formatted paragraphs, Save As `.docx`/`.rtf`/`.txt` | **Basic** |
| `LWP` | Docs Studio | **Tier 3** | Lotus Word Pro `WordPro` stream text scanner | Recover text runs & metadata, Save As `.docx`/`.txt` | **Basic** |
| `KWD` | Docs Studio | **Tier 2** | KWord ZIP + `maindoc.xml` parser | View & edit paragraphs, Save As `.odt` / `.docx` | **Basic** |
| `SDW` | Docs Studio | **Tier 3** | StarWriter OLE2 `StarWriterDocument` text scanner | Recover text + `soffice` bridge, Save As `.odt`/`.docx` | **Basic** |
| `SXW` | Docs Studio | **Tier 2** | OpenOffice 1.x ZIP `content.xml` parser | View & edit paragraphs, Save As `.odt` / `.docx` | **Basic** |
| `STW` | Docs Studio | **Tier 2** | OpenOffice 1.x template ZIP `content.xml` | Instantiate & Save As `.odt` / `.docx` | **Basic** |
| `UOT` | Docs Studio | **Tier 2** | Unified Office Format XML (`uof:UOF`) reader | View & edit paragraphs, Save As `.docx` / `.odt` | **Basic** |
| `MCW` | Docs Studio | **Tier 3** | MacWrite II/Pro resource-fork/stream text recovery | Recover readable text & metadata, Save As `.txt`/`.docx` | **Basic** |
| `MWD` | Docs Studio | **Tier 3** | Mariner Write binary stream text recovery | Recover readable text & metadata, Save As `.txt`/`.docx` | **Basic** |
| `CWK` | Docs Studio | **Tier 3** | ClarisWorks/AppleWorks `BOBO` header & `ETXT` block reader | Recover story text & metadata, Save As `.txt`/`.docx` | **Basic** |

### Category 3: Spreadsheets & Tabular Data (31)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `XLSX` | Sheets Studio | **Tier 1** | `XlsxWorkbookReader` + `SpreadsheetEngine` (45+ funcs) | Native `XlsxWorkbookWriter` Save `.xlsx`, Export `.csv`/`.ods`/`.pdf` | **Full** |
| `XLSM` | Sheets Studio | **Tier 1** | `XlsxWorkbookReader` + macro-guard | Save `.xlsm` (preserving `vbaProject.bin`) or clean `.xlsx` | **Full** |
| `XLTX` | Sheets Studio | **Tier 1** | OOXML spreadsheet template reader | Instantiate `.xlsx` or Save `.xltx` | **Full** |
| `XLTM` | Sheets Studio | **Tier 1** | OOXML macro template reader | Instantiate `.xlsx` or Save `.xltm` | **Full** |
| `ODS` | Sheets Studio | **Tier 1** | Pure-.NET ODF `content.xml` `table:table` reader | Native Save `.ods`, Export `.xlsx`, `.csv`, `.pdf` | **Full** |
| `OTS` | Sheets Studio | **Tier 1** | ODF spreadsheet template reader | Instantiate `.ods` or Save `.ots` | **Full** |
| `FODS` | Sheets Studio | **Tier 1** | Flat XML OpenDocument spreadsheet parser | Native Save `.fods`, Export `.ods`, `.xlsx`, `.pdf` | **Full** |
| `CSV` | Sheets Studio | **Tier 1** | `DelimitedSheetReader` (BOM + RFC 4180 quotes) | Native Save `.csv`, Export `.xlsx`, `.tsv`, `.pdf` | **Full** |
| `TSV` | Sheets Studio | **Tier 1** | `DelimitedSheetReader` (tab-delimited) | Native Save `.tsv`, Export `.xlsx`, `.csv`, `.pdf` | **Full** |
| `DIF` | Sheets Studio | **Tier 1** | VisiCalc Data Interchange Format (`TABLE`/`VECTORS`/`DATA`) | Native Save `.dif`, Export `.xlsx`, `.csv` | **Full** |
| `SYLK` | Sheets Studio | **Tier 1** | Symbolic Link (`ID;P`/`C;Y;X;K`) cell/formula parser | Native Save `.sylk`, Export `.xlsx`, `.csv` | **Full** |
| `SLK` | Sheets Studio | **Tier 1** | Symbolic Link (`.slk` alias) parser | Native Save `.slk`, Export `.xlsx`, `.csv` | **Full** |
| `GNUMERIC` | Sheets Studio | **Tier 1** | GZip XML `<gnm:Workbook>` cell & formula parser | Native GZip Save `.gnumeric`, Export `.xlsx`, `.ods`, `.csv` | **Full** |
| `XLS` | Sheets Studio | **Tier 2** | OLE2 BIFF8 + Excel 2003 XML SpreadsheetML | Edit in Sheets Studio, Save As `.xlsx`, `.ods`, `.csv`, `.pdf` | **Full** |
| `XLT` | Sheets Studio | **Tier 2** | OLE2 BIFF8 template reader | Edit & Save As `.xlsx` / `.xltx` | **Full** |
| `XLSB` | Sheets Studio | **Tier 3** | ZIP `xl/worksheets/*.bin` BIFF12 record parser + shared strings | Browse sheet cells, Save As `.xlsx` / `.csv` | **Basic** |
| `KSP` | Sheets Studio | **Tier 2** | KSpread/Calligra ZIP `maindoc.xml` parser | Edit in Sheets Studio, Save As `.ods` / `.xlsx` | **Basic** |
| `SXC` | Sheets Studio | **Tier 2** | OpenOffice 1.x ZIP `content.xml` `table:table` | Edit in Sheets Studio, Save As `.ods` / `.xlsx` | **Basic** |
| `STC` | Sheets Studio | **Tier 2** | OpenOffice 1.x calc template | Instantiate & Save As `.ods` / `.xlsx` | **Basic** |
| `UOS` | Sheets Studio | **Tier 2** | Unified Office Format spreadsheet XML | Edit in Sheets Studio, Save As `.ods` / `.xlsx` | **Basic** |
| `NUMBERS` | Sheets Studio | **Tier 3** | Apple iWork ZIP (`QuickLook/Preview.pdf` + `Index/Tables`) | View embedded preview/metadata, Save As `.pdf` / bridge `.xlsx` | **Basic** |
| `WK1` | Sheets Studio | **Tier 3** | Lotus 1-2-3 BIFF record (`BOF`/`INTEGER`/`NUMBER`/`LABEL`) | Recover cell grid, Save As `.xlsx` / `.csv` | **Basic** |
| `WK3` | Sheets Studio | **Tier 3** | Lotus 1-2-3 Release 3 multi-sheet record parser | Recover cell grid, Save As `.xlsx` / `.csv` | **Basic** |
| `WK4` | Sheets Studio | **Tier 3** | Lotus 1-2-3 Release 4/5 record parser | Recover cell grid, Save As `.xlsx` / `.csv` | **Basic** |
| `WKS` | Sheets Studio | **Tier 3** | Lotus 1-2-3 1A / MS Works spreadsheet record parser | Recover cell grid, Save As `.xlsx` / `.csv` | **Basic** |
| `123` | Sheets Studio | **Tier 3** | Lotus SmartSuite `.123` record/OLE2 extractor | Recover cell strings/numbers + `soffice` bridge, Save As `.xlsx`/`.csv` | **Basic** |
| `SDC` | Sheets Studio | **Tier 3** | StarCalc OLE2 `StarCalcDocument` cell/string extractor | Recover values + `soffice` bridge, Save As `.ods`/`.xlsx` | **Basic** |
| `QPW` | Sheets Studio | **Tier 3** | Quattro Pro 9+ OLE2 `PerfectOffice_MAIN` record scanner | Recover cells/labels + `soffice` bridge, Save As `.xlsx`/`.csv` | **Basic** |
| `WB1` | Sheets Studio | **Tier 3** | Quattro Pro 5/6 binary record (`BOF`/`LABEL`/`IEEE`) | Recover cell grid, Save As `.xlsx` / `.csv` | **Basic** |
| `WB2` | Sheets Studio | **Tier 3** | Quattro Pro 6/7 binary record parser | Recover cell grid, Save As `.xlsx` / `.csv` | **Basic** |
| `WB3` | Sheets Studio | **Tier 3** | Quattro Pro 7/8 OLE2 `NativeContent_MAIN` parser | Recover cell grid, Save As `.xlsx` / `.csv` | **Basic** |

### Category 4: Presentations & Slide Decks (17)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `PPTX` | Slides Studio | **Tier 1** | `PptxDeckReader` (shapes, images, tables, notes) | Native `PptxDeckWriter` Save `.pptx`, Export `.pdf`, `.odp` | **Full** |
| `PPTM` | Slides Studio | **Tier 1** | `PptxDeckReader` + macro-guard | Save `.pptm` (preserving `vbaProject.bin`) or clean `.pptx` | **Full** |
| `POTX` | Slides Studio | **Tier 1** | OOXML slide template reader | Instantiate `.pptx` or Save `.potx` | **Full** |
| `POTM` | Slides Studio | **Tier 1** | OOXML macro slide template reader | Instantiate `.pptx` or Save `.potm` | **Full** |
| `PPSX` | Slides Studio | **Tier 1** | OOXML slide show (`F5` auto-present option) | Native Save `.ppsx` / `.pptx`, Export `.pdf` | **Full** |
| `PPSM` | Slides Studio | **Tier 1** | OOXML macro slide show | Save `.ppsm` or clean `.pptx` / `.ppsx` | **Full** |
| `ODP` | Slides Studio | **Tier 1** | Pure-.NET ODF `content.xml` `draw:page` reader | Native Save `.odp`, Export `.pptx`, `.pdf` | **Full** |
| `OTP` | Slides Studio | **Tier 1** | ODF presentation template reader | Instantiate `.odp` or Save `.otp` | **Full** |
| `FODP` | Slides Studio | **Tier 1** | Flat XML OpenDocument presentation parser | Native Save `.fodp`, Export `.odp`, `.pptx`, `.pdf` | **Full** |
| `PPT` | Slides Studio | **Tier 2** | OLE2 `TextCharsAtom` / `TextBytesAtom` slide extractor | Edit in Slides Studio, Save As `.pptx`, `.odp`, `.pdf` | **Full** |
| `POT` | Slides Studio | **Tier 2** | OLE2 PowerPoint template text extractor | Edit & Save As `.pptx` / `.potx` | **Full** |
| `PPS` | Slides Studio | **Tier 2** | OLE2 PowerPoint show text extractor | View/Present & Save As `.pptx` / `.ppsx` | **Full** |
| `SXI` | Slides Studio | **Tier 2** | OpenOffice 1.x Impress ZIP `content.xml` | Edit slides, Save As `.odp` / `.pptx` | **Basic** |
| `STI` | Slides Studio | **Tier 2** | OpenOffice 1.x Impress template | Instantiate & Save As `.odp` / `.pptx` | **Basic** |
| `UOP` | Slides Studio | **Tier 2** | Unified Office Format presentation XML | Edit slides, Save As `.odp` / `.pptx` | **Basic** |
| `KEY` | Slides Studio | **Tier 3** | Apple Keynote ZIP (`QuickLook/Preview.pdf` + metadata) | Present embedded preview PDF/metadata, Save As `.pdf`/`.pptx` | **Basic** |
| `SDD` | Slides Studio | **Tier 3** | StarImpress OLE2 `StarDrawDocument` text extractor | Recover slide text + `soffice` bridge, Save As `.odp`/`.pptx` | **Basic** |

### Category 5: Plain Text, Technical Markup, Web & Publishing XML (29)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `TXT` | Jot Studio | **Tier 1** | UTF-8 / UTF-16 BOM / CP1252 reader | Native Save `.txt`, Export `.md`, `.pdf`, `.html` | **Full** |
| `MD`, `MARKDOWN` | Jot Studio | **Tier 1** | Split Markdown parser + bounded block preview | Native Save `.md`/`.markdown`, Export `.pdf`, `.html`, `.docx` | **Full** |
| `HTML`, `HTM`, `XHTML` | Jot / Web Studio | **Tier 1** | Split Code + sandboxed `WebView2` live preview | Native Save `.html`/`.htm`/`.xhtml`, Export `.pdf`, `.mhtml` | **Full** |
| `MHTML`, `MHT` | Jot / Web Studio | **Tier 1** | MIME `multipart/related` Base64/QP unpacker | Edit HTML source, Native MIME Save `.mhtml`/`.mht`, Export `.html`/`.pdf` | **Full** |
| `XML`, `XSL`, `XSLT` | Jot / XML Studio | **Tier 1** | `System.Xml.Linq` validator + `XslCompiledTransform` | Format/validate XML, run XSLT preview, Native Save, Export `.html`/`.pdf` | **Full** |
| `TEX`, `LATEX`, `BIB` | TeX Workbench | **Tier 1** | `LatexDocumentParser` + `LatexMathRenderer` + BibTeX parser | Native Save `.tex`/`.latex`/`.bib`, Export `.pdf`/`.html` (+ `pdflatex` bridge) | **Full** |
| `RST` | Jot Markup Studio | **Tier 1** | reStructuredText heading/directive/table previewer | Split edit + preview, Native Save `.rst`, Export `.html`/`.pdf` | **Full** |
| `ADOC`, `ASCIIDOC` | Jot Markup Studio | **Tier 1** | AsciiDoc `=` headings, admonitions, tables & code blocks | Split edit + preview, Native Save `.adoc`/`.asciidoc`, Export `.html`/`.pdf` | **Full** |
| `ORG` | Jot Markup Studio | **Tier 1** | Emacs Org-mode `*` outline, `TODO`/`DONE`, tables & `#+BEGIN_SRC` | Split edit + outline + preview, Native Save `.org`, Export `.html`/`.pdf` | **Full** |
| `WIKI`, `MEDIAWIKI` | Jot Markup Studio | **Tier 1** | MediaWiki `==` headings, `'''bold'''`, `{| tables |}`, links | Split edit + preview, Native Save `.wiki`/`.mediawiki`, Export `.html`/`.pdf` | **Full** |
| `TEXTILE` | Jot Markup Studio | **Tier 1** | Textile `h1.` / `*bold*` / `|table|` formatter & preview | Split edit + preview, Native Save `.textile`, Export `.html`/`.pdf` | **Full** |
| `POD` | Jot Markup Studio | **Tier 1** | Perl Plain Old Documentation `=head1`/`=over`/`C<>` parser | Split edit + preview, Native Save `.pod`, Export `.html`/`.pdf` | **Full** |
| `MAN`, `ROFF`, `TROFF`, `GROFF` | Jot Markup Studio | **Tier 1** | troff/man macro parser (`.TH`, `.SH`, `.SS`, `.TP`, `.B`, `.I`) | Split edit + formatted manpage preview, Native Save, Export `.html`/`.pdf` | **Full** |
| `DOCBOOK`, `DITA` | Jot / XML Studio | **Tier 1** | DocBook `<article>`/`<chapter>` & DITA `<topic>`/`<steps>` XML renderer | Structural tree + live preview, Native Save, Export `.html`/`.pdf` | **Full** |
| `SGML` | Jot Markup Studio | **Tier 2** | SGML tag/entity tokenizer + tree preview | Edit source, Native Save `.sgml`, Export `.xml`/`.html` | **Basic** |

### Category 6: E-Books & Comic Archives (20)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `EPUB` | Shelf Studio | **Tier 1** | `EpubBookReader` (OPF/NCX/Nav/XHTML, themes, notes) | Save edits/metadata/notes `.epub`, Export `.txt`/`.pdf` | **Full** |
| `FB2` | Shelf Studio | **Tier 1** | FictionBook2 `<FictionBook>` XML chapters, cover & notes | Native Save `.fb2`, Export `.epub`, `.html`, `.pdf` | **Full** |
| `CBZ`, `CBT` | Comic Studio | **Tier 1** | ZIP (`CBZ`) / TAR (`CBT`) natural-sorted image viewer | Reorder/add/remove pages, Native Save `.cbz`/`.cbt`, Export `.pdf` | **Full** |
| `CBR`, `CB7`, `CBA` | Comic Studio | **Tier 2** | Windows `tar.exe` / optional `7z.exe` extraction cache | Browse pages, Export `.cbz` or `.pdf` | **Basic** |
| `MOBI`, `AZW`, `AZW3`, `PDB`, `PRC` | Shelf Studio | **Tier 2** | Pure-.NET PalmDB (`MOBI`/`TEXtREAd`/`BOOKMOBI`) + PalmDOC LZ77/Huffman text reader | Read DRM-free books with Shelf themes/notes, Save As `.epub`/`.txt`/`.pdf` | **Basic** |
| `AZW4` | Shelf Studio | **Tier 2** | Print-Replica PalmDB wrapper extracting embedded `%PDF-` payload | Opens extracted PDF in PDF Studio, Save As `.pdf` | **Basic** |
| `TCR` | Shelf Studio | **Tier 2** | Psion `!!8-Bit!!` dictionary decompression reader | Read in Shelf, Save As `.txt` / `.epub` | **Basic** |
| `KFX`, `LIT`, `LRF`, `LRX`, `RB`, `SNB` | Shelf Studio | **Tier 3/4** | Header/metadata + DRM detection (`ION`/`ITLS`/`LRX`/`BBeB`/`RbPage`/`SNBF`) | Fail-closed DRM report or metadata/bridge convert (`ebook-convert`) -> `.epub` | **Basic** |

### Category 7: Desktop Publishing, Screenwriting & Knowledge Notes (12)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `FDX` | Docs / Script Studio | **Tier 1** | Final Draft `<FinalDraft>` XML (`Scene Heading`, `Action`, `Character`, `Dialogue`) | Full screenplay element toolbox, Native Save `.fdx`, Export `.fountain`/`.pdf` | **Full** |
| `FOUNTAIN` | Docs / Script Studio | **Tier 1** | Fountain screenplay plain-text parser & formatted script preview | Full screenplay element toolbox, Native Save `.fountain`, Export `.fdx`/`.pdf` | **Full** |
| `CELTX` | Docs / Script Studio | **Tier 2** | Celtx ZIP RDF + HTML script container reader | Edit script in Docs/Script Studio, Save As `.fountain` / `.fdx` / `.pdf` | **Basic** |
| `ENEX` | Docs Studio | **Tier 1** | Evernote `<en-export>` XML note cards + ENML HTML + resources | Browse/edit notes, Native Save `.enex`, Export `.md`/`.html`/`.docx`/`.pdf` | **Full** |
| `IDML` | Docs / Layout Studio | **Tier 2** | Adobe InDesign Markup ZIP (`designmap.xml` + `Stories/Story_*.xml`) | Read/edit story text & metadata, Save As `.idml` / `.docx` / `.pdf` | **Basic** |
| `SCRIV` | Docs / Script Studio | **Tier 2** | Scrivener project `.scrivx` binder XML + RTF/Text drafts | Browse binder chapters & notes, Save As `.docx` / `.md` / `.pdf` | **Basic** |
| `PUB`, `INDD`, `QXP`, `PMD` | Recovery Inspector | **Tier 3** | OLE2 (`PUB`/`PMD`), InDesign magic GUID (`INDD`), Quark `MMXPR` (`QXP`) | Extract embedded text runs/metadata + `soffice` bridge (`.pub`), Save As `.docx`/`.pdf` | **Basic** |
| `ONE`, `ONEPKG` | Recovery Inspector | **Tier 3** | OneNote MS-ONE GUID / CAB `.onepkg` package container probe | Extract UTF-16LE note text & section titles, Save As `.md`/`.docx` | **Basic** |

### Category 8: Mail, Contacts & Calendar / PIM (6)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `EML` | Mail & PIM Studio | **Tier 1** | RFC 5322 / MIME multipart header, body & attachment parser | Compose/edit headers & body, Native Save `.eml`, Export `.html`/`.pdf` | **Full** |
| `MBOX` | Mail & PIM Studio | **Tier 1** | `From ` mailbox splitter + indexed message list | Browse threads, extract attachments, append/export `.eml` & Save `.mbox` | **Full** |
| `VCF` | Mail & PIM Studio | **Tier 1** | vCard 2.1/3.0/4.0 (`FN`/`N`/`TEL`/`EMAIL`/`ORG`/`ADR`) | Add/edit/delete contacts, Native Save `.vcf`, Export `.csv` | **Full** |
| `ICS` | Mail & PIM Studio | **Tier 1** | iCalendar RFC 5545 (`VEVENT`/`VTODO`/`VALARM`) | Add/edit/delete events, Native Save `.ics`, Export `.csv`/`.pdf` | **Full** |
| `MSG`, `OFT` | Mail & PIM Studio | **Tier 2** | Pure-.NET OLE2 MAPI `__substg1.0_*` Unicode/CP1252 property reader | View headers/HTML/RTF/attachments, Save As `.eml` / `.txt` | **Basic** |

### Category 9: Vector Graphics, Diagrams & CAD (14)
| Extension | Family / Studio | Tier | Open Engine | Save / Export Support | Toolbox |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `SVG` | Vector & CAD Studio | **Tier 1** | Split XML editor + `WebView2` / WinUI vector stage | Edit paths/attrs, Native Save `.svg`, Export `.png` / `.pdf` | **Full** |
| `DXF` | Vector & CAD Studio | **Tier 1** | `DxfDrawingParser` (ENTITIES, LINE/CIRCLE/ARC/POLYLINE/TEXT, Layers) | Toggle layers, add/edit entities, Native Save `.dxf`, Export `.svg`/`.pdf` | **Full** |
| `ODG` | Vector & CAD Studio | **Tier 1** | ODF Draw ZIP `content.xml` (`draw:page`, shapes, SVG paths) | Render shapes, edit text/geometry, Native Save `.odg`, Export `.svg`/`.pdf` | **Full** |
| `VSDX`, `VSDM` | Vector & CAD Studio | **Tier 2** | OOXML Visio ZIP (`visio/pages/page*.xml` + masters) | Render diagram shapes/connectors, Save As `.svg`/`.pdf` (plus macro guard on `.vsdm`) | **Basic** |
| `PLT` | Vector & CAD Studio | **Tier 2** | HPGL/2 plotter command parser (`IN;PU;PD;PA;PR;CI;LB`) -> SVG | Render plotter vector paths, Save As `.svg` / `.pdf` | **Basic** |
| `WMF`, `EMF` | Vector & CAD Studio | **Tier 2** | Windows GDI+ `System.Drawing.Imaging.Metafile` native rasterizer | Render crisp zoomable vector preview, Save As `.png` / `.pdf` | **Basic** |
| `AI` | Vector & CAD Studio | **Tier 2** | `%PDF-` Illustrator stream router (or legacy PostScript fallback) | Opens PDF-compatible artboards directly in PDF Studio; Save As `.pdf`/`.svg` | **Basic** |
| `DWG`, `VSD`, `CGM`, `XAR`, `CDR` | Vector & CAD Studio | **Tier 3** | Signature/version parser (`AC10xx` DWG, OLE2 VSD, Binary CGM, `XARA`, `RIFF CDR`) + embedded preview/BMP/SVG extractor | Inspect CAD/diagram header, render embedded preview if present, Export `.png` or bridge `.svg`/`.pdf` | **Basic** |

---

## 5. Windows Delivery Roadmap (4 Sprints: `3.9.0`–`3.12.0`)

| Release | Work Package ID | Owning Phases | Scope & Acceptance Gate |
| :--- | :--- | :--- | :--- |
| **`Makaw 3.9.0`** | `WD-FOLIO-390` | Phase 4 / 15 | **Delivered (`3.9.0`)** · Static registry for all 168 format tokens; 9 scrollable Folio Category pills; complete `OdfDocumentService` (full CRUD + native Save for `ODT`/`OTT`/`FODT`, `ODS`/`OTS`/`FODS`, `ODP`/`OTP`/`FODP`, `ODG`); `RtfWriter` + `AbiWordService` (`ABW`/`ZABW`); `DIF`/`SYLK`/`SLK`/`GNUMERIC` writers; OOXML template instantiation & macro-safe handling (`DOCM`/`DOTX`/`DOTM`/`XLSM`/`XLTX`/`XLTM`/`PPTM`/`POTX`/`POTM`/`PPSX`/`PPSM`). Host **10/10**, UIA **6/6**, **10/10** regressions, idle perf `1632 ms` median / `1844 ms` P95. |
| **`Makaw 3.10.0`** | `WD-FOLIO-3100` | Phase 4 / 10 | **Delivered (`3.10.0`)** · All 29 markup/web/XML formats full Jot CRUD (`RST`, `ADOC`/`ASCIIDOC`, `ORG`, `WIKI`/`MEDIAWIKI`, `TEXTILE`, `POD`, `MAN`/`ROFF`/`TROFF`/`GROFF`, `DOCBOOK`, `DITA`, `SGML`), live `XslCompiledTransform` runner (`XML` + `XSL`/`XSLT`), MHTML MIME packer/unpacker; Screenplay/Notes Studio (`FDX`, `FOUNTAIN`, `ENEX` native CRUD + `IDML`/`SCRIV`/`CELTX` readers); Full Mail/PIM CRUD (`EML`, `MBOX`, `VCF`, `ICS` editors + `MSG`/`OFT` OLE2 MAPI reader). Host **10/10**, UIA **6/6**, **11/11** regressions, perf `1379 ms` median / `1499 ms` P95. |
| **`Makaw 3.11.0`** | `WD-FOLIO-3110` | Phase 4 / 10 / 18 | **Delivered (`3.11.0`)** · `FDF`/`XFDF` form editor + `PDF/A`, `PDF/X`, `PDF/E`, `PDF/UA` profile conformance inspector; `XPS`/`OXPS` XML->SVG renderer; `EPUB` repacker + `FB2` full CRUD + DRM-free `MOBI`/`AZW`/`AZW3`/`AZW4`/`PDB`/`PRC`/`TCR` PalmDB reader + `CBZ`/`CBT` packer & `CBR`/`CB7`/`CBA` viewer; Vector/CAD Studio (`SVG` split editor, `DXF` writer, `VSDX`/`VSDM`, `PLT` HPGL renderer, Windows GDI+ `WMF`/`EMF` renderer, `AI` `%PDF-` router). Host **10/10**, UIA **6/6**, **12/12 first-pass** regressions, perf `1761 ms` median / `2308 ms` P95 (under Gradle/Defender load). |
| **`Makaw 3.12.0`** | `WD-FOLIO-3120` | Phase 4 / 15 | **Delivered (`3.12.0`, 4/4 Complete)** · Pure-.NET structured legacy parsers (`HWPX`/`KWD`/`SXW`/`STW`/`UOT` -> Docs, `KSP`/`SXC`/`STC`/`UOS`/`XLSB`/`WK1`/`WKS`/`WB1`/`WB2` -> Sheets w/ 1-based cell coords, `SXI`/`STI`/`UOP` -> Slides) + `BinaryRecoveryService.cs` (`DWG` `AC10xx`, `CDR` thumbnails, iWork `QuickLook/Preview.pdf`, `PS`/`EPS`/`DJVU`, `ONE`/`INDD`/`QXP`/`WPD`/`HWP`, DRM fail-closed `LRX`/`KFX`, Save As `.md`/`.docx`/`.pdf`/`.csv`) + opt-in `FolioToolchainBridgeService.cs` (`soffice`, `ebook-convert`, `gswin64c -dSAFER`, `7z`). Host **10/10** (all 168 tokens verified), UIA **6/6** (`415 ms` clean exit), **13/13** regressions (`12/13` first pass + clean retry), perf `1836 ms` median / `2781 ms` P95 / `154.93 MB` RSS / `10/10` zero exits. |

---

## 6. Android Handoff (Gaps Not Yet Covered on Android)

Android (`lib/features/documents/domain/document_format_registry.dart`) already catalogs ~145 document extensions for **read-only viewing / recovery cards**, and tracks initial DOCX/Sheets/Slides/LaTeX/Jot/PDF-notes/EPUB-notes parity under `AN-PARITY-DOCS`..`AN-PARITY-EPUBNOTES` in [CROSS_PLATFORM_PARITY_AUDIT.md](CROSS_PLATFORM_PARITY_AUDIT.md). The following **7 new parity gaps** are **not yet covered** in the Android backlog and are queued for Hexadigitall to pick up on Android:

| ID | Gap on Android | Target Android Surface |
| :--- | :--- | :--- |
| `AN-PARITY-ODF` | Full OpenDocument CRUD + native Save (`ODT`/`OTT`/`FODT`, `ODS`/`OTS`/`FODS`, `ODP`/`OTP`/`FODP`, `ODG`) + `RTF`/`ABW`/`ZABW`/`DIF`/`SYLK`/`GNUMERIC` write parity | `document_viewer_page.dart`, `spreadsheet_viewer_page.dart`, `slide_viewer_page.dart` |
| `AN-PARITY-MARKUP` | Live structural preview & CRUD for technical markup (`RST`, `ADOC`/`ASCIIDOC`, `ORG`, `WIKI`/`MEDIAWIKI`, `TEXTILE`, `POD`, `MAN`/`ROFF`/`TROFF`/`GROFF`, `DOCBOOK`, `DITA`, `SGML`) + XSLT (`XSL`/`XSLT`) & MHTML (`MHTML`/`MHT`) save | `text_viewer_page.dart`, `document_to_html.dart` |
| `AN-PARITY-SCRIPT` | Screenplay (`FDX`, `FOUNTAIN`, `CELTX`) + Knowledge Notes (`ENEX`, `IDML`, `SCRIV`) structured editors & PDF/modern export | `document_viewer_page.dart`, `text_viewer_page.dart` |
| `AN-PARITY-PIMCRUD` | Full CRUD & Save for `EML`, `MBOX`, `VCF`, `ICS` (compose/edit/delete contacts, events, messages) + `MSG`/`OFT` save-as `.eml` | `pim_viewer_page.dart` |
| `AN-PARITY-EBOOKCRUD` | PDF Forms (`FDF`/`XFDF`) + PDF conformance inspection (`PDF/A`/`X`/`E`/`UA`) + `FB2` CRUD + `EPUB`/`CBZ`/`CBT` editing/repack | `pdf_viewer_page.dart`, `epub_viewer_page.dart`, `comic_viewer_page.dart` |
| `AN-PARITY-VECTORCRUD` | `SVG` split edit/save + `DXF` save + `VSDX`/`PLT` HPGL rendering + `WMF`/`EMF` fallback + `AI` PDF-stream routing | `vector_cad_viewer_page.dart` |
| `AN-PARITY-RECOVERY` | Structured legacy parsers (`HWPX`/`KWD`/`SXW`/`XLSB`/`WK1`/`WB1`/`SXI`), binary recovery inspector (`DWG`/`CDR`/`PAGES`/`NUMBERS`/`KEY` QuickLook PDF/`PS`/`EPS`/`DJVU`/`ONE`/`INDD`), DRM fail-closed (`LRX`/`KFX`), and Save Recovered `.md`/`.docx`/`.pdf`/`.csv` | `DocumentFormatRegistry`, `DocumentToHtml`, `document_viewer_page.dart` |
| `AN-PARITY-PHOTOSTUDIO` | **Iris Non-Destructive Photo Studio & Echo 5-Band Hardware DSP Equalizer parity** (non-destructive filters, crop presets, flip, rotate, annotations, undo/redo, lossless copy export from Windows `3.8.1`) | `photo_viewer_page.dart`, `music_player_page.dart` |
| `AN-PARITY-MEDIAUX` | **Lounge & Iris Craft 2.0 Visual/UX elevation** (`16:9` Continue Watching hero shelf, Echo track-row artwork/format pills/active EQ bar, Cinema HUD polish, Iris `1:1` tiles + Lightbox bottom filmstrip & Before/After split compare per [MEDIA_UX_DESIGN_SPEC.md](MEDIA_UX_DESIGN_SPEC.md)) | `media_library_page.dart`, `music_player_page.dart`, `video_player_page.dart`, `photo_viewer_page.dart` |
