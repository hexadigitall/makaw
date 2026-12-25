#Requires -Version 7.3
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ArtifactDirectory, [Parameter(Mandatory)][string]$RunDirectory)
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
$identity = 'Hexadigitall.Makaw.DesktopBrowserSessionQA'
$readerQa = Join-Path $PSScriptRoot '..\..\..\desktop\windows\qa'
$record = [ordered]@{ startedAt = (Get-Date -Format o); scope = 'Native installed UIA and owned loopback HTTP only; not physical input, accessibility or signed release.'; stage = $stage; checks = @(); launches = @(); exits = @(); passed = $false }
$server = $p = $fileLock = $null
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
    $element = Control 'BrowserAddress'
    if (!$element) { throw 'Address element is not available.' }
    $element.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
}
function Navigate([string]$Target) {
    (Address-Pattern).SetValue($Target)
    Start-Sleep -Milliseconds 100
    Invoke-Element (Wait-For 'enabled Go button' { $g = Control 'BrowserGo'; if ($g -and $g.Current.IsEnabled) { $g } })
}
function Wait-Page([string]$Path, [string]$Tab, [string]$Title) {
    Wait-For "$Title at $Path on $Tab" {
        (Control-Text 'BrowserStatus') -ceq 'Page loaded' -and (Control-Text $Tab) -clike $Title -and
            (Address-Pattern).Current.Value -ceq ($origin + $Path)
    } 38 | Out-Null
}
function Select-Tab([string]$TabId) {
    $item = Control $TabId
    if (!$item) { throw "No visible tab $TabId." }
    $selection = $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
    $selection.Select()
}
function Normal-Close {
    if ($p -and !$p.HasExited -and $p.Path -ieq $exe -and $p.MainWindowHandle -ne 0) {
        if (![Makaw.QA.NativeProbe]::Close($p.MainWindowHandle) -or !$p.WaitForExit(20000)) { throw 'The exact Browser QA window did not close; no processes were killed.' }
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
    $script:p = Wait-For 'exact Browser Session QA image and session' {
        $x = Get-Process -Id $activatedPid -ErrorAction SilentlyContinue
        if ($x -and $x.SessionId -eq $session -and $x.Path -ieq $exe) { $x }
    } 20
    $null = $p.Handle
    $script:window = [IntPtr](Wait-For 'main HWND' { $p.Refresh(); if ($p.MainWindowHandle -ne 0) { $p.MainWindowHandle } } 55)
    $script:root = [System.Windows.Automation.AutomationElement]::FromHandle($window)
    Require ($root.Current.ProcessId -eq $p.Id) 'The expected process does not own the UIA window.'
    $record.launches += [ordered]@{ pid = $p.Id; profile = $ProfileDirectory; dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($window) }
}
function Close-Preview {
    $exitCode = Normal-Close
    Require ($null -ne $exitCode -and $exitCode -eq 0) 'Expected normal exit 0.'
    $record.exits += $exitCode
    $p.Dispose(); $script:p = $script:root = $null
    Wait-For 'owned engine exit' { !(Owned-Engine) } 22 | Out-Null
}
function Is-Selected([string]$Id) {
    $tab = Control $Id
    if ($tab) { $tab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected }
}
function Wait-Blank([string]$Id,[switch]$Unavailable) {
    Wait-For "selected blank $Id" {
        (Control-Text 'BrowserHeading') -ceq 'New Tab' -and (Control-Text $Id) -ceq 'New Tab' -and (Is-Selected $Id) -and
        (Address-Pattern).Current.Value -ceq '' -and (!$Unavailable -or (Control-Text 'BrowserExplanation') -like '*could not be restored*')
    } 35 | Out-Null
}
function Add-Tab([string]$Id) { Invoke-Element (Control 'AddButton' (Control 'BrowserTabs')); Wait-Blank $Id }
function Close-Tab([string]$Id) {
    Invoke-Element (Control 'CloseButton' (Control $Id))
    Wait-For "removed $Id" { !(Control $Id) } | Out-Null
}
function Owned-Page([string]$Path,[string]$Id,[string]$Title) {
    Require ($Path -in '/alpha','/gamma','/redirect','/missing','/query?code=owned-fixture','/beta') 'Only the owned fixture is allowed.'
    Navigate ($origin+$Path)
    if ($Title) { Wait-Page $(if ($Path -ceq '/redirect') { '/beta' } else { $Path }) $Id $Title }
}
function Hits([string]$Path) {
    @(Get-Content -LiteralPath (Join-Path $run 'requests.jsonl') | Where-Object { $_ } |
        ForEach-Object { $_ | ConvertFrom-Json } | Where-Object path -CEQ $Path).Count
}
function Inspect([string]$Db,[string]$Mode) {
    $data = & $python -I -B (Join-Path $PSScriptRoot 'inspect_session.py') $run $Db $Mode
    Require ($LASTEXITCODE -eq 0 -and $data) "Could not inspect $Mode SQLite state."
    $data
}
try {
    $build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $registration = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    if (!$pkg -or $pkg.PackageFullName -cne $registration.packageFullName -or !$pkg.IsDevelopmentMode -or $pkg.InstallLocation -ine $app -or $pkg.Status -ne 'Ok' -or
        !$registration.originalRegistrationsAndPdfHandlerUnchanged -or $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
        (Sha $exe) -cne $build.exeSha256 -or (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or (Sha $build.package) -cne $build.msixSha256 -or
        (Sha (Join-Path $app 'AppxManifest.xml')) -cne $build.sourceFileSha256.'packaging\AppxManifest.BrowserSession.xml' -or
        [IO.File]::ReadAllText($marker) -cne $registration.profile -or $registration.profile -notlike 'D:\Makaw-QA\*') { throw 'Wrong Browser Session QA artifact or profile.' }
    foreach ($scope in 'Process','User','Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE', $scope)) { throw 'Remove the profile override before testing.' }
    }
    if (![Environment]::UserInteractive -or (Get-Process -Id $PID).SessionId -eq 0 -or (Target-Procs)) { throw 'Use the interactive desktop with Browser QA closed.' }
    $record.package = $pkg.PackageFullName
    $record.msixSha256 = $build.msixSha256
    $record.harnessSha256 = Sha $PSCommandPath
    $before = Get-Preservation
    $originalMarker = [IO.File]::ReadAllBytes($marker)
    $originalMarkerHash = Sha $marker
    Add-Type -Path (Join-Path $readerQa 'NativeProbe.cs')
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $python = & py.exe -3 -I -B -c 'import sys;print(sys.executable)'
    if ($LASTEXITCODE -or !(Test-Path -LiteralPath $python -PathType Leaf)) { throw 'Python 3 executable is required.' }
    $fixtureScript = Join-Path $PSScriptRoot 'browser_fixture.py'
    $record.fixtureScriptSha256 = Sha $fixtureScript
    $record.inspectorSha256 = Sha (Join-Path $PSScriptRoot 'inspect_session.py')
    $server = Start-Process -WindowStyle Hidden -FilePath $python -ArgumentList @('-I','-B',('"{0}"' -f $fixtureScript),('"{0}"' -f $run),'--ledger') -PassThru `
        -RedirectStandardOutput (Join-Path $run 'fixture.stdout') -RedirectStandardError (Join-Path $run 'fixture-http.log')
    $ready = Join-Path $run 'fixture.json'
    Wait-For 'owned loopback server' { !$server.HasExited -and (Test-Path -LiteralPath $ready) -and (Get-Item -LiteralPath $ready).Length -gt 0 } 9 | Out-Null
    $fixture = Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
    if ($fixture.pid -ne $server.Id -or $fixture.origin -notmatch '^http://127\.0\.0\.1:\d+/$') { throw 'Wrong loopback fixture.' }
    $origin = $fixture.origin.TrimEnd('/')

    $normal = $profile
    $database = Join-Path $normal 'browser-session.db'
    $reader = Join-Path $normal 'makaw.db'
    $record.phase = 'empty profile and tab setup'
    Open-Preview $normal; Wait-Blank 'BrowserTab1'
    Require (!(Test-Path -LiteralPath $database) -and !(Owned-Engine)) 'Blank first launch created session state or a renderer.'
    $readerBaseline = Inspect $reader 'seed'
    $record.checks += 'A missing session opened directly to native New Tab without a renderer or session writes.'
    Owned-Page '/alpha' 'BrowserTab1' 'Alpha page 1'
    Add-Tab 'BrowserTab2'; Owned-Page '/gamma' 'BrowserTab2' 'Gamma page'
    Add-Tab 'BrowserTab3'; Owned-Page '/redirect' 'BrowserTab3' 'Beta page'
    Owned-Page '/missing' 'BrowserTab3' ''
    Wait-For 'intentional 404' { (Control-Text 'BrowserHeading') -ceq 'Page unavailable' -and (Address-Pattern).Current.Value -ceq "$origin/missing" } | Out-Null
    Add-Tab 'BrowserTab4'; Owned-Page '/query?code=owned-fixture' 'BrowserTab4' 'Query page'
    Close-Tab 'BrowserTab2'; Select-Tab 'BrowserTab3'
    Wait-For 'selection before close' { (Is-Selected 'BrowserTab3') -and (Address-Pattern).Current.Value -ceq "$origin/missing" } | Out-Null
    $draft = "$origin/never-submitted-draft"
    (Address-Pattern).SetValue($draft)
    Wait-For 'unsubmitted address field only' { (Address-Pattern).Current.Value -ceq $draft } | Out-Null
    Close-Preview
    $raw = Inspect $database 'session'; $saved = $raw | ConvertFrom-Json
    Require ($saved.integrity -ceq 'ok' -and $saved.version -eq 1 -and $saved.session.selected -eq 1 -and $saved.session.tabs.Count -eq 3 -and
        $saved.session.tabs[0] -ceq "$origin/alpha" -and $saved.session.tabs[1] -ceq "$origin/beta" -and $null -eq $saved.session.tabs[2] -and
        $raw -cnotmatch '/gamma|/missing|owned-fixture|never-submitted-draft') 'Stored order, selection or data minimization differs.'
    $record.snapshot = $saved.session
    $record.checks += 'Disk held exact order and selection, the committed redirect target and a blank slot; no closed/failed address, query or unsent draft.'
    $denied = Join-Path $run 'locked-profile'; [IO.Directory]::CreateDirectory($denied) | Out-Null
    $deniedDb = Join-Path $denied 'browser-session.db'; Copy-Item -LiteralPath $database -Destination $deniedDb
    $record.phase = 'cold restore and deferred engine'
    Open-Preview $normal; Wait-Page '/beta' 'BrowserTab2' 'Beta page'
    Require ((Is-Selected 'BrowserTab2') -and (Control-Text 'BrowserTab1') -ceq '127.0.0.1' -and (Control-Text 'BrowserTab3') -ceq 'New Tab' -and !(Control 'BrowserTab4') -and
        (Hits '/alpha') -eq 1 -and (Hits '/beta') -eq 2 -and (Hits '/gamma') -eq 1 -and
        (Hits '/query?code=owned-fixture') -eq 1 -and (Hits '/never-submitted-draft') -eq 0) 'Unexpected restored order, selection or request.'
    $record.checks += 'The installed relaunch requested only selected Beta; background Alpha and removed/rejected destinations were not requested.'
    Select-Tab 'BrowserTab1'; Wait-Page '/alpha' 'BrowserTab1' 'Alpha page 2'
    Require ((Hits '/alpha') -eq 2 -and !(Control 'BrowserBack').Current.IsEnabled) 'Deferred page did not load exactly once or inherited navigation history.'
    $record.checks += 'The deferred tab fetched its correct address only on selection and started with fresh engine history.'
    Select-Tab 'BrowserTab3'; Wait-Blank 'BrowserTab3'
    Invoke-Element (Control 'HomeNavigation')
    Wait-For 'same native Home' { Control 'HomeOpenFile' } | Out-Null
    Close-Preview
    $atHome = (Inspect $database 'session' | ConvertFrom-Json).session
    Require ($atHome.selected -eq 2 -and $atHome.tabs.Count -eq 3 -and $null -eq $atHome.tabs[2]) 'Close from Home lost the selected blank slot.'
    Open-Preview $normal; Wait-Blank 'BrowserTab3'
    Require (!(Owned-Engine)) 'Selected blank tab started an engine.'
    Close-Tab 'BrowserTab2'; Close-Tab 'BrowserTab1'; Close-Tab 'BrowserTab3'; Wait-Blank 'BrowserTab4'
    Close-Preview; Open-Preview $normal; Wait-Blank 'BrowserTab1'
    Require (!(Control 'BrowserTab2') -and !(Owned-Engine) -and (Hits '/alpha') -eq 2 -and (Hits '/beta') -eq 2) 'Closed tabs or requests returned.'
    Close-Preview
    Require ((Inspect $reader 'reader') -ceq $readerBaseline) 'Browser session operations altered unrelated profile tables.'
    $record.checks += 'Selection survived a close from Home without starting a background page. All-tab removal survived restart; unrelated SQLite rows intact.'
    $record.phase = 'corrupt session recovery'
    $corrupt = Join-Path $run 'corrupt-profile'; [IO.Directory]::CreateDirectory($corrupt) | Out-Null
    $corruptReader = Join-Path $corrupt 'makaw.db'; Copy-Item -LiteralPath $reader -Destination $corruptReader
    $corruptDb = Join-Path $corrupt 'browser-session.db'; [IO.File]::WriteAllText($corruptDb, 'Corrupt synthetic Browser-only state.')
    $corruptHash = Sha $corruptDb
    Open-Preview $corrupt; Wait-Blank 'BrowserTab1' -Unavailable
    Owned-Page '/alpha' 'BrowserTab1' 'Alpha page 3'; Close-Preview
    Require ((Sha $corruptDb) -ceq $corruptHash -and (Inspect $corruptReader 'reader') -ceq $readerBaseline) 'Corrupt bytes or other state changed.'
    $record.checks += 'Malformed SQLite fell back to a useful New Tab with a warning; browsing worked without writing to the failed store or other profile rows.'
    $record.phase = 'OS-denied session and retry'
    $deniedReader = Join-Path $denied 'makaw.db'; Copy-Item -LiteralPath $reader -Destination $deniedReader
    $deniedHash = Sha $deniedDb
    $fileLock = [IO.File]::Open($deniedDb,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    Open-Preview $denied; Wait-Blank 'BrowserTab1' -Unavailable
    Owned-Page '/alpha' 'BrowserTab1' 'Alpha page 4'; Close-Preview
    $fileLock.Dispose(); $fileLock = $null
    Require ((Sha $deniedDb) -ceq $deniedHash -and (Inspect $deniedReader 'reader') -ceq $readerBaseline) 'Denied store bytes or unrelated state changed.'
    Open-Preview $denied; Wait-Page '/beta' 'BrowserTab2' 'Beta page'
    Require ((Is-Selected 'BrowserTab2') -and (Hits '/beta') -eq 3) 'Unlock did not restore the original selected page.'
    Close-Preview
    $record.checks += 'Exclusive OS denial fell back safely; releasing the lock restored the original selected page. Other tables unchanged.'
    $record.passed = $true
} catch {
    $record.failure = $_.Exception.Message
    try {
        if ($root -and $p -and !$p.HasExited) {
            $record.controlTree = @($root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition) |
                Where-Object { $_.Current.ProcessId -eq $p.Id } | Select-Object -First 150 | ForEach-Object {
                    $c = $_.Current; [ordered]@{ id=$c.AutomationId; name=$c.Name; type=$c.ControlType.ProgrammaticName; offscreen=$c.IsOffscreen; enabled=$c.IsEnabled }
                })
        }
    } catch { $record.diagnosticFailure = $_.Exception.Message }
    throw
} finally {
    try {
        if ($fileLock) { $fileLock.Dispose() }
        if ($p) { $record.cleanupExit = Normal-Close; $p.Dispose() }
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
        $record | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $run 'browser-session-ui.json') -Encoding utf8
    }
}
