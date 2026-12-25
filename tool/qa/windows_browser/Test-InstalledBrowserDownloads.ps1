#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ArtifactDirectory, [Parameter(Mandatory)][string]$RunDirectory, [switch]$TraceNativeFault)
$ErrorActionPreference = 'Stop'
$env:TEMP = 'D:\Makaw-QA\tmp'; $env:TMP = $env:TEMP
$stage = (Resolve-Path -LiteralPath $ArtifactDirectory).Path
$run = [IO.Path]::GetFullPath($RunDirectory)
if ($stage -notlike 'D:\Makaw-QA\*' -or $run -notlike 'D:\Makaw-QA\*' -or (Test-Path -LiteralPath $run) -or
    $run.StartsWith($stage + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Use a D: stage and a fresh, separate run.' }
[IO.Directory]::CreateDirectory($run) | Out-Null
$app = Join-Path $stage 'app'
$exe = Join-Path $app 'Makaw.Desktop.exe'
$marker = Join-Path $app 'qa-profile.txt'
$profile = Join-Path $run 'profile'
$webData = Join-Path $profile 'browser-webview2'
$identity = 'Hexadigitall.Makaw.DesktopBrowserDownloadsQA'
$readerQa = Join-Path $PSScriptRoot '..\..\..\desktop\windows\qa'
$record = [ordered]@{ startedAt = (Get-Date -Format o); scope = 'Installed WinUI Browser toolbar, owned folder picker, WebView2 and loopback HTTP; not physical/Narrator/signed-release evidence.'; stage = $stage; checks = @(); launches = @(); exits = @(); picker = @(); progress = @(); offers = @(); passed = $false }
$server = $p = $root = $null
$debugger = $null
$window = [IntPtr]::Zero
$changedMarker = $false
function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Get-Preservation {
    $key = Get-Item -LiteralPath 'Registry::HKEY_CLASSES_ROOT\.pdf\OpenWithProgids' -ErrorAction SilentlyContinue
    [ordered]@{
        packages = @(Get-AppxPackage -Name 'Hexadigitall.Makaw.*' | Where-Object Name -CNE $identity | Sort-Object Name | ForEach-Object {
            $m = Join-Path $_.InstallLocation 'qa-profile.txt'
            [ordered]@{ name = $_.PackageFullName; location = $_.InstallLocation; manifest = Sha (Join-Path $_.InstallLocation 'AppxManifest.xml'); marker = if (Test-Path -LiteralPath $m) { Sha $m } }
        }); defaultPdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
        openWith = @(if ($key) { $key.GetValueNames() | Sort-Object })
    } | ConvertTo-Json -Depth 7 -Compress
}
function Target-Procs { Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe }
function Owned-Engine {
    Get-CimInstance -ClassName Win32_Process -Filter "Name='msedgewebview2.exe'" | Where-Object {
        $_.CommandLine -and $_.CommandLine.IndexOf($webData, [StringComparison]::OrdinalIgnoreCase) -ge 0
    }
}
function Wait-For([string]$Description, [scriptblock]$Predicate, [int]$Seconds=18) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($p -and $p.HasExited) { throw "Browser QA exited early ($($p.ExitCode)) while waiting for $Description." }
        try { $value = & $Predicate; if ($value) { return $value } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out: $Description"
}
function Control([string]$Id, $Under=$root) {
    if (!$Under) { return }
    $filter = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Id)
    $els = @($Under.FindAll([System.Windows.Automation.TreeScope]::Descendants, $filter) | Where-Object {
        $_.Current.ProcessId -eq $p.Id -and !$_.Current.IsOffscreen
    })
    if ($els.Count -eq 1) { $els[0] }
}
function Invoke-Element($Element) {
    if (!$Element -or !$Element.Current.IsEnabled) { throw 'Expected visible/effective app control.' }
    $pattern = $null
    if ($Element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke(); return }
    if ($Element.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pattern)) { $pattern.Toggle(); return }
    throw 'No app-owned invocation pattern.'
}
function Control-Text([string]$Id) { $el = Control $Id; if ($el) { $el.Current.Name } }
function Address-Pattern {
    $element = Wait-For 'unique visible Browser address field' { Control 'BrowserAddress' } 6
    $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
}
function Navigate([string]$Target) {
    (Address-Pattern).SetValue($Target)
    Start-Sleep -Milliseconds 100
    Invoke-Element (Wait-For 'enabled Go button' { $g = Control 'BrowserGo'; if ($g -and $g.Current.IsEnabled) { $g } })
}
function Normal-Close {
    if ($p -and !$p.HasExited -and $p.Path -ieq $exe -and $window -ne 0) {
        if (![Makaw.QA.NativeProbe]::Close($window) -or !$p.WaitForExit(20000)) { throw 'The exact Browser QA window did not close; no processes were killed.' }
        $p.ExitCode
    }
}

