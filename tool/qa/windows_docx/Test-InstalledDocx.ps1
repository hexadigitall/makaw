#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ArtifactDirectory, [Parameter(Mandatory)][string]$RunDirectory)
$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'; $env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ($stage -notlike 'D:\Makaw-QA\*' -or $run -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $run) -or
    $run.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Use the registered D: stage and a new, separate D: proof directory.' }
[IO.Directory]::CreateDirectory($run) | Out-Null
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
$app = Join-Path $stage 'app'; $exe = Join-Path $app 'Makaw.Desktop.exe'
$marker = Join-Path $app 'qa-profile.txt'; $profile = Join-Path $run 'profile'
$identity = 'Hexadigitall.Makaw.DesktopDocxQA'
$native = Join-Path $repo 'desktop/windows/qa/NativeProbe.cs'
$picker = Join-Path $repo 'tool/qa/windows_files/FolderPickerProbe.cs'
$generator = Join-Path $PSScriptRoot 'make_fixtures.py'
$proc = $null; $h = [IntPtr]::Zero; $root = $null
$markerChanged = $false; $originalAcl = $null; $moved = $null; $originalField = $null
$result = [ordered]@{ startedAt = (Get-Date).ToString('o'); scope = 'Registered development preview, synthetic files, targeted UIA and owned pickers. No physical input, screen reader or signed install claim.'; phase = 'preflight'; checks = @(); activations = @(); passed = $false }
function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Target-Processes { Get-Process Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe }
function Preservation {
    $state = [ordered]@{ packages = @(Get-AppxPackage 'Hexadigitall.Makaw.*' | Where-Object Name -CNE $identity | Sort-Object Name | ForEach-Object {
        $p = Join-Path $_.InstallLocation 'qa-profile.txt'
        [ordered]@{ name = $_.PackageFullName; location = $_.InstallLocation; manifest = Sha (Join-Path $_.InstallLocation 'AppxManifest.xml'); marker = if (Test-Path -LiteralPath $p) { Sha $p } }
    }) }
    foreach ($ext in '.pdf','.docx') {
        $class = Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$ext" -ErrorAction SilentlyContinue
        $key = Get-Item -LiteralPath "Registry::HKEY_CLASSES_ROOT\$ext\OpenWithProgids" -ErrorAction SilentlyContinue
        $user = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$ext"
        $userKey = Get-Item -LiteralPath "$user\OpenWithProgids" -ErrorAction SilentlyContinue
        $state[$ext] = [ordered]@{
            classDefault = if ($class) { $class.GetValue('') }
            default = Get-ItemPropertyValue -LiteralPath "$user\UserChoice" -Name ProgId -ErrorAction SilentlyContinue
            openWith = @(if ($key) { $key.GetValueNames() | Sort-Object })
            userOpenWith = @(if ($userKey) { $userKey.GetValueNames() | Sort-Object })
        }
    }
    $state | ConvertTo-Json -Depth 7 -Compress
}
function Wait-State([string]$Description, [scriptblock]$Check, [int]$Seconds = 65) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { $value = & $Check; if ($value) { return $value } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 250
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out waiting for $Description."
}
function Control([string]$Id, [string]$Name = '') {
    if (!$root -or !$proc -or $proc.HasExited) { return }
    $a = [System.Windows.Automation.AutomationElement]
    $condition = [System.Windows.Automation.PropertyCondition]::new($a::AutomationIdProperty, $Id)
    foreach ($el in $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition)) {
        if ($el.Current.ProcessId -eq $proc.Id -and !$el.Current.IsOffscreen -and (!$Name -or $el.Current.Name -ceq $Name)) { return $el }
    }
}
function Enabled([string]$Id) { $el = Control $Id; $el -and $el.Current.IsEnabled }
function Invoke-Control([string]$Id) {
    $el = Control $Id
    if (!$el -or !$el.Current.IsEnabled) { throw "No enabled preview control $Id." }
    $pattern = $null
    if ($el.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke(); return }
    if ($el.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { $pattern.Toggle(); return }
    throw "Preview control $Id has no invocation pattern."
}
function Row([string]$Name) {
    $list = Control 'FilesList'
    if (!$list) { return }
    $a = [System.Windows.Automation.AutomationElement]
    $condition = [System.Windows.Automation.PropertyCondition]::new($a::NameProperty, $Name)
    foreach ($el in $list.FindAll([System.Windows.Automation.TreeScope]::Descendants, $condition)) {
        if ($el.Current.ProcessId -ne $proc.Id -or $el.Current.IsOffscreen) { continue }
        $row = $el
        for ($i=0; $i -lt 5 -and $row -and !$row.Equals($list); $i++) {
            $pattern = $null
            if ($row.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$pattern)) { return $pattern }
            $row = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($row)
        }
    }
}
function Select-Row([string]$Name) {
    $row = Wait-State "visible fixture row $Name" { Row $Name }
    $row.Select()
    Wait-State "selected $Name" { (Row $Name).Current.IsSelected } | Out-Null
}
function Section([string]$Title, [int]$Number, [int]$Count) {
    (Control 'ReaderTitle' $Title) -and (Control 'PageStatus' "Section $Number of $Count") -and
        (Control 'RenderedDocxSection' "Section $Number of $Count") -and (Enabled 'DocumentsFiles')
}
function Find-Text([string]$Text) {
    $query = Control 'FindQuery'
    if (!$query) { throw 'Find input is unavailable.' }
    $query.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($Text)
    Invoke-Control 'FindNext'
}
function Start-Preview {
    if ((Target-Processes) -or [IO.File]::ReadAllText($marker) -cne $profile) { throw 'The staged preview or its disposable marker changed.' }
    $requested = [datetime]::UtcNow
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $launch = [ordered]@{ requestedAt = $requested.ToString('o') }
    $result.activations += $launch
    $activation = [Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw')
    $launch.returnedPid = $activation
    $script:proc = Wait-State 'fresh process for the exact registered preview' {
        $candidate = Get-Process -Id $activation -ErrorAction SilentlyContinue
        if ($candidate -and !$candidate.HasExited -and $candidate.Path -ieq $exe -and
            $candidate.SessionId -eq $session -and $candidate.StartTime.ToUniversalTime() -ge $requested.AddMilliseconds(-250)) { $candidate }
    } 40
    $null = $proc.Handle
    $launch.pid = $proc.Id
    $launch.started = $proc.StartTime.ToString('o')
    if ([Makaw.QA.NativeProbe]::PackageFullName($proc.Handle) -cne $pkg.PackageFullName) { throw 'Activated process has the wrong package identity.' }
    $script:h = [IntPtr](Wait-State 'owned DOCX QA HWND' {
        $proc.Refresh()
        if ($proc.HasExited) { throw 'The registered preview exited before showing a window.' }
        if ($proc.MainWindowHandle -ne 0 -and [Makaw.QA.FolderPickerProbe]::Pid($proc.MainWindowHandle) -eq $proc.Id) { $proc.MainWindowHandle }
    } 60)
    $script:root = [System.Windows.Automation.AutomationElement]::FromHandle($h)
    $launch.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($h)
    $launch.hwndObservedMs = $timer.ElapsedMilliseconds
    # This is a functional deadline, not a demonstrated startup budget.
    Wait-State 'enabled DOCX QA Home' {
        if ($proc.HasExited) { throw "Preview exited during initialization (exit $($proc.ExitCode))." }
        Enabled 'HomeOpenFile'
    } 90 | Out-Null
    $launch.homeReadyMs = $timer.ElapsedMilliseconds
}
function Use-Picker([string]$Command, [string]$Selection = '', [switch]$Folder, [switch]$CheckFocus) {
    if (!$proc -or $proc.HasExited -or [Makaw.QA.FolderPickerProbe]::Pid($h) -ne $proc.Id) { throw 'Preview HWND no longer matches.' }
    if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $h) { $null = [Makaw.QA.FolderPickerProbe]::SetForegroundWindow($h) }
    if ($CheckFocus) {
        if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $h) { throw 'Preview is not foreground; no focus action sent.' }
        (Control $Command).SetFocus()
        Wait-State 'focus on initiating command' { (Control $Command).Current.HasKeyboardFocus } | Out-Null
    }
    Invoke-Control $Command
    $dialog = [IntPtr](Wait-State 'same-process foreground picker owned by the preview' {
        $owned = [Makaw.QA.FolderPickerProbe]::FindOwned($h)
        if ($owned -ne 0 -and [Makaw.QA.FolderPickerProbe]::Foreground() -eq $owned) { $owned }
    } 22)
    try {
        if ($Folder) { [Makaw.QA.FolderPickerProbe]::SelectFolder($h,$dialog,$Selection) }
        elseif ($Selection) { [Makaw.QA.FolderPickerProbe]::SelectDocumentFile($h,$dialog,$Selection) }
        else { [Makaw.QA.FolderPickerProbe]::Cancel($h,$dialog) }
    } catch { $result.pickerSchema = @([Makaw.QA.FolderPickerProbe]::Schema($h,$dialog)); throw }
    Wait-State 'owned dialog dismissed' { ![Makaw.QA.FolderPickerProbe]::IsWindow($dialog) } | Out-Null
    if ($CheckFocus) {
        Wait-State 'focus restored after Cancel' { [Makaw.QA.FolderPickerProbe]::Foreground() -eq $h -and (Enabled $Command) -and (Control $Command).Current.HasKeyboardFocus } | Out-Null
    }
}
function Close-Preview {
    if (!$proc -or $proc.HasExited -or [Makaw.QA.FolderPickerProbe]::Pid($h) -ne $proc.Id) { throw 'Expected a running, verified DOCX preview window.' }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    if (![Makaw.QA.NativeProbe]::Close($h)) { throw 'The exact DOCX QA window refused the close request.' }
    if (!$proc.WaitForExit(90000)) { throw 'The DOCX QA process did not exit within 90 seconds of the close request.' }
    $result.activations[-1].closeMs = $timer.ElapsedMilliseconds
    $result.activations[-1].exitCode = $proc.ExitCode
    if ($proc.ExitCode -ne 0) { throw "DOCX QA close returned exit $($proc.ExitCode)." }
}
function Read-Db {
    $check = @"
import json, sqlite3, sys
from contextlib import closing
from pathlib import Path
with closing(sqlite3.connect((Path(sys.argv[1]) / 'makaw.db').as_uri()+'?mode=ro', uri=True)) as db:
    got = db.execute('PRAGMA integrity_check').fetchall()
    rows = db.execute('SELECT d.path, lower(d.content_hash), d.page, d.page_count, b.page FROM reader_documents d LEFT JOIN reader_bookmarks b ON b.document_id=d.id ORDER BY d.path').fetchall()
    fks = db.execute('PRAGMA foreign_key_check').fetchall()
if got != [('ok',)] or fks:
    raise SystemExit('Reading database integrity or foreign-key check did not pass')
print(json.dumps({'integrity':'ok','documents':[dict(zip(('path','sha','position','count','bookmark'), row)) for row in rows]}))
"@
    $state = & py.exe -3 -I -B -X utf8 -c $check $profile | ConvertFrom-Json
    if ($LASTEXITCODE -or $state.integrity -ne 'ok') { throw 'Could not verify the exact profile database.' }
    $state
}

