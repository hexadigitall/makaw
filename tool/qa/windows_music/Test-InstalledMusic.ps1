#Requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ArtifactDirectory,
    [Parameter(Mandatory)][string]$RunDirectory,
    [Parameter(Mandatory)][string]$EncoderPath
)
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
$fixture = Join-Path $run 'Music fixtures'
$identity = 'Hexadigitall.Makaw.DesktopMusicQA'
$readerQa = Join-Path $PSScriptRoot '..\..\..\desktop\windows\qa'
$result = [ordered]@{ startedAt=(Get-Date -Format o); scope='Installed WinUI UIA, synthetic local source and engine timeline. No physical output, input or accessibility claim.'; phase='preflight'; checks=@(); passed=$false }
$p = $root = $null
$window = [IntPtr]::Zero
$changedMarker = $false

function Sha([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Target-Procs { Get-Process -Name Makaw.Desktop -ErrorAction SilentlyContinue | Where-Object Path -IEQ $exe }
function Preservation {
    $key = Get-Item -LiteralPath 'Registry::HKEY_CLASSES_ROOT\.pdf\OpenWithProgids' -ErrorAction SilentlyContinue
    [ordered]@{
        packages = @(Get-AppxPackage -Name 'Hexadigitall.Makaw.*' | Where-Object Name -CNE $identity | Sort-Object Name | ForEach-Object {
            $m = Join-Path $_.InstallLocation 'qa-profile.txt'
            [ordered]@{ name=$_.PackageFullName; location=$_.InstallLocation; manifest=Sha (Join-Path $_.InstallLocation 'AppxManifest.xml'); marker=if(Test-Path -LiteralPath $m){Sha $m} }
        }); defaultPdf = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.pdf\UserChoice' -Name ProgId -ErrorAction SilentlyContinue
        openWith = @(if ($key) { $key.GetValueNames() | Sort-Object })
    } | ConvertTo-Json -Depth 7 -Compress
}
function Wait-For([string]$Description, [scriptblock]$Predicate, [int]$Seconds=18) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($p -and $p.HasExited) { throw "Media QA exited early ($($p.ExitCode)) while waiting for $Description." }
        try { $value = & $Predicate; if ($value) { return $value } }
        catch [System.Windows.Automation.ElementNotAvailableException] { }
        Start-Sleep -Milliseconds 100
    } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out: $Description"
}
function Control([string]$Id) {
    if (!$root) { return }
    $a = [System.Windows.Automation.AutomationElement]
    $filter = [System.Windows.Automation.PropertyCondition]::new($a::AutomationIdProperty,$Id)
    $el = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$filter)
    if ($el -and $el.Current.ProcessId -eq $p.Id -and !$el.Current.IsOffscreen) { $el }
}
function Text-Of([string]$Id) { $el = Control $Id; if ($el) { $el.Current.Name } }
function Enabled([string]$Id) { $el = Control $Id; $el -and $el.Current.IsEnabled }
function Invoke-Control([string]$Id) {
    $el = Control $Id
    if (!$el -or !$el.Current.IsEnabled) { throw "No enabled control $Id in Media QA." }
    $pattern = $null
    if ($el.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)) { $pattern.Invoke(); return }
    if ($el.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern,[ref]$pattern)) { $pattern.Toggle(); return }
    throw "Missing invocation pattern: $Id."
}
function Row([string]$Title) {
    $list = Control 'MusicTracks'
    if (!$list) { return }
    $a = [System.Windows.Automation.AutomationElement]
    $filter = [System.Windows.Automation.PropertyCondition]::new($a::NameProperty,$Title)
    foreach ($el in $list.FindAll([System.Windows.Automation.TreeScope]::Descendants,$filter)) {
        if ($el.Current.ProcessId -ne $p.Id -or $el.Current.IsOffscreen) { continue }
        $item = $el
        for ($i=0; $i -lt 5 -and $item -and !$item.Equals($list); $i++) {
            $pattern = $null
            if ($item.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pattern)) { return $pattern }
            $item = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($item)
        }
    }
}
function Select-Row([string]$Title) {
    (Wait-For "track row $Title" { Row $Title }).Select()
    Wait-For "selection on $Title" { (Row $Title).Current.IsSelected -and (Enabled 'MusicPlaySelected') } | Out-Null
}
function Position {
    if ((Text-Of 'MusicClock') -match '^(\d+):(\d{2})\s*/\s*(\d+):(\d{2})$') { [int]$Matches[1]*60 + [int]$Matches[2] }
    else { -1 }
}
function Duration {
    if ((Text-Of 'MusicClock') -match '^\d+:\d{2}\s*/\s*(\d+):(\d{2})$') { [int]$Matches[1]*60 + [int]$Matches[2] }
    else { -1 }
}
function Close-Exact {
    if ($p -and !$p.HasExited -and $p.Path -ieq $exe -and $window -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($window) -eq $p.Id) {
        if (![Makaw.QA.NativeProbe]::Close($window) -or !$p.WaitForExit(18000)) { throw 'Exact Media QA window did not close normally; no force used.' }
        $p.ExitCode
    }
}