function Require($Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function Open-Preview([string]$ProfileDirectory) {
    Require (!(Target-Procs) -and $ProfileDirectory.StartsWith($run + '\',[StringComparison]::OrdinalIgnoreCase)) 'Preview is active or profile is not in the test run.'
    $script:profile = $ProfileDirectory
    $script:webData = Join-Path $ProfileDirectory 'browser-webview2'
    [IO.File]::WriteAllText($marker, $ProfileDirectory)
    $script:changedMarker = $true
    $activatedPid = [Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw')
    $session = (Get-Process -Id $PID).SessionId
    $script:p = Wait-For 'exact Browser Downloads QA image and session' {
        $x = Get-Process -Id $activatedPid -ErrorAction SilentlyContinue
        if ($x -and $x.SessionId -eq $session -and $x.Path -ieq $exe) { $x }
    } 20
    Require ([Makaw.QA.NativeProbe]::PackageFullName($p.Handle) -ceq $pkg.PackageFullName) 'The launched process has the wrong package identity.'
    $script:window = [IntPtr](Wait-For 'main HWND' { $p.Refresh(); if ($p.MainWindowHandle -ne 0) { $p.MainWindowHandle } } 55)
    $script:root = [System.Windows.Automation.AutomationElement]::FromHandle($window)
    Require ($root.Current.ProcessId -eq $p.Id) 'The expected process does not own the UIA window.'
    $record.launches += [ordered]@{ pid = $p.Id; profile = $ProfileDirectory; dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($window) }
}
function Trace-PreviewNativeFault {
    $cdb = "${env:ProgramFiles(x86)}\Windows Kits\10\Debuggers\x64\cdb.exe"
    Require ((Test-Path -LiteralPath $cdb -PathType Leaf) -and $run -match '^D:\\Makaw-QA\\[A-Za-z0-9_-]+$') 'Native fault tracing needs x64 CDB and a simple D: receipt path.'
    $capture = Join-Path $run "fault-$($p.Id)"
    # CDB treats the runtime's int3 as an immediate stop, even if an exception
    # filter was installed. Feed commands at consecutive debugger prompts.
    $commands = @(
        'g', '.lastevent', '.exr -1', 'kn 32',
        '.frame /c 09; r rbx; dqs @rbx L6; dqs poi(@rbx) L8; u poi(poi(@rbx)+0x20) L15',
        '.frame /c 0a; r rbx; dqs @rbx L6; dqs poi(@rbx) L8; u poi(poi(@rbx)+0x20) L15',
        '.frame /c 0b; r rbx; dqs @rbx L6; dqs poi(@rbx) L8; u poi(poi(@rbx)+0x20) L15',
        '.frame /c 0c; r rbx; dqs @rbx L6; dqs poi(@rbx) L8; u poi(poi(@rbx)+0x20) L15',
        '.frame /c 0d; r rbx; dqs @rbx L6; dqs poi(@rbx) L8; u poi(poi(@rbx)+0x20) L15',
        ".dump /m $capture.dmp"
    )
    $sosPath = Join-Path (Split-Path -Parent $cdb) 'winext\sos\sos.dll'
    if ((Test-Path -LiteralPath $sosPath -PathType Leaf) -and $app -match '^D:\\Makaw-QA\\[A-Za-z0-9_-]+\\app$') {
        $sos = (New-Object -ComObject Scripting.FileSystemObject).GetFile($sosPath).ShortPath
        if ($sos -notmatch '\s') { $commands += ".load $sos", ".cordll -u -l -lp $app", '!threads', '!clrstack -a', '!dso', '!dumpheap -stat -type WebView2', '!dumpheap -stat -type ObjectReference' }
    }
    [IO.File]::WriteAllLines("$capture.cdb", [string[]]($commands + 'q'))
    $script:debugger = Start-Process -WindowStyle Hidden -FilePath $cdb -ArgumentList @('-p', $p.Id, '-G', '-y', ('"{0}"' -f $app)) -PassThru `
        -RedirectStandardInput "$capture.cdb" -RedirectStandardOutput "$capture.log" -RedirectStandardError "$capture.stderr"
    $record.scope += ' Native debugger attached after interruption; diagnostic run only.'
}
function Close-Preview {
    $exitCode = Normal-Close
    Require ($null -ne $exitCode -and $exitCode -eq 0) 'Expected normal exit 0.'
    $record.exits += $exitCode
    $p.Dispose(); $script:p = $script:root = $null
    Wait-For 'owned engine exit' { !(Owned-Engine) } 22 | Out-Null
}
function Press([string]$Id) {
    Invoke-Element (Wait-For "enabled $Id" { $el = Control $Id; if ($el -and $el.Current.IsEnabled) { $el } })
}
function Phase([string]$Name) {
    Wait-For "Download phase: $Name" { (Control-Text 'BrowserDownloadStatus') -clike "$Name*" } 32 | Out-Null
}
function Open-Downloads { Press 'BrowserDownloadsButton'; Wait-For 'native Downloads panel' { Control 'BrowserDownloadBack' } | Out-Null }
function Owned-Navigate([string]$Path) {
    Require ($Path -cin '/downloads','/redirect','/missing','/attachment','/attachment-slow','/attachment-interrupt','/attachment-conflict','/attachment-protected') 'Use only the owned loopback fixture.'
    Navigate ($origin + $Path)
}
function Start-Request([string]$Path, [string]$ExpectedName) {
    Owned-Navigate $Path
    Wait-For 'download awaiting native approval' { (Control-Text 'BrowserStatus') -clike '*waiting for approval*' -and (Control-Text 'BrowserDownloadsButton') -ceq 'Downloads (1)' } 30 | Out-Null
    $record.offers += [ordered]@{ request = $Path; pageAddressAtOffer = (Address-Pattern).Current.Value }
    Require ([Makaw.QA.NativeProbe]::OwnedFileDialog($window) -eq [IntPtr]::Zero) 'A website offer opened a picker automatically.'
    Open-Downloads
    Phase 'Choose a save folder'
    $row = Wait-For 'selected BrowserDownloadList item' {
        $list = Control 'BrowserDownloadList'
        if ($list) { $list.GetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection() | Select-Object -First 1 }
    } 6
    Require ($row.Current.Name -ceq "$ExpectedName, Choose a save folder" -and (Control-Text 'BrowserDownloadSource') -ceq $origin) 'The selected row does not show the exact safe leaf and source origin.'
}
function Folder([string]$Name) {
    $path = Join-Path $run $Name
    [IO.Directory]::CreateDirectory($path).FullName
}
function Picker([string]$Folder='') {
    if ($Folder) {
        $resolved = (Resolve-Path -LiteralPath $Folder).Path
        Require ($resolved.StartsWith($run + '\',[StringComparison]::OrdinalIgnoreCase) -and $resolved -ceq $Folder) 'Picker only accepts exact directories below this disposable run.'
    }
    $event = [ordered]@{ action = if ($Folder) { 'Select' } else { 'Cancel' }; folder = $Folder; completed = $false }
    $record.picker += $event
    Press 'BrowserDownloadChoose'
    $dialog = [IntPtr](Wait-For 'exact owned foreground folder dialog' {
        $w = [Makaw.QA.NativeProbe]::OwnedFileDialog($window)
        if ([Makaw.QA.DownloadPickerProbe]::OwnsForeground($window, $w)) { $w }
    } 15)
    if ($Folder) {
        try { [Makaw.QA.DownloadPickerProbe]::ChooseFolder($window, $dialog, $Folder) }
        catch {
            $event.windowChildren = @([Makaw.QA.DownloadPickerProbe]::Describe($window, $dialog))
            $dialogRoot = [System.Windows.Automation.AutomationElement]::FromHandle($dialog)
            $event.dialogElements = @($dialogRoot.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
                Where-Object { $_.Current.ProcessId -eq $p.Id -and !$_.Current.IsOffscreen } |
                Select-Object -First 50 | ForEach-Object { $item = $_.Current; [ordered]@{ id = $item.AutomationId; type = $item.ControlType.ProgrammaticName } })
            throw
        }
    }
    else { [Makaw.QA.DownloadPickerProbe]::Cancel($window, $dialog) }
    Wait-For 'owned picker dismissal' { [Makaw.QA.NativeProbe]::OwnedFileDialog($window) -eq [IntPtr]::Zero } | Out-Null
    $event.completed = $true
}
function Assert-Contents([string]$Folder, [string[]]$Files) {
    $actual = @(Get-ChildItem -LiteralPath $Folder -Force | Sort-Object Name | Select-Object -ExpandProperty Name)
    Require (($actual -join '|') -ceq (($Files | Sort-Object) -join '|')) "Unexpected files (including staging) under ${Folder}: $actual"
}
function Measure-PendingSpool([string]$Folder) {
    foreach ($entry in Get-ChildItem -LiteralPath $Folder -Force) {
        $regular = !$entry.PSIsContainer -and !$entry.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)
        $sample = [ordered]@{ name = $entry.Name; attributes = [string]$entry.Attributes; regular = $regular; listedBytes = $entry.Length; handleBytes = $null; streams = @() }
        if ($regular) {
            try {
                $stream = [IO.File]::Open($entry.FullName, 'Open', 'Read', [IO.FileShare]'ReadWrite, Delete')
                try { $sample.handleBytes = $stream.Length }
                finally { $stream.Dispose() }
                $sample.streams = @(Get-Item -LiteralPath $entry.FullName -Stream '*' | ForEach-Object Stream)
            } catch [IO.IOException] { $sample.readError = $_.Exception.GetType().Name }
        }
        $sample
    }
}
function Assert-PendingSpool([object[]]$Entries) {
    Require ($Entries.Count -eq 0) 'WebView2 created download staging before approval; see the recorded path, handle length and streams.'
}
function Wait-SpoolClear {
    Wait-For 'empty profile download spool after settling the offer' { !(Get-ChildItem -LiteralPath $unapproved -Force) } 5 | Out-Null
}
function Wait-AttachmentWrite([string]$Path, [string]$Event, [long]$Bytes) {
    Wait-For "fixture wrote $Bytes bytes for $Path" {
        Get-Content -LiteralPath (Join-Path $run 'attachment-streams.jsonl') | ConvertFrom-Json | Where-Object {
            $_.path -ceq $Path -and $_.event -ceq $Event -and $_.bytesWritten -eq $Bytes
        }
    } 8
}
function Progress-Bytes {
    $progress = Control 'BrowserDownloadProgress'
    $text = Control-Text 'BrowserDownloadBytes'
    if ($progress -and $text -match '^(.+) of .+ bytes$') {
        $part = $Matches[1] -replace '\D',''
        if ($part) { [long]$part }
    }
}
function Wait-Progress([string]$Folder, [string]$Filename) {
    Phase 'Downloading'
    $initial = Wait-For 'first nonzero byte progress' { $n = Progress-Bytes; if ($n -gt 0 -and $n -lt 1048576) { $n } } 12
    $later = Wait-For 'increasing byte progress' { $n = Progress-Bytes; if ($n -gt $initial -and $n -lt 1048576) { $n } } 12
    Require (!(Test-Path -LiteralPath (Join-Path $Folder $Filename)) -and @(Get-ChildItem -LiteralPath $Folder -Force -Directory -Filter '.makaw-download-*').Count -eq 1) 'Partial bytes were not isolated from the final name.'
    $record.progress += [ordered]@{ file = $Filename; folder = $Folder; firstBytes = $initial; laterBytes = $later; expectedBytes = 1048576 }
}
try {
    $build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $registration = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    if (!$pkg -or $pkg.PackageFullName -cne $registration.packageFullName -or !$pkg.IsDevelopmentMode -or $pkg.InstallLocation -ine $app -or $pkg.Status -ne 'Ok' -or
        !$registration.originalRegistrationsAndPdfHandlerUnchanged -or $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
        (Sha $exe) -cne $build.exeSha256 -or (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or (Sha $build.package) -cne $build.msixSha256 -or
        (Sha (Join-Path $app 'AppxManifest.xml')) -cne $build.sourceFileSha256.'packaging\AppxManifest.BrowserDownloads.xml' -or
        [IO.File]::ReadAllText($marker) -cne $registration.profile -or $registration.profile -notlike 'D:\Makaw-QA\*') { throw 'Wrong Browser Downloads QA artifact or profile.' }
    foreach ($scope in 'Process','User','Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'Remove the profile override before testing.' }
    }
    if (![Environment]::UserInteractive -or (Get-Process -Id $PID).SessionId -eq 0 -or (Target-Procs)) { throw 'Use the interactive desktop with Browser QA closed.' }
    $record.package = $pkg.PackageFullName
    $os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $record.windowsBuild = "$($os.CurrentBuild).$($os.UBR)"
    $record.msixSha256 = $build.msixSha256; $record.sourceCommit = $build.sourceCommit; $record.applicationSha256 = $build.applicationSha256
    $record.harnessSha256 = Sha $PSCommandPath
    $before = Get-Preservation
    $originalMarker = [IO.File]::ReadAllBytes($marker)
    $originalMarkerHash = Sha $marker
    Add-Type -Path (Join-Path $readerQa 'NativeProbe.cs')
    Add-Type -Path (Join-Path $PSScriptRoot 'DownloadPickerProbe.cs')
    $record.pickerProbeSha256 = Sha (Join-Path $PSScriptRoot 'DownloadPickerProbe.cs')
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $python = & py.exe -3 -I -B -c 'import sys;print(sys.executable)'
    if ($LASTEXITCODE -or !(Test-Path -LiteralPath $python -PathType Leaf)) { throw 'Python 3 executable is required.' }
    $fixtureScript = Join-Path $PSScriptRoot 'browser_fixture.py'
    $record.fixtureScriptSha256 = Sha $fixtureScript
    $server = Start-Process -WindowStyle Hidden -FilePath $python -ArgumentList @('-I','-B',('"{0}"' -f $fixtureScript),('"{0}"' -f $run),'--ledger') -PassThru `
        -RedirectStandardOutput (Join-Path $run 'fixture.stdout') -RedirectStandardError (Join-Path $run 'fixture-http.log')
    $ready = Join-Path $run 'fixture.json'
    Wait-For 'owned loopback server' { !$server.HasExited -and (Test-Path -LiteralPath $ready) -and (Get-Item -LiteralPath $ready).Length -gt 0 } 9 | Out-Null
    $fixture = Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
    if ($fixture.pid -ne $server.Id -or $fixture.origin -notmatch '^http://127\.0\.0\.1:\d+/$') { throw 'Wrong loopback fixture.' }
    $origin = $fixture.origin.TrimEnd('/')

    $record.phase = 'empty installed Downloads and native entry points'
    Open-Preview $profile
    Wait-For 'native Browser workspace' { (Control-Text 'BrowserHeading') -ceq 'New Tab' } 35 | Out-Null
    Open-Downloads
    Require ((Control-Text 'BrowserDownloadEmpty') -ceq 'No downloads in this window yet.') 'An empty profile showed a fake download.'
    Press 'BrowserDownloadBack'
    Wait-For 'return to a fresh tab' { !(Control 'BrowserDownloadBack') -and (Control-Text 'BrowserHeading') -ceq 'New Tab' } | Out-Null
    $record.shortcut = 'BLOCKED: exact app did not own foreground'
    (Control 'BrowserAddress').SetFocus()
    if ([Makaw.QA.NativeProbe]::TryKeyChord($window, 0x11, 0x4a)) {
        Wait-For 'Ctrl+J in the exact foreground WinUI window' { Control 'BrowserDownloadBack' } | Out-Null
        Press 'BrowserDownloadBack'
        $record.shortcut = 'PASS: Ctrl+J from native address focus opened the same Downloads view'
    }
    # The app menu is separate from the page. Invoke only the menu item with our ID.
    $menuCondition = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty, 'Browser')
    $browserMenu = @($root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $menuCondition) | Where-Object {
        $_.Current.ProcessId -eq $p.Id -and !$_.Current.IsOffscreen -and $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::MenuItem
    })
    Require ($browserMenu.Count -eq 1) 'Expected a unique native Browser menu.'
    $pattern = $null
    if ($browserMenu[0].TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern, [ref]$pattern)) { $pattern.Expand() }
    else { Invoke-Element $browserMenu[0] }
    Press 'BrowserDownloadsMenu'
    Wait-For 'Browser menu command opens the same panel' { Control 'BrowserDownloadBack' } | Out-Null
    Press 'BrowserDownloadBack'
    $record.checks += 'An empty installed preview used one native Browser panel from the toolbar and application menu; no fake rows or new workspace.'

    $record.phase = 'ordinary page navigation with the response gate enabled'
    $known = Folder 'known'; $repeat = Folder 'repeat'
    Owned-Navigate '/downloads'
    Wait-For 'owned parent document' { (Control-Text 'BrowserStatus') -ceq 'Page loaded' -and (Control-Text 'BrowserTab1') -ceq 'Owned Downloads page' } 40 | Out-Null
    Owned-Navigate '/redirect'
    Wait-For 'normal redirect continues to Beta' { (Control-Text 'BrowserStatus') -ceq 'Page loaded' -and (Control-Text 'BrowserTab1') -ceq 'Beta page' -and (Address-Pattern).Current.Value -ceq "$origin/beta" } | Out-Null
    Owned-Navigate '/missing'
    Wait-For 'ordinary HTTP error still has recovery' { (Control-Text 'BrowserStatus') -clike '*HTTP 404*' } | Out-Null
    Press 'BrowserBack'
    Wait-For 'Back to Beta' { (Control-Text 'BrowserStatus') -ceq 'Page loaded' -and (Address-Pattern).Current.Value -ceq "$origin/beta" } | Out-Null
    Press 'BrowserBack'
    Wait-For 'Back to the exact attachment parent' { (Control-Text 'BrowserStatus') -ceq 'Page loaded' -and (Control-Text 'BrowserTab1') -ceq 'Owned Downloads page' -and (Address-Pattern).Current.Value -ceq "$origin/downloads" } | Out-Null
    $record.checks += 'The attachment gate let ordinary documents and redirects load; Back recovered from a real HTTP 404 to the same parent page.'

    $record.phase = 'pending attachment spool and cancellation'
    $runtimeImages = @(Owned-Engine | ForEach-Object ExecutablePath | Sort-Object -Unique)
    Require ($runtimeImages.Count -eq 1 -and $runtimeImages[0]) 'Could not identify the WebView2 runtime for this profile.'
    $record.webView2Version = [Diagnostics.FileVersionInfo]::GetVersionInfo($runtimeImages[0]).ProductVersion
    $unapproved = Join-Path $webData 'unapproved-downloads'
    $slowName = 'makaw-attachment-slow.bin'
    $pending = [ordered]@{ samples = @() }
    $record.pendingSpool = $pending
    $pending.beforeOffer = @(Measure-PendingSpool $unapproved)
    Require (!$pending.beforeOffer) 'The fresh profile download spool was not empty.'
    Start-Request '/attachment-slow' $slowName
    $pending.slowWriteWhilePending = Wait-AttachmentWrite '/attachment-slow' 'first-chunk' 16384
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        Require ((Control-Text 'BrowserDownloadStatus') -clike 'Choose a save folder*') 'The attachment did not stay pending without approval.'
        Assert-Contents $known @()
        $pending.samples += [ordered]@{ elapsedMs = $clock.ElapsedMilliseconds; entries = @(Measure-PendingSpool $unapproved) }
        Start-Sleep -Milliseconds 330
    } while ($clock.ElapsedMilliseconds -lt 2500)
    Press 'BrowserDownloadCancel'; Phase 'Cancelled'
    Wait-SpoolClear
    Assert-Contents $known @()
    $pending.afterCancel = @(Measure-PendingSpool $unapproved)
    foreach ($sample in $pending.samples) { Assert-PendingSpool $sample.entries }
    $record.checks += 'While streaming, an unapproved attachment produced no spool file or output. Cancel removed the offer while Browser remained open.'

    $record.phase = 'explicit approval and picker cancellation'
    $knownName = 'makaw-browser-fixture.txt'
    $knownPath = Join-Path $known $knownName
    $expected = [Text.Encoding]::UTF8.GetBytes("Owned test-only attachment.`n")
    $expectedHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($expected)).ToLowerInvariant()
    Start-Request '/attachment' $knownName
    $pending.knownWriteWhilePending = Wait-AttachmentWrite '/attachment' 'response-ended' $expected.Length
    Assert-Contents $known @()
    $pending.beforePicker = @(Measure-PendingSpool $unapproved)
    Assert-PendingSpool $pending.beforePicker
    Picker
    Wait-For 'folder chooser cancelled; request still actionable' { (Control-Text 'BrowserDownloadStatus') -clike '*No folder was chosen*' -and (Control 'BrowserDownloadChoose').Current.IsEnabled } | Out-Null
    Assert-Contents $known @()
    $pending.afterPickerCancel = @(Measure-PendingSpool $unapproved)
    Assert-PendingSpool $pending.afterPickerCancel
    if ($record.shortcut -clike 'BLOCKED*' -and [Makaw.QA.NativeProbe]::GetForegroundWindow() -eq $window) {
        Press 'BrowserDownloadBack'
        (Control 'BrowserAddress').SetFocus()
        if ([Makaw.QA.NativeProbe]::TryKeyChord($window, 0x11, 0x4a)) {
            Wait-For 'Ctrl+J after verified picker focus return' { Control 'BrowserDownloadBack' } | Out-Null
            $record.shortcut = 'PASS: Ctrl+J from native address focus opened the same Downloads view after picker dismissal'
        } else { Open-Downloads }
    }
    $record.checks += 'The owned website attachment never opened a picker. Dismissing the native chooser left a usable pending row and no output.'

    $record.phase = 'save exact known attachment'
    Picker $known; Phase 'Saved'
    Require ((Sha $knownPath) -ceq $expectedHash -and (Get-Item -LiteralPath $knownPath).Length -eq $expected.Length -and
        (Control-Text 'BrowserDownloadBytes') -ceq "$($expected.Length) bytes") 'Completion did not match independent known bytes.'
    Assert-Contents $known @($knownName)
    Wait-SpoolClear
    $record.saved = [ordered]@{ path = $knownPath; sha256 = $expectedHash; length = $expected.Length }
    Press 'BrowserDownloadBack'
    Wait-For 'parent document survives attachment navigation' { (Control-Text 'BrowserTab1') -ceq 'Owned Downloads page' -and (Address-Pattern).Current.Value -ceq "$origin/downloads" -and
        (Control-Text 'BrowserStatus') -cnotlike '*waiting for approval*' } | Out-Null
    $record.checks += 'The selected folder received the exact attachment and no staging files. Browser returned to the original page.'

    $record.phase = 'protected filename refused without an offer'
    Owned-Navigate '/attachment-protected'
    Wait-For 'protected filename refusal' { (Control-Text 'BrowserStatus') -clike '*filename is not supported*' } | Out-Null
    Require ((Control-Text 'BrowserDownloadsButton') -ceq 'Downloads' -and [Makaw.QA.NativeProbe]::OwnedFileDialog($window) -eq [IntPtr]::Zero -and
        (Address-Pattern).Current.Value -ceq "$origin/downloads") 'The protected attachment created an offer, opened a picker or replaced the page.'
    Wait-SpoolClear
    Assert-Contents $known @($knownName)
    $record.checks += 'A protected filename was refused without a picker, pending row or residual spool file.'

    $record.phase = 'existing name and recovery in another folder'
    Start-Request '/attachment' $knownName
    Picker $known
    Wait-For 'same-name destination refused before writing' { (Control-Text 'BrowserDownloadStatus') -clike '*already exists*' -and (Control 'BrowserDownloadChoose').Current.IsEnabled } | Out-Null
    Require ((Sha $knownPath) -ceq $expectedHash) 'The first output changed.'
    Assert-Contents $known @($knownName)
    Picker $repeat; Phase 'Saved'
    Require ((Sha (Join-Path $repeat $knownName)) -ceq $expectedHash -and (Sha $knownPath) -ceq $expectedHash) 'Safe alternate location recovery failed.'
    Assert-Contents $repeat @($knownName)
    Wait-SpoolClear
    $record.checks += 'An existing name was refused without overwrite; the same request saved exact bytes after the user chose a different folder.'

    $record.phase = 'progress, no visible partial and explicit Cancel'
    $cancel = Folder 'cancel'
    Start-Request '/attachment-slow' $slowName
    Picker $cancel
    Wait-Progress $cancel $slowName
    Press 'BrowserDownloadCancel'; Phase 'Cancelled'
    Assert-Contents $cancel @()
    Wait-SpoolClear
    $record.checks += 'The native byte counter increased on an actual transfer; Cancel removed owned staging without exposing the final filename.'

    $record.phase = 'premature EOF and failed transfer cleanup'
    $failed = Folder 'failed'
    Start-Request '/attachment-interrupt' 'makaw-attachment-interrupt.bin'
    Picker $failed; Phase 'Failed'
    Assert-Contents $failed @()
    Wait-SpoolClear
    $record.interruption = Control-Text 'BrowserDownloadStatus'
    $record.checks += 'The fixture intentionally closed before advertised length. The transfer showed Failed and published no file or staging content.'
    if ($TraceNativeFault) { Trace-PreviewNativeFault }

    $record.phase = 'conflicting new file created during transfer'
    $race = Folder 'race'; $raceName = 'makaw-attachment-conflict.bin'; $racePath = Join-Path $race $raceName
    Start-Request '/attachment-conflict' $raceName
    Picker $race; Wait-Progress $race $raceName
    $sentinel = [Text.Encoding]::UTF8.GetBytes('New local file, not owned by the download')
    $other = [IO.File]::Open($racePath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $other.Write($sentinel) } finally { $other.Dispose() }
    $sentinelHash = Sha $racePath
    Phase 'Failed'
    Require ((Sha $racePath) -ceq $sentinelHash -and (Control-Text 'BrowserDownloadStatus') -clike '*already exists*') 'Commit did not preserve the new local destination.'
    Assert-Contents $race @($raceName)
    Wait-SpoolClear
    $record.checks += 'A separate file created while bytes were arriving was preserved exactly; completion did not replace it or leave a stage.'

    $record.phase = 'close origin tab mid-transfer'
    $byTab = Folder 'by-tab'
    Start-Request '/attachment-slow' $slowName
    Picker $byTab; Wait-Progress $byTab $slowName
    Invoke-Element (Control 'CloseButton' (Control 'BrowserTab1'))
    Wait-For 'origin tab removed and replacement remains usable' { !(Control 'BrowserTab1') -and (Control-Text 'BrowserHeading') -ceq 'New Tab' } | Out-Null
    Open-Downloads; Phase 'Cancelled'
    Assert-Contents $byTab @()
    Wait-SpoolClear
    $record.checks += 'Closing the exact source tab cancelled its live transfer, removed partial staging and left a usable Browser tab.'

    $record.phase = 'close exact app mid-transfer; relaunch with same disposable profile'
    $byApp = Folder 'by-app'
    Start-Request '/attachment-slow' $slowName
    Picker $byApp; Wait-Progress $byApp $slowName
    $initialProfile = $profile
    Close-Preview
    Assert-Contents $byApp @()
    Assert-Contents $unapproved @()
    Open-Preview $initialProfile
    Wait-For 'reopened native Browser' { Control 'BrowserDownloadsButton' } 45 | Out-Null
    Open-Downloads
    Require ((Control-Text 'BrowserDownloadEmpty') -ceq 'No downloads in this window yet.' -and (Sha $knownPath) -ceq $expectedHash -and
        (Sha (Join-Path $repeat $knownName)) -ceq $expectedHash -and (Sha $racePath) -ceq $sentinelHash) 'Reopen unexpectedly restored a list or changed output data.'
    $record.checks += 'Normal window close cancelled an in-flight transfer and drained its partial files and owned engine. Relaunch starts with an empty list and preserves earlier finished files.'

    $record.phase = 'close relaunched app with a pending offer'
    Start-Request '/attachment-slow' $slowName
    $pending.beforeWindowClose = @(Measure-PendingSpool $unapproved)
    Assert-PendingSpool $pending.beforeWindowClose
    Close-Preview
    Assert-Contents $unapproved @()
    $record.checks += 'Closing the relaunched window with an unapproved offer left no profile spool file.'

    $record.phase = 'abnormal exit mid-transfer and restart orphan staging recovery'
    $crash = Folder 'by-crash'
    $keepPath = Join-Path $crash 'keep.txt'
    [IO.File]::WriteAllText($keepPath, 'Unrelated sibling beside an abnormal-exit stage')
    $keepHash = Sha $keepPath
    Open-Preview $initialProfile
    Wait-For 'reopened native Browser for abnormal-exit recovery' { Control 'BrowserDownloadsButton' } 45 | Out-Null
    Start-Request '/attachment-slow' $slowName
    Picker $crash
    Wait-Progress $crash $slowName
    $orphanStage = @(Get-ChildItem -LiteralPath $crash -Force -Directory -Filter '.makaw-download-*' | Select-Object -ExpandProperty Name)
    Require ($orphanStage.Count -eq 1) 'Expected one active owned stage before simulated crash.'
    Stop-Process -Id $p.Id -Force
    $null = $p.WaitForExit(10000)
    $p.Dispose(); $script:p = $script:root = $null; $script:window = [IntPtr]::Zero
    Wait-For 'owned engine exit after abnormal termination' { !(Owned-Engine) } 25 | Out-Null
    Assert-Contents $crash @('keep.txt', $orphanStage[0])
    Require ((Sha $keepPath) -ceq $keepHash) 'Sibling changed during simulated crash.'
    Open-Preview $initialProfile
    Wait-For 'reopened native Browser after abnormal exit' { Control 'BrowserDownloadsButton' } 45 | Out-Null
    Assert-Contents $crash @('keep.txt')
    Require ((Sha $keepPath) -ceq $keepHash) 'Orphan recovery modified a sibling file.'
    Open-Downloads
    Require ((Control-Text 'BrowserDownloadEmpty') -ceq 'No downloads in this window yet.' -and (Sha $knownPath) -ceq $expectedHash -and
        (Sha (Join-Path $repeat $knownName)) -ceq $expectedHash -and (Sha $racePath) -ceq $sentinelHash) 'Abnormal-exit restart changed downloads list or earlier saved files.'
    Close-Preview
    $record.abnormalRecovery = [ordered]@{ orphanStage = $orphanStage[0]; siblingHash = $keepHash; cleanedOnRestart = $true }
    $record.checks += 'Relaunching after an abnormal mid-transfer termination automatically removed the owned orphan stage, preserved sibling bytes and earlier files, and kept Downloads clean.'
    if ($TraceNativeFault) { $record.phase = 'instrumented diagnostic complete' }
    else { $record.passed = $true }
} catch {
    $record.failure = $_.Exception.Message
    try {
        if ($root -and $p -and !$p.HasExited) {
            if (Control 'BrowserAddress') { $record.addressAtFailure = (Address-Pattern).Current.Value }
            $record.controlTree = @($root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
                Where-Object { $_.Current.ProcessId -eq $p.Id } | Select-Object -First 150 | ForEach-Object {
                    $c = $_.Current; [ordered]@{ id=$c.AutomationId; name=$c.Name; type=$c.ControlType.ProgrammaticName; offscreen=$c.IsOffscreen; enabled=$c.IsEnabled }
                })
        }
    } catch { $record.diagnosticFailure = $_.Exception.Message }
    throw
} finally {
    try {
        if ($p) {
            $dialog = [Makaw.QA.NativeProbe]::OwnedFileDialog($window)
            if ([Makaw.QA.DownloadPickerProbe]::OwnsForeground($window, $dialog)) {
                [Makaw.QA.DownloadPickerProbe]::Cancel($window, $dialog)
            }
            $record.cleanupExit = Normal-Close; $p.Dispose()
        }
        if ($debugger) { $null = $debugger.WaitForExit(10000); $debugger.Dispose() }
        if ($changedMarker) {
            if ((Target-Procs) -or [IO.File]::ReadAllText($marker) -cne $profile) { throw 'The preview is still running or the marker changed.' }
            [IO.File]::WriteAllBytes($marker, $originalMarker)
            $record.operatorMarkerRestored = (Sha $marker) -ceq $originalMarkerHash
            $record.otherPackagesAndPdfHandlersUnchanged = (Get-Preservation) -ceq $before
            if (!$record.operatorMarkerRestored -or !$record.otherPackagesAndPdfHandlersUnchanged) { throw 'Preview isolation did not pass.' }
        }
    } catch { $record.passed = $false; $record.cleanupFailure = $_.Exception.Message; throw }
    finally {
        if ($server) { if (!$server.HasExited) { $server.Kill(); $null = $server.WaitForExit(3000) }; $server.Dispose() }
        if ($record.passed) { $record.phase = 'complete' }
        $record.finishedAt = (Get-Date -Format o)
        $record | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $run 'browser-downloads-ui.json') -Encoding utf8
    }
}
