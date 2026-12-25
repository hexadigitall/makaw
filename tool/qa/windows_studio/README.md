# WD3C-PROJECT / WD3C-EDITOR — native Windows Studio preview

Open **Makaw Studio QA** from Start. Select **Open Project…**, then choose the disposable folder `D:\Makaw-QA\WD3C-studio-operator-002\Project Atlas — demo`. Open **src** and then **Welcome.md** from **Project Explorer** using double-click, Enter, or the **Open** button. Edit a line, select **Save** or press **Ctrl+S** while the editor has focus, and reopen the file from disk to see the exact saved text. **Parent folder** stops at the chosen project. Refresh rereads the current folder; it never silently reloads your buffer.

- The right pane is a native multiline editor for commonly used **UTF-8** text/source extensions (up to **256 KiB**, optional BOM, all LF or all CRLF per file). The buffer state names its format and whether changes are unsaved. Unsupported or protected files are not edited. Windows local fixed NTFS only for this preview; no network, links, hard-linked files or cloud placeholders. Nothing in a project runs automatically.
- **Ctrl+S** and **Ctrl+W** require editor focus, not a selected Explorer row. The Studio menu and toolbar act on the open buffer. **Reload from Disk** and **Close File** are in the Studio menu or the toolbar overflow. A dirty reload, file/project switch or close requires **Discard draft**; **Keep editing** leaves the buffer alone. A conflict cannot be force-overwritten. Copy out your draft first if you need to merge manually with changes on disk.
- **Home** (`Ctrl+1`) and **Studio** (`Ctrl+5`) share the window. Switching between them keeps the current project, selection and buffer while the app is open. There is no project/draft restore after restart today. The divider (Left/Right when focused) resizes the Explorer. Only the selected folder is browsed; no background scan, recent-history write, rename, move, delete, create, or Save As.

## Hands-on checks still needed

Use only this disposable sample. Verify the Editor/Explorer focus order, keyboard and pointer resizing, native clipboard and IME, Narrator's labels and dirty/error announcements, enlarged text, high contrast, mixed DPI and Snap. Close the document using `Ctrl+W` while dirty, then keep editing. Verify the pane splitter is usable at a narrow width without losing the editor. Use the generated fixtures if simulating an external edit. The scripted read-only refusal is not NTFS ACL revoke/regrant or interrupted-write recovery. The preview pins normal directory handles, checks file identity/hash, flushes a sibling scratch file and uses Windows replacement; hostile concurrent pathname swaps, power loss and metadata/migration breadth are still production gates.

## Rebuild and verify

Run from the repository root in a PowerShell 7.3+ interactive desktop session. Use fresh D: paths and Windows Developer Mode. Close **Makaw Studio QA** before testing. Do not launch any other Studio QA session while the disposable proof is active.

```powershell
$env:TEMP = 'D:\Makaw-QA\tmp'; $env:TMP = $env:TEMP
$env:DOTNET_CLI_HOME = 'D:\develop\dotnet-home'
$env:NUGET_PACKAGES = 'D:\develop\nuget\packages'
$env:NUGET_HTTP_CACHE_PATH = 'D:\develop\nuget\http-cache'
$env:NUGET_SCRATCH = 'D:\Makaw-QA\tmp\NuGetScratch'
& 'D:\develop\dotnet-10.0.405\dotnet.exe' run --project .\tool\qa\windows_studio\Studio.Tests.csproj `
  -- 'D:\Makaw-QA\WD3C-studio-host-next'
.\desktop\windows\Build-QA.ps1 -StudioPreview -TempDirectory $env:TEMP `
  -OutputDirectory 'D:\Makaw-QA\WD3C-studio-preview-next'
.\tool\qa\Register-NativePreview.ps1 -Preview Studio `
  -ArtifactDirectory 'D:\Makaw-QA\WD3C-studio-preview-next' `
  -OperatorProfile 'D:\Makaw-QA\WD3C-studio-operator-next\profile'
.\tool\qa\windows_studio\Test-InstalledStudio.ps1 `
  -ArtifactDirectory 'D:\Makaw-QA\WD3C-studio-preview-next' `
  -RunDirectory 'D:\Makaw-QA\WD3C-studio-proof-next'
```

The registration script refuses to replace an existing Studio QA identity. The test verifies the exact installed staged payload, uses only generated text, restricts picker and shortcut input to the verified foreground target, and restores the original QA profile marker. It does not change another Makaw identity or a default handler. See the [Studio receipt](../../../SPRINT_TRACKER.md#wd3c-studio-preview) and [remaining Studio design and test exits](../../../WINDOWS_TOOL_DELIVERY.md#wd3c-studio). Terminal, multi-file tabs, project-wide search and file CRUD, Git and Run/Preview are separate work packages. This is not a signed Windows release.