try {
    $b = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $r = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    $manifest = Join-Path $app 'AppxManifest.xml'
    [xml]$xml = Get-Content -LiteralPath $manifest -Raw
    $session = (Get-Process -Id $PID).SessionId
    if (!$pkg -or $pkg.InstallLocation -ine $app -or !$pkg.IsDevelopmentMode -or $pkg.Status -ne 'Ok' -or
        $pkg.PackageFullName -cne $r.packageFullName -or !$r.originalRegistrationsAndDocumentHandlersUnchanged -or
        $b.appDirectory -ine $app -or (Split-Path -Parent $b.package) -ine $stage -or $xml.Package.Identity.Name -cne $identity -or
        $xml.SelectNodes("//*[local-name()='Extensions']").Count -ne 0 -or
        (Sha $manifest) -cne $b.sourceFileSha256.'packaging\AppxManifest.Docx.xml' -or (Sha $exe) -cne $b.exeSha256 -or
        (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $b.applicationSha256 -or (Sha $b.package) -cne $b.msixSha256 -or
        [IO.File]::ReadAllText($marker) -cne $r.profile -or $r.profile -notlike 'D:\Makaw-QA\*' -or
        ![Environment]::UserInteractive -or !$session -or (Target-Processes)) {
        throw 'Use the exact registered, idle, association-free DOCX QA development payload in the interactive Windows session.'
    }
    foreach ($scope in 'Process','User','Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'QA profile override is set.' }
    }
    $result.artifact = [ordered]@{ package = $pkg.PackageFullName; stage = $stage; dllSha256 = $b.applicationSha256; msixSha256 = $b.msixSha256; sourceCommit = $b.sourceCommit }
    $result.inputs = [ordered]@{ harness = Sha $PSCommandPath; native = Sha $native; picker = Sha $picker; generator = Sha $generator }
    $preserved = Preservation
    $result.initialPreservation = $preserved | ConvertFrom-Json
    Add-Type -Path @($native,$picker)
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $fixtures = & py.exe -3 -I -B -X utf8 $generator $run | ConvertFrom-Json -AsHashtable
    if ($LASTEXITCODE -or !$fixtures.field) { throw 'Fixture generation failed.' }
    $pdf = Join-Path $run 'Reader regression.pdf'
    & py.exe -3 -I -B (Join-Path $repo 'desktop/windows/qa/make_reader_fixture.py') $pdf --title 'DOCX QA PDF regression'
    if ($LASTEXITCODE) { throw 'PDF fixture generation failed.' }
    $fixtures.pdf = @{ path = $pdf; sha256 = Sha $pdf }
    $result.fixtures = $fixtures
    $folder = Split-Path -Parent $fixtures.field.path
    $originalMarker = [IO.File]::ReadAllBytes($marker); $markerHash = Sha $marker
    [IO.File]::WriteAllBytes((Join-Path $run 'operator-marker-backup.txt'),$originalMarker)
    if ((Target-Processes) -or (Sha $marker) -cne $markerHash) { throw 'Preview started or marker changed during preflight.' }
    [IO.Directory]::CreateDirectory($profile) | Out-Null
    [IO.File]::WriteAllText($marker,$profile); $markerChanged = $true
    $result.phase = 'startup, Files and folder picker'
    Start-Preview
    Wait-State 'DOCX preview ready copy' { Control 'ReaderStatus' 'Ready to open a PDF or DOCX' } | Out-Null
    Use-Picker 'HomeOpenFolder' $folder -Folder
    Wait-State 'visible folder fixture and privacy filter' { (Control 'FilesLocation' $folder) -and (Row 'Field journal.docx') -and (Row 'Earlier report.doc') -and !(Row 'password-notes.docx') } | Out-Null
    Select-Row 'Earlier report.doc'
    if (Enabled 'FilesOpenSelected') { throw 'Legacy DOC should not open in the DOCX preview.' }
    Select-Row 'Live sheet.gsheet'
    if (Enabled 'FilesOpenSelected') { throw 'Provider link should not open in the DOCX preview.' }
    $result.checks += 'Installed preview opens an owned local folder, excludes private filenames and does not enable legacy/Google links.'

    $result.phase = 'native DOCX from Files and in-document Find'
    Select-Row 'Field journal.docx'; Invoke-Control 'FilesOpenSelected'
    Wait-State 'section one native heading and paragraph' {
        (Section 'Field journal.docx' 1 2) -and (Control 'DocxText0' 'Field notes') -and
        (Control 'DocxText1' 'A real paragraph from the repair bay.') -and
        (Control 'DocxMode' 'Read-only DOCX preview · Body text and simple tables, not Word layout.')
    } | Out-Null
    $result.checks += 'Files opens the exact DOCX; native text exposes the real heading/paragraph and the Reader says read-only reflow.'
    Find-Text 'does not occur'
    Wait-State 'honest no-match with section retained' { (Section 'Field journal.docx' 1 2) -and (Control 'ReaderStatus' 'No matching text in the readable DOCX content.') } | Out-Null
    Find-Text 'cObAlT hInGe'
    Wait-State 'Find navigates to section two and real table values' {
        (Section 'Field journal.docx' 2 2) -and (Control 'ReaderStatus' 'Found in section 2') -and
        (Control 'DocxText0' 'Workshop inventory') -and (Control 'DocxText2' 'Part') -and
        (Control 'DocxText3' 'Count') -and (Control 'DocxText4' 'Cobalt hinge') -and (Control 'DocxText5' '42')
    } | Out-Null
    $left = (Control 'DocxText4').Current; $right = (Control 'DocxText5').Current
    $header = (Control 'DocxText2').Current
    if ($left.BoundingRectangle.Left -ge $right.BoundingRectangle.Left -or $left.BoundingRectangle.Top -le $header.BoundingRectangle.Top -or
         $right.HelpText -cne 'Row 2, column 2') { throw 'Native table positions or cell labels do not match the fixture.' }
    $result.checks += 'No-match retains position; case-insensitive Find opened section 2 and exposed actual cells in two aligned columns and rows.'

    $result.phase = 'bookmark lifecycle and owned picker cancel'
    Invoke-Control 'BookmarkPage'
    Wait-State 'section bookmark created' { (Control 'BookmarkPage' 'Remove Bookmark') -and (Control 'ReaderStatus' 'Bookmarked section 2') -and (Enabled 'BookmarkPage') } | Out-Null
    Invoke-Control 'BookmarkPage'
    Wait-State 'section bookmark removed' { (Control 'BookmarkPage' 'Bookmark Section') -and (Control 'ReaderStatus' 'Removed bookmark for section 2') -and (Enabled 'BookmarkPage') } | Out-Null
    Invoke-Control 'BookmarkPage'
    Wait-State 'section bookmark restored' { (Control 'BookmarkPage' 'Remove Bookmark') -and (Enabled 'DocumentsOpenFile') } | Out-Null
    Use-Picker 'DocumentsOpenFile' -CheckFocus
    if (!(Section 'Field journal.docx' 2 2) -or !(Control 'BookmarkPage' 'Remove Bookmark')) { throw 'Cancel replaced the current section or bookmark.' }
    $result.checks += 'Bookmark create/remove/re-add passed. Owned Open File Cancel kept the section and bookmark and restored focus.'
    Invoke-Control 'DocumentsFiles'
    Wait-State 'exact folder and selected DOCX on return' { (Control 'FilesLocation' $folder) -and (Row 'Field journal.docx').Current.IsSelected -and (Enabled 'FilesOpenSelected') } | Out-Null
    $result.checks += 'Back to Files preserved the exact folder and selected DOCX row.'

    $result.phase = 'denied and moved Files recovery'
    Select-Row 'Restricted report.docx'
    $restricted = $fixtures.denied.path
    $originalAcl = Get-Acl -LiteralPath $restricted
    $blocked = Get-Acl -LiteralPath $restricted
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $rule = [Security.AccessControl.FileSystemAccessRule]::new($sid,[Security.AccessControl.FileSystemRights]::ReadData,[Security.AccessControl.AccessControlType]::Deny)
    $blocked.AddAccessRule($rule)
    try {
        Set-Acl -LiteralPath $restricted -AclObject $blocked
        $denied = $false
        try { [IO.File]::OpenRead($restricted).Dispose() } catch [UnauthorizedAccessException] { $denied = $true }
        if (!$denied) { throw 'The synthetic ACL did not deny file data reads.' }
        Invoke-Control 'FilesOpenSelected'
        Wait-State 'real OS denial recovers without leaving Files' {
            (Control 'ReaderStatus' "Makaw can’t access this file or profile. Check its permissions and try again.") -and (Control 'FilesLocation' $folder) -and (Enabled 'FilesRefresh')
        } | Out-Null
    } finally { Set-Acl -LiteralPath $restricted -AclObject $originalAcl; $originalAcl = $null }
    Select-Row 'Moved report.docx'
    $moved = Join-Path $run 'Externally moved report.docx'
    [IO.File]::Move($fixtures.missing.path,$moved)
    Invoke-Control 'FilesOpenSelected'
    Wait-State 'missing file recovers without leaving Files' {
        (Control 'ReaderStatus' 'The file could not be found. Locate it and open it again.') -and (Control 'FilesLocation' $folder) -and (Enabled 'FilesRefresh')
    } | Out-Null
    Invoke-Control 'FilesRefresh'
    Wait-State 'stale file disappears after refresh' { (Enabled 'FilesRefresh') -and (Row 'Field journal.docx') -and !(Row 'Moved report.docx') } | Out-Null
    Invoke-Control 'FilesReader'
    Wait-State 'last good section and bookmark retained after file errors' { (Section 'Field journal.docx' 2 2) -and (Control 'BookmarkPage' 'Remove Bookmark') } | Out-Null
    $result.checks += 'Real synthetic-file ACL denial and an external move stayed in Files; the last good Reader position and bookmark survived.'

    $result.phase = 'picker corrupt recovery and valid DOCX selection'
    Use-Picker 'DocumentsOpenFile' $fixtures.corrupt.path
    Wait-State 'corrupt main XML gives an issue without replacing the last good document' {
        (Control 'ReaderStatus' 'This DOCX is invalid or damaged. Choose a readable DOCX file.') -and
        (Section 'Field journal.docx' 2 2) -and (Control 'BookmarkPage' 'Remove Bookmark')
    } | Out-Null
    Use-Picker 'DocumentsOpenFile' $fixtures.alternate.path
    Wait-State 'valid second DOCX opened through native file picker' {
        (Section 'Binder notes.docx' 1 1) -and (Control 'DocxText1' 'A separate DOCX opened in the native picker.') -and (Control 'ReaderStatus' 'DOCX opened')
    } | Out-Null
    $result.checks += 'Native file picker selects valid DOCX; malformed main XML preserves the last good DOCX and bookmark.'
    Invoke-Control 'DocumentsFiles'; Wait-State 'Files ready for reopening' { Enabled 'FilesRefresh' } | Out-Null
    Select-Row 'Field journal.docx'; Invoke-Control 'FilesOpenSelected'
    Wait-State 'same bytes retain section two and bookmark' { (Section 'Field journal.docx' 2 2) -and (Control 'BookmarkPage' 'Remove Bookmark') } | Out-Null
    Close-Preview
    $result.firstDb = Read-Db
    $saved = $result.firstDb.documents | Where-Object path -CEQ $fixtures.field.path
    if ($result.firstDb.documents.Count -ne 2 -or $saved.sha -cne $fixtures.field.sha256 -or $saved.position -ne 2 -or $saved.bookmark -ne 2) {
        throw 'Only two valid files should be stored, including the exact section and bookmark.'
    }

    $result.phase = 'cold Continue, revision invalidation and PDF regression'
    Start-Preview
    Wait-State 'cold Home Continue for section two' { (Control 'ContinueTitle' 'Field journal.docx') -and (Control 'ContinueDocument' 'Continue on section 2') } | Out-Null
    Invoke-Control 'ContinueDocument'
    Wait-State 'cold Continue restored state and content' { (Section 'Field journal.docx' 2 2) -and (Control 'DocxText4' 'Cobalt hinge') -and (Control 'BookmarkPage' 'Remove Bookmark') } | Out-Null
    $result.checks += 'Ordinary close and fresh packaged activation restored section 2 and its exact bookmark from a healthy SQLite profile.'
    $originalField = Join-Path $run 'Original field journal.docx'
    [IO.File]::Move($fixtures.field.path,$originalField)
    [IO.File]::Copy($fixtures.changed.path,$fixtures.field.path)
    Invoke-Control 'HomeNavigation'; Wait-State 'Home Continue before reopening replaced bytes' { Enabled 'ContinueDocument' } | Out-Null
    Invoke-Control 'ContinueDocument'
    Wait-State 'replaced source resets anchors and reports the change' {
        (Section 'Field journal.docx' 1 1) -and (Control 'ReaderStatus' 'The file changed. Opened the new version at section 1.') -and
        (Control 'DocxText0' 'Revised field notes') -and (Control 'BookmarkPage' 'Bookmark Section')
    } | Out-Null
    $result.checks += "A controlled replacement at the same path opened section 1 and discarded the old source hash’s bookmark."
    Use-Picker 'DocumentsOpenFile' $pdf
    Wait-State 'PDF opens in the existing raster Reader, not the DOCX viewport' {
        (Control 'PageStatus' 'Page 1 of 2') -and (Control 'ReaderTitle' 'Reader regression.pdf') -and
        (Control 'RenderedPdfPage' 'Page 1 of 2') -and !(Control 'RenderedDocxSection') -and (Control 'ReaderStatus' 'PDF opened') -and (Enabled 'NextPage')
    } | Out-Null
    Invoke-Control 'NextPage'
    Wait-State 'PDF page navigation still works' { (Control 'PageStatus' 'Page 2 of 2') -and (Control 'RenderedPdfPage' 'Page 2 of 2') -and (Enabled 'DocumentsOpenFile') } | Out-Null
    Close-Preview
    $result.finalDb = Read-Db
    $afterField = $result.finalDb.documents | Where-Object path -CEQ $fixtures.field.path
    $afterPdf = $result.finalDb.documents | Where-Object path -CEQ $pdf
    if ($result.finalDb.documents.Count -ne 3 -or $afterField.sha -cne $fixtures.changed.sha256 -or $afterField.position -ne 1 -or $null -ne $afterField.bookmark -or
        $afterPdf.sha -cne $fixtures.pdf.sha256 -or $afterPdf.position -ne 2) { throw 'Final profile did not retain the new DOCX SHA, cleared anchor and independent PDF location.' }
    $result.checks += 'PDF still renders and navigates with Page labels; both ordinary exits and the exact final SQLite rows passed.'
    $result.passed = $true
} catch {
    $result.failure = $_.Exception.Message
    if ($root -and $proc -and !$proc.HasExited) {
        try { $result.visibleState = @('ReaderTitle','PageStatus','DocxMode','ReaderStatus','FilesLocation','FilesSummary' | ForEach-Object {
            $el = Control $_; if ($el) { [ordered]@{ id = $_; name = $el.Current.Name } }
        }) } catch { $result.diagnosticFailure = $_.Exception.Message }
    }
    $result.failureType = $_.Exception.GetType().FullName
} finally {
    $cleanupIssues = @()
    if ($originalAcl) {
        try { Set-Acl -LiteralPath $restricted -AclObject $originalAcl }
        catch { $cleanupIssues += "Fixture ACL: $($_.Exception.Message)" }
    }
    try {
        if ($proc -and !$proc.HasExited -and $h -ne 0 -and [Makaw.QA.FolderPickerProbe]::Pid($h) -eq $proc.Id) {
            $owned = [Makaw.QA.FolderPickerProbe]::FindOwned($h)
            if ($owned -ne 0) {
                $null = [Makaw.QA.NativeProbe]::Close($owned)
                Wait-State 'owned dialog closes' { ![Makaw.QA.FolderPickerProbe]::IsWindow($owned) } 10 | Out-Null
            }
            Close-Preview
        }
    } catch { $cleanupIssues += "Preview exit: $($_.Exception.Message)" }
    try {
        if ($markerChanged) {
            if ((Target-Processes) -or [IO.File]::ReadAllText($marker) -cne $profile) { throw 'Preview or marker changed; retain backup and do not overwrite.' }
            [IO.File]::WriteAllBytes($marker,$originalMarker)
            $result.operatorMarkerUnchanged = (Sha $marker) -ceq $markerHash
            $after = Preservation
            $result.otherRegistrationsAndHandlersUnchanged = $after -ceq $preserved
            $result.sourceBytesUnchanged = $true
            foreach ($key in $fixtures.Keys) {
                $actual = switch ($key) {
                    'field' { if ($originalField -and [IO.File]::Exists($originalField)) { $originalField } else { $fixtures[$key].path }; break }
                    'missing' { if ($moved -and [IO.File]::Exists($moved)) { $moved } else { $fixtures[$key].path }; break }
                    default { $fixtures[$key].path }
                }
                if ((Sha $actual) -cne $fixtures[$key].sha256) { $result.sourceBytesUnchanged = $false }
            }
            if ($originalField -and [IO.File]::Exists($originalField) -and (Sha $fixtures.field.path) -cne $fixtures.changed.sha256) { $result.sourceBytesUnchanged = $false }
            if (!$result.operatorMarkerUnchanged -or !$result.otherRegistrationsAndHandlersUnchanged -or !$result.sourceBytesUnchanged) { throw 'Source or environment preservation failed.' }
        }
    } catch { $cleanupIssues += "Preservation: $($_.Exception.Message)" }
    if ($cleanupIssues.Count) {
        $result.passed = $false
        $result.cleanupFailure = $cleanupIssues -join '; '
    }
    if ($result.passed) { $result.phase = 'complete' }
    $result.finishedAt = (Get-Date).ToString('o')
    $result | ConvertTo-Json -Depth 9 | Set-Content -LiteralPath (Join-Path $run 'docx-ui.json') -Encoding utf8
}
if (!$result.passed) { throw "DOCX installed proof failed at $($result.phase): $($result.failure) $($result.cleanupFailure)" }
$result | Select-Object phase, passed, finishedAt
