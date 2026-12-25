# Makaw DOCX QA · native Windows Documents

The installed development preview is named **Makaw DOCX QA** in Start. It reads local DOCX body text, headings and simple tables (not Word layout), and keeps the PDF path. It does not set file associations, edit, print or narrate DOCX.

## Exact evidence

- Host: `D:/Makaw-QA/WD2-docx-host-001/evidence.json` (17/17 reflow cases and 19/19 Office intake regression cases).
- Registration: `D:/Makaw-QA/WD2-docx-preview-003/registration-evidence.json`.
- Installed: `D:/Makaw-QA/WD2-docx-proof-004/docx-ui.json` (10/10 scripted checks at 96 DPI); earlier non-passes are retained. [Sprint receipt](../../../SPRINT_TRACKER.md#office-delivery-evidence).

Re-run only from the interactive Windows session after closing **Makaw DOCX QA**. Use the exact registered stage and a fresh D: run folder. The runner checks package bytes, temporarily switches to a disposable QA profile and restores the operator marker when the isolated app has exited. Review the JSON even if the runner returns an error.

```powershell
./tool/qa/windows_docx/Test-InstalledDocx.ps1 -ArtifactDirectory 'D:\Makaw-QA\WD2-docx-preview-003' -RunDirectory 'D:\Makaw-QA\WD2-docx-proof-005'
```

## Hands-on check after the installed receipt

Start **Makaw DOCX QA** from Start, not the PDF QA app. Open **`D:\Makaw-QA\WD2-docx-proof-004\Original field journal.docx`** (the unchanged fixture with the table, or a local, nonprivate fixture you own). Use **Ctrl+F**, type **cobalt hinge**, and press **Enter**. Check the match in the table, select/copy text, use **Ctrl+D** to bookmark, and open **Details** with **Ctrl+I**. Close normally, reopen and use **Continue on section 2**. Repeat the in-session **Back to Files** path with mouse and keyboard. Use Narrator and a narrow window, then record the exact artifact, DPI/theme, input route and result. Do not write the source file or change the default handler. A synthetic UIA pass does not close these checks.
