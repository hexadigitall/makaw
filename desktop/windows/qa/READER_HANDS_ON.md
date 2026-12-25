# DA1 / WD1 — hands-on Windows Reader proof

Use the Windows desktop directly in a normal, non-elevated session with a physical keyboard and mouse and Windows Narrator. Run the single-display checks first if a second display is unavailable. UI Automation or injected input does not count. The two packages below are already development-registered. Do not reinstall them, use personal files, or change the default PDF association.

## Pick the installed artifact

Run one identity at a time, with its own fixtures, disposable profile and `results.md`. A result on one build does not qualify the other.

| Run | Installed app | Checks | Staged evidence |
| --- | --- | --- | --- |
| **Picker and Cancel focus (first)** | **Makaw Picker Focus QA** (`Hexadigitall.Makaw.DesktopReaderPickerFocusQA`, no PDF association) | 2, 3, 6: physical File menu/picker, focus, Narrator, Explorer drop and source integrity. Open from Start; do not test Open With on this identity. | `D:/Makaw-QA/DA1-winui-reader-picker-focus-manual-001` |
| **Activation and placement** | **Makaw Desktop QA** (`Hexadigitall.Makaw.DesktopQA`, earlier association-enabled build) | 1, 4, 5, 6: Explorer Open With, keyboard, Snap/undock/restore, missing-source recovery and source integrity. Do not use this build to verify the picker repair. | `D:/Makaw-QA/DA1-winui-reader-manual-001` |

### Verify the package and switch to a disposable profile

Close the selected app normally. In a non-elevated PowerShell session, run the following (set `$lane` for that run) and keep the session open for cleanup. Do not proceed if a check fails. The selected app must be closed whenever its marker changes.

```powershell
$ErrorActionPreference = 'Stop'
$lane = 'picker'  # 'picker' or 'activation'
switch ($lane) {
    'picker' {
        $run = 'D:\Makaw-QA\DA1-winui-reader-picker-focus-manual-001'
        $packageName = 'Hexadigitall.Makaw.DesktopReaderPickerFocusQA'
    }
    'activation' {
        $run = 'D:\Makaw-QA\DA1-winui-reader-manual-001'
        $packageName = 'Hexadigitall.Makaw.DesktopQA'
    }
    default { throw 'Unknown DA1 run.' }
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isElevated = [Security.Principal.WindowsPrincipal]::new($identity).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isElevated) { throw 'Use non-elevated PowerShell on the Windows desktop.' }
$pre = Get-Content -LiteralPath (Join-Path $run 'preflight.json') -Raw | ConvertFrom-Json
$app = $pre.installLocation
$build = Get-Content -LiteralPath $pre.readerBuildEvidence -Raw | ConvertFrom-Json
$exe = Join-Path $app 'Makaw.Desktop.exe'
$marker = Join-Path $app 'qa-profile.txt'
$backup = Join-Path $run 'previous-qa-profile.txt'
$pkg = Get-AppxPackage -Name $packageName
if (!$pkg.IsDevelopmentMode -or $pkg.PackageFullName -ne $pre.package -or $pkg.InstallLocation -ine $app) {
    throw 'Unexpected QA registration.'
}
if ((Get-FileHash -LiteralPath $exe).Hash -ne $pre.artifactSha256.exe -or
    (Get-FileHash -LiteralPath (Join-Path $app 'Makaw.Desktop.dll')).Hash -ne $pre.artifactSha256.assembly -or
    (Get-FileHash -LiteralPath $build.package).Hash -ne $pre.artifactSha256.msix -or
    ($pre.artifactSha256.manifest -and
     (Get-FileHash -LiteralPath (Join-Path $app 'AppxManifest.xml')).Hash -ne $pre.artifactSha256.manifest)) {
    throw 'Reader payload does not match the staged evidence.'
}
if (Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe) {
    throw 'Close the selected QA app normally first.'
}
foreach ($scope in 'Process', 'User', 'Machine') {
    if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) {
        throw 'A QA profile environment override is set. Use a session without the override.'
    }
}
foreach ($entry in $pre.fixtureSha256.PSObject.Properties) {
    $path = Join-Path (Join-Path $run 'fixtures') $entry.Name
    if ((Get-FileHash -LiteralPath $path).Hash -ne $entry.Value) {
        throw "Synthetic fixture does not match: $($entry.Name)"
    }
}
if ((Get-FileHash -LiteralPath $marker).Hash -ne $pre.priorMarkerSha256 -or
    (Test-Path -LiteralPath $backup) -or @(Get-ChildItem -LiteralPath $pre.profile -Force).Count -ne 0) {
    throw 'Run requires the unchanged staged marker and a fresh profile.'
}
[IO.File]::Copy($marker, $backup)
[IO.File]::WriteAllText($marker, $pre.profile)
```

## Run and record

