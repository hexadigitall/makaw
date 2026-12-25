# WD2-FILES-BROWSE — native Windows Files QA

This is the read-only Files tool in Documents, not a sixth workspace or a release. It shows one local folder at a time, lists only eligible entries, and opens PDFs in the existing Reader. No indexing, mutations, non-PDF viewing, network folders or durable folder history. The [actual installed evidence](../../../SPRINT_TRACKER.md#wd2-files-preview) and [production tool design](../../../WINDOWS_TOOL_DELIVERY.md#wd2-shell-home-documents) are separate.

## Try the registered preview on this laptop

1. Open **Makaw Files QA** from Start (not **Makaw Desktop QA**, **Makaw Reader Picker QA**, or **Makaw Picker Focus QA**). Current stage: `D:\Makaw-QA\WD2-files-preview-003\app`, using a disposable profile in `D:\Makaw-QA\WD2-files-operator-003`. No PDF association or default is set by this preview.
2. From Home choose **Open Folder…**, or use the File menu / `Ctrl+Shift+O`. First try Escape; focus should return and Home should remain intact. Open again and enter `D:\Makaw-QA\WD2-files-operator-003\Library collection` in the native picker. Expected: `Empty folder`, `Research`, and `Notes.txt`, not the four generated metadata/credential files. **Up** at the chosen root is unavailable.
3. With keyboard and pointer in separate passes, open `Empty folder` and check the empty message, go **Up**, then open `Research`. `Notes.txt` may be selected but cannot open. In Research, choose `Reference.pdf` (Enter/double-click or **Open selected**); Reader shows page 1 of 2. Choose **Files** in Documents; Research and the selected file should be unchanged. **Refresh** must keep the eligible selection. Use only disposable files for moved/denied cases.
4. At 700 / 1280 / 1600 logical px, verify named controls, order, selection, readable text and no unintentional workspace switch. With Narrator verify folder/result name, selected row, disabled actions, status/error announcements and focus return. Repeat physical Snap/mixed DPI as hardware allows. Close normally and reopen; a fresh folder choice is currently expected. Verify before/after fixture hashes against `D:\Makaw-QA\WD2-files-operator-003\fixture.json`.

Record package digest, display/DPI, input route, outcomes and any failure in the sprint ledger. Do not infer the older Reader's Cancel-focus outcome from this different artifact.

## Reproduce the automated checks

Use a normal interactive Windows desktop with the target preview closed, the pinned .NET SDK and Developer Mode for the development registration. Use fresh output and profile paths. The registration script will not replace an existing Files QA; close and review that exact identity before changing the development registration. Do not remove another QA package or alter Explorer defaults.

```powershell
# Run from the repository root. Use fresh D: destinations.
.\desktop\windows\Build-QA.ps1 -FilesPreview -TempDirectory 'D:\Makaw-QA\tmp' `
    -OutputDirectory 'D:\Makaw-QA\WD2-files-preview-next'
.\tool\qa\windows_files\Register-FilesPreview.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD2-files-preview-next' `
    -OperatorProfile 'D:\Makaw-QA\WD2-files-operator-next\profile'
.\tool\qa\windows_files\Test-InstalledFiles.ps1 `
    -ArtifactDirectory 'D:\Makaw-QA\WD2-files-preview-next' `
    -RunDirectory 'D:\Makaw-QA\WD2-files-proof-next'
```

`Test-InstalledFiles.ps1` drives exact-package UI Automation and the positively identified native Folder picker. It never sends global keyboard/mouse input. It refuses a mismatched owner/PID/schema or non-foreground picker, retains partial `files-ui.json`, and closes only the verified QA windows. It uses a new profile, restores the operator marker, compares source hashes, verifies persisted Reader state and checks that other registrations/PDF handlers did not change. Accessibility and signed lifecycle remain separate.

The package-free host project builds the exact Files adapter and filter on Windows. Use the same D: temp/.NET/NuGet settings as `Build-QA.ps1`, with `dotnet build tool/qa/windows_files/FolderBrowser.Tests.csproj --artifacts-path D:/Makaw-QA/<fresh>/dotnet -o D:/Makaw-QA/<fresh>/runner`, then run `FolderBrowser.Tests.dll` with one fresh D: fixture subdirectory. Local symlink creation requires a permitted Developer Mode or suitable test account. The nine cases include filtering, containment, no recursion, missing paths, the 1,000 visible row and 5,000 inspection limits, cancellation and unchanged source bytes.
