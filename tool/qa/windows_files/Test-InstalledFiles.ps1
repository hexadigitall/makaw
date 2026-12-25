#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ArtifactDirectory, [Parameter(Mandatory)][string]$RunDirectory)
$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'
$env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ($stage -notlike 'D:\Makaw-QA\*' -or $run -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $run) -or
    $run.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Use a D: QA stage and a fresh, separate run.' }
[IO.Directory]::CreateDirectory($run) | Out-Null
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$readerQa = Join-Path $repo 'desktop\windows\qa'
$fixture = Join-Path $run 'Library collection'
$child = Join-Path $fixture 'Research'
$profile = Join-Path $run 'profile'
$app = Join-Path $stage 'app'
$exe = Join-Path $app 'Makaw.Desktop.exe'
$marker = Join-Path $app 'qa-profile.txt'
$identity = 'Hexadigitall.Makaw.DesktopFilesQA'
$proc = $null
$h = [IntPtr]::Zero
$changedMarker = $false
$result = [ordered]@{ startedAt = (Get-Date).ToString('o'); scope = 'Installed development payload; exact-window UIA/owned picker, no global input or human accessibility claim.'; phase = 'preflight'; checks = @(); passed = $false }

function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Files-Processes { Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe }
function Get-Preservation {
    $key = Get-Item -LiteralPath 'Registry::HKEY_CLASSES_ROOT\.pdf\OpenWithProgids' -ErrorAction SilentlyContinue
    [ordered]@{
        otherPackages = @(Get-AppxPackage -Name 'Hexadigitall.Makaw.*' | Where-Object Name -CNE $identity | Sort-Object Name | ForEach-Object {
            $otherMarker = Join-Path $_.InstallLocation 'qa-profile.txt'
            [ordered]@{ name = $_.PackageFullName; location = $_.InstallLocation; manifest = Sha (Join-Path $_.InstallLocation 'AppxManifest.xml'); marker = if (Test-Path -LiteralPath $otherMarker) { Sha $otherMarker } }
        }); defaultPdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
        openWith = @(if ($key) { $key.GetValueNames() | Sort-Object })
    } | ConvertTo-Json -Depth 7 -Compress
}
function Wait-State([string]$Description, [scriptblock]$Check, [int]$Seconds = 14) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $value = & $Check; if ($value) { return $value } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out waiting for $Description."
}
function Control([string]$Id, [string]$Name = '') {
    $a = [System.Windows.Automation.AutomationElement]
    $cond = [System.Windows.Automation.PropertyCondition]::new($a::AutomationIdProperty, $Id)
    $control = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if ($control -and $control.Current.ProcessId -eq $proc.Id -and !$control.Current.IsOffscreen -and (!$Name -or $control.Current.Name -ceq $Name)) { $control }
}
function Enabled([string]$Id) { $el = Control $Id; $el -and $el.Current.IsEnabled }
function Invoke-Control([string]$Id) {
    $el = Control $Id
    if (!$el -or !$el.Current.IsEnabled) { throw "No enabled control $Id in Files QA." }
    $pattern = $null
    if ($el.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke(); return }
    if ($el.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { $pattern.Toggle(); return }
    throw "Control $Id has no allowed invocation pattern."
}
function Row([string]$Name) {
    $list = Control 'FilesList'
    if (!$list) { return }
    $a = [System.Windows.Automation.AutomationElement]
    $condition = [System.Windows.Automation.PropertyCondition]::new($a::NameProperty, $Name)
    $matches = $list.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition)
    foreach ($el in $matches) {
        if ($el.Current.ProcessId -ne $proc.Id -or $el.Current.IsOffscreen) { continue }
        $row = $el
        for ($i = 0; $i -lt 5 -and $row; $i++) {
            $pattern = $null
            if ($row.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$pattern)) { return $pattern }
            if ($row.Equals($list)) { break }
            $row = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($row)
        }
    }
}
function Select-Row([string]$Name) {
    $item = Wait-State "visible generated row $Name" { Row $Name }
    $item.Select()
    Wait-State "selection of $Name" { (Row $Name).Current.IsSelected } | Out-Null
}