In that run’s `results.md`, record **PASS**, **FAIL** or **BLOCKED** per applicable check and what you actually saw or heard. On the earlier activation sheet, mark checks 2 and 3 out of scope and point to the separate Picker Focus QA receipt. The earlier Reader Picker QA receipt is baseline history, not a sign-off for this fix. Record the operator, times, installed build and actual Windows display scales. Save screenshots or recordings only in the run directory.

| Check | App | What to do and what to verify |
| --- | --- | --- |
| **1. Keyboard and Explorer activation** | Desktop QA | In Explorer, open the run's `fixtures\Harbour report.pdf` with **Open with → Makaw Desktop QA** (choose **Just once** if prompted). It opens on page 1 of 2. With physical keys, press `Ctrl+F`, type `Harbour marker ultraviolet`, and press Enter. Focus should reach the find box and the hit should be on page 2. Press `Ctrl+D` to bookmark it. Use `Ctrl+P` to reach the Recent filter, then return with `Ctrl+3`; page 2 must remain available without a new window. Later, repeat **Open with** on another fixture with the app already running; it should use the same window. |
| **2. File menu, native picker and Explorer drop** | Picker Focus QA | Open from Start. Use **File → Open File…** to select `Harbour report.pdf`; find and bookmark page 2 as in check 1. Remove and re-add the bookmark from **Edit** and the viewport’s context menu; verify the toolbar, menu and context menu agree. Tab to Documents **Open File…**, press Enter, then Escape. Confirm focus returns to that same button without another Tab and that the file, page and bookmark did not change. Also cancel a `Ctrl+O` invocation and verify focus is usable in the current workspace. Select `Project notes.pdf` through the menu in the same window. Drag `Harbour report.pdf` from Explorer into the window; it should return to page 2. Drop the synthetic `Password export.pdf`; expect a refusal, no reader change and no Recent entry. |
| **3. Narrator, focus and feedback** | Picker Focus QA | Turn on Windows Narrator. Using only the physical keyboard, navigate Home, Recent and Documents, run the find operation, and use **Details → Read page text**. Record the actual spoken names, focus order, page/selection and status feedback, and whether Narrator can read the known phrase in the text view. Verify focus returns to a usable control after both Cancel and selection and when switching workspaces. Restore the operator’s original Narrator setting. Record silent, duplicate or misleading announcements as failures, not as UI Automation passes. |
| **4. Mixed DPI, Snap, undock and window restore** | Desktop QA | In Windows display settings use **Extend** and two different scales, for example 100% and 150%. Snap the Reader using the physical keyboard on one display and drag-to-edge on the other, observing the shell and page 2 through Home → Documents. Check focus, pane access and hit targets after crossing displays. With the Reader on the secondary display, physically disconnect it; the window must remain reachable without losing the page or bookmark. Record placement and maximize state, close normally, and reopen while still disconnected. Verify the restored window is usable on the remaining display. Restore the operator's display configuration after the test. |
| **5. Ordinary close and missing-source recovery** | Desktop QA | End on `Harbour report.pdf`, page 2 with the bookmark, then close with the title-bar close button. Relaunch from Start. With only the synthetic fixture, temporarily rename the file in Explorer, choose **Continue**, and record the missing-source message. Restore its original name and choose **Continue** again; it must open the same source on page 2 with the bookmark. Record actual exit/relaunch behavior and any matching Application Error 1000 for this package during the run. |
| **6. Source integrity and cleanup** | Both, separately | Close the app normally and run the cleanup below. Confirm the generated fixture hashes match the baseline and the previous marker was restored. Do not move or delete other runs' evidence. |

If only one display is available, record the single-display observations but mark check 4 **BLOCKED**. Keep DA1 open until the physical checks and the remaining architecture evidence are reviewed. This isn't signed MSIX or Windows release qualification.

## Restore the original QA profile

After the final close, in the same PowerShell session:

```powershell
if (Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe) {
    throw 'Close the selected QA app normally first.'
}
if ((Get-Content -LiteralPath $marker -Raw).Trim() -ine $pre.profile -or
    (Get-FileHash -LiteralPath $backup).Hash -ne $pre.priorMarkerSha256) {
    throw 'The marker or backup changed; do not overwrite it.'
}
[IO.File]::Copy($backup, $marker, $true)
if ((Get-FileHash -LiteralPath $marker).Hash -ne $pre.priorMarkerSha256) {
    throw 'The previous QA marker did not restore.'
}
$fixtureResults = @(foreach ($entry in $pre.fixtureSha256.PSObject.Properties) {
    $path = Join-Path (Join-Path $run 'fixtures') $entry.Name
    $actual = if (Test-Path -LiteralPath $path -PathType Leaf) { (Get-FileHash -LiteralPath $path).Hash }
    [pscustomobject]@{ file = $entry.Name; expected = $entry.Value; actual = $actual; match = ($entry.Value -eq $actual) }
})
ConvertTo-Json -InputObject $fixtureResults | Set-Content -LiteralPath (Join-Path $run 'fixture-integrity.json') -Encoding utf8
if ($fixtureResults | Where-Object { !$_.match }) { throw 'A fixture is missing or changed.' }
```
