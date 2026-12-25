#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ArtifactDirectory, [Parameter(Mandatory)][string]$RunDirectory)
$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'; $env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ($stage -notlike 'D:\Makaw-QA\*' -or $run -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $run) -or
    $run.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Use a D: QA stage and a fresh, separate run.' }
[IO.Directory]::CreateDirectory($run) | Out-Null
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$fixture = Join-Path $run 'Project Élan — edit'
$alternate = Join-Path $run 'Another project'
$child = Join-Path $fixture 'src files'
$profile = Join-Path $run 'profile'
$app = Join-Path $stage 'app'; $exe = Join-Path $app 'Makaw.Desktop.exe'; $marker = Join-Path $app 'qa-profile.txt'
$identity = 'Hexadigitall.Makaw.DesktopStudioQA'
$proc = $null; $hwnd = [IntPtr]::Zero; $root = $null; $changedMarker = $false
$result = [ordered]@{ startedAt = (Get-Date).ToString('o'); scope = 'Installed development payload; exact-window UIA, owned native picker and foreground-guarded Ctrl+S. Not physical input or release qualification.'; phase = 'preflight'; checks = @(); passed = $false }

function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Preview-Processes { Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe }
function Get-Preservation {
    $pdf = Get-Item -LiteralPath 'Registry::HKEY_CLASSES_ROOT\.pdf\OpenWithProgids' -ErrorAction SilentlyContinue
    [ordered]@{
        otherPackages = @(Get-AppxPackage -Name 'Hexadigitall.Makaw.*' | Where-Object Name -CNE $identity | Sort-Object Name | ForEach-Object {
            $otherMarker = Join-Path $_.InstallLocation 'qa-profile.txt'
            [ordered]@{ name = $_.PackageFullName; location = $_.InstallLocation; manifest = Sha (Join-Path $_.InstallLocation 'AppxManifest.xml'); marker = if (Test-Path -LiteralPath $otherMarker) { Sha $otherMarker } }
        }); defaultPdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
        openWith = @(if ($pdf) { $pdf.GetValueNames() | Sort-Object })
    } | ConvertTo-Json -Depth 7 -Compress
}
function Await-State([string]$Description, [scriptblock]$Predicate, [int]$Seconds = 15) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $found = & $Predicate; if ($found) { return $found } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out waiting for $Description."
}
function Find-Elements($Within, $Property, [string]$Value) {
    $condition = [System.Windows.Automation.PropertyCondition]::new($Property, $Value)
    $Within.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition) | Where-Object { $_.Current.ProcessId -eq $proc.Id -and !$_.Current.IsOffscreen }
}
function Control([string]$Id, [string]$Label = '') {
    Find-Elements $root ([System.Windows.Automation.AutomationElement]::AutomationIdProperty) $Id |
        Where-Object { !$Label -or $_.Current.Name -ceq $Label } | Select-Object -First 1
}
function Enabled([string]$Id) { $e = Control $Id; $e -and $e.Current.IsEnabled }
function Invoke-Element($Element) {
    if (!$Element -or !$Element.Current.IsEnabled -or $Element.Current.ProcessId -ne $proc.Id -or
        [Makaw.QA.FolderPickerProbe]::Pid($hwnd) -ne $proc.Id) { throw 'Target is not an enabled Studio QA control.' }
    $pattern = $null
    if ($Element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke(); return }
    if ($Element.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { $pattern.Toggle(); return }
    throw 'Studio QA target does not have an invocation pattern.'
}
function Invoke-Control([string]$Id) { Invoke-Element (Control $Id) }
function Row([string]$FileLabel) {
    $list = Control 'StudioProjectList'
    if (!$list) { return }
    foreach ($match in (Find-Elements $list ([System.Windows.Automation.AutomationElement]::NameProperty) $FileLabel)) {
        $element = $match
        for ($i = 0; $i -lt 5 -and $element -and !$element.Equals($list); $i++) {
            $select = $null
            if ($element.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$select)) {
                return @{ element = $element; selection = $select }
            }
            $element = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($element)
        }
    }
}
function Select-Row([string]$FileLabel) {
    $selected = Await-State "the fixture row $FileLabel" { Row $FileLabel }
    $selected.selection.Select()
    Await-State "selection of $FileLabel" { (Row $FileLabel).selection.Current.IsSelected } | Out-Null
}
function Draft-Button([string]$Label) {
    Find-Elements $root ([System.Windows.Automation.AutomationElement]::NameProperty) $Label |
        Where-Object { $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button } | Select-Object -First 1
}
function Open-Project([string]$Path) {
    # Scoped UIA can invoke the button while the main window is not active. The
    # owned picker below must still be foreground before any input is sent.
    Invoke-Control 'StudioChoose'
    $dialog = [IntPtr](Await-State 'same-process native picker owned by Studio QA' {
        $w = [Makaw.QA.FolderPickerProbe]::FindOwned($hwnd)
        if ($w -ne [IntPtr]::Zero) { $w }
    } 25)
    if ($Path) { [Makaw.QA.FolderPickerProbe]::SelectFolder($hwnd, $dialog, $Path) }
    else {
        if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $dialog) { throw 'Owned picker is not foreground; cancel not sent.' }
        if (![Makaw.QA.NativeProbe]::Close($dialog)) { throw 'Could not close only the owned picker.' }
    }
    Await-State 'owned folder picker closes' { ![Makaw.QA.FolderPickerProbe]::IsWindow($dialog) } 20 | Out-Null
}
function Editor-Value {
    $editor = Control 'StudioEditor'
    if ($editor) { $editor.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern) }
}
function Normalize([string]$Text) { $Text.Replace("`r`n", "`n").Replace("`r", "`n") }
function Edit-Draft([string]$Text) {
    (Editor-Value).SetValue($Text)
    Await-State 'editable dirty buffer with exact draft' { (Enabled 'StudioSave') -and (Normalize (Editor-Value).Current.Value) -ceq (Normalize $Text) } | Out-Null
}
function Chord-Save($FocusedElement) {
    if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $hwnd) { throw 'Studio QA lost foreground; no chord sent.' }
    $FocusedElement.SetFocus()
    Await-State 'exact UIA focus for Ctrl+S' {
        $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
        $focused -and $focused.Current.ProcessId -eq $proc.Id -and $focused.Equals($FocusedElement)
    } | Out-Null
    if (![Makaw.QA.StudioInputProbe]::SendSave($hwnd, $proc.Id)) { throw 'Keyboard guard refused the chord.' }
}
function Has-Draft([string]$Text) {
    (Enabled 'StudioSave') -and (Normalize (Editor-Value).Current.Value) -ceq (Normalize $Text)
}
function Exact-Text([string]$Path, [string]$Text, [bool]$Bom) {
    $enc = [Text.UTF8Encoding]::new($Bom, $true)
    [Convert]::ToHexString([IO.File]::ReadAllBytes($Path)) -ceq
        ([Convert]::ToHexString($enc.GetPreamble()) + [Convert]::ToHexString($enc.GetBytes($Text)))
}