try {
    $build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $registration = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    $manifest = Join-Path $app 'AppxManifest.xml'
    if (!$pkg -or $pkg.InstallLocation -ine $app -or !$pkg.IsDevelopmentMode -or $pkg.Status -ne 'Ok' -or
        $pkg.PackageFullName -cne $registration.packageFullName -or !$registration.originalRegistrationsAndPdfHandlerUnchanged -or
        $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
        (Sha $manifest) -cne $build.sourceFileSha256.'packaging\AppxManifest.Files.xml' -or (Sha $exe) -cne $build.exeSha256 -or
        (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or (Sha $build.package) -cne $build.msixSha256 -or
        [IO.File]::ReadAllText($marker) -cne $registration.profile -or $registration.profile -notlike 'D:\Makaw-QA\*') {
        throw 'Use the exact registered, association-free Files QA payload and its D: profile.'
    }
    foreach ($scope in 'Process','User','Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'Remove the QA profile override before testing.' }
    }
    if (![Environment]::UserInteractive -or (Get-Process -Id $PID).SessionId -eq 0 -or (Files-Processes)) { throw 'Use the interactive desktop with Files QA closed.' }
    $result.package = $pkg.PackageFullName
    $result.msixSha256 = $build.msixSha256
    $before = Get-Preservation
    Add-Type -Path (Join-Path $readerQa 'NativeProbe.cs')
    Add-Type -Path (Join-Path $PSScriptRoot 'FolderPickerProbe.cs')
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    [IO.Directory]::CreateDirectory($child) | Out-Null
    $first = Join-Path $child 'Reference.pdf'
    $stale = Join-Path $child 'Stale.pdf'
    $moved = Join-Path $run 'Moved fixture.pdf'
    & py.exe -3 -I -B (Join-Path $readerQa 'make_reader_fixture.py') $first --title 'Files QA reference'
    if ($LASTEXITCODE) { throw 'Could not create the synthetic PDF.' }
    Copy-Item -LiteralPath $first -Destination $stale
    $names = @('Notes.txt','transfer.LOG','desktop.ini','password-list.csv')
    foreach ($name in $names) { [IO.File]::WriteAllText((Join-Path $fixture $name), "Generated QA file: $name") }
    $hashes = @{}; foreach ($path in @($first,$stale) + @($names | ForEach-Object { Join-Path $fixture $_ })) { $hashes[$path] = Sha $path }
    $originalMarker = [IO.File]::ReadAllBytes($marker)
    $markerHash = Sha $marker
    [IO.File]::WriteAllText($marker, $profile)
    $changedMarker = $true
    $result.phase = 'installed startup and native controls'
    $pidNumber = [Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw')
    $proc = Get-Process -Id $pidNumber
    if ($proc.Path -ine $exe -or $proc.SessionId -ne (Get-Process -Id $PID).SessionId) { $proc = $null; throw 'Activation returned an unexpected process.' }
    $result.appPid = $proc.Id
    $null = $proc.Handle # Retain the verified process handle for the exit-code check.
    $h = [IntPtr](Wait-State 'fresh app window' {
        $proc.Refresh()
        if ($proc.HasExited) { throw 'Files QA exited before making a window.' }
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($proc.MainWindowHandle) -eq $proc.Id) { $proc.MainWindowHandle }
    } 60)
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($h)
    $result.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($h)
    Wait-State 'ready Home Open Folder control' { Enabled 'HomeOpenFolder' } | Out-Null
    $result.checks += 'Installed Home shows a ready Open Folder command.'
    Invoke-Control 'DocumentsNavigation'
    Wait-State 'Documents Files command' { Enabled 'DocumentsFiles' } | Out-Null
    Invoke-Control 'DocumentsFiles'
    Wait-State 'Files empty state and command guards' {
        (Control 'FilesLocation' 'No folder selected') -and (Control 'FilesEmpty' 'Choose a folder to see its files and subfolders.') -and
            (Enabled 'FilesChoose') -and !(Enabled 'FilesUp') -and !(Enabled 'FilesRefresh') -and !(Enabled 'FilesOpenSelected')
    } | Out-Null
    $result.checks += 'Documents → Files exposes a real empty state; Up, Refresh and Open are disabled without a selection.'
    $result.phase = 'window-owned folder picker'
    $result.initialForeground = [Makaw.QA.FolderPickerProbe]::Foreground() -eq $h
    if (!$result.initialForeground -and [Makaw.QA.FolderPickerProbe]::Pid($h) -eq $proc.Id) {
        $result.standardForegroundRequest = [Makaw.QA.FolderPickerProbe]::SetForegroundWindow($h)
    }
    Invoke-Control 'FilesChoose'
    $dialog = [IntPtr](Wait-State 'native dialog owned by the Files QA window' {
        $w = [Makaw.QA.FolderPickerProbe]::FindOwned($h)
        if ($w -ne [IntPtr]::Zero) { $w }
    } 20)
    $result.checks += 'Open Folder opened a same-process native dialog owned by the installed WinUI window.'
    $result.dialogWasForeground = [Makaw.QA.FolderPickerProbe]::Foreground() -eq $dialog
    if (!$result.dialogWasForeground) { throw 'Owned picker is not foreground; no picker input sent.' }
    $result.nativeDialogSchema = @([Makaw.QA.FolderPickerProbe]::Schema($h, $dialog))
    [Makaw.QA.FolderPickerProbe]::SelectFolder($h, $dialog, $fixture)
    $result.phase = 'filtered root, folder traversal and selection'
    Wait-State 'selected fixture root and filtered listing' {
        (Control 'FilesLocation' $fixture) -and (Control 'FilesSummary' '2 visible items. Open folders and PDFs; other files are shown for reference.') -and
            (Row 'Research') -and (Row 'Notes.txt') -and (Enabled 'FilesRefresh') -and !(Enabled 'FilesUp')
    } 25 | Out-Null
    $result.checks += 'Native selection produced exactly two visible root entries; metadata/log/credential files were absent and Up was unavailable.'
    Select-Row 'Notes.txt'
    if (Enabled 'FilesOpenSelected') { throw 'An unsupported file received Open.' }
    Select-Row 'Research'
    Invoke-Control 'FilesOpenSelected'
    Wait-State 'Research with an enabled Up command' { (Control 'FilesLocation' $child) -and (Enabled 'FilesUp') } | Out-Null
    Invoke-Control 'FilesUp'
    Wait-State 'root with the original folder selected again' { (Control 'FilesLocation' $fixture) -and (Row 'Research').Current.IsSelected -and (Enabled 'FilesOpenSelected') } | Out-Null
    Invoke-Control 'FilesOpenSelected'
    Wait-State 'reopened Research listing' { (Control 'FilesLocation' $child) -and (Row 'Reference.pdf') -and (Enabled 'FilesRefresh') } | Out-Null
    $result.checks += 'Unsupported file cannot open; Open folder and Up preserve the intended target and selection.'
    $result.phase = 'PDF handoff and same-window return'
    Select-Row 'Reference.pdf'
    Invoke-Control 'FilesOpenSelected'
    Wait-State 'the exact PDF in Reader' { (Control 'ReaderTitle' 'Reference.pdf') -and (Control 'PageStatus' 'Page 1 of 2') -and (Enabled 'DocumentsFiles') } | Out-Null
    Invoke-Control 'DocumentsFiles'
    Wait-State 'same child folder and PDF selection' { (Control 'FilesLocation' $child) -and (Row 'Reference.pdf').Current.IsSelected -and (Enabled 'FilesRefresh') } | Out-Null
    $result.checks += 'Files opened a two-page synthetic PDF and returned to the same folder and selection.'
    $result.phase = 'stale file recovery'
    Select-Row 'Stale.pdf'
    [IO.File]::Move($stale, $moved) # Generated fixture only; simulate an external move after selection.
    Invoke-Control 'FilesOpenSelected'
    Wait-State 'actionable stale-file recovery without leaving Files' {
        (Control 'FilesLocation' $child) -and (Control 'ReaderStatus' 'This PDF is missing or no longer accessible. Refresh the folder and try again.') -and (Enabled 'FilesRefresh')
    } | Out-Null
    Invoke-Control 'FilesRefresh'
    Wait-State 'stale entry is gone; retained PDF is visible' {
        (Control 'FilesSummary' '1 visible items. Open folders and PDFs; other files are shown for reference.') -and !(Row 'Stale.pdf') -and (Row 'Reference.pdf')
    } | Out-Null
    $result.checks += 'A moved selection gave a recovery message, stayed in Files, and disappeared after Refresh.'
    $result.phase = 'ordinary close and source/SQLite integrity'
    if (![Makaw.QA.NativeProbe]::Close($h) -or !$proc.WaitForExit(15000) -or $proc.ExitCode -ne 0) { throw 'Files QA did not close normally.' }
    $result.exit = $proc.ExitCode
    $check = @"
import json, sqlite3, sys
from contextlib import closing
from pathlib import Path
profile, expected, digest = sys.argv[1:]
with closing(sqlite3.connect((Path(profile) / 'makaw.db').as_uri() + '?mode=ro', uri=True)) as db:
    integrity = db.execute('pragma integrity_check').fetchall()
    rows = db.execute('select path, lower(content_hash), page, page_count from reader_documents').fetchall()
if integrity != [('ok',)] or rows != [(expected, digest, 1, 2)]:
    raise SystemExit('Expected a healthy database with only the exact opened PDF and page')
print(json.dumps({'integrity':'ok', 'document':Path(expected).name, 'page':1, 'pageCount':2}))
"@
    $result.db = & py.exe -3 -I -B -c $check $profile $first $hashes[$first] | ConvertFrom-Json
    if ($LASTEXITCODE -or $result.db.integrity -ne 'ok') { throw 'SQLite integrity or expected document did not match.' }
    $result.checks += 'Ordinary exit and exact persisted PDF row passed.'
    $result.passed = $true
} catch {
    $result.failure = $_.Exception.Message
    if ($root -and (Control 'FilesList')) {
        try {
            $result.filesTree = @((Control 'FilesList').FindAll([System.Windows.Automation.TreeScope]::Descendants,
                [System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object {
                $c = $_.Current
                [ordered]@{ name = $c.Name; id = $c.AutomationId; type = $c.ControlType.ProgrammaticName; offscreen = $c.IsOffscreen;
                    supported = @($_.GetSupportedPatterns() | ForEach-Object ProgrammaticName); bounds = $c.BoundingRectangle.ToString() }
            })
        } catch { $result.treeDiagnostic = $_.Exception.Message }
    }
    throw
} finally {
    try {
        if ($proc -and !$proc.HasExited -and $h -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($h) -eq $proc.Id) {
            $owned = [Makaw.QA.FolderPickerProbe]::FindOwned($h)
            if ($owned -ne [IntPtr]::Zero) {
                $null = [Makaw.QA.NativeProbe]::Close($owned)
                Wait-State 'owned dialog to close' { ![Makaw.QA.FolderPickerProbe]::IsWindow($owned) } 8 | Out-Null
            }
            if (![Makaw.QA.NativeProbe]::Close($h) -or !$proc.WaitForExit(15000)) { throw 'Close the exact Files QA window normally; no process was killed.' }
            $result.cleanupExit = $proc.ExitCode
        }
        if ($changedMarker) {
            if ((Files-Processes) -or [IO.File]::ReadAllText($marker) -cne $profile) { throw 'Files QA is active or its marker changed; do not overwrite.' }
            [IO.File]::WriteAllBytes($marker, $originalMarker)
            $result.operatorMarkerRestored = (Sha $marker) -ceq $markerHash
            $result.otherPackagesAndPdfHandlersUnchanged = (Get-Preservation) -ceq $before
            $result.sourceBytesUnchanged = @($hashes.Keys | Where-Object { $p = if ($_ -eq $stale -and [IO.File]::Exists($moved)) { $moved } else { $_ }; (Sha $p) -cne $hashes[$_] }).Count -eq 0
            if (!$result.operatorMarkerRestored -or !$result.otherPackagesAndPdfHandlersUnchanged -or !$result.sourceBytesUnchanged) { throw 'Isolation or source integrity failed.' }
        }
        if ($result.passed) { $result.phase = 'complete' }
    } catch {
        $result.passed = $false
        $result.cleanupIssue = $_.Exception.Message
        throw
    } finally {
        $result.finishedAt = (Get-Date).ToString('o')
        $result | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $run 'files-ui.json') -Encoding utf8
    }
}
