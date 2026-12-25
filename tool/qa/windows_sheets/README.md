# Windows Sheets intake · WD2-READER-SHEETS

This is host-level input handling for the native Documents grid, not a user-facing build. The caller must provide a trusted read-only stream. CSV uses comma, TSV uses tab, and both accept CSV-style escaped double quotes and quoted multiline values. UTF-8 with or without a BOM is supported. There is no delimiter guessing, header promotion, type coercion or formula evaluation; each field remains literal text. At the data boundary a missing field differs from an explicit empty field.

Bounds: 8 MiB input, 3 Mi UTF-16 code units, 10,000 records, 256 columns, 120,000 fields and 8,192 UTF-16 code units per field. An over-limit or malformed file is rejected rather than clipped. The source stream remains owned by the caller and its original position is restored.

From the repository in PowerShell 7.3+:

```powershell
./tool/qa/windows_sheets/Test-HostDelimitedSheets.ps1 -RunDirectory 'D:\Makaw-QA\WD2-sheets-delimited-host-002'
```

Use a fresh D: run folder. The original 22/22 proof is retained in `D:/Makaw-QA/WD2-sheets-delimited-host-001`. Next: owned-file Windows routing and installed native grid with accessible row/column labels, selection, copy and hash-bound cell anchors; XLSX and Google Sheets have separate exits.