try {
    $build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $registration = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    $manifest = Join-Path $app 'AppxManifest.xml'; [xml]$manifestXml = Get-Content -LiteralPath $manifest -Raw
    if (!$pkg -or $pkg.InstallLocation -ine $app -or !$pkg.IsDevelopmentMode -or $pkg.Status -ne 'Ok' -or
        $pkg.PackageFullName -cne $registration.packageFullName -or !$registration.originalRegistrationsAndPdfHandlerUnchanged -or
        $manifestXml.Package.Identity.Name -cne $identity -or $manifestXml.SelectNodes("//*[local-name()='Extensions']").Count -ne 0 -or
        $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
        (Sha $manifest) -cne $build.sourceFileSha256.'packaging\AppxManifest.Studio.xml' -or (Sha $exe) -cne $build.exeSha256 -or
        (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or (Sha $build.package) -cne $build.msixSha256 -or
        [IO.File]::ReadAllText($marker) -cne $registration.profile -or $registration.profile -notlike 'D:\Makaw-QA\*') {
        throw 'Use the exact association-free registered Studio QA payload and its separate D: profile.'
    }
    foreach ($scope in 'Process','User','Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'QA profile override is set.' }
    }
    if (![Environment]::UserInteractive -or (Get-Process -Id $PID).SessionId -eq 0 -or (Preview-Processes)) { throw 'Use the interactive desktop with Studio QA closed.' }
    $result.package = $pkg.PackageFullName; $result.msixSha256 = $build.msixSha256; $result.applicationSha256 = $build.applicationSha256
    $before = Get-Preservation
    Add-Type -Path (Join-Path $repo 'desktop\windows\qa\NativeProbe.cs')
    Add-Type -Path (Join-Path $repo 'tool\qa\windows_files\FolderPickerProbe.cs')
    Add-Type -Path (Join-Path $PSScriptRoot 'StudioInputProbe.cs')
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    [IO.Directory]::CreateDirectory($child) | Out-Null
    [IO.Directory]::CreateDirectory($alternate) | Out-Null
    $file = Join-Path $child 'Notes é.txt'
    $deny = Join-Path $child 'Readonly.txt'
    $expectedUntouched = @{}
    foreach ($name in '.env','password-example.csv','desktop.ini','Artwork.png','Keep.md') {
        $path = Join-Path $fixture $name
        [IO.File]::WriteAllText($path, "Synthetic fixture: $name")
        $expectedUntouched[$path] = Sha $path
    }
    $altPath = Join-Path $alternate 'Alternate.md'
    [IO.File]::WriteAllText($altPath, '# Another project'); $expectedUntouched[$altPath] = Sha $altPath
    $seed = "One`r`nTwo Ω"
    [IO.File]::WriteAllText($file, $seed, [Text.UTF8Encoding]::new($true, $true))
    [IO.File]::WriteAllText($deny, "Read only fixture`n")
    $originalMarker = [IO.File]::ReadAllBytes($marker); $markerHash = Sha $marker
    [IO.File]::WriteAllText($marker, $profile); $changedMarker = $true
    $result.phase = 'installed startup and truthful empty state'
    $candidate = Get-Process -Id ([Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw'))
    if ($candidate.Path -ine $exe -or $candidate.SessionId -ne (Get-Process -Id $PID).SessionId) { throw 'Activation returned an unexpected process.' }
    $proc = $candidate; $null = $proc.Handle; $result.appPid = $proc.Id
    $hwnd = [IntPtr](Await-State 'fresh Studio QA app window' {
        $proc.Refresh()
        if ($proc.HasExited) { throw 'Studio QA exited before opening Studio.' }
        if ($proc.MainWindowHandle -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($proc.MainWindowHandle) -eq $proc.Id) { $proc.MainWindowHandle }
    } 60)
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
    $result.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($hwnd)
    Await-State 'direct Studio and empty-state command guards' {
        (Control 'StudioEditorEmpty') -and (Enabled 'StudioChoose') -and !(Enabled 'StudioSave') -and !(Enabled 'StudioParent') -and !(Enabled 'StudioOpenSelected')
    } | Out-Null
    $result.checks += 'Exact installed WinUI payload opened directly into Studio with real empty-state guards.'
    $result.phase = 'owned picker, traversal and exclusion'
    if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $hwnd) { $result.standardForegroundRequest = [Makaw.QA.FolderPickerProbe]::SetForegroundWindow($hwnd) }
    Open-Project $fixture
    Await-State 'filtered Unicode root' { (Control 'StudioProjectRoot' $fixture) -and (Control 'StudioListingHint' '3 items') -and (Row 'src files') } | Out-Null
    Select-Row 'Artwork.png'
    if (Enabled 'StudioOpenSelected') { throw 'An unsupported row was offered as editable.' }
    Select-Row 'src files'; Invoke-Control 'StudioOpenSelected'
    Await-State 'selected child with Parent enabled' { (Control 'StudioFolderPath' 'src files') -and (Enabled 'StudioParent') } | Out-Null
    Invoke-Control 'StudioParent'
    Await-State 'return to root and original folder row' { (Control 'StudioFolderPath' 'Project root') -and (Row 'src files').selection.Current.IsSelected } | Out-Null
    Invoke-Control 'StudioOpenSelected'
    Await-State 'child with its text row' { (Row 'Notes é.txt') -and (Enabled 'StudioRefresh') } | Out-Null
    $result.checks += 'The owned picker opened the Unicode/space project; Folder/Parent, original selection, protected-name exclusion and unsupported-row guards passed.'
    $result.phase = 'toolbar byte-exact save'
    Select-Row 'Notes é.txt'; Invoke-Control 'StudioOpenSelected'
    Await-State 'exact file and BOM/CRLF state in the editor' {
        (Control 'StudioFile' 'src files\Notes é.txt') -and (Control 'StudioBufferState' 'No unsaved changes · UTF-8 with BOM · CRLF') -and
        (Normalize (Editor-Value).Current.Value) -ceq (Normalize $seed)
    } | Out-Null
    $edit1 = "One`r`nEdited β"
    Edit-Draft $edit1
    Invoke-Control 'StudioSave'
    Await-State 'toolbar save and exact bytes' { (Control 'StudioMessage' 'Saved Notes é.txt.') -and !(Enabled 'StudioSave') -and (Exact-Text $file $edit1 $true) } | Out-Null
    $result.checks += 'Toolbar Save wrote only the selected UTF-8 BOM/CRLF target, exact Unicode and no added final newline.'
    $result.phase = 'focused Ctrl+S and Explorer negative control'
    $edit2 = "More`r`nEdited γ`r`n"
    Edit-Draft $edit2
    Chord-Save (Row 'Notes é.txt').element
    Start-Sleep -Milliseconds 750
    if (!(Has-Draft $edit2) -or !(Exact-Text $file $edit1 $true)) { throw 'Ctrl+S wrote or changed text while Project Explorer owned focus.' }
    Chord-Save (Control 'StudioEditor')
    Await-State 'focused Ctrl+S commits the exact editor buffer with final newline' {
        (Control 'StudioMessage' 'Saved Notes é.txt.') -and !(Enabled 'StudioSave') -and (Exact-Text $file $edit2 $true)
    } | Out-Null
    $result.checks += 'Injected Ctrl+S was a no-op with the file row focused and saved the correct bytes when the native editor owned focus.'
    $result.phase = 'external conflict and draft recovery'
    $diskEdit = "Disk`r`nEdited γ`r`n"; $draft = "Draft must stay δ`r`nThen retry."
    Edit-Draft $draft
    $sameTime = [IO.File]::GetLastWriteTimeUtc($file)
    [IO.File]::WriteAllText($file, $diskEdit, [Text.UTF8Encoding]::new($true, $true)); [IO.File]::SetLastWriteTimeUtc($file, $sameTime)
    Invoke-Control 'StudioSave'
    Await-State 'conflict, unchanged disk and still-active draft' {
        (Control 'StudioMessage' "The file or project changed on disk. Makaw didn’t overwrite it. Check the on-disk file before retrying. Your draft is still open.") -and
            (Has-Draft $draft) -and (Exact-Text $file $diskEdit $true) -and (Row 'Notes é.txt').selection.Current.IsSelected
    } | Out-Null
    $result.checks += 'An external same-length/mtime edit was not overwritten; the exact unsaved text, selected file and source bytes survived.'
    $result.phase = 'cancel native picker and dirty project switch'
    Open-Project ''
    Await-State 'picker Cancel restores the current project and draft' { (Control 'StudioProjectRoot' $fixture) -and (Has-Draft $draft) } | Out-Null
    Open-Project $alternate
    $keep = Await-State 'Keep editing choice for project switch' { Draft-Button 'Keep editing' }
    Invoke-Element $keep
    Await-State 'cancelled project switch preserves selection and draft' {
        (Control 'StudioProjectRoot' $fixture) -and (Row 'Notes é.txt').selection.Current.IsSelected -and (Has-Draft $draft)
    } | Out-Null
    $result.checks += 'Native picker Cancel and Keep editing on another project preserved the original selection, project and dirty buffer.'
    $result.phase = 'same frame and responsive native panes'
    Invoke-Control 'HomeNavigation'
    Await-State 'Home in the same window' { Enabled 'HomeOpenFile' } | Out-Null
    Invoke-Control 'StudioNavigation'
    Await-State 'same Studio buffer from Home' { (Control 'StudioProjectRoot' $fixture) -and (Has-Draft $draft) } | Out-Null
    $result.widths = @()
    foreach ($width in 700,1280,1600) {
        if (![Makaw.QA.NativeProbe]::Resize($hwnd,$width)) { throw "Could not resize to $width logical px." }
        $observed = Await-State "Explorer, editor and Save inside $width logical px" {
            $r = [Makaw.QA.NativeProbe]::Bounds($hwnd)
            if ([Math]::Abs($r[2] - [Math]::Round($width * $result.dpi / 96.0)) -gt 3) { return }
            foreach ($id in 'StudioProjectList','StudioEditor','StudioSave') {
                $e = Control $id; if (!$e) { return }
                $b = $e.Current.BoundingRectangle
                if ($b.Width -le 0 -or $b.Height -le 0 -or $b.Left -lt $r[0] -or $b.Top -lt $r[1] -or
                    $b.Right -gt $r[0] + $r[2] + 1 -or $b.Bottom -gt $r[1] + $r[3] + 1) { return }
            }
            @{ logical = $width; physical = $r[2] }
        }
        $result.widths += $observed
    }
    $result.checks += 'Home and Studio used the same frame and draft; Explorer, editor and Save stayed in bounds at 700/1280/1600 logical px.'
    $result.phase = 'switch explicit discard and denied write'
    Select-Row 'Readonly.txt'; Invoke-Control 'StudioOpenSelected'
    Invoke-Element (Await-State 'discard prompt before switching file' { Draft-Button 'Discard draft' })
    Await-State 'selected readonly fixture opened' { (Control 'StudioFile' 'src files\Readonly.txt') -and (Normalize (Editor-Value).Current.Value) -ceq "Read only fixture`n" } | Out-Null
    $readonlyEdit = "Preserved blocked draft λ`n"
    Edit-Draft $readonlyEdit
    [IO.File]::SetAttributes($deny, [IO.FileAttributes]::ReadOnly)
    try {
        Invoke-Control 'StudioSave'
        Await-State 'write denial with unchanged bytes and draft' {
            (Control 'StudioMessage' "Makaw can’t save the file. Check Windows permissions or the file’s read-only setting. Your draft is still open.") -and
            (Has-Draft $readonlyEdit) -and (Exact-Text $deny "Read only fixture`n" $false) -and (Row 'Readonly.txt').selection.Current.IsSelected
        } | Out-Null
    } finally { [IO.File]::SetAttributes($deny, [IO.FileAttributes]::Normal) }
    Invoke-Control 'StudioSave'
    Await-State 'same draft succeeds on deliberate retry after write access restored' {
        (Control 'StudioMessage' 'Saved Readonly.txt.') -and !(Enabled 'StudioSave') -and (Exact-Text $deny $readonlyEdit $false)
    } | Out-Null
    $result.checks += 'Readonly write was denied without mutating disk or losing the buffer/selection; same-draft retry produced exact UTF-8/LF bytes.'
    $result.phase = 'cancel dirty window close, then deliberate discard and exit'
    $exitDraft = "Do not write on close μ"
    Edit-Draft $exitDraft
    if (![Makaw.QA.NativeProbe]::Close($hwnd)) { throw 'Could not post close to Studio QA.' }
    Invoke-Element (Await-State 'Keep editing on dirty app close' { Draft-Button 'Keep editing' })
    Await-State 'dirty buffer and on-disk bytes unchanged after close cancel' { !$proc.HasExited -and (Has-Draft $exitDraft) -and (Exact-Text $deny $readonlyEdit $false) } | Out-Null
    if (![Makaw.QA.NativeProbe]::Close($hwnd)) { throw 'Could not repeat close on Studio QA.' }
    Invoke-Element (Await-State 'explicit discard on fixture close' { Draft-Button 'Discard draft' })
    if (!$proc.WaitForExit(15000) -or $proc.ExitCode -ne 0) { throw 'Studio QA did not close normally.' }
    $result.exit = $proc.ExitCode
    if (!(Exact-Text $file $diskEdit $true) -or !(Exact-Text $deny $readonlyEdit $false) -or
        @($expectedUntouched.Keys | Where-Object { (Sha $_) -cne $expectedUntouched[$_] }).Count -ne 0 -or
        @(Get-ChildItem -LiteralPath $fixture -Recurse -Force -File -Filter '.makaw-*.tmp').Count -ne 0) { throw 'Final source, sibling or temporary-file integrity check failed.' }
    $result.finalHashes = @{ editedThenExternallyChanged = Sha $file; deniedThenRetried = Sha $deny; unchangedFixtureCount = $expectedUntouched.Count }
    $checkDb = @"
import sqlite3, sys
from contextlib import closing
from pathlib import Path
with closing(sqlite3.connect((Path(sys.argv[1]) / 'makaw.db').as_uri() + '?mode=ro', uri=True)) as db:
    assert db.execute('pragma integrity_check').fetchall() == [('ok',)]
    assert db.execute('select count(*) from reader_documents').fetchone() == (0,)
print('ok')
"@
    $result.db = & py.exe -3 -I -B -c $checkDb $profile
    if ($LASTEXITCODE -or $result.db -cne 'ok') { throw 'Studio QA affected Reader state or left an unhealthy database.' }
    $result.checks += 'Dirty window close respected Keep editing, then deliberate discard and clean exit; six unrelated fixtures, final hashes, no scratch files and SQLite integrity passed.'
    $result.passed = $true
} catch {
    $result.failure = $_.Exception.Message
    if ($root -and $proc -and !$proc.HasExited) {
        try {
            $result.controlsAtFailure = @(foreach ($id in 'StudioProjectRoot','StudioFolderPath','StudioBufferState','StudioFile','StudioMessage','StudioSave','StudioEditor') {
                $e = Control $id; if ($e) { [ordered]@{ id = $id; name = $e.Current.Name; enabled = $e.Current.IsEnabled } }
            })
        } catch { $result.inspectFailure = $_.Exception.Message }
    }
    throw
} finally {
    try {
        if ($proc -and !$proc.HasExited -and $hwnd -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($hwnd) -eq $proc.Id) {
            $owned = [Makaw.QA.FolderPickerProbe]::FindOwned($hwnd)
            if ($owned -ne [IntPtr]::Zero) {
                $null = [Makaw.QA.NativeProbe]::Close($owned)
                Await-State 'exact owned picker cleanup' { ![Makaw.QA.FolderPickerProbe]::IsWindow($owned) } 10 | Out-Null
                Await-State 'Studio idle' { Enabled 'StudioChoose' } 10 | Out-Null
            }
            # This profile opened only the generated fixtures above. Never force-kill or discard an operator's draft.
            if ([IO.File]::ReadAllText($marker) -ceq $profile) {
                $null = [Makaw.QA.NativeProbe]::Close($hwnd)
                $clock = [Diagnostics.Stopwatch]::StartNew()
                while (!$proc.HasExited -and $clock.Elapsed.TotalSeconds -lt 15) {
                    if ($root -and ($discard = Draft-Button 'Discard draft')) {
                        Invoke-Element $discard
                        if (!$proc.WaitForExit(1200)) { $null = [Makaw.QA.NativeProbe]::Close($hwnd) }
                    }
                    Start-Sleep -Milliseconds 150
                }
            }
            if (!$proc.HasExited) { throw 'Close only the exact Studio QA window normally; no process was killed.' }
        }
        if ($changedMarker) {
            if ((Preview-Processes) -or [IO.File]::ReadAllText($marker) -cne $profile) { throw 'Studio QA is active or its marker changed; do not overwrite.' }
            [IO.File]::WriteAllBytes($marker, $originalMarker)
            $result.operatorMarkerRestored = (Sha $marker) -ceq $markerHash
            $result.otherPackagesAndPdfHandlersUnchanged = (Get-Preservation) -ceq $before
            if (!$result.operatorMarkerRestored -or !$result.otherPackagesAndPdfHandlersUnchanged) { throw 'Isolation check failed.' }
        }
        if ($result.passed) { $result.phase = 'complete' }
    } catch {
        $result.passed = $false; $result.cleanupIssue = $_.Exception.Message
        throw
    } finally {
        $result.finishedAt = (Get-Date).ToString('o')
        $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $run 'studio-ui.json') -Encoding utf8
    }
}