try {
    $build = Get-Content -LiteralPath (Join-Path $stage 'build-evidence.json') -Raw | ConvertFrom-Json
    $reg = Get-Content -LiteralPath (Join-Path $stage 'registration-evidence.json') -Raw | ConvertFrom-Json
    $pkg = Get-AppxPackage -Name $identity
    if (!$pkg -or $pkg.PackageFullName -cne $reg.packageFullName -or !$pkg.IsDevelopmentMode -or $pkg.Status -ne 'Ok' -or $pkg.InstallLocation -ine $app -or
        !$reg.originalRegistrationsAndPdfHandlerUnchanged -or $build.appDirectory -ine $app -or (Split-Path -Parent $build.package) -ine $stage -or
        (Sha $exe) -cne $build.exeSha256 -or (Sha (Join-Path $app 'Makaw.Desktop.dll')) -cne $build.applicationSha256 -or
        (Sha $build.package) -cne $build.msixSha256 -or (Sha (Join-Path $app 'AppxManifest.xml')) -cne $build.sourceFileSha256.'packaging\AppxManifest.Music.xml' -or
        [IO.File]::ReadAllText($marker) -cne $reg.profile -or $reg.profile -notlike 'D:\Makaw-QA\*') { throw 'Use the exact registered, association-free Media QA payload.' }
    foreach ($scope in 'Process','User','Machine') {
        if ([Environment]::GetEnvironmentVariable('MAKAW_DESKTOP_QA_PROFILE',$scope)) { throw 'Remove the QA profile override before testing.' }
    }
    $sessionId = (Get-Process -Id $PID).SessionId
    if (![Environment]::UserInteractive -or $sessionId -eq 0 -or (Target-Procs)) { throw 'Use the interactive desktop with Media QA closed.' }
    $result.package = $pkg.PackageFullName
    $result.msixSha256 = $build.msixSha256
    $result.harnessSha256 = Sha $PSCommandPath
    $fixtureScript = Join-Path $PSScriptRoot 'music_fixtures.py'
    $result.fixtureScriptSha256 = Sha $fixtureScript
    $result.encoderSha256 = Sha $EncoderPath
    & py.exe -3 -I -B $fixtureScript $fixture --encoder $EncoderPath
    if ($LASTEXITCODE) { throw 'Could not generate the tagged music fixture.' }
    $sources = @(Get-ChildItem -LiteralPath $fixture -File | ForEach-Object { [ordered]@{ path=$_.FullName; sha256=Sha $_.FullName } })
    $stale = Join-Path $fixture 'Later 330.wav'
    $moved = Join-Path $run 'Moved fixture.wav'
    $before = Preservation
    $originalMarker = [IO.File]::ReadAllBytes($marker)
    $markerSha = Sha $marker
    [IO.File]::WriteAllText($marker,$profile)
    $changedMarker = $true
    Add-Type -Path (Join-Path $readerQa 'NativeProbe.cs')
    Add-Type -Path (Join-Path $PSScriptRoot '..\windows_files\FolderPickerProbe.cs')
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    $result.phase = 'launch and owned picker'
    $result.activationPid = [Makaw.QA.NativeProbe]::Launch($pkg.PackageFamilyName + '!Makaw')
    $p = Wait-For 'activated exact Media QA image and session' {
        $candidate = Get-Process -Id $result.activationPid -ErrorAction SilentlyContinue
        if ($candidate -and $candidate.SessionId -eq $sessionId -and $candidate.Path -ieq $exe) { $candidate }
    } 16
    $null = $p.Handle
    $window = [IntPtr](Wait-For 'Media QA window' {
        $p.Refresh()
        if ($p.MainWindowHandle -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Pid($p.MainWindowHandle) -eq $p.Id) { $p.MainWindowHandle }
    } 45)
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($window)
    $result.dpi = [Makaw.QA.NativeProbe]::GetDpiForWindow($window)
    Wait-For 'empty Music workspace' { (Enabled 'MusicChoose') -and !(Enabled 'MusicRefresh') -and !(Enabled 'MusicPlaySelected') -and !(Control 'MusicToggle') } | Out-Null
    $result.checks += 'Installed Media opened directly to Music; Refresh/Play were unavailable without an eligible selection. Nothing played at startup.'
    if ([Makaw.QA.FolderPickerProbe]::Foreground() -ne $window) { $null = [Makaw.QA.FolderPickerProbe]::SetForegroundWindow($window) }
    Invoke-Control 'MusicChoose'
    $dialog = [IntPtr](Wait-For 'exact foreground, window-owned picker' {
        $owned = [Makaw.QA.FolderPickerProbe]::FindOwned($window)
        if ($owned -ne [IntPtr]::Zero -and [Makaw.QA.FolderPickerProbe]::Foreground() -eq $owned) { $owned }
    } 20)
    [Makaw.QA.FolderPickerProbe]::SelectFolder($window,$dialog,$fixture)
    $result.phase = 'library and tag/filter selection'
    Wait-For 'three visible tracks from the selected folder' {
        (Text-Of 'MusicFolder') -ceq $fixture -and (Text-Of 'MusicMessage') -ceq '3 tracks' -and (Row 'Quiet Pulse') -and (Enabled 'MusicRefresh')
    } 25 | Out-Null
    if ((Row 'password draft.wav') -or (Row 'desktop.ini') -or (Row 'notes.txt')) { throw 'Excluded file entered the music table.' }
    $filter = (Control 'MusicSearch').GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern)
    $filter.SetValue('no-such-track')
    Wait-For 'empty filter state' { (Text-Of 'MusicMessage') -ceq 'No tracks match this filter.' -and !(Row 'Quiet Pulse') -and !(Enabled 'MusicPlaySelected') } | Out-Null
    $filter.SetValue('Makaw QA')
    Wait-For 'match by actual artist tag' { Row 'Quiet Pulse' } | Out-Null
    Select-Row 'Quiet Pulse'
    $result.checks += 'The owned picker produced three eligible rows. A known MP3 title and artist came from tags; excluded files were absent and the filter could clear/restore the result.'
    $result.phase = 'track playback, pause, seek and same session'
    Invoke-Control 'MusicPlaySelected'
    Wait-For 'MP3 timeline advancing in the native player' {
        (Text-Of 'MusicNow') -ceq 'Quiet Pulse · Makaw QA' -and (Text-Of 'MusicTransport') -ceq 'Playing' -and (Position) -ge 1 -and
            (Duration) -ge 33 -and (Duration) -le 37
    } 24 | Out-Null
    $result.initialEngineDurationSeconds = Duration
    Invoke-Control 'MusicToggle'
    Wait-For 'paused transport' { (Text-Of 'MusicTransport') -ceq 'Paused' } | Out-Null
    # The engine reports Paused before its final decoded sample is accounted for.
    # Measure the settled clock over two intervals, not during that transition.
    Start-Sleep -Milliseconds 500
    $at = Position
    Start-Sleep -Milliseconds 1350
    $held = Position
    $result.pausedSeconds = @($at,$held)
    if ($at -lt 0 -or $held -ne $at -or (Text-Of 'MusicTransport') -cne 'Paused') {
        throw "Position did not hold while paused ($at to $held)."
    }
    Invoke-Control 'MusicForward'
    Wait-For 'seek forward on the same paused track' { (Position) -ge ($at+9) -and (Text-Of 'MusicTransport') -ceq 'Paused' } | Out-Null
    $result.seek = [ordered]@{ previousSeconds=$at; currentSeconds=Position }
    $volume = (Control 'MusicVolume').GetCurrentPattern([System.Windows.Automation.RangeValuePattern]::Pattern)
    $volume.SetValue(22)
    if ($volume.Current.Value -ne 22) { throw 'Volume control did not retain the selected value.' }
    Invoke-Control 'HomeNavigation'
    Wait-For 'same paused dock on Home' { (Control 'HomeOpenFile') -and (Text-Of 'MusicTransport') -ceq 'Paused' -and (Text-Of 'MusicNow') -clike 'Quiet Pulse*' } | Out-Null
    Invoke-Control 'MusicToggle'
    Wait-For 'clock continuing on Home' { (Text-Of 'MusicTransport') -ceq 'Playing' -and (Position) -gt $result.seek.currentSeconds } | Out-Null
    Invoke-Control 'MediaNavigation'
    Wait-For 'return to selected track on Media' { (Row 'Quiet Pulse').Current.IsSelected -and (Text-Of 'MusicTransport') -ceq 'Playing' } | Out-Null
    Invoke-Control 'MusicToggle'
    Wait-For 'paused for width checks' { (Text-Of 'MusicTransport') -ceq 'Paused' } | Out-Null
    $result.checks += 'Native playback advanced, Pause held position, +10 s sought on the same track, volume was operable and Home ↔ Media kept the dock and selection.'
    $result.phase = 'same controls at three widths'
    $result.widths = @()
    foreach ($width in 700,1280,1600) {
        if (![Makaw.QA.NativeProbe]::Resize($window,$width)) { throw "Could not resize to $width logical px." }
        Wait-For "Music controls at $width logical px" {
            $r = [Makaw.QA.NativeProbe]::Bounds($window)
            if ([Math]::Round($r[2]*96/$result.dpi) -ne $width) { return }
            foreach ($id in 'MusicSearch','MusicChoose','MusicTracks','MusicToggle','MusicForward','MusicStop','MusicVolume') {
                $item = Control $id
                if (!$item) { return }
                $b = $item.Current.BoundingRectangle
                if ($b.Width -le 0 -or $b.Height -le 0 -or $b.Left -lt $r[0] -or $b.Top -lt $r[1] -or
                    $b.Right -gt ($r[0]+$r[2]) -or $b.Bottom -gt ($r[1]+$r[3])) { return }
            }
            (Text-Of 'MusicTransport') -ceq 'Paused' -and (Row 'Quiet Pulse').Current.IsSelected
        } | Out-Null
        $result.widths += $width
    }
    $result.checks += 'The table, filter, folder command and dock stayed in the window at 700, 1280 and 1600 logical px; the paused selection did not change.'
    $result.phase = 'stale and corrupt recovery'
    $filter.SetValue('Later 330.wav')
    $row = Wait-For 'wav filename or tagged title' { if (Row 'Second Pulse') { 'Second Pulse' } elseif (Row 'Later 330.wav') { 'Later 330.wav' } }
    Select-Row $row
    Move-Item -LiteralPath $stale -Destination $moved
    Invoke-Control 'MusicPlaySelected'
    Wait-For 'stale-track recovery while existing session stays paused' { (Text-Of 'MusicMessage') -like '*may have moved*' -and (Text-Of 'MusicTransport') -ceq 'Paused' } | Out-Null
    Invoke-Control 'MusicRefresh'
    Wait-For 'stale row removed by Refresh' { (Text-Of 'MusicMessage') -ceq 'No tracks match this filter.' -and !(Row $row) } | Out-Null
    $filter.SetValue('Broken.wav')
    Select-Row 'Broken.wav'
    Invoke-Control 'MusicPlaySelected'
    Wait-For 'corrupt asset leaves no active transport' {
        (Text-Of 'MusicMessage') -like '*decode this track*' -and !(Control 'MusicToggle')
    } 22 | Out-Null
    $filter.SetValue('Quiet Pulse')
    Select-Row 'Quiet Pulse'
    Invoke-Control 'MusicPlaySelected'
    Wait-For 'valid playback after decoder failure' { (Text-Of 'MusicTransport') -ceq 'Playing' -and (Position) -ge 1 } | Out-Null
    Invoke-Control 'MusicStop'
    Wait-For 'Stop releases the dock and retains selection' { !(Control 'MusicToggle') -and (Row 'Quiet Pulse').Current.IsSelected } | Out-Null
    $result.checks += 'A moved row left the earlier track intact until Refresh; the corrupt track produced a decoder error; a valid selection recovered and Stop released the transport.'
    $result.phase = 'ordinary close and source integrity'
    $result.exit = Close-Exact
    if ($result.exit -ne 0) { throw 'Media QA did not exit 0.' }
    $p.Dispose(); $p = $null
    foreach ($source in $sources) {
        $path = if ($source.path -ieq $stale) { $moved } else { $source.path }
        if ((Sha $path) -cne $source.sha256) { throw "Source bytes changed: $path" }
        # Confirm there is no live reader/decoder handle after ordinary close.
        $exclusive = [IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None)
        $exclusive.Dispose()
    }
    $sqlite = 'D:\android-sdk\platform-tools\sqlite3.exe'
    $integrity = @(& $sqlite -readonly (Join-Path $profile 'makaw.db') 'PRAGMA integrity_check; SELECT count(*) FROM reader_documents;')
    if ($LASTEXITCODE -ne 0 -or ($integrity -join ',') -cne 'ok,0') { throw 'Isolated SQLite profile did not pass integrity and no-Reader-write checks.' }
    $result.sourceHashes = $sources
    $result.sqlite = $integrity
    $result.checks += 'Normal exit returned 0, all source SHA-256 hashes matched and all files could be opened exclusively. SQLite integrity was ok, with no Reader activity.'
    $result.passed = $true
} catch {
    $result.failure = $_.Exception.Message
    try {
        if ($root -and $p -and !$p.HasExited) {
            $result.tree = @($root.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition) |
                Where-Object { $_.Current.ProcessId -eq $p.Id -and !$_.Current.IsOffscreen } | Select-Object -First 120 | ForEach-Object {
                    $c=$_.Current; [ordered]@{ id=$c.AutomationId; name=$c.Name; enabled=$c.IsEnabled }
                })
        }
    } catch { $result.diagnosticFailure = $_.Exception.Message }
    throw
} finally {
    try {
        if ($p) { $result.cleanupExit = Close-Exact; $p.Dispose() }
        if ($changedMarker) {
            if ((Target-Procs) -or [IO.File]::ReadAllText($marker) -cne $profile) { throw 'The exact app is still running or the profile marker changed; operator recovery required.' }
            [IO.File]::WriteAllBytes($marker,$originalMarker)
            $result.operatorMarkerRestored = (Sha $marker) -ceq $markerSha
            $result.otherPackagesAndPdfHandlersUnchanged = (Preservation) -ceq $before
            if (!$result.operatorMarkerRestored -or !$result.otherPackagesAndPdfHandlersUnchanged) { throw 'Preview isolation did not pass.' }
        }
    } catch { $result.passed=$false; $result.cleanupFailure=$_.Exception.Message; throw }
    finally {
        if ($result.passed) { $result.phase='complete' }
        $result.finishedAt = Get-Date -Format o
        $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $run 'music-ui.json') -Encoding utf8
    }
}
