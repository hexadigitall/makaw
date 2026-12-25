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
$identity = 'Hexadigitall.Makaw.DesktopBrowserQA'
$readerQa = Join-Path $PSScriptRoot '..\..\..\desktop\windows\qa'
$record = [ordered]@{ startedAt = (Get-Date -Format o); scope = 'Native installed app UIA and owned loopback HTTP only.'; stage = $stage; checks = @(); passed = $false }
$server = $p = $null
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
try {
    $build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $registration = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    if (!$pkg -or $pkg.PackageFullName -cne $registration.packageFullName -or !$pkg.IsDevelopmentMode -or $pkg.InstallLocation -ine $app -or $pkg.Status -ne 'Ok' -or
        !$registration.originalRegistrationsAndPdfHandlerUnchanged -or $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
        (Sha $exe) -cne $build.exeSha256 -or (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or (Sha $build.package) -cne $build.msixSha256 -or
        (Sha (Join-Path $app 'AppxManifest.xml')) -cne $build.sourceFileSha256.'packaging\AppxManifest.Browser.xml' -or
        [IO.File]::ReadAllText($marker) -cne $registration.profile -or $registration.profile -notlike 'D:\Makaw-QA\*') { throw 'Wrong Browser QA artifact or profile.' }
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
    [IO.File]::WriteAllText($marker, $profile)
    $changedMarker = $true
    Add-Type -Path (Join-Path $readerQa 'NativeProbe.cs')
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $python = & py.exe -3 -I -B -c 'import sys;print(sys.executable)'
    if ($LASTEXITCODE -or !(Test-Path -LiteralPath $python -PathType Leaf)) { throw 'Python 3 executable is required.' }
    $fixtureScript = Join-Path $PSScriptRoot 'browser_fixture.py'
    $record.fixtureScriptSha256 = Sha $fixtureScript
    $server = Start-Process -WindowStyle Hidden -FilePath $python -ArgumentList @('-I','-B',('"{0}"' -f $fixtureScript),('"{0}"' -f $run)) -PassThru `
        -RedirectStandardOutput (Join-Path $run 'fixture.stdout') -RedirectStandardError (Join-Path $run 'fixture-http.log')
    $ready = Join-Path $run 'fixture.json'
    Wait-For 'owned loopback server' { !$server.HasExited -and (Test-Path -LiteralPath $ready) -and (Get-Item -LiteralPath $ready).Length -gt 0 } 9 | Out-Null
    $fixture = Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
    if ($fixture.pid -ne $server.Id -or $fixture.origin -notmatch '^http://127\.0\.0\.1:\d+/$') { throw 'Wrong loopback fixture.' }
    $origin = $fixture.origin.TrimEnd('/')
    $record.phase = 'startup and new tab'
    $activatedPid = [Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw')
    $record.activationPid = $activatedPid
    $session = (Get-Process -Id $PID).SessionId
    $p = Wait-For 'activated process with exact Browser QA image and session' {
        $candidate = Get-Process -Id $activatedPid -ErrorAction SilentlyContinue
        if ($candidate -and $candidate.SessionId -eq $session -and $candidate.Path -ieq $exe) { $candidate }
    } 12
    $null = $p.Handle
    $record.pid = $p.Id
    $window = [IntPtr](Wait-For 'main HWND' { $p.Refresh(); if ($p.MainWindowHandle -ne 0) { $p.MainWindowHandle } } 45)
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($window)
    $record.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($window)
    Wait-For 'new tab with unavailable history controls' {
        (Control-Text 'BrowserHeading') -ceq 'New Tab' -and (Control-Text 'BrowserTab1') -ceq 'New Tab' -and
            !$((Control 'BrowserBack').Current.IsEnabled) -and !$((Control 'BrowserForward').Current.IsEnabled)
    } | Out-Null
    $record.checks += 'Installed Browser QA opened the same-window Browser with a named native tab and guarded history commands.'
    $record.phase = 'navigation and reload'
    Navigate "$origin/alpha"
    Wait-Page '/alpha' 'BrowserTab1' 'Alpha page 1'
    Invoke-Element (Control 'BrowserReload')
    Wait-Page '/alpha' 'BrowserTab1' 'Alpha page 2'
    Navigate "$origin/redirect"
    Wait-Page '/beta' 'BrowserTab1' 'Beta page'
    $record.checks += 'A real navigation loaded the owned page, Reload fetched fresh content, and the address followed the redirect.'
    $record.phase = 'two tabs and independent history'
    $tabs = Control 'BrowserTabs'
    Invoke-Element (Control 'AddButton' $tabs)
    Wait-For 'second native tab' { (Control-Text 'BrowserTab2') -ceq 'New Tab' } | Out-Null
    Navigate "$origin/gamma"
    Wait-Page '/gamma' 'BrowserTab2' 'Gamma page'
    if ((Control 'BrowserBack').Current.IsEnabled) { throw 'A new tab inherited another tab history.' }
    Select-Tab 'BrowserTab1'
    Wait-Page '/beta' 'BrowserTab1' 'Beta page'
    Invoke-Element (Control 'BrowserBack')
    Wait-Page '/alpha' 'BrowserTab1' 'Alpha page *'
    Invoke-Element (Control 'BrowserForward')
    Wait-Page '/beta' 'BrowserTab1' 'Beta page'
    Select-Tab 'BrowserTab2'
    Wait-Page '/gamma' 'BrowserTab2' 'Gamma page'
    Invoke-Element (Control 'CloseButton' (Control 'BrowserTab2'))
    Wait-Page '/beta' 'BrowserTab1' 'Beta page'
    if (Control 'BrowserTab2') { throw 'Closed tab stayed visible.' }
    $record.checks += 'Tab creation, selection, independent Back/Forward and closing a tab preserved the correct other page.'
    $record.phase = 'expected failure and recovery'
    Navigate "$origin/missing"
    Wait-For 'HTTP error with actionable Reload' {
        (Control-Text 'BrowserHeading') -ceq 'Page unavailable' -and
            (Control-Text 'BrowserExplanation') -like '*HTTP 404*' -and (Control 'BrowserReload').Current.IsEnabled -and
            (Address-Pattern).Current.Value -ceq "$origin/missing"
    } | Out-Null
    Invoke-Element (Control 'BrowserBack')
    Wait-Page '/beta' 'BrowserTab1' 'Beta page'
    Navigate 'file:///D:/Makaw-QA/not-an-allowed-destination.txt'
    Wait-For 'unsupported address rejection' { (Control-Text 'BrowserStatus') -like '*File links*unavailable*' -and (Control-Text 'BrowserTab1') -ceq 'Beta page' } | Out-Null
    Navigate "$origin/beta"
    Wait-Page '/beta' 'BrowserTab1' 'Beta page'
    $record.checks += 'HTTP 404 offered recovery; Back returned to Beta; file: was refused without replacing the page, and a valid address worked afterward.'
    $record.phase = 'three logical widths'
    $record.widths = @()
    foreach ($logical in 700,1280,1600) {
        if (![Makaw.QA.NativeProbe]::Resize($window, $logical)) { throw "Cannot resize the QA window to $logical logical px." }
        $width = $null
        $rect = Wait-For "visible Browser chrome at $logical logical px" {
            $r = [Makaw.QA.NativeProbe]::Bounds($window)
            $w = [Math]::Round($r[2]*96/$record.dpi)
            if ($w -ne $logical) { return }
            foreach ($name in 'BrowserTabs','BrowserAddress','BrowserGo','BrowserBack','BrowserReload','BrowserViewport') {
                $element = Control $name
                if (!$element) { return }
                $b = $element.Current.BoundingRectangle
                if ($b.Width -le 0 -or $b.Height -le 0 -or $b.Left -lt $r[0] -or $b.Top -lt $r[1] -or $b.Right -gt ($r[0]+$r[2]) -or $b.Bottom -gt ($r[1]+$r[3])) { return }
            }
            [pscustomobject]@{ width = $w; address = (Address-Pattern).Current.Value }
        }
        $record.widths += $rect.width
        if ($rect.address -cne "$origin/beta") { throw 'Resize changed the active page.' }
    }
    $record.checks += 'The same tabs, toolbar, address, and viewport remained in the QA window at 700, 1280, and 1600 logical px at this DPI.'
    $record.phase = 'workspace handoff and ordinary close'
    Invoke-Element (Control 'HomeNavigation')
    Wait-For 'same-window Home' { Control 'HomeOpenFile' } | Out-Null
    Invoke-Element (Control 'BrowserNavigation')
    Wait-Page '/beta' 'BrowserTab1' 'Beta page'
    $record.engineBeforeExit = @(Owned-Engine | ForEach-Object ProcessId)
    if ($record.engineBeforeExit.Count -eq 0) { throw 'No engine verified against the exact disposable profile.' }
    $record.exit = Normal-Close
    if ($record.exit -ne 0) { throw 'Normal close did not exit 0.' }
    $p.Dispose(); $p = $null
    Wait-For 'owned browser engine exit' { !(Owned-Engine) } 16 | Out-Null
    $record.checks += 'Browser → Home → Browser retained Beta in the same frame; ordinary exit released owned WebView2 processes.'
    # Start-Process redirects stderr to a handle that may be exclusive until it exits.
    if (!$server.HasExited) {
        $server.Kill() # Only the verified disposable loopback fixture process.
        if (!$server.WaitForExit(4000)) { throw 'The owned loopback fixture did not exit.' }
    }
    $requests = [IO.File]::ReadAllText((Join-Path $run 'fixture-http.log'))
    foreach ($path in '/alpha','/redirect','/beta','/gamma','/missing') {
        if (!$requests.Contains("GET $path HTTP/")) { throw "Server did not record fixture request $path." }
    }
    $record.checks += 'Owned server independently recorded the navigations. No global input or production settings were used.'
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
        $record | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $run 'browser-ui.json') -Encoding utf8
    }
}
